import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:screen_translate/l10n/app_localizations.dart';
import 'package:screen_translate/providers/translation_provider.dart';
import 'package:screen_translate/services/feedback_email_service.dart';

/// Result of [showDownloadFailedDialog].
enum DownloadFailedAction { retry, switchToCloud, dismiss }

/// Engine name as it appears in feedback emails.
String feedbackEngineLabel(TranslationMode mode) => switch (mode) {
      TranslationMode.onDevice => 'Quick (ML Kit offline)',
      TranslationMode.onnx => 'AI (ONNX offline)',
      TranslationMode.cloud => 'Cloud (built-in)',
      TranslationMode.llm => 'Cloud AI (your API key)',
    };

/// Opens the mail app with a feedback email prefilled with diagnostics
/// (app version, device, Android version/SDK, engine, language pair).
/// Shows the support address if no email app is installed.
Future<void> sendFeedbackEmail(BuildContext context) async {
  final localeTag = Localizations.localeOf(context).toLanguageTag();
  final provider = Provider.of<TranslationProvider>(context, listen: false);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final opened = await FeedbackEmailService().send(
    subject: feedbackSubject(localeTag),
    engine: feedbackEngineLabel(provider.translationMode),
    languagePair: '${provider.sourceLanguage} → ${provider.targetLanguage}',
  );
  if (!opened) {
    messenger?.showSnackBar(const SnackBar(content: Text(kSupportEmail)));
  }
}

/// True while a download-failed dialog is on screen. Global, so two
/// failures at once (e.g. the source and the target pack) never stack two
/// dialogs: a call made while one is showing returns
/// [DownloadFailedAction.dismiss] immediately without showing anything.
bool _downloadFailedDialogShowing = false;

@visibleForTesting
bool get isDownloadFailedDialogShowing => _downloadFailedDialogShowing;

/// Clear error dialog after language-pack download retries are exhausted.
/// Offers Close, Send feedback, one-tap switch to the built-in Cloud mode and Retry.
///
/// Dismissible: tapping outside, Back, and Close all return
/// [DownloadFailedAction.dismiss]. Send feedback also closes it before
/// opening the mail app. The user is leaving the app at that point anyway,
/// and a dialog left open underneath would be stale when they come back.
/// Retry is still available afterwards from the pack's row or the next
/// Translate tap.
///
/// Call this only for something the user did (tapping Translate or a
/// download button). Background pre-downloads stay silent.
Future<DownloadFailedAction> showDownloadFailedDialog(
  BuildContext context, {
  required String packLabel,
  bool modelNotRecognized = false,
}) async {
  if (_downloadFailedDialogShowing) return DownloadFailedAction.dismiss;
  _downloadFailedDialogShowing = true;
  try {
    final localizations = AppLocalizations.of(context)!;
    final result = await showDialog<DownloadFailedAction>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => AlertDialog(
        title: Text(localizations.download_failed_title),
        content: Text(modelNotRecognized
            ? localizations.download_model_not_recognized(packLabel)
            : localizations.download_failed_body(packLabel)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, DownloadFailedAction.dismiss),
            child: Text(localizations.close),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext, DownloadFailedAction.dismiss);
              if (context.mounted) sendFeedbackEmail(context);
            },
            child: Text(localizations.send_feedback_by_email),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, DownloadFailedAction.switchToCloud),
            child: Text(localizations.switch_to_cloud),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, DownloadFailedAction.retry),
            child: Text(localizations.retry),
          ),
        ],
      ),
    );
    return result ?? DownloadFailedAction.dismiss;
  } finally {
    _downloadFailedDialogShowing = false;
  }
}

/// Switches to the built-in Cloud mode in one tap. No API key or setup
/// needed, so this always succeeds immediately.
void switchToCloud(BuildContext context) {
  final localizations = AppLocalizations.of(context)!;
  Provider.of<TranslationProvider>(context, listen: false)
      .setTranslationMode(TranslationMode.cloud);
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
    SnackBar(
      content: Text(localizations.mode_cloud_ready),
      backgroundColor: Colors.green,
    ),
  );
}
