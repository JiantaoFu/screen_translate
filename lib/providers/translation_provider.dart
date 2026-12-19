import '../utils/overlay_layout.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/foundation.dart';
import 'package:screen_translate/services/android_screen_capture_service.dart';
import 'package:screen_translate/services/ocr_service.dart';
import 'package:screen_translate/services/translation_service.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:flutter/material.dart';
import '../services/overlay_service.dart';
import 'package:flutter/services.dart';
import '../services/cloud_translation_service.dart';
import '../services/llm_translation_service.dart';
import '../services/onnx_translation_service.dart';
import '../models/ocr_result.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../lite/lite_gate.dart';
import '../services/review_prompt_service.dart';
import '../services/firebase_analytics_service.dart';
import '../services/activation_tracker.dart';
import '../widgets/screen_capture_consent.dart';
import '../services/line_rereader.dart';
import 'package:screen_translate/l10n/locale_resolution.dart';

extension StringExtension on String {
  String capitalize() {
    return this[0].toUpperCase() + substring(1);
  }
}

/// A translated box currently shown on screen, tracked by a stable id that
/// survives across capture ticks (unlike its position in the OCR results
/// list, which shifts whenever a box is added/removed elsewhere on screen).
class _DisplayedOverlay {
  final OCRResult ocrResult;
  final String translatedText;
  // Where the native window was actually drawn (padded/de-overlapped
  // screen rect). Kept separately from ocrResult because ocrResult is
  // refreshed every tick for matching, while the window only moves when we
  // explicitly re-show it.
  final Rect drawnRect;
  _DisplayedOverlay(this.ocrResult, this.translatedText, this.drawnRect);
}

enum TranslationMode {
  /// Google ML Kit on-device translation (always available, fallback)
  onDevice,
  /// Helsinki-NLP OPUS-MT ONNX local inference (higher quality, requires download)
  onnx,
  /// Built-in cloud translation (developer's server, no setup)
  cloud,
  /// Online LLM translation via BigModel API with the user's own key
  llm,
}

/// Result of [TranslationProvider.startTranslation], so the UI can explain
/// why nothing started instead of returning silently.
enum StartOutcome { started, alreadyRunning, overlayDenied, captureCancelled, captureDenied, failed }

class TranslationProvider with ChangeNotifier {
  bool _isTranslating = false;
  int _translationToken = 0; // Bumped each capture cycle to detect stale results
  int? _hiddenByUserAtToken; // _translationToken right after the user's "Hide all"
  String _lastTranslatedText = '';
  // Whether the current/last live session rendered at least one translated
  // box — used to only ask for a store review after the app actually worked.
  bool _sessionProducedTranslations = false;
  // OCR passes this live session, and how many of them found any text.
  int _sessionOcrFrames = 0;
  int _sessionOcrTextFrames = 0;
  // Defaults follow the device language (see _defaultLanguagePair) and are
  // then overridden by the user's saved choice in _initPreferences.
  late String _sourceLanguage = _defaultLanguagePair().$1;
  late String _targetLanguage = _defaultLanguagePair().$2;
  AndroidScreenCaptureService? _androidScreenCaptureService;
  Timer? _captureTimer;
  final OCRService _ocrService;
  final TranslationService _translationService;
  final OverlayService _overlayService;
  final CloudTranslationService _cloudTranslationService;
  final LLMTranslationService _llmTranslationService;
  final OnnxTranslationService _onnxTranslationService;
  BuildContext? _context;
  bool _isManualTranslationRequested = false;
  static const MethodChannel _translationServiceChannel = 
      MethodChannel('com.lomoware.screen_translate/translationService');
  TranslationMode _translationMode = TranslationMode.onDevice;
  bool _isProcessingCapture = false;
  final Map<int, _DisplayedOverlay> _displayedOverlays = {};
  int _nextOverlayId = 0;
  double _mergeAggressiveness = 1.5;

  /// [results] minus the blocks that are mostly covered by our own
  /// displayed overlays ([drawn]: overlay id -> drawn rect, in the same image
  /// space as the OCR results); the ids of those overlays are added to
  /// [covered]. Judged by covered area rather than a single point because OCR
  /// often merges two neighbouring boxes of ours into one block whose centre
  /// falls in the gap between them. See the call site for why.
  ///
  /// [sources] (overlay id -> the source text it translates): a block that
  /// reads as that source text with more after it is not ours, whatever it
  /// covers. Our boxes show the translation, never the source, so this is
  /// the source itself, grown: sharing one app (Android 14+'s default) our
  /// boxes aren't in the frame at all, and dialogue typed out past what was
  /// translated was dropped here as "ours", leaving half a sentence.
  @visibleForTesting
  static List<OCRResult> withoutOwnOverlayText(
      List<OCRResult> results, Map<int, Rect> drawn, Set<int> covered,
      {Map<int, String> sources = const {}}) {
    if (drawn.isEmpty) return results;
    return results.where((r) {
      final box = Rect.fromLTWH(r.x, r.y, r.width, r.height);
      final area = box.width * box.height;
      if (area <= 0) return true;
      var coveredArea = 0.0;
      final touching = <int>[];
      for (final e in drawn.entries) {
        final overlap = box.intersect(e.value);
        if (overlap.width > 0 && overlap.height > 0) {
          coveredArea += overlap.width * overlap.height;
          touching.add(e.key);
        }
      }
      if (touching.any((id) => extendsText(r.text, sources[id]))) return true;
      if (coveredArea >= area * 0.6) {
        covered.addAll(touching);
        return false;
      }
      return true;
    }).toList();
  }

  /// Whether [text] is [source] with more text after it. The last few
  /// characters of [source] are not required to match: they may be a word
  /// cut off mid-typing that OCR reads differently once it is complete.
  @visibleForTesting
  static bool extendsText(String text, String? source) {
    if (source == null) return false;
    String norm(String s) => s.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    final t = norm(text);
    final s = norm(source);
    const slack = 3;
    if (s.length < 2 * slack || t.length < s.length + slack) return false;
    return t.startsWith(s.substring(0, s.length - slack));
  }

  /// Ids of our boxes ([drawn]: id -> drawn rect) whose underlying text has
  /// evidently changed: some new OCR text ([newText]) overlaps the box or
  /// directly adjoins it as part of the same text — after it, or before it,
  /// since text that grows upward (bottom-anchored chat bubbles, subtitles,
  /// dialogue) pushes earlier lines up above the box.
  @visibleForTesting
  static Set<int> staleOverlayIds(Map<int, Rect> drawn, List<Rect> newText) => {
        for (final e in drawn.entries)
          if (newText.any((r) => _touchesText(e.value, r))) e.key
      };

  static bool _touchesText(Rect box, Rect r) =>
      r.overlaps(box) || continuesText(box, r) || continuesText(r, box);

  static const _staleRereadInterval = Duration(seconds: 5);
  DateTime _lastStaleRereadAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Whether new OCR text [next] reads as a continuation of the text under
  /// our box [box]: on the same line right after it, or on the next line
  /// starting at the same indent. Deliberately strict so unrelated text
  /// merely near a box (e.g. something read off a video frame just below a
  /// post) doesn't trigger a rebuild.
  @visibleForTesting
  static bool continuesText(Rect box, Rect next) {
    final lineHeight = min(box.height, next.height);
    if (lineHeight <= 0) return false;
    final verticalOverlap = min(box.bottom, next.bottom) - max(box.top, next.top);
    final sameLine = verticalOverlap >= 0.6 * lineHeight &&
        next.left >= box.left &&
        next.left - box.right <= 1.5 * lineHeight;
    final nextLine = next.top >= box.bottom - 0.3 * lineHeight &&
        next.top - box.bottom <= 0.8 * lineHeight &&
        (next.left - box.left).abs() <= 0.8 * lineHeight;
    return sameLine || nextLine;
  }

