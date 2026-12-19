import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:screen_translate/providers/translation_provider.dart';
import 'package:screen_translate/screens/translation_settings_screen.dart';
import 'package:screen_translate/l10n/app_localizations.dart';
import 'package:screen_translate/services/model_download_service.dart';
import 'package:screen_translate/widgets/download_error_dialog.dart';
import 'package:screen_translate/widgets/first_failure_dialog.dart';
import 'package:screen_translate/widgets/no_text_source_prompt.dart';
import 'package:screen_translate/services/review_prompt_service.dart';
import 'package:screen_translate/l10n/localization_extension.dart';
import '../providers/translation_provider.dart';
import '../services/overlay_service.dart';
import '../services/llm_translation_service.dart';
import '../services/resume_prompts.dart';
import '../services/onnx_translation_service.dart';
import '../services/firebase_analytics_service.dart';
import '../services/accessibility_funnel_reporter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:in_app_review/in_app_review.dart';
import 'dart:io';
import 'dart:async';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:image_picker/image_picker.dart';
import 'package:screen_translate/screens/image_translation_screen.dart';
import '../lite/lite_gate.dart';
import '../lite/paywall_screen.dart';
import '../lite/lite_home_pro_row.dart';
import '../app_flavor.dart';
import '../widgets/screen_capture_consent.dart';

class ModelStatusDropdown extends StatefulWidget {
  final String? value;
  final void Function(String?)? onChanged;
  final String hint;
  final bool isSourceLanguage;

  const ModelStatusDropdown({
    Key? key,
    required this.value,
    required this.onChanged,
    required this.hint,
    required this.isSourceLanguage,
  }) : super(key: key);

  @override
  _ModelStatusDropdownState createState() => _ModelStatusDropdownState();
}

class _ModelStatusDropdownState extends State<ModelStatusDropdown> with SingleTickerProviderStateMixin {
  late AnimationController _animationController;

  /// Quick-mode (on-device) language codes currently being pre-warmed in the
  /// background after selection, so their status icon can show a spinner
  /// instead of silently sitting on the stale download-available icon.
  final Set<String> _downloadingCodes = {};

  /// Real progress (0.0-1.0) of those downloads; absent until a byte count
  /// is known, when the spinner stays indeterminate.
  final Map<String, double> _downloadProgress = {};

