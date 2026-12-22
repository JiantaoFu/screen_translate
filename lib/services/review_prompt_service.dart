import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What [ReviewPromptService.maybeRequestReview] did.
enum ReviewPromptOutcome { notDue, unavailable, requested, failed }

/// Decides when to ask for a Play in-app review.
///
/// All of these must hold:
/// - at least [successThreshold] successful translations (a live session that
///   drew a translation counts once, however many 500 ms capture ticks it
///   ran; so does a translated image), in any mode;
/// - on at least [successDaysThreshold] different days, so never on the
///   first launch or the first day;
/// - one of them in this app run, so the ask follows something that just
///   worked, not a cold start;
/// - nothing in this run that makes it a bad moment: an error (failed
///   download, failed start or capture, crash on the previous run), the Lite
///   paywall, the setup guide or a permission explainer (see [suppressForRun]);
/// - not asked in the last [cooldown], nor [maxPrompts] times already, nor
///   tried before in this run.
///
/// There is no question before Play's own dialog (no "do you like the app?"),
/// and Play may show nothing at all: that is its quota at work, and it is
/// neither detectable nor worked around. If the API is unavailable we only
/// log. Never fall back to opening the store or to a dialog of our own.
class ReviewPromptService {
  static const successCountKey = 'review_success_count';
  static const successDaysKey = 'review_success_days';
  static const lastSuccessDayKey = 'review_last_success_day';
  static const lastPromptAtKey = 'review_last_prompt_at_ms';
  static const promptCountKey = 'review_prompt_count';
  /// Legacy (<= 1.2.5) permanent error flag. No longer read.
  static const errorFlagKey = 'review_error_flag';

  static const successThreshold = 5;
  static const successDaysThreshold = 2;
  static const cooldown = Duration(days: 90);
  static const maxPrompts = 3;

  // For the rest of this app run only.
  static bool _suppressedThisRun = false;
  static bool _successThisRun = false;
  static bool _triedThisRun = false;

  @visibleForTesting
  static void resetSessionForTest() {
    _suppressedThisRun = false;
    _successThisRun = false;
    _triedThisRun = false;
  }

  /// Not in this app run: something happened after which asking for a review
  /// would be wrong or badly timed.
  static void suppressForRun() => _suppressedThisRun = true;

  final SharedPreferences _prefs;
  final DateTime Function() _now;

  ReviewPromptService(this._prefs, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  Future<void> recordSuccessfulTranslation() async {
    _successThisRun = true;
    await _prefs.setInt(successCountKey, successCount + 1);
    final now = _now();
    final today = '${now.year}-${now.month}-${now.day}';
    if (_prefs.getString(lastSuccessDayKey) != today) {
      await _prefs.setString(lastSuccessDayKey, today);
      await _prefs.setInt(successDaysKey, successDays + 1);
    }
  }

  Future<void> recordError() async => suppressForRun();

  int get successCount => _prefs.getInt(successCountKey) ?? 0;

  /// Different days with a successful translation. Counted since 1.2.16
  /// (Lite 1.2.17); updating users start from zero.
  int get successDays => _prefs.getInt(successDaysKey) ?? 0;

  DateTime? get lastPromptAt {
    final ms = _prefs.getInt(lastPromptAtKey);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// How often Play was asked. Older versions kept only the time of the last
  /// request, which stands for one.
  int get promptCount =>
      _prefs.getInt(promptCountKey) ?? (lastPromptAt == null ? 0 : 1);

  /// Whether to ask Play for the in-app review dialog right now.
  bool shouldPrompt({DateTime? at}) {
    if (_suppressedThisRun || _triedThisRun || !_successThisRun) return false;
    if (successCount < successThreshold) return false;
    if (successDays < successDaysThreshold) return false;
    if (promptCount >= maxPrompts) return false;
    final last = lastPromptAt;
    return last == null || (at ?? _now()).difference(last) >= cooldown;
  }

  Future<void> markPromptShown({DateTime? at}) async {
    final count = promptCount + 1; // before lastPromptAt changes
    await _prefs.setInt(lastPromptAtKey, (at ?? _now()).millisecondsSinceEpoch);
    await _prefs.setInt(promptCountKey, count);
  }

  /// Asks for a review if one is due. [isAvailable] and [requestReview] are
  /// `InAppReview.instance.isAvailable` / `requestReview` in the app.
  ///
  /// Unavailable (no Play Store, unsupported device) or a failing request
  /// is logged and otherwise ignored, and isn't counted as a prompt. Either
  /// way there is one try per app run.
  Future<ReviewPromptOutcome> maybeRequestReview({
    required Future<bool> Function() isAvailable,
    required Future<void> Function() requestReview,
    void Function(String message)? log,
  }) async {
    final logger = log ?? debugPrint;
    if (!shouldPrompt()) return ReviewPromptOutcome.notDue;
    _triedThisRun = true;
    bool available;
    try {
      available = await isAvailable();
    } catch (e) {
      logger('In-app review: availability check failed: $e');
      available = false;
    }
    if (!available) {
      logger('In-app review: unavailable on this device, skipping silently');
      return ReviewPromptOutcome.unavailable;
    }
    try {
      await requestReview();
    } catch (e) {
      logger('In-app review: request failed, skipping silently: $e');
      return ReviewPromptOutcome.failed;
    }
    await markPromptShown();
    logger('In-app review: requested from Play ($promptCount of $maxPrompts)');
    return ReviewPromptOutcome.requested;
  }
}