  /// Whether OCR'd [r] contains any letter at all. Clocks, counters and the
  /// system screen-recording timer ("01:52") read as text but there is
  /// nothing to translate — and since they tick, they churned a box on every
  /// refresh.
  @visibleForTesting
  /// Whether [r] has text worth translating: a letter in the source
  /// language's script. Without the script check, everything with a letter
  /// went to the translator, including text already in English: our own UI
  /// ("Trash" came back from ja→en as "Tash"), app toolbars ("Oct 1") and
  /// status-bar labels, each covered by a useless or garbled box.
  static bool hasTranslatableText(OCRResult r, [String? sourceLanguage]) {
    final script = sourceLanguage == null ? null : _scriptOf[sourceLanguage];
    return (script ?? (sourceLanguage == null ? _letter : _latin)).hasMatch(r.text);
  }

  static final _letter = RegExp(r'\p{L}', unicode: true);
  static final _latin = RegExp(r'\p{Script=Latin}', unicode: true);
  static RegExp _script(String names) =>
      RegExp('[${names.split(',').map((n) => '\\p{Script=$n}').join()}]', unicode: true);
  // Languages not listed here are written in Latin script.
  static final Map<String, RegExp> _scriptOf = () {
    final arabic = _script('Arabic'), cyrillic = _script('Cyrillic'), devanagari = _script('Devanagari');
    return {
      'ar': arabic, 'fa': arabic, 'ur': arabic,
      'be': cyrillic, 'bg': cyrillic, 'mk': cyrillic, 'ru': cyrillic, 'uk': cyrillic,
      'hi': devanagari, 'mr': devanagari,
      'bn': _script('Bengali'), 'el': _script('Greek'), 'gu': _script('Gujarati'),
      'he': _script('Hebrew'), 'ka': _script('Georgian'), 'kn': _script('Kannada'),
      'ta': _script('Tamil'), 'te': _script('Telugu'), 'th': _script('Thai'),
      'ja': _script('Hiragana,Katakana,Han'), 'ko': _script('Hangul,Han'), 'zh': _script('Han'),
    };
  }();

  // Same box, allowing a small tolerance of 12 physical pixels for screen
  // coordinate noise between ticks.
  bool _sameBox(OCRResult a, OCRResult b) {
    if (a.text != b.text) return false;
    final dx = (a.x - b.x).abs();
    final dy = (a.y - b.y).abs();
    final dw = (a.width - b.width).abs();
    final dh = (a.height - b.height).abs();
    return dx <= 12 && dy <= 12 && dw <= 12 && dh <= 12;
  }

  // A drawn box has drifted far enough from where its text now is that it
  // should be re-shown at the new position.
  bool _rectMoved(Rect a, Rect b) {
    return (a.left - b.left).abs() > 3 ||
        (a.top - b.top).abs() > 3 ||
        (a.width - b.width).abs() > 3 ||
        (a.height - b.height).abs() > 3;
  }

  // Cleans up "…" placeholders (onnx/cloud/llm modes) that were shown but never
  // replaced by a real translation (stale-token abort or an exception
  // mid-cycle) — without this they'd never be hidden or reused since Dart
  // has no record of them.
  Future<void> _hidePlaceholders(Iterable<int> ids) async {
    if (!Platform.isAndroid) return;
    for (final id in ids) {
      await _overlayService.hideTranslationOverlayById(id);
    }
  }

  /// Pad each box slightly and push down anything still overlapping a
  /// neighbor, mirroring image_translation_screen.dart's overlay layout —
  /// the live overlay renders each box as an independent native floating
  /// window with no shared parent to catch collisions, so without this any
  /// two OCR boxes left close together by the merge step render as
  /// literally overlapping translucent rectangles.
  @visibleForTesting
  List<Rect> computeDisplayBoxesForTest(List<OCRResult> results) => _computeDisplayBoxes(results);

  List<Rect> _computeDisplayBoxes(List<OCRResult> results) {
    return computeOverlayBoxes(results);
  }

  TranslationProvider(
    this._context,
    this._ocrService,
    this._translationService,
    this._overlayService, {
    LLMTranslationService? llmTranslationService,
    OnnxTranslationService? onnxTranslationService,
    CloudTranslationService? cloudTranslationService,
    Future<void> Function(TranslationAdmission? liteAdmission)? onSessionSucceeded,
  })  : _onSessionSucceeded = onSessionSucceeded ?? _recordReviewSuccess,
        _llmTranslationService = llmTranslationService ?? LLMTranslationService(),
        _onnxTranslationService = onnxTranslationService ?? OnnxTranslationService(),
        _cloudTranslationService = cloudTranslationService ?? CloudTranslationService() {
    _onnxTranslationService.onSkipped = _logOnnxSkipped;
    if (Platform.isAndroid) {
      _androidScreenCaptureService = AndroidScreenCaptureService();
      initTranslationServiceChannel();
    }
    _initPreferences();
  }

  final Future<void> Function(TranslationAdmission? liteAdmission) _onSessionSucceeded;

  /// Lite: how the current live session was let in. Bound only by a Start
  /// this provider accepted, so a second tap that ends up rejected
  /// (alreadyRunning) can't replace the running session's.
  TranslationAdmission? _sessionAdmission;

  /// Bumped by every accepted Start and every stop, so a capture pass that
  /// began in one session can tell, after its awaits, that the session it
  /// belonged to is gone.
  int _liveSession = 0;

  @visibleForTesting
  int get liveSession => _liveSession;

  /// Counts the session's success, once, if [passSession] (the session the
  /// capture pass started in) is still the running one. A pass of a stopped
  /// session that finishes rendering after the next Start must not mark
  /// that new session as succeeded, nor settle with its admission.
  void _translationShown(int passSession) {
    if (!_isTranslating || passSession != _liveSession) return;
    if (_sessionProducedTranslations) return;
    _sessionProducedTranslations = true;
    _onSessionSucceeded(_sessionAdmission);
  }

  static Future<void> _recordReviewSuccess(TranslationAdmission? liteAdmission) async {
    // Lite flavor: one live session that drew a translation is one of the
    // day's free translations (no-op in the paid app).
    try {
      await LiteGate.instance?.recordTranslationSuccess(
          kind: LiteGate.kindLive, admission: liteAdmission);
    } catch (e) {
      print('Lite quota not updated: $e');
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await ReviewPromptService(prefs).recordSuccessfulTranslation();
    } catch (e) {
      print('Review success count not saved: $e');
    }
  }

  bool get isTranslating => _isTranslating;
  String get lastTranslatedText => _lastTranslatedText;
  bool get sessionProducedTranslations => _sessionProducedTranslations;

  /// True when this live session ran OCR at least once and never found any
  /// text in the source language — usually a wrong source language/script.
  bool get sessionFoundNoText => _sessionOcrFrames > 0 && _sessionOcrTextFrames == 0;

  @visibleForTesting
  void debugRecordOcrFrame(int blocks) => _recordSessionOcrFrame(blocks);

  void _recordSessionOcrFrame(int blocks) {
    _sessionOcrFrames++;
    if (blocks > 0) _sessionOcrTextFrames++;
  }
  String get sourceLanguage => _sourceLanguage;
  String get targetLanguage => _targetLanguage;
  TranslationMode get translationMode => _translationMode;
  double get mergeAggressiveness => _mergeAggressiveness;