  @override
  void initState() {
    super.initState();
    // Create an animation controller that we'll use to force a rebuild
    _animationController = AnimationController(
      duration: Duration(milliseconds: 100),
      vsync: this,
    );
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  // NOTE: this widget is only used for Quick (on-device) and cloud
  // modes now — AI (ONNX) mode uses _OnnxPairSelector instead, since ONNX
  // only supports a small curated set of (source, target) PAIRS, which two
  // independently-filtered dropdowns can't represent without either
  // blocking valid combinations (filtering each side against the other's
  // current value creates unreachable combinations) or offering invalid
  // ones (listing both sides independently lets you combine two
  // individually-valid languages into a pair that doesn't actually exist).
  // A single dropdown over the literal list of valid pairs has neither
  // problem.

  Widget _buildModelStatusIcon(String languageCode, TranslationMode mode) {
    return AnimatedBuilder(
      animation: _animationController,
      builder: (context, child) {
        switch (mode) {
          case TranslationMode.cloud:
          case TranslationMode.llm:
            // Cloud modes have no local model to download — always "ready".
            return Icon(Icons.check_circle, color: Colors.green, size: 16);

          case TranslationMode.onDevice:
            if (_downloadingCodes.contains(languageCode) ||
                ModelDownloadService.isQuickDownloading(languageCode)) {
              final progress = _downloadProgress[languageCode];
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (progress != null)
                    Text('${(progress * 100).toStringAsFixed(0)}%',
                        style: const TextStyle(fontSize: 11, color: Colors.orange)),
                  const SizedBox(width: 4),
                  SizedBox(
                    width: 14, height: 14,
                    child: CircularProgressIndicator(value: progress, strokeWidth: 2),
                  ),
                ],
              );
            }
            return FutureBuilder<bool>(
              future: ModelDownloadService().isModelDownloaded(languageCode),
              builder: (context, snapshot) {
                if (!snapshot.hasData) return SizedBox.shrink();
                return snapshot.data!
                    ? Icon(Icons.check_circle, color: Colors.green, size: 16)
                    : Icon(Icons.download, color: Colors.orange, size: 16);
              },
            );

          case TranslationMode.onnx:
            // Unreachable — this widget isn't used in AI mode anymore.
            return const SizedBox.shrink();
        }
      },
    );
  }

  String _getLocalizedLanguageName(BuildContext context, String languageCode) {
    final localizations = AppLocalizations.of(context);

    // Dynamically get the localized language name
    if (TranslationProvider.supportedLanguages.keys.contains(languageCode)) {
      return localizations?.getLocalizedValue('language_$languageCode') ?? languageCode;
    }

    // Fallback to the original language code
    return languageCode;
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<TranslationProvider>(
      builder: (context, provider, child) {
        final displayCodes = TranslationProvider.supportedLanguages.keys.toList();
        return Container(
          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: Colors.blue, width: 1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: DropdownButton<String>(
            onTap: () {
              // Force a rebuild by triggering the animation controller
              _animationController.forward(from: 0);
            },
            value: widget.value,
            hint: Text(widget.hint),
            underline: SizedBox(), // Remove underline
            icon: Icon(Icons.arrow_drop_down, color: Colors.blue),
            isExpanded: true,
            items: displayCodes
              .map((String code) {
                return DropdownMenuItem<String>(
                  value: code,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          _getLocalizedLanguageName(context, code),
                          style: TextStyle(fontSize: 14),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      SizedBox(width: 4),
                      // Check download status
                      _buildModelStatusIcon(code, provider.translationMode),
                    ],
                  ),
                );
              }).toList(),
            onChanged: (selectedCode) {
              final isSameLanguage = widget.isSourceLanguage
                ? selectedCode == provider.targetLanguage
                : selectedCode == provider.sourceLanguage;

              if (isSameLanguage) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(AppLocalizations.of(context)!.source_and_target_cannot_be_the_same),
                    backgroundColor: Colors.red,
                  ),
                );
                return;
              }
              final code = selectedCode!;

              // Cloud modes bypass local model downloads entirely!
              if (provider.translationMode == TranslationMode.cloud ||
                  provider.translationMode == TranslationMode.llm) {
                widget.onChanged?.call(code);
                return;
              }

              // Quick mode (on-device / Google ML Kit). Apply the selection
              // immediately — TranslationService.translateText() already
              // downloads a missing model on demand (with its own progress
              // toast) the moment it's actually needed, so there's nothing
              // here that needs to block the pick. We still pre-warm the
              // download in the background so it's likely ready by the time
              // they hit translate, showing a per-language spinner instead
              // of leaving the stale download-available icon showing.
              widget.onChanged?.call(code);
              final modelService = ModelDownloadService();
              modelService.isModelDownloaded(code).then((isDownloaded) async {
                if (isDownloaded || _downloadingCodes.contains(code)) return;
                if (mounted) setState(() => _downloadingCodes.add(code));
                try {
                  await modelService.downloadModelWithFallback(code, onProgress: (p) {
                    if (mounted) setState(() => _downloadProgress[code] = p);
                  });
                } catch (e) {
                  // Background pre-download: stay silent. The service has
                  // recorded the failure; the single download-failed dialog
                  // appears when the user taps Translate (or a download
                  // button in Settings), not now. Two of these can fail at
                  // once (source and target), and a modal for something the
                  // user didn't ask for is worse than the old silence.
                  debugPrint('Background pre-download of "$code" failed: $e');
                } finally {
                  if (mounted) {
                    setState(() {
                      _downloadingCodes.remove(code);
                      _downloadProgress.remove(code);
                    });
                  }
                }
              });
            },
          ),
        );
      },
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({Key? key}) : super(key: key);

  @override
  _HomeScreenState createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  late StreamSubscription _intentDataStreamSubscription;
  bool _isPickingImage = false;

  /// AI-mode pair-selector downloads currently in flight: "source|target"
  /// -> progress (0.0-1.0). The dropdown itself stays interactive the whole
  /// time — the user can pick a different pair, or leave the screen, without
  /// waiting on this; it's purely a status overlay on the affected item(s).
  final Map<String, double> _onnxDownloadProgress = {};

  /// Pairs (by "source|target" key) actively downloading when the app was
  /// last backgrounded. Android closes the app's raw network sockets a few
  /// seconds after backgrounding a plain process with no foreground
  /// service, so these reliably fail shortly after — not from a real
  /// network problem. Resumed automatically on return instead of leaving a
  /// dead-end failure the user has to notice and retry manually.
  final Set<String> _onnxInterruptedByBackground = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Screen names were never set, so every screen reached GA as
    // "(not set)" and the funnel could not say where the users who never
    // press Start actually stop.
    FirebaseAnalyticsService().trackScreenView('home');
    _initSharingIntent();
    _attachLiteGate();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowOnnxDisabledNote());
  }

  // One-time note when AI Enhanced was turned off on this device after it
  // crashed natively twice (see OnnxCrashGuard).
  //
  // Not gated on the current translation mode: the mode is restored from
  // prefs by TranslationProvider._initPreferences(), which is still in
  // flight at the first post-frame callback, so reading it here only ever
  // saw the default and the note never appeared. takeOnnxDisabledNotice()
  // is specific enough on its own — it is true only on a device where ONNX
  // ran and was disabled, and only once.
  Future<void> _maybeShowOnnxDisabledNote() async {
    if (!mounted) return;
    final provider = Provider.of<TranslationProvider>(context, listen: false);
    try {
      if (!await provider.takeOnnxDisabledNotice() || !mounted) return;
    } catch (_) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(AppLocalizations.of(context)!.onnx_disabled_notice),
      duration: const Duration(seconds: 8),
    ));
  }

  // ---- Lite flavor (no-ops in the paid app: LiteGate.instance is null) ----

  LiteGate? _liteGate;
  bool _paywallOpen = false;

  /// LiteGate is created right after runApp (lite only); attach when ready.
  void _attachLiteGate() {
    final gate = LiteGate.instance;
    if (gate == null) {
      LiteGate.current.addListener(_onLiteGateCreated);
      return;
    }
    LiteGate.current.removeListener(_onLiteGateCreated);
    if (identical(gate, _liteGate)) return;
    _liteGate = gate;
    gate.addListener(_onLiteGateChanged);
    if (mounted) setState(() {});
  }

  void _onLiteGateCreated() {
    if (mounted && LiteGate.instance != null) _attachLiteGate();
  }

  void _onLiteGateChanged() {
    if (!mounted) return;
    setState(() {}); // remaining-today line
    // The success that used the last free translation: show the paywall now
    // if we are in front (e.g. Stop tapped in the app), else on return.
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      _maybeShowPendingPaywall();
    }
  }

  /// Shows the paywall once after the last free translation was used.
  bool _maybeShowPendingPaywall() {
    final gate = _liteGate;
    if (gate == null || _paywallOpen || !mounted) return false;
    if (!gate.takePendingPaywall()) return false;
    _openPaywall(gate, 'limit_reached');
    return true;
  }

  Future<void> _openPaywall(LiteGate gate, String trigger) async {
    if (_paywallOpen) return;
    _paywallOpen = true;
    try {
      await PaywallScreen.show(context, gate, trigger: trigger);
    } finally {
      _paywallOpen = false;
    }
  }

  /// Whether a new translation may start; shows the paywall when not.
  ///
  /// Awaits the gate rather than treating a missing one as "allow": in lite
  /// the gate is built just after runApp, and a share-into-the-app on a cold
  /// start arrives inside that window, which let an exhausted user translate
  /// for free. Paid returns null immediately and is unaffected.
  Future<bool> _liteAllows(String kind) async => (await _liteAdmit(kind)).allowed;

  /// [_liteAllows], plus the lite admission to hand to the attempt's success
  /// callback (null in paid).
  Future<({bool allowed, TranslationAdmission? admission})> _liteAdmit(String kind) async {
    final gate = _liteGate ?? await LiteGate.waitForInstance();
    if (gate == null) return (allowed: true, admission: null);
    final admission = gate.admitTranslation(kind: kind);
    if (admission != null) return (allowed: true, admission: admission);
    if (mounted) _openPaywall(gate, 'limit_hit');
    return (allowed: false, admission: null);
  }

  Widget _buildLiteRemaining(BuildContext context) =>
      LiteHomeProRow(gate: _liteGate, onOpenPaywall: _openPaywall);

  /// The one prompt this resume gets. [chooseResumePrompt] owns the order
  /// and why it is that order; this only wires each step to the screen.
  Future<void> _promptOnResume(TranslationProvider provider) =>
      chooseResumePrompt(
        showPaywallIfPending: _maybeShowPendingPaywall,
        explainAccessibility: () async =>
            Platform.isAndroid && await AccessibilityFunnelReporter.instance.maybeExplain(),
        // The explainer is a native activity, so the screen can be gone by
        // the time we are back here.
        reviewIsDue: () =>
            mounted &&
            TranslationProvider.mayPromptReviewOnResume(
              isTranslating: provider.isTranslating,
              isStarting: provider.isStarting,
              startEndedAt: provider.startEndedAt,
              now: DateTime.now(),
            ),
        promptReview: () => _trackTranslationAndPromptReview(context),
      );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Sessions are often ended from the floating button or the system stop
    // chip, never via our Stop button; ask on return to the app too.
    // Never on the resume that ends a permission/consent screen: skipped
    // while Start is in progress and for a few seconds after it.
    if (state == AppLifecycleState.resumed && mounted) {
      final provider = context.read<TranslationProvider>();
      _promptOnResume(provider);
    }
    // Back from the accessibility explainer or Settings.
    if (state == AppLifecycleState.resumed && Platform.isAndroid) {
      AccessibilityFunnelReporter.instance.report();
    }
    if (state == AppLifecycleState.paused) {
      _onnxInterruptedByBackground.addAll(_onnxDownloadProgress.keys);
    } else if (state == AppLifecycleState.resumed && _onnxInterruptedByBackground.isNotEmpty) {
      final toResume = _onnxInterruptedByBackground.toList();
      _onnxInterruptedByBackground.clear();
      for (final key in toResume) {
        final parts = key.split('|');
        _joinOnnxDownload(key, parts[0], parts[1]);
      }
    }
  }

  void _initSharingIntent() {
    // For sharing images coming from outside the app while the app is in the memory
    _intentDataStreamSubscription = ReceiveSharingIntent.instance.getMediaStream().listen((List<SharedMediaFile> value) {
      if (value.isNotEmpty) {
        _navigateToImageTranslation(File(value.first.path));
      }
    }, onError: (err) {
      print("getIntentDataStream error: $err");
    });

    // For sharing images coming from outside the app while the app is closed
    ReceiveSharingIntent.instance.getInitialMedia().then((List<SharedMediaFile> value) {
      if (value.isNotEmpty) {
        // clear the intent so it doesn't fire again
        ReceiveSharingIntent.instance.reset();
        _navigateToImageTranslation(File(value.first.path));
      }
    });
  }

  Future<void> _navigateToImageTranslation(File file) async {
    final lite = await _liteAdmit(LiteGate.kindImage);
    if (!lite.allowed || !mounted) return;
    // Provide translation provider so ImageTranslationScreen can use it
    final provider = Provider.of<TranslationProvider>(context, listen: false);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ChangeNotifierProvider.value(
          value: provider,
          child: ImageTranslationScreen(imageFile: file, liteAdmission: lite.admission),
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    LiteGate.current.removeListener(_onLiteGateCreated);
    _liteGate?.removeListener(_onLiteGateChanged);
    _intentDataStreamSubscription.cancel();
    super.dispose();
  }

  /// No silent returns from Start: say what is missing and how to fix it.
  /// Downloads whatever the current pair needs, then starts live translation.
  /// The gate lives here, not at the call sites. There are two of them —
  /// the Start button and the retry after "no text found" offers a different
  /// source language — and a check at one of them silently leaves the other
  /// ungated. Same lesson as the cold-start share intent.
  Future<void> _startLiveTranslation(BuildContext context, TranslationProvider provider) async {
    final lite = await _liteAdmit(LiteGate.kindLive);
    if (!lite.allowed || !context.mounted) return;
    if (!await _confirmQuickPacksBeforeTranslate(context, provider)) return;
    if (!context.mounted) return;
    if (!await _ensureOnnxModelReadyForCurrentPair(context, provider)) return;
    final outcome = await provider.startTranslation(liteAdmission: lite.admission);
    if (!context.mounted) return;
    // A denied screen-capture consent is the one failure worth a second go
    // in place: the user has already granted the overlay and is one tap from
    // a working translation. Retry once, then explain and stop — a loop here
    // would be indistinguishable from the app refusing to take no.
    if (outcome == StartOutcome.captureDenied) {
      final retry = await ScreenCaptureConsent.offerRetry(context);
      if (!context.mounted) return;
      // Either way the dialog has already said what went wrong, so no
      // snackbar saying it again.
      if (retry) {
        final retried = await provider.startTranslation(liteAdmission: lite.admission);
        if (!context.mounted) return;
        _explainStartOutcome(context, retried);
      }
      return;
    }
    _explainStartOutcome(context, outcome);
  }

  void _explainStartOutcome(BuildContext context, StartOutcome outcome) {
    final l = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    switch (outcome) {
      case StartOutcome.overlayDenied:
        messenger.showSnackBar(SnackBar(
          duration: const Duration(seconds: 8),
          content: Text(l.overlay_permission_not_granted),
          action: SnackBarAction(
            label: l.grant_permission,
            onPressed: () => OverlayService().requestOverlayPermission(),
          ),
        ));
        break;
      case StartOutcome.captureDenied:
        messenger.showSnackBar(SnackBar(
          duration: const Duration(seconds: 6),
          content: Text(l.screen_capture_not_granted),
        ));
        break;
      default:
        break;
    }
  }

  /// Successes are counted by TranslationProvider (once per live session
  /// that drew a translation); this only asks, while we are in front.
  Future<void> _trackTranslationAndPromptReview(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    final review = ReviewPromptService(prefs);
    if (!context.mounted) return;
    // Unavailable review API: logged only. No snackbar, no store fallback.
    final inAppReview = InAppReview.instance;
    await review.maybeRequestReview(
      isAvailable: inAppReview.isAvailable,
      requestReview: inAppReview.requestReview,
    );
  }

  /// Quick mode: if a background pre-download of the source or target pack
  /// failed, show the (single) download-failed dialog now that the user
  /// actually wants to translate. Returns whether to go ahead and start.
  /// Retry clears the failures and starts; translating downloads missing
  /// packs on demand.
  Future<bool> _confirmQuickPacksBeforeTranslate(
    BuildContext context,
    TranslationProvider provider,
  ) async {
    if (provider.translationMode != TranslationMode.onDevice) return true;
    final service = ModelDownloadService();
    final failed = <String>[
      for (final code in {provider.sourceLanguage, provider.targetLanguage})
        if (await service.quickDownloadStillFailed(code)) code,
    ];
    if (failed.isEmpty) return true;
    if (!context.mounted) return false;
    final localizations = AppLocalizations.of(context)!;
    final action = await _handleDownloadFailed(
      context,
      failed.map(localizations.languageName).join(', '),
    );
    if (action != DownloadFailedAction.retry) return false;
    failed.forEach(ModelDownloadService.clearQuickDownloadFailure);
    return true;
  }

  /// Shows the download-failed dialog. Returns the chosen action so callers
  /// can retry their own download; Cloud switching is handled here.
  Future<DownloadFailedAction> _handleDownloadFailed(
    BuildContext context,
    String packLabel,
  ) async {
    final action = await showDownloadFailedDialog(context, packLabel: packLabel);
    if (!context.mounted) return DownloadFailedAction.dismiss;
    if (action == DownloadFailedAction.switchToCloud) {
      switchToCloud(context);
    }
    return action;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Attractive header
            _buildHeader(context),

            // Main action buttons. Scrollable so the Translate buttons stay
            // reachable in landscape (games) and on small screens, where the
            // fixed column overflowed and pushed them off-screen; centered
            // vertically whenever it does fit.
            Expanded(
              child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // Language Selection Row
                    _buildLanguageSelector(context),

                    SizedBox(height: 20),

                    _buildTranslationModeToggle(context),

                    Consumer<TranslationProvider>(
                      builder: (context, provider, child) {
                        return Column(
                          children: [
                            if (Platform.isAndroid)
                              _buildActionButton(
                                icon: Icons.screenshot,
                                label: provider.isTranslating ? AppLocalizations.of(context)!.stop_translation : AppLocalizations.of(context)!.translate_screen,
                                onTap: () async {
                                  try {
                                    if (provider.isTranslating) {
                                      final worked = provider.sessionProducedTranslations;
                                      provider.stopTranslation();
                                      // Only count sessions that actually
                                      // showed translations — asking a user
                                      // whose capture just failed to rate the
                                      // app invites a 1-star review.
                                      if (worked && _maybeShowPendingPaywall()) {
                                        // Lite: paywall instead of review.
                                      } else if (worked) {
                                        await _trackTranslationAndPromptReview(context);
                                      } else if (context.mounted) {
                                        // OCR found no text at all: most likely
                                        // the wrong source language. Offer the
                                        // common ones and retry right away.
                                        if (await shouldOfferSourceLanguages(
                                                sessionFoundNoText: provider.sessionFoundNoText) &&
                                            context.mounted) {
                                          final picked = await showNoTextSourcePrompt(context,
                                              currentSource: provider.sourceLanguage,
                                              targetLanguage: provider.targetLanguage);
                                          if (picked != null && context.mounted) {
                                            provider.setSourceLanguage(picked);
                                            await _startLiveTranslation(context, provider);
                                            return;
                                          }
                                        }
                                        // First session that showed nothing:
                                        // ask once what went wrong.
                                        if (context.mounted) await showFirstFailureFeedback(context);
                                      }
                                    } else {
                                      await _startLiveTranslation(context, provider);
                                    }
                                  } catch (e) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(AppLocalizations.of(context)!.error_prefix(e.toString()))),
                                    );
                                  }
                                },
                                context: context,
                              ),
                            if (Platform.isIOS || Platform.isAndroid) ...[
                              if (Platform.isAndroid) SizedBox(height: 15),
                              _buildActionButton(
                                icon: Icons.image,
                                label: AppLocalizations.of(context)!.translate_image_button,
                                onTap: () async {
                                  // A second tap while the gallery is still
                                  // opening throws PlatformException(already_active).
                                  if (_isPickingImage) return;
                                  if (!await _liteAllows('image')) return;
                                  _isPickingImage = true;
                                  try {
                                    if (!await _ensureOnnxModelReadyForCurrentPair(context, provider)) {
                                      return;
                                    }
                                    final picker = ImagePicker();
                                    final pickedFile = await picker.pickImage(source: ImageSource.gallery);
                                    if (pickedFile != null) {
                                      _navigateToImageTranslation(File(pickedFile.path));
                                    }
                                  } on PlatformException catch (e) {
                                    debugPrint('Image picker failed: $e');
                                  } finally {
                                    _isPickingImage = false;
                                  }
                                },
                                context: context,
                              ),
                            ],
                            _buildLiteRemaining(context),
                          ],
                        );
                      },
                    ),

                    SizedBox(height: 20),

                    Consumer<TranslationProvider>(
                      builder: (context, provider, child) {
                        return SizedBox.shrink(); // Removed: now in settings screen
                      },
                    ),
                  ],
                ),
              ),
              ),
              ),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          final provider = Provider.of<TranslationProvider>(context, listen: false);
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => ChangeNotifierProvider.value(
                value: provider,
                child: const TranslationSettingsScreen(),
              ),
            ),
          );
        },
        child: const Icon(Icons.settings),
      ),
    );
  }

  /// Every (source, target) combination AI mode actually supports, as a
  /// single unit — direct pairs plus pivots. Selecting a PAIR rather than
  /// two independent languages avoids two failure modes tried earlier:
  /// filtering each dropdown against the other's current value can make
  /// valid combinations unreachable (a deadlock — e.g. default en/zh could
  /// never reach zh/en, since only one pair targets zh and none targets
  /// en-from-en), while listing both sides independently lets you combine
  /// two individually-valid languages into a pair that was never actually
  /// supported (e.g. Russian source + Chinese target — Russian only pairs
  /// with English). Neither issue is possible when the pair is the unit of
  /// selection.
  List<(String source, String target, String displayName)> _allOnnxPairs() {
    return [
      for (final p in kSupportedOnnxPairs) (p.sourceBcp, p.targetBcp, p.displayName),
      for (final piv in kSupportedOnnxPivotPairs) (piv.sourceBcp, piv.targetBcp, piv.displayName),
    ];
  }

  Future<OnnxModelStatus> _onnxPairStatus(String source, String target) async {
    final svc = ModelDownloadService();
    final pair = findOnnxPair(source, target);
    if (pair != null) return svc.getOnnxModelStatus(pair.key);
    final pivot = findOnnxPivotPair(source, target);
    if (pivot != null) return svc.getOnnxPivotStatus(pivot);
    return OnnxModelStatus.notDownloaded; // shouldn't happen — list is curated
  }

  /// The AI-mode toggle only checks that *some* ONNX pair is downloaded
  /// before letting the user switch into AI mode at all — so switching the
  /// source/target languages afterward to a pair with no downloaded model
  /// leaves "Translate Screen"/"Translate Image" clickable with nothing to
  /// back it. translateText() silently falls back to Quick-mode ML Kit
  /// quality per-block in that case (a reasonable safety net once a session
  /// is already running), but silently downgrading a session the user
  /// explicitly started in AI mode isn't better than just asking up front,
  /// same as the mode-toggle gate already does. Returns false (and shows
  /// the same download prompt) when the action should be blocked.
  Future<bool> _ensureOnnxModelReadyForCurrentPair(
    BuildContext context,
    TranslationProvider provider,
  ) async {
    if (provider.translationMode != TranslationMode.onnx) return true;

    final source = provider.sourceLanguage;
    final target = provider.targetLanguage;
    final localizations = AppLocalizations.of(context)!;

    // A pair with no curated ONNX pair AND no pivot route is not just
    // "not downloaded" — no download would ever satisfy it. Showing the
    // same "download a pack" prompt here is actively misleading: the user
    // goes to Settings, downloads something, comes back, and it still
    // doesn't work with no explanation why. This is also the one place we
    // actually learn which language pairs people want that we don't have
    // yet, so surface a way to tell us instead of a dead-end prompt.
    if (findOnnxPair(source, target) == null && findOnnxPivotPair(source, target) == null) {
      if (!context.mounted) return false;
      await showDialog(
        context: context,
        builder: (BuildContext context) {
          return AlertDialog(
            title: Text(localizations.ai_pair_unsupported_title),
            content: Text(localizations.ai_pair_unsupported_content),
            actions: [
              TextButton(
                child: Text(localizations.cancel),
                onPressed: () => Navigator.of(context).pop(),
              ),
              ElevatedButton(
                child: Text(localizations.request_language_pair),
                onPressed: () {
                  FirebaseAnalyticsService().trackLanguagePairRequest(
                    sourceLanguage: source,
                    targetLanguage: target,
                  );
                  Navigator.of(context).pop();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(localizations.language_request_sent)),
                  );
                },
              ),
            ],
          );
        },
      );
      return false;
    }

    final status = await _onnxPairStatus(source, target);
    if (status == OnnxModelStatus.ready) return true;
    if (!context.mounted) return false;

    await showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text(localizations.download_language_pack_title),
          content: Text(localizations.download_language_pack_content),
          actions: [
            TextButton(
              child: Text(localizations.cancel),
              onPressed: () => Navigator.of(context).pop(),
            ),
            ElevatedButton(
              child: Text(localizations.go_to_settings),
              onPressed: () {
                Navigator.of(context).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ChangeNotifierProvider.value(
                      value: provider,
                      child: const TranslationSettingsScreen(),
                    ),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
    return false;
  }

  /// Attaches to a download already in progress (started from this screen's
  /// own onChanged handler, from Settings, or anywhere else) so this item's
  /// spinner shows live percentage instead of an indeterminate spinner that
  /// never changes until the download happens to finish. No-op if already
  /// attached — ModelDownloadService.downloadOnnxModel() is safe to call
  /// again mid-download; it registers this onProgress as an extra listener
  /// on the same underlying operation rather than starting a duplicate one.
  Future<void> _joinOnnxDownload(String key, String source, String target) async {
    if (_onnxDownloadProgress.containsKey(key)) return;
    final pair = findOnnxPair(source, target);
    final pivot = pair == null ? findOnnxPivotPair(source, target) : null;
    if (pair == null && pivot == null) return;
    if (mounted) setState(() => _onnxDownloadProgress[key] = 0.0);
    final modelService = ModelDownloadService();
    try {
      if (pair != null) {
        await modelService.downloadOnnxModel(pair.key, onProgress: (p) {
          if (mounted) setState(() => _onnxDownloadProgress[key] = p);
        });
      } else {
        await modelService.downloadOnnxPivot(pivot!, onProgress: (p) {
          if (mounted) setState(() => _onnxDownloadProgress[key] = p);
        });
      }
    } catch (_) {
      // This screen only joined to observe — whichever screen actually
      // started the download owns surfacing the failure to the user.
    } finally {
      if (mounted) setState(() => _onnxDownloadProgress.remove(key));
    }
  }

  Widget _buildOnnxPairSelector(BuildContext context, TranslationProvider provider) {
    final pairs = _allOnnxPairs();
    final currentKey = '${provider.sourceLanguage}|${provider.targetLanguage}';
    final hasCurrentPair = pairs.any((p) => '${p.$1}|${p.$2}' == currentKey);

    // The dropdown stays interactive at all times, even mid-download — an
    // earlier version replaced the whole control with a progress-only view
    // while downloading, which trapped the user with no way to back out or
    // pick something else until it finished. Instead, an in-progress pack
    // just shows a live percentage in place of its status icon (including
    // on the dropdown's own closed face, if it's the currently-selected
    // pair — DropdownButton renders the selected item's same child there).
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Colors.blue, width: 1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: DropdownButton<String>(
        value: hasCurrentPair ? currentKey : null,
        hint: Text(AppLocalizations.of(context)!.select_language_pair_hint),
        underline: SizedBox(),
        icon: Icon(Icons.arrow_drop_down, color: Colors.blue),
        isExpanded: true,
        items: pairs.map((p) {
          final key = '${p.$1}|${p.$2}';
          return DropdownMenuItem<String>(
            value: key,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(AppLocalizations.of(context)!.languagePairName(p.$1, p.$2), style: TextStyle(fontSize: 14), overflow: TextOverflow.ellipsis),
                ),
                SizedBox(width: 4),
                _onnxDownloadProgress.containsKey(key)
                    ? SizedBox(
                        width: 14, height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          value: _onnxDownloadProgress[key],
                        ),
                      )
                    : FutureBuilder<OnnxModelStatus>(
                        future: _onnxPairStatus(p.$1, p.$2),
                        builder: (context, snapshot) {
                          if (!snapshot.hasData) return SizedBox.shrink();
                          if (snapshot.data == OnnxModelStatus.downloading) {
                            // Started elsewhere (e.g. Settings) — join it
                            // after this build so the next frame shows live
                            // percentage instead of this indeterminate spin.
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              _joinOnnxDownload(key, p.$1, p.$2);
                            });
                            return const SizedBox(
                              width: 14, height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            );
                          }
                          return snapshot.data == OnnxModelStatus.ready
                              ? Icon(Icons.check_circle, color: Colors.green, size: 16)
                              : Icon(Icons.download, color: Colors.orange, size: 16);
                        },
                      ),
              ],
            ),
          );
        }).toList(),
        onChanged: (selectedKey) async {
          final parts = selectedKey!.split('|');
          final source = parts[0], target = parts[1];
          final status = await _onnxPairStatus(source, target);

          // Apply the selection immediately either way — if it's already
          // downloading (started from here or from Settings; both now share
          // the same tracking, see ModelDownloadService), there's nothing
          // more to do here but wait for that to finish.
          provider.setSourceLanguage(source);
          provider.setTargetLanguage(target);
          if (status == OnnxModelStatus.ready || status == OnnxModelStatus.downloading) {
            return;
          }

          // ONNX packs are large (100s of MB, vs ~30MB for Quick mode) —
          // after filling a device's storage with these during testing, a
          // one-tap confirmation is worth keeping. Once confirmed, download
          // inline with real progress (we have onProgress callbacks here,
          // unlike Google ML Kit's downloadModel(), which exposes none) —
          // no need to send the user to Settings and back, and the dropdown
          // remains free to use for something else in the meantime.
          final localizations = AppLocalizations.of(context)!;
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (_) => AlertDialog(
              title: Text(localizations.download_ai_model_title),
              content: Text(localizations.download_ai_model_description),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: Text(localizations.cancel)),
                ElevatedButton(onPressed: () => Navigator.pop(context, true), child: Text(localizations.download_model)),
              ],
            ),
          );
          if (confirmed != true) return;

          final modelService = ModelDownloadService();
          final pairName = localizations.languagePairName(source, target);
          Future<void> download() async {
            void progress(double p) {
              if (mounted) setState(() => _onnxDownloadProgress[selectedKey] = p);
            }
            final pair = findOnnxPair(source, target);
            if (pair != null) {
              await modelService.downloadOnnxModel(pair.key, onProgress: progress);
            } else {
              final pivot = findOnnxPivotPair(source, target);
              if (pivot != null) await modelService.downloadOnnxPivot(pivot, onProgress: progress);
            }
          }

          try {
            // Retry goes round again, so a retry gets the same "ready"
            // snackbar or failure dialog as the first attempt.
            while (mounted) {
              setState(() => _onnxDownloadProgress[selectedKey] = 0.0);
              try {
                await download();
              } catch (e) {
                if (!mounted) return;
                final action = await _handleDownloadFailed(this.context, pairName);
                if (action == DownloadFailedAction.retry) continue;
                return;
              }
              if (mounted) {
                ScaffoldMessenger.of(this.context).showSnackBar(
                  SnackBar(content: Text(localizations.pack_is_ready_snackbar(pairName)), backgroundColor: Colors.green),
                );
              }
              return;
            }
          } finally {
            if (mounted) setState(() => _onnxDownloadProgress.remove(selectedKey));
          }
        },
      ),
    );
  }

  Widget _buildLanguageSelector(BuildContext context) {
    return Consumer<TranslationProvider>(
      builder: (context, provider, child) {
        if (provider.translationMode == TranslationMode.onnx) {
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: _buildOnnxPairSelector(context, provider),
          );
        }
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: 16), // Add some padding
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Expanded( // Changed from Flexible to Expanded
                flex: 2,
                child: ModelStatusDropdown(
                  value: provider.sourceLanguage,
                  onChanged: (language) {
                    provider.setSourceLanguage(language!);
                  },
                  hint: AppLocalizations.of(context)!.source_language,
                  isSourceLanguage: true,
                ),
              ),

              Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: IconButton(
                  icon: Icon(Icons.swap_horiz, color: Colors.blue),
                  onPressed: provider.swapLanguages,
                  constraints: BoxConstraints(minWidth: 40),
                ),
              ),

              Expanded( // Changed from Flexible to Expanded
                flex: 2,
                child: ModelStatusDropdown(
                  value: provider.targetLanguage,
                  onChanged: (language) {
                    provider.setTargetLanguage(language!);
                  },
                  hint: AppLocalizations.of(context)!.target_language,
                  isSourceLanguage: false,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTranslationModeToggle(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    return Consumer<TranslationProvider>(
      builder: (context, translationProvider, child) {
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    localizations.translation_mode_title,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.info_outline, size: 20),
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text(localizations.translation_mode_title),
                          content: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${localizations.translation_mode_on_device}:',
                                style: Theme.of(context).textTheme.titleSmall
                              ),
                              Text(localizations.translation_mode_on_device_description),
                              SizedBox(height: 10),
                              Text(
                                '${localizations.translation_mode_ai}:',
                                style: Theme.of(context).textTheme.titleSmall
                              ),
                              Text(localizations.translation_mode_ai_description),
                              SizedBox(height: 10),
                              Text(
                                '${localizations.mode_cloud_title}:',
                                style: Theme.of(context).textTheme.titleSmall
                              ),
                              Text(localizations.translation_mode_cloud_description),
                              SizedBox(height: 10),
                              Text(
                                '${localizations.mode_cloud_ai_title}:',
                                style: Theme.of(context).textTheme.titleSmall
                              ),
                              Text(localizations.translation_mode_cloud_ai_description),
                            ],
                          ),
                          actions: [
                            TextButton(
                              child: Text(localizations.close),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
              Text(
                localizations.choose_translation_text,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Colors.grey[600],
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 15),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: ToggleButtons(
                isSelected: [
                  translationProvider.translationMode == TranslationMode.onDevice,
                  translationProvider.translationMode == TranslationMode.onnx,
                  translationProvider.translationMode == TranslationMode.cloud,
                  translationProvider.translationMode == TranslationMode.llm,
                ],
                onPressed: (index) async {
                  if (index == 1) { // ONNX mode selected
                    // Check if at least one ONNX model is downloaded
                    final svc = ModelDownloadService();
                    var anyReady = false;
                    for (final pair in kSupportedOnnxPairs) {
                      if (await svc.getOnnxModelStatus(pair.key) ==
                          OnnxModelStatus.ready) {
                        anyReady = true;
                        break;
                      }
                    }

                    if (!anyReady) {
                      await showDialog(
                        context: context,
                        builder: (BuildContext context) {
                          return AlertDialog(
                            title: Text(localizations.download_language_pack_title),
                            content: Text(
                              localizations.download_language_pack_content,
                            ),
                            actions: [
                              TextButton(
                                child: Text(localizations.cancel),
                                onPressed: () => Navigator.of(context).pop(),
                              ),
                              ElevatedButton(
                                child: Text(localizations.go_to_settings),
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  // Show the AI Enhanced section expanded on
                                  // arrival — that's the pack the user is
                                  // actually trying to set up, not whatever
                                  // mode was active before this dialog.
                                  translationProvider.setTranslationMode(TranslationMode.onnx);
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => ChangeNotifierProvider.value(
                                        value: translationProvider,
                                        child: const TranslationSettingsScreen(),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ],
                          );
                        },
                      );
                      return; // Do not switch mode
                    }
                  } else if (index == 3) { // LLM (your API key) mode selected
                    final hasApiKey = await LLMTranslationService.isApiKeyConfigured();

                    if (!hasApiKey) {
                      await showDialog(
                        context: context,
                        builder: (BuildContext context) {
                          return AlertDialog(
                            title: Text(localizations.api_key_required),
                            content: Text(localizations.cloud_ai_api_key_required_content),
                            actions: [
                              TextButton(
                                child: Text(localizations.cancel),
                                onPressed: () => Navigator.of(context).pop(),
                              ),
                              ElevatedButton(
                                child: Text(localizations.go_to_settings),
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  // Show the Cloud AI section expanded on
                                  // arrival — that's what the user was
                                  // trying to set up, not whatever mode was
                                  // active before this dialog.
                                  translationProvider.setTranslationMode(TranslationMode.llm);
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => ChangeNotifierProvider.value(
                                        value: translationProvider,
                                        child: const TranslationSettingsScreen(),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ],
                          );
                        },
                      );
                      return; // Exit without changing mode
                    }
                  }

                  // Change translation mode
                  const modes = [
                    TranslationMode.onDevice,
                    TranslationMode.onnx,
                    TranslationMode.cloud,
                    TranslationMode.llm,
                  ];
                  translationProvider.setTranslationMode(modes[index]);
                },
                color: Colors.grey,
                selectedColor: Colors.white,
                fillColor: Theme.of(context).primaryColor,
                borderRadius: BorderRadius.circular(10),
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.flash_on_rounded, size: 14),
                        const SizedBox(width: 4),
                        Text(localizations.mode_quick_title, style: const TextStyle(fontSize: 14)),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.memory_rounded, size: 14),
                        const SizedBox(width: 4),
                        Text(localizations.mode_ai_short_label, style: const TextStyle(fontSize: 14)),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.cloud_done_rounded, size: 14),
                        const SizedBox(width: 4),
                        Text(localizations.mode_cloud_short_label, style: const TextStyle(fontSize: 14)),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.key_rounded, size: 14),
                        const SizedBox(width: 4),
                        Text(localizations.mode_cloud_ai_short_label, style: const TextStyle(fontSize: 14)),
                      ],
                    ),
                  ),
                ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Colors.blue.shade300, Colors.blue.shade600],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Flexible: the Lite titles are longer ("Bildschirmübersetzung Lite").
          Flexible(
            child: Text(
              AppFlavorConfig.isLite
                  ? AppLocalizations.of(context)!.app_title_lite
                  : AppLocalizations.of(context)!.app_title,
              key: const Key('home_title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          Icon(Icons.translate, color: Colors.white, size: 30),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    required BuildContext context,
  }) {
    return ElevatedButton(
      onPressed: onTap,
      style: ElevatedButton.styleFrom(
        padding: EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        minimumSize: Size(280, 50),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        backgroundColor: Colors.blue.shade50,
        foregroundColor: Colors.blue.shade700,
        elevation: 1,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.blue.shade700, size: 22),
          const SizedBox(width: 12),
          Text(
            label,
            style: TextStyle(
              color: Colors.blue.shade700,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