  Future<void> _initPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    _mergeAggressiveness = prefs.getDouble('mergeAggressiveness') ?? 1.5;
    final savedSource = prefs.getString(_prefSourceLanguage);
    final savedTarget = prefs.getString(_prefTargetLanguage);
    final supported = supportedLanguages;
    if (savedSource != null && savedTarget != null && savedSource != savedTarget &&
        supported.containsKey(savedSource) && supported.containsKey(savedTarget)) {
      _sourceLanguage = savedSource;
      _targetLanguage = savedTarget;
    }
    _translationMode = await restoredTranslationMode(
      prefs.getString(_prefTranslationMode),
      hasApiKey: LLMTranslationService.isApiKeyConfigured,
    );
    notifyListeners();
  }

  static const _prefTranslationMode = 'translationMode';

  /// The saved mode, or Quick when there is none or it can't run. The mode
  /// used to reset to Quick on every launch, so someone who downloaded an AI
  /// language pack silently lost it the next time they opened the app. A
  /// missing AI pack already falls back to ML Kit per text, but Cloud without
  /// an API key would fail every translation (the settings dialog selects
  /// Cloud before a key exists), so Cloud is restored only with a key.
  @visibleForTesting
  static Future<TranslationMode> restoredTranslationMode(
    String? saved, {
    required Future<bool> Function() hasApiKey,
  }) async {
    final mode = TranslationMode.values.where((m) => m.name == saved).firstOrNull;
    if (mode == null) return TranslationMode.onDevice;
    if (mode == TranslationMode.llm && !await hasApiKey()) return TranslationMode.onDevice;
    return mode;
  }

  static const _prefSourceLanguage = 'sourceLanguage';
  static const _prefTargetLanguage = 'targetLanguage';

  // Android still reports a few legacy ISO-639 codes.
  static const _legacyLanguageCodes = {'in': 'id', 'iw': 'he', 'ji': 'yi', 'nb': 'no'};

  // Buyers come from dozens of locales (TH, VN, KR, ID, BR, MX, ...); a
  // hardcoded en->zh default meant most of them got Chinese output on their
  // first try. Translate *into* the device language, and *from* Japanese,
  // since manga/games are the main use case. Japanese-locale users get
  // English as the source so the pair is never ja->ja.
  static (String, String) _defaultLanguagePair() =>
      defaultLanguagePairFor(PlatformDispatcher.instance.locale.languageCode);

  @visibleForTesting
  static (String, String) defaultLanguagePairFor(String languageCode) {
    final raw = languageCode.toLowerCase();
    final device = _legacyLanguageCodes[raw] ?? raw;
    final target = supportedLanguages.containsKey(device) ? device : 'en';
    final source = target == 'ja' ? 'en' : 'ja';
    return (source, target);
  }

  Future<void> _saveLanguagePair() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefSourceLanguage, _sourceLanguage);
    await prefs.setString(_prefTargetLanguage, _targetLanguage);
  }

  Future<void> setMergeAggressiveness(double value) async {
    _mergeAggressiveness = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('mergeAggressiveness', value);
    notifyListeners();
  }

  void setSourceLanguage(String language) {
    debugPrint('LangPicker: setSourceLanguage($language) — was $_sourceLanguage, notifying...');
    _sourceLanguage = language;
    _saveLanguagePair();
    notifyListeners();
  }

  void setTargetLanguage(String language) {
    debugPrint('LangPicker: setTargetLanguage($language) — was $_targetLanguage, notifying...');
    _targetLanguage = language;
    _saveLanguagePair();
    notifyListeners();
  }

  /// [userInitiated]: picked by the user in Settings. Picking AI Enhanced
  /// there re-enables it if it was auto-disabled after native crashes.
  void setTranslationMode(TranslationMode mode, {bool userInitiated = false}) {
    _translationMode = mode;
    if (userInitiated && mode == TranslationMode.onnx) _reEnableOnnx();
    SharedPreferences.getInstance().then((p) => p.setString(_prefTranslationMode, mode.name));
    notifyListeners();
  }

  bool _isStarting = false;

  /// True while Start is walking through the permission screens.
  bool get isStarting => _isStarting;

  /// [liteAdmission]: the lite gate's admission for this Start (null in
  /// paid); bound to the session only once this Start is accepted.
  Future<StartOutcome> startTranslation({TranslationAdmission? liteAdmission}) async {
    if (_isTranslating || _isStarting) return StartOutcome.alreadyRunning;
    _isStarting = true;
    _liveSession++;
    _sessionAdmission = liteAdmission;
    try {
      return await _startTranslation();
    } finally {
      _isStarting = false;
      _startEndedAt = DateTime.now();
    }
  }

  DateTime? _startEndedAt;

  /// When the last Start attempt (with its permission screens) finished.
  DateTime? get startEndedAt => _startEndedAt;

  /// Quiet period after a Start attempt: the resume that follows a
  /// permission/consent screen must not pop the review sheet.
  static const reviewQuietAfterStart = Duration(seconds: 10);

  /// Whether returning to the app may try the in-app review prompt.
  static bool mayPromptReviewOnResume({
    required bool isTranslating,
    required bool isStarting,
    required DateTime? startEndedAt,
    required DateTime now,
  }) {
    if (isTranslating || isStarting) return false;
    if (startEndedAt != null && now.difference(startEndedAt) < reviewQuietAfterStart) return false;
    return true;
  }

  Future<StartOutcome> _startTranslation() async {

    if (Platform.isAndroid) {
      final activation = ActivationTracker.instance;
      activation.startRequested(
        sourceLanguage: _sourceLanguage,
        targetLanguage: _targetLanguage,
        mode: _translationMode.name,
      );
      try {
        final overlayGranted = await _overlayService.ensureOverlayPermission(_context!);
        activation.overlayPermissionResult(overlayGranted);
        if (!overlayGranted) {
          print('Overlay permission not granted after returning from settings');
          return StartOutcome.overlayDenied;
        }
        // Say what the capture is for before Android's consent dialog says
        // what it could be used for. See ScreenCaptureConsent.
        if (await ScreenCaptureConsent.shouldExplain()) {
          final ctx = _context;
          final proceed = ctx != null && ctx.mounted && await ScreenCaptureConsent.explain(ctx);
          // Backing out here is not a denied system dialog, and conflating
          // the two would hide which of the two prompts people refuse.
          activation.captureConsentPrompt(proceed);
          if (!proceed) return StartOutcome.captureCancelled;
        }
        // Request MediaProjection consent BEFORE showing the floating
        // control overlay. If the user backs out of (or denies) that
        // system dialog, requestScreenCapture() returns false here and we
        // bail without ever starting the overlay — previously the overlay
        // was started first, so a denied/cancelled consent dialog left a
        // floating button on screen with no active capture behind it.
        final captureGranted = await _startAndroidScreenCapture();
        activation.capturePermissionResult(captureGranted);
        if (!captureGranted) {
          print('Screen capture permission denied or cancelled, not starting translation');
          return StartOutcome.captureDenied;
        }
        await ScreenCaptureConsent.markGranted();

        _isTranslating = true;
        _sessionProducedTranslations = false;
        _sessionOcrFrames = 0;
        _sessionOcrTextFrames = 0;
        _sessionOnnxFailures = 0;
        _loggedOnnxSkips.clear();
        _loggedCloudFallback = false;
        activation.liveStarted();

        FirebaseAnalyticsService().trackTranslation(
          sourceLanguage: _sourceLanguage,
          targetLanguage: _targetLanguage,
          translationType: 'screen_${_translationMode.name}',
        );

        notifyListeners();
        await _overlayService.start();
        _startPeriodicCapture();
        return StartOutcome.started;
      } catch (e) {
        print('Error starting translation: $e');
        activation.failure('start', e);
        activation.firstTranslationFailed(stage: 'start', error: e);
        await stopTranslation();
        return StartOutcome.failed;
      }
    }
    return StartOutcome.failed;
  }

  /// Native side reports that MediaProjection ended without us asking
  /// (status-bar "stop sharing" chip, screen lock, another app taking over
  /// capture). Native has already torn down capture and the floating
  /// buttons, so only reset our state; calling back into the services from
  /// here could start a service while we are in the background.
  @visibleForTesting
  void handleProjectionStoppedBySystem() {
    if (!_isTranslating && _captureTimer == null) return;
    print('Projection stopped by the system, resetting translation state');
    ActivationTracker.instance.liveStopped();
    _isTranslating = false;
    _liveSession++;
    _isProcessingCapture = false;
    _isManualTranslationRequested = false;
    _displayedOverlays.clear();
    _translationToken++;
    _cloudTranslationService.cancelAll();
    _nextOverlayId = 0;
    _captureTimer?.cancel();
    _captureTimer = null;
    notifyListeners();
  }

  @visibleForTesting
  void debugSetTranslating(bool value) {
    _isTranslating = value;
    if (value) _captureTimer ??= Timer.periodic(const Duration(hours: 1), (_) {});
  }

  /// [fromSession]: the session the simulated capture pass started in
  /// (default: the current one).
  @visibleForTesting
  void debugMarkTranslationShown({int? fromSession}) =>
      _translationShown(fromSession ?? _liveSession);

  void requestManualTranslation() {
    _isManualTranslationRequested = true;
    FirebaseAnalyticsService().trackTranslation(
      sourceLanguage: _sourceLanguage,
      targetLanguage: _targetLanguage,
      translationType: 'manual_screen_${_translationMode.name}',
    );
  }

  /// Whether our own activity is the screen in front (so there is nothing to
  /// translate). Paused/inactive/hidden means another app is on top.
  @visibleForTesting
  static bool isOwnAppInFront(AppLifecycleState? state) => state == AppLifecycleState.resumed;

  void _startPeriodicCapture() async {
    if (_captureTimer != null) return;

    _captureTimer = Timer.periodic(const Duration(milliseconds: 500), (_) async {
      if (!_isTranslating) return;
      if (_isProcessingCapture) return; // Guard to prevent overlapping ticks
      if (isOwnAppInFront(WidgetsBinding.instance.lifecycleState)) {
        // Our own screen isn't something to translate: its English UI came
        // back as garbled boxes ("命Al" for the AI chip), and a frame of it
        // could still be translated after the user rotated into a game,
        // drawing the result at scaled, wrong coordinates.
        if (_displayedOverlays.isNotEmpty) {
          _overlayService.hideTranslationOverlay();
          _displayedOverlays.clear();
          _translationToken++;
        }
        return;
      }

      _isProcessingCapture = true;

      // Snapshot before capturing: if a cancelTranslation (scroll, window or
      // frame change) lands while this tick is capturing/OCRing, the frame
      // it's working on no longer matches the screen.
      final tickToken = _translationToken;
      final tickSession = _liveSession;
      // "…" placeholder ids shown this tick that haven't been replaced by a
      // real translation yet. Whatever is left when the tick ends — stale
      // abort or an unexpected exception — gets hidden in `finally`, since
      // Dart has no other record of them.
      final pendingPlaceholders = <int>{};
      // Set when this tick abandons its frame because a cancel arrived
      // mid-cycle. On a static screen no further frame would ever be
      // queued, so `finally` asks native for a fresh one.
      var droppedStale = false;
      // Last step the tick reached, for first_translation_failed.
      var stage = 'capture';

      try {
        // Check translation mode from Android service
        final translationMode = await _androidScreenCaptureService?.getTranslationMode();
        print('Timer: translationMode=$translationMode, isManualRequested=$_isManualTranslationRequested');
        
        // Skip only in "original" mode (shows untranslated screen)
        // In "auto" mode: always capture and translate
        // In "manual" mode: capture and translate when manual button pressed
        // In null/unknown mode: treat as auto
        final bool shouldProcess = (translationMode != 'manual' && translationMode != 'original') || _isManualTranslationRequested;
        if (shouldProcess) {
          if (Platform.isAndroid) {
            print('Timer: capturing screen...');
            final stopwatch = Stopwatch()..start();
            final imageData = await _androidScreenCaptureService?.captureScreen();
            final captureMs = stopwatch.elapsedMilliseconds;
            print('Timer: captureScreen returned ${imageData != null ? "data (${imageData['width']}x${imageData['height']})" : "null"} in ${captureMs}ms, isTranslating=$_isTranslating');
            if (imageData != null && _isTranslating) {
              print('Timer: running OCR...');
              stopwatch.reset();
              stage = 'ocr';
              final rawOcrResults = await _ocrService.processImage(
                imageData,
                currentOCRScript,
                minTextLength: 1, // Ignore blocks that have only 1 character
                mergeAggressiveness: _mergeAggressiveness,
                rereader: await lineRereaderForSource(),
              );
              final ocrMs = stopwatch.elapsedMilliseconds;
              print('Timer: OCR found ${rawOcrResults.length} text blocks in ${ocrMs}ms');

              // While part of the screen keeps animating (a video in a feed,
              // a game scene) the native side re-captures periodically
              // WITHOUT clearing our overlays first, so the frame contains our
              // own translated boxes. Reading those back as source text made
              // every refresh drop and redraw every box (and "translate" our
              // translations). Anything inside a box we're showing is ours:
              // drop it and keep that box as is.
              final coveredIds = <int>{};
              final translatableOcr =
                  rawOcrResults.where((r) => hasTranslatableText(r, _sourceLanguage)).toList();
              // Counted before our own boxes are removed, so a screen whose
              // text is all already translated is not mistaken for an empty one.
              ActivationTracker.instance.ocrFrame(translatableOcr.length);
              _recordSessionOcrFrame(translatableOcr.length);
              final ocrResults = withoutOwnOverlayText(
                translatableOcr,
                _isManualTranslationRequested
                    ? const <int, Rect>{}
                    : {for (final e in _displayedOverlays.entries) e.key: e.value.drawnRect},
                coveredIds,
                sources: {for (final e in _displayedOverlays.entries) e.key: e.value.ocrResult.text},
              );

              // Pad and de-overlap boxes before handing them to the native
              // overlay — each box here becomes its own independent floating
              // window with no shared parent to catch collisions, unlike the
              // static "Translate Image" screen's Stack. Without this, any
              // two OCR boxes left close together by the merge step (e.g. a
              // caption nested near a paragraph's edge) render as literally
              // overlapping translucent rectangles. Computed for the full
              // list (cheap, pure layout math) so de-overlap still accounts
              // for boxes we're not re-translating this tick, and so matched
              // boxes can be checked for drift below.
              final displayBoxes = _computeDisplayBoxes(ocrResults);

              // ── Match against currently-displayed overlays ──────────────
              // Each box gets a STABLE id that survives across ticks (unlike
              // its position in this cycle's list, which shifts whenever a
              // box is added/removed elsewhere on screen). Boxes whose text
              // and position are unchanged are left alone entirely — no
              // hide, no re-translate, no re-show. This matters most for
              // game/app UIs where most of the screen (HUD, menu labels) is
              // static and only one region (a dialogue box) actually
              // changes: previously ANY change anywhere on screen hid EVERY
              // overlay and retranslated EVERY block every 500ms tick,
              // causing visible flicker and, for cloud/LLM mode, repeated
              // paid API calls for text that hadn't changed at all.
              final matchedIdForIndex = <int, int>{};
              // New blocks held back this tick (see the stale-box re-read).
              final deferredIndices = <int>{};
              if (!_isManualTranslationRequested) {
                final remainingOldIds =
                    _displayedOverlays.keys.where((id) => !coveredIds.contains(id)).toList();
                for (var i = 0; i < ocrResults.length; i++) {
                  final newResult = ocrResults[i];
                  for (final oldId in remainingOldIds) {
                    if (_sameBox(_displayedOverlays[oldId]!.ocrResult, newResult)) {
                      matchedIdForIndex[i] = oldId;
                      remainingOldIds.remove(oldId);
                      break;
                    }
                  }
                }

                // Matched boxes whose text has drifted (slow scroll/pan still
                // within _sameBox tolerance each tick) away from where their
                // window was drawn — those windows need to follow it.
                final anyMoved = matchedIdForIndex.entries.any((e) =>
                    _rectMoved(_displayedOverlays[e.value]!.drawnRect, displayBoxes[e.key]));

                // A frame only arrives while boxes are still on screen when
                // something else on screen is animating (a content change
                // clears every box first). Our boxes hide the text under them
                // (changes there are caught natively, see BoxWatch), and OCR
                // often can't read our own translation back (wrong script
                // model), so "not matched" is no evidence the text is gone —
                // dropping those made boxes blink out every refresh. They stay.
                remainingOldIds.clear();

                // New text overlapping one of our boxes, or adjoining it as
                // part of the same text (dialogue being typed out), means the text under
                // that box changed — but we can't see the part the box hides.
                // Translating just the visible piece gave half-sentence
                // fragments that kept replacing one another. Instead drop the
                // affected boxes and re-read a frame without them; boxes
                // elsewhere stay. Rate-limited so text that OCR keeps reading
                // into one of our boxes can't make it blink on every refresh.
                final newIndexList = [
                  for (var i = 0; i < ocrResults.length; i++)
                    if (!matchedIdForIndex.containsKey(i)) i
                ];
                final stale = staleOverlayIds(
                  {for (final e in _displayedOverlays.entries) e.key: e.value.drawnRect},
                  [for (final i in newIndexList) displayBoxes[i]],
                );
                if (stale.isNotEmpty) {
                  final now = DateTime.now();
                  if (now.difference(_lastStaleRereadAt) >= _staleRereadInterval) {
                    _lastStaleRereadAt = now;
                    print('OCR: text changed around ${stale.length} of our boxes, re-reading without them');
                    for (final id in stale) {
                      if (Platform.isAndroid) await _overlayService.hideTranslationOverlayById(id);
                      _displayedOverlays.remove(id);
                    }
                    droppedStale = true;
                    return;
                  }
                  // Re-read just recently: keep the boxes for now and hold
                  // back the text touching them rather than stack a box on top.
                  for (final i in newIndexList) {
                    final r = displayBoxes[i];
                    if (stale.any((id) => _touchesText(_displayedOverlays[id]!.drawnRect, r))) {
                      deferredIndices.add(i);
                    }
                  }
                }

                // Nothing changed at all: same boxes, same text, same place,
                // nothing added or removed — skip this tick entirely.
                if (remainingOldIds.isEmpty &&
                    !anyMoved &&
                    matchedIdForIndex.length + deferredIndices.length == ocrResults.length) {
                  print('OCR: Screen unchanged (${ocrResults.length} blocks), skipping translation');
                  return;
                }

                // Boxes that were shown before but aren't on screen anymore.
                for (final goneId in remainingOldIds) {
                  if (Platform.isAndroid) await _overlayService.hideTranslationOverlayById(goneId);
                  _displayedOverlays.remove(goneId);
                }
              } else {
                // Manual translation always does a full rebuild — the user
                // explicitly asked for a fresh pass, and auto-capture may
                // have been paused (mode=manual/original) for a while, so
                // the previous overlay state can't be trusted.
                if (Platform.isAndroid) await _overlayService.hideTranslationOverlay();
                _displayedOverlays.clear();
              }

              final newIndices = [
                for (var i = 0; i < ocrResults.length; i++)
                  if (!matchedIdForIndex.containsKey(i) && !deferredIndices.contains(i)) i
              ];

              // A cancelTranslation that arrived during capture/OCR or the
              // awaits above has already hidden every overlay natively and
              // cleared _displayedOverlays, so this frame is stale. Carrying
              // on would draw it anyway — and with translation services
              // cancelled, as untranslated originals that later ticks then
              // match by text/position and never re-translate.
              if (!_isTranslating || tickToken != _translationToken) {
                print('Overlay: Cancelled during capture/OCR, dropping frame');
                droppedStale = true;
                return;
              }

              // Bump token so any in-flight translation from a previous cycle becomes stale
              final myToken = ++_translationToken;

              // Matched boxes keep their cached translation. Refresh the
              // stored OCR position for next tick's matching, and move the
              // window only if it has drifted from where it was drawn.
              for (final e in matchedIdForIndex.entries) {
                final i = e.key;
                final id = e.value;
                final old = _displayedOverlays[id];
                if (old == null || myToken != _translationToken) {
                  droppedStale = true;
                  return;
                }
                var drawn = old.drawnRect;
                if (_rectMoved(drawn, displayBoxes[i])) {
                  drawn = displayBoxes[i];
                  final r = ocrResults[i];
                  if (Platform.isAndroid) {
                    stage = 'render';
                    await _overlayService.showTranslationOverlay(
                      old.translatedText, id,
                      x: drawn.left, y: drawn.top, width: drawn.width, height: drawn.height,
                      overlayColor: r.overlayColor, backgroundColor: r.backgroundColor,
                      isLight: r.isLight, imgWidth: r.imgWidth, imgHeight: r.imgHeight,
                    );
                  }
                }
                _displayedOverlays[id] = _DisplayedOverlay(ocrResults[i], old.translatedText, drawn);
              }

              final idForIndex = <int, int>{
                for (final i in newIndices) i: _nextOverlayId++,
              };

              // ── Show "Translating..." placeholders immediately ───────────────────
              // Only for ONNX/cloud/LLM which can take noticeable time; on-device is instant.
              // Only for new/changed boxes — untouched ones keep showing their
              // existing translation instead of flashing to a placeholder.
              if (_translationMode == TranslationMode.onnx ||
                  _translationMode == TranslationMode.cloud ||
                  _translationMode == TranslationMode.llm) {
                for (final i in newIndices) {
                  final r = ocrResults[i];
                  final box = displayBoxes[i];
                  if (Platform.isAndroid) {
                    pendingPlaceholders.add(idForIndex[i]!);
                    stage = 'render';
                    await _overlayService.showTranslationOverlay(
                      '…', idForIndex[i]!,
                      x: box.left, y: box.top, width: box.width, height: box.height,
                      overlayColor: r.overlayColor, backgroundColor: r.backgroundColor,
                      isLight: r.isLight, imgWidth: r.imgWidth, imgHeight: r.imgHeight,
                    );
                  }
                }
              }

              // Translate only the new/changed blocks and render (Streaming for on-device to minimize perceived latency)
              print('Timer: translating ${newIndices.length} new/changed of ${ocrResults.length} total blocks (mode=$_translationMode)...');
              stopwatch.reset();
              var translateMs = 0;
              var renderMs = 0;

              if (newIndices.isEmpty) {
                // Only removals happened this cycle — nothing left to translate.
              } else if (_translationMode == TranslationMode.cloud) {
                // Built-in cloud: one streamed batch for the whole screen.
                // Each bubble renders as the server completes it (a single
                // new bubble streams token deltas); anything the cloud
                // misses falls back to Quick for this screen only, and the
                // next screen tries cloud again.
                final textsToTranslate = [
                  for (final i in newIndices)
                    sourceTextForTranslation(ocrResults[i].text, _sourceLanguage)
                ];
                final renderedFinal = <int>{};
                Future<void> renderCloud(int k, String translated,
                    {required bool isFinal}) async {
                  final i = newIndices[k];
                  final ocrResult = ocrResults[i];
                  final box = displayBoxes[i];
                  final id = idForIndex[i]!;
                  if (Platform.isAndroid) {
                    stage = 'render';
                    await _overlayService.showTranslationOverlay(
                      translated, id,
                      x: box.left, y: box.top, width: box.width, height: box.height,
                      overlayColor: ocrResult.overlayColor, backgroundColor: ocrResult.backgroundColor, isLight: ocrResult.isLight, imgWidth: ocrResult.imgWidth, imgHeight: ocrResult.imgHeight,
                      reportShownForSession: tickSession,
                    );
                  }
                  if (isFinal) {
                    pendingPlaceholders.remove(id);
                    _displayedOverlays[id] =
                        _DisplayedOverlay(ocrResult, translated, box);
                    renderedFinal.add(k);
                  }
                }

                stage = 'translate';
                try {
                  await for (final update
                      in _cloudTranslationService.translateBatchStream(
                    texts: textsToTranslate,
                    sourceLanguage: _sourceLanguage,
                    targetLanguage: _targetLanguage,
                  )) {
                    if (!_isTranslating || myToken != _translationToken) {
                      print('Overlay: Cloud translation stale, aborting');
                      droppedStale = true;
                      return;
                    }
                    await renderCloud(update.index, update.translation,
                        isFinal: !update.isDelta);
                  }
                } catch (e) {
                  if (!_isTranslating || myToken != _translationToken) {
                    droppedStale = true;
                    return;
                  }
                  _logCloudFallback(e);
                }
                // Quick fallback for whatever cloud did not deliver.
                for (var k = 0; k < newIndices.length; k++) {
                  if (renderedFinal.contains(k)) continue;
                  if (!_isTranslating || myToken != _translationToken) {
                    droppedStale = true;
                    return;
                  }
                  stage = 'translate';
                  final translated =
                      await _mlKitTranslate(textsToTranslate[k]);
                  if (myToken != _translationToken) {
                    droppedStale = true;
                    return;
                  }
                  await renderCloud(k, translated, isFinal: true);
                }
                translateMs = stopwatch.elapsedMilliseconds;
              } else if (_translationMode == TranslationMode.llm) {
                final textsToTranslate = [for (final i in newIndices) ocrResults[i].text];
                stage = 'translate';
                final batchResults = await _llmTranslationService.translateBatch(
                  texts: textsToTranslate,
                  sourceLanguage: _sourceLanguage,
                  targetLanguage: _targetLanguage,
                );
                translateMs = stopwatch.elapsedMilliseconds;

                // Stale check: if the user has scrolled/changed page, discard results
                if (!_isTranslating || myToken != _translationToken) {
                  print('Overlay: Translation stale or stopped (token mismatch), aborting');
                  droppedStale = true;
                  return;
                }

                stopwatch.reset();
                for (var k = 0; k < newIndices.length; k++) {
                  final i = newIndices[k];
                  final ocrResult = ocrResults[i];
                  final box = displayBoxes[i];
                  final id = idForIndex[i]!;
                  final translated = batchResults[k];
                  if (Platform.isAndroid) {
                    stage = 'render';
                    await _overlayService.showTranslationOverlay(
                      translated, id,
                      x: box.left, y: box.top, width: box.width, height: box.height,
                      overlayColor: ocrResult.overlayColor, backgroundColor: ocrResult.backgroundColor, isLight: ocrResult.isLight, imgWidth: ocrResult.imgWidth, imgHeight: ocrResult.imgHeight,
                      reportShownForSession: tickSession,
                    );
                  }
                  pendingPlaceholders.remove(id);
                  _displayedOverlays[id] = _DisplayedOverlay(ocrResult, translated, box);
                }
                renderMs = stopwatch.elapsedMilliseconds;
              } else {
                // Streaming mode for On-Device / ONNX (one block at a time)
                var tMs = 0;
                var rMs = 0;
                for (var k = 0; k < newIndices.length; k++) {
                  final i = newIndices[k];
                  // Stale check on each block: abort if user has navigated away
                  if (!_isTranslating || myToken != _translationToken) {
                    print('Overlay: Translation stale at block $i (token mismatch), aborting');
                    droppedStale = true;
                    return;
                  }
                  final ocrResult = ocrResults[i];
                  final id = idForIndex[i]!;

                  final tWatch = Stopwatch()..start();
                  stage = 'translate';
                  final translatedText = await translateText(ocrResult.text);
                  tMs += tWatch.elapsedMilliseconds;

                  // Stale check again after the (potentially slow) translation call
                  if (myToken != _translationToken) {
                    print('Overlay: Translation stale after block $i, discarding');
                    droppedStale = true;
                    return;
                  }

                  final box = displayBoxes[i];
                  final rWatch = Stopwatch()..start();
                  if (Platform.isAndroid) {
                    stage = 'render';
                    await _overlayService.showTranslationOverlay(
                      translatedText, id,
                      x: box.left, y: box.top, width: box.width, height: box.height,
                      overlayColor: ocrResult.overlayColor, backgroundColor: ocrResult.backgroundColor, isLight: ocrResult.isLight, imgWidth: ocrResult.imgWidth, imgHeight: ocrResult.imgHeight,
                      reportShownForSession: tickSession,
                    );
                  }
                  rMs += rWatch.elapsedMilliseconds;
                  pendingPlaceholders.remove(id);
                  _displayedOverlays[id] = _DisplayedOverlay(ocrResult, translatedText, box);
                }
                translateMs = tMs;
                renderMs = rMs;
              }

              print('Overlay: Translations complete (${newIndices.length} new/changed, ${matchedIdForIndex.length} reused)');

              // -------------------------------------------------------------
              // SUMMARY METRICS
              // -------------------------------------------------------------
              final totalMs = captureMs + ocrMs + translateMs + renderMs;
              print('\n======================================================');
              print('[METRICS] Total Processing: ${totalMs}ms');
              print('[METRICS] -> Capture: ${captureMs}ms');
              print('[METRICS] -> OCR:     ${ocrMs}ms');
              print('[METRICS] -> Translate: ${translateMs}ms');
              print('[METRICS] -> Render:  ${renderMs}ms');
              print('======================================================\n');

              FirebaseAnalyticsService().trackPerformance(
                captureMs: captureMs,
                ocrMs: ocrMs,
                translateMs: translateMs,
                renderMs: renderMs,
                totalMs: totalMs,
                translationType: _translationMode.name,
              );

              if (ocrResults.isNotEmpty) {
                _lastTranslatedText = ocrResults.map((r) => r.text).join('\n');
                // One success per live session, not per 500 ms tick; and
                // only for the session this pass began in (checked after
                // the render awaits above).
                _translationShown(tickSession);
                notifyListeners();
              }
            } else {
              print('Timer: captureScreen returned null or not translating, skipping');
            }
          }
        } else {
          print('Timer: skipping - mode=$translationMode, isManualRequested=$_isManualTranslationRequested');
        }
      } catch (e, stackTrace) {
        print('Error processing captured screen: $e');
        print('Stack trace: $stackTrace');
        ActivationTracker.instance.failure('capture_tick', e);
        ActivationTracker.instance.firstTranslationFailed(
            stage: stage, error: e, mode: _translationMode.name);
      } finally {
        if (pendingPlaceholders.isNotEmpty) {
          try {
            await _hidePlaceholders(pendingPlaceholders);
          } catch (e) {
            print('Error hiding leftover placeholders: $e');
          }
        }
        if (droppedStale && _isTranslating && _translationToken != _hiddenByUserAtToken) {
          await _androidScreenCaptureService?.requestFreshFrame();
        }
        _isProcessingCapture = false; // Always release guard
        // Always clear here (not inline after a successful cycle) so a
        // manual request that gets abandoned mid-cycle — e.g. the user taps
        // "Stop Translation" while an LLM/ONNX call is still in flight, which
        // trips the staleness check above and returns early — doesn't leave
        // this stuck true. A stuck flag makes every future tick look like a
        // fresh manual request, bypassing the "screen unchanged, skip"
        // optimization (an extra, avoidable LLM API call/battery hit) until
        // it happens to complete one cycle uninterrupted.
        _isManualTranslationRequested = false;
      }
    });
  }

  Future<bool> _startAndroidScreenCapture() async {
    if (_androidScreenCaptureService == null) {
      throw Exception('Android screen capture service not initialized');
    }
    return await _androidScreenCaptureService!.requestScreenCapture();
  }

  Future<void> stopTranslation() async {
    ActivationTracker.instance.liveStopped();
    _isTranslating = false;
    _liveSession++;
    _isProcessingCapture = false;
    _isManualTranslationRequested = false;
    _displayedOverlays.clear();
    _translationToken++;
    _nextOverlayId = 0;
    _captureTimer?.cancel();
    _captureTimer = null;
    if (Platform.isAndroid) {
      await _androidScreenCaptureService?.stopScreenCapture();
      await _overlayService.stop();
    }
    notifyListeners();
  }

  void setAndroidScreenCaptureService(AndroidScreenCaptureService service) {
    _androidScreenCaptureService = service;
  }

  void swapLanguages() {
    final temp = _sourceLanguage;
    _sourceLanguage = _targetLanguage;
    _targetLanguage = temp;
    print('Translation direction switched: $_sourceLanguage -> $_targetLanguage');
    _saveLanguagePair();
    notifyListeners();
  }

  bool get isChineseToEnglish => _sourceLanguage == 'zh' && _targetLanguage == 'en';

  TextRecognitionScript get currentOCRScript {
    return _ocrService.getScriptForLanguage(_sourceLanguage);
  }

  final Map<String, Future<void>> _lineModelDownloads = {};

  /// The recognizer that reads the source language's lines when ML Kit has
  /// none for its script (see [LineRereader]); null when ML Kit reads it, or
  /// while its model is still downloading (started here, once per model).
  Future<LineRereader?> lineRereaderForSource() async {
    final recognizer = DownloadedLineRecognizer.forLanguage(_sourceLanguage);
    if (recognizer == null) return null;
    if (await recognizer.isDownloaded()) return recognizer;
    final key = recognizer.model.key;
    if (!_lineModelDownloads.containsKey(key)) {
      _overlayService.showToast(deviceAppLocalizations().downloading_language_model_toast);
      _lineModelDownloads[key] = recognizer
          .ensureDownloaded()
          // A still screen sends no new frame, so the text read (and
          // dropped) before the model arrived would stay untranslated:
          // ask for one.
          .then((_) => _androidScreenCaptureService?.requestFreshFrame())
          .catchError((Object e) => print('OCR: line model download failed: $e'))
          .whenComplete(() => _lineModelDownloads.remove(key));
    }
    return null;
  }

  Future<void> initTranslationServiceChannel() async {
    if (Platform.isAndroid) {
      try {
        _translationServiceChannel.setMethodCallHandler((MethodCall call) async {
          switch (call.method) {
            case 'requestManualTranslation':
              print("Manual translation requested"); // Add this debug print
              requestManualTranslation();
              break;
            case 'projectionStopped':
              handleProjectionStoppedBySystem();
              break;
            case 'translationOverlayShown':
              if (_isTranslating && call.arguments == _liveSession) {
                unawaited(ActivationTracker.instance.translationShown(1));
              }
              break;
            case 'hideAll':
            case 'cancelTranslation':
              print("Translation cancelled: ${call.method}");
              cancelTranslation(_lastTranslatedText, _sourceLanguage, _targetLanguage);
              _translationService.cancelAllTranslations();
              _overlayService.hideTranslationOverlay();
              _displayedOverlays.clear();
              // Invalidate any cycle already in flight. Without this its
              // token still matches, so it draws the (now cancelled, i.e.
              // untranslated) results and records them in
              // _displayedOverlays, where the next tick matches them by
              // text/position and never re-translates them.
              _translationToken++;
              // Hide all: a pass cut short here must not ask for a fresh
              // frame (see `finally` in the capture tick), or a static page
              // is translated and drawn straight back. A later cancel bumps
              // the token again and restores the normal behaviour.
              _hiddenByUserAtToken =
                  call.method == 'hideAll' ? _translationToken : null;
              // Bumping the token only invalidates passes already running in
              // Dart. A page change a moment before the press has native
              // holding a frame for us, and a *new* tick picks it up with a
              // current token, so nothing above catches it: the page the user
              // just hid gets translated and drawn back about a second later.
              // Hide all has to win over anything captured before it, so drop
              // those frames natively too. Not for cancelTranslation, which
              // relies on the frame being reprocessed.
              if (call.method == 'hideAll') {
                await _androidScreenCaptureService?.dropPendingFrame();
              }
              break;
            default:
              throw MissingPluginException();
          }
        });
      } catch (e) {
        print('Error setting up method channel: $e');
      }
    }
  }

  void cancelTranslation(String text, String sourceLanguage, String targetLanguage) {
    switch (_translationMode) {
      case TranslationMode.onDevice:
        _translationService.cancelTranslation(text, sourceLanguage, targetLanguage);
        break;
      case TranslationMode.onnx:
        // ONNX runs in an Isolate; cancellation is handled by Isolate lifecycle.
        // No additional action required here.
        break;
      case TranslationMode.cloud:
        _cloudTranslationService.cancelAll();
        break;
      case TranslationMode.llm:
        _llmTranslationService.cancelTranslation(text, sourceLanguage, targetLanguage);
        break;
    }
  }

  void cancelAllTranslations() {
    _translationService.cancelAllTranslations();
    _cloudTranslationService.cancelAll();
  }

  /// OCR text as the translator should see it. Line breaks in Japanese and
  /// Chinese are layout (a vertical bubble's columns, a wrapped dialogue
  /// line), not sentence breaks, and these languages don't put spaces
  /// between words: the three columns of "たすけて!あの / ロボットが街を /
  /// 壊している!" reached the model as fragments and came back as "That
  /// robot or that city is destroying it." Lines are joined directly, with a
  /// space only between two Latin-script ends. Other languages are unchanged.
  @visibleForTesting
  static String sourceTextForTranslation(String text, String sourceLanguage) {
    if (sourceLanguage != 'ja' && sourceLanguage != 'zh') return text;
    final lines = text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty);
    final out = StringBuffer();
    for (final line in lines) {
      if (out.isNotEmpty) {
        final prev = out.toString();
        bool ascii(int c) => c < 0x80;
        if (ascii(prev.codeUnitAt(prev.length - 1)) && ascii(line.codeUnitAt(0))) out.write(' ');
      }
      out.write(line);
    }
    return out.toString();
  }

  /// ONNX ("AI Enhanced") failures tolerated per live session before the
  /// rest of the session uses ML Kit.
  static const kMaxOnnxFailuresPerSession = 3;
  int _sessionOnnxFailures = 0;
  bool _onnxUnavailable = false;

  /// True after ONNX was skipped (repeated native crashes or low memory) and
  /// ML Kit was used instead.
  bool get onnxUnavailable => _onnxUnavailable;

  /// True once, the first time ONNX gets disabled on this device after
  /// native crashes; the UI shows a one-time note.
  Future<bool> takeOnnxDisabledNotice() => _onnxTranslationService.crashGuard.takeDisabledNotice();

  @visibleForTesting
  int get sessionOnnxFailures => _sessionOnnxFailures;

  /// Reasons already logged this live session. A skip happens per OCR block
  /// (every ~500 ms), so each reason is logged once per session, not per
  /// block. error_fallback is capped at kMaxOnnxFailuresPerSession, so each
  /// one is logged.
  final Set<String> _loggedOnnxSkips = {};

  @visibleForTesting
  final List<String> debugOnnxSkips = [];

  @visibleForTesting
  Future<void>? debugReEnable;

  void _reEnableOnnx() {
    _onnxUnavailable = false;
    _sessionOnnxFailures = 0;
    _loggedOnnxSkips.clear();
    debugReEnable = _onnxTranslationService.crashGuard.reEnable().then((wasDisabled) {
      if (!wasDisabled) return;
      debugOnnxSkips.add('reenabled');
      try {
        FirebaseAnalyticsService().logEvent('onnx_reenabled', {'source': 'settings'});
      } catch (_) {}
    }).catchError((_) {});
  }

  /// `onnx_skipped` Analytics event + Crashlytics non-fatal.
  void _logOnnxSkipped(String reason, [Object? error, StackTrace? st]) {
    if (!_loggedOnnxSkips.add(reason) && reason != 'error_fallback') return;
    debugOnnxSkips.add(reason);
    try {
      final analytics = FirebaseAnalyticsService();
      analytics.logEvent('onnx_skipped', {'reason': reason});
      analytics.trackError(
          errorType: 'onnx_skipped_$reason',
          errorMessage: error?.toString() ?? 'ONNX skipped: $reason',
          stackTrace: st ?? StackTrace.current);
    } catch (_) {}
  }

  bool _loggedCloudFallback = false;

  @visibleForTesting
  final List<String> debugCloudFallbacks = [];

  /// One `cloud_fallback` Analytics event per live session (a dead server
  /// would otherwise log every 500 ms tick). The next screen still retries
  /// cloud; only the logging is throttled.
  void _logCloudFallback(Object error) {
    final reason = error is CloudTranslationException
        ? error.kind.name
        : 'error';
    debugCloudFallbacks.add(reason);
    if (_loggedCloudFallback) return;
    _loggedCloudFallback = true;
    debugPrint('CloudTranslation: falling back to ML Kit ($reason): $error');
    try {
      FirebaseAnalyticsService().logEvent('cloud_fallback', {
        'reason': reason,
        if (error is CloudTranslationException && error.statusCode != null)
          'status_code': error.statusCode!,
      });
    } catch (_) {}
  }

  /// Cloud batch with per-index Quick fallback, for callers that need the
  /// complete list (image translation). Partial cloud results are kept.
  Future<List<String>> _cloudBatchWithFallback(List<String> texts) async {
    final results = List<String?>.filled(texts.length, null);
    try {
      await for (final update in _cloudTranslationService.translateBatchStream(
        texts: texts,
        sourceLanguage: _sourceLanguage,
        targetLanguage: _targetLanguage,
      )) {
        if (!update.isDelta) results[update.index] = update.translation;
      }
    } catch (e) {
      _logCloudFallback(e);
    }
    for (var i = 0; i < texts.length; i++) {
      results[i] ??= await _mlKitTranslate(texts[i]);
    }
    return results.cast<String>();
  }

  Future<String> _mlKitTranslate(String text) => _translationService.translateText(
        text: text,
        sourceLanguage: _sourceLanguage,
        targetLanguage: _targetLanguage,
      );

  Future<String> translateText(String text) async {
    text = sourceTextForTranslation(text, _sourceLanguage);
    switch (_translationMode) {
      case TranslationMode.onDevice:
        return await _translationService.translateText(
          text: text,
          sourceLanguage: _sourceLanguage,
          targetLanguage: _targetLanguage,
        );

      case TranslationMode.onnx:
        if (_sessionOnnxFailures >= kMaxOnnxFailuresPerSession) {
          return _mlKitTranslate(text);
        }
        try {
          return await _onnxTranslationService.translateText(
            text: text,
            sourceLanguage: _sourceLanguage,
            targetLanguage: _targetLanguage,
          );
        } on OnnxModelNotReadyException catch (e) {
          // Model not downloaded yet — fall back to Google ML Kit silently.
          debugPrint('OnnxTranslation: ${e.langPairKey} not ready, falling back to ML Kit');
          return _mlKitTranslate(text);
        } on UnsupportedError catch (_) {
          // Language pair not supported by ONNX — fall back to ML Kit.
          return _mlKitTranslate(text);
        } on OnnxUnavailableException catch (e) {
          debugPrint('OnnxTranslation: unavailable (${e.reason}), using ML Kit');
          _logOnnxSkipped(e.reason);
          // Only on the change. This throws for every block of every OCR
          // tick once ONNX is unavailable, so notifying unconditionally
          // rebuilt every listener a few times a second for no new state.
          if (!_onnxUnavailable) {
            _onnxUnavailable = true;
            notifyListeners();
          }
          return _mlKitTranslate(text);
        } catch (e, st) {
          // Anything else from ORT/the plugin: record it and keep translating
          // with ML Kit. After a few failures stop trying for this session.
          _sessionOnnxFailures++;
          debugPrint('OnnxTranslation failed ($_sessionOnnxFailures): $e');
          _logOnnxSkipped('error_fallback', e, st);
          return _mlKitTranslate(text);
        }

      case TranslationMode.cloud:
        try {
          return await _cloudTranslationService.translateText(
            text: text,
            sourceLanguage: _sourceLanguage,
            targetLanguage: _targetLanguage,
          );
        } catch (e) {
          _logCloudFallback(e);
          return _mlKitTranslate(text);
        }

      case TranslationMode.llm:
        return await _llmTranslationService.translateText(
          text: text,
          sourceLanguage: _sourceLanguage,
          targetLanguage: _targetLanguage,
        );
    }
  }

  Future<List<String>> translateBatch(List<String> texts) async {
    if (texts.isEmpty) return [];
    if (_translationMode == TranslationMode.cloud) {
      return _cloudBatchWithFallback(
        [for (final t in texts) sourceTextForTranslation(t, _sourceLanguage)],
      );
    }
    if (_translationMode == TranslationMode.llm) {
      return await _llmTranslationService.translateBatch(
        texts: [for (final t in texts) sourceTextForTranslation(t, _sourceLanguage)],
        sourceLanguage: _sourceLanguage,
        targetLanguage: _targetLanguage,
      );
    }
    // For ONNX and MLKit native sessions, run sequentially to avoid platform channel & JNI deadlocks
    final results = <String>[];
    for (final text in texts) {
      results.add(await translateText(text));
    }
    return results;
  }

  @override
  void dispose() {
    stopTranslation();
    _captureTimer?.cancel();
    _ocrService.dispose();
    _onnxTranslationService.dispose();
    _cloudTranslationService.dispose();
    _llmTranslationService.dispose();
    super.dispose();
  }

  static Map<String, String> get supportedLanguages {
    return {
      for (var language in TranslateLanguage.values)
        language.bcpCode: language.toString().split('.').last.capitalize()
    };
  }
}
