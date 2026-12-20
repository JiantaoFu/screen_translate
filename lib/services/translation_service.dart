import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:screen_translate/l10n/locale_resolution.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'model_download_service.dart';
import 'overlay_service.dart';

class TranslationService {
  OnDeviceTranslator? _translator;

  // Support multiple ongoing translations
  final _translations = <String, Future<String>>{};
  final _translationCompleters = <String, Completer<String>>{};

  TranslateLanguage _getTranslateLanguage(String code) {
    TranslateLanguage? language = BCP47Code.fromRawValue(code);
    if (language == null) {
      throw ArgumentError('Unsupported language code: $code');
    }
    return language;
  }

  String _getLanguageCode(TranslateLanguage language) {
    return language.bcpCode;
  }

  Future<String> translateText({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
  }) async {
    // Generate a unique key for this translation task
    final taskKey = _generateTaskKey(text, sourceLanguage, targetLanguage);

    // Create a completer for this translation
    final completer = Completer<String>();
    _translationCompleters[taskKey] = completer;

    try {
      print('Translation: Starting translation from $sourceLanguage to $targetLanguage');
      print('Translation: Original text: $text');

      final sourceLang = _getTranslateLanguage(sourceLanguage);
      final targetLang = _getTranslateLanguage(targetLanguage);

      // Download language models if needed
      final sourceCode = _getLanguageCode(sourceLang);
      final targetCode = _getLanguageCode(targetLang);
      final modelService = ModelDownloadService();
      final overlayService = OverlayService();

      // Check and download source language model
      if (!await modelService.isModelDownloaded(sourceCode)) {
        print('Translation: Downloading language model for $sourceCode');
        overlayService.showToast(deviceAppLocalizations().downloading_language_model_toast);
        await modelService.downloadModelWithFallback(sourceCode);
      }

      // Check and download target language model
      if (!await modelService.isModelDownloaded(targetCode)) {
        print('Translation: Downloading language model for $targetCode');
        overlayService.showToast(deviceAppLocalizations().downloading_language_model_toast);
        await modelService.downloadModelWithFallback(targetCode);
      }
      print('Translation: Both language models are available.');

      // Create or update translator if needed
      if (_translator == null ||
          _translator!.sourceLanguage != sourceLang ||
          _translator!.targetLanguage != targetLang) {
        _translator?.close();
        _translator = OnDeviceTranslator(
          sourceLanguage: sourceLang,
          targetLanguage: targetLang,
        );
      }

      // Start the translation
      final translationFuture = _translateRepairingModels(text, [sourceCode, targetCode]).then((translatedText) {
        print('Translation: Translated text: $translatedText');
        // isCompleted guard: cancelTranslation()/cancelAllTranslations() may
        // have already completed this same completer (with the original
        // text) while this call was in flight — completing it again here
        // would throw "Bad state: Future already completed".
        if (!completer.isCompleted) completer.complete(translatedText);
        _translations.remove(taskKey);
        _translationCompleters.remove(taskKey);
        return translatedText;
      }).catchError((error) {
        print('Translation Error: $error');
        if (!completer.isCompleted) completer.completeError(error);
        _translations.remove(taskKey);
        _translationCompleters.remove(taskKey);
        return text;
      });

      // Store the translation future
      _translations[taskKey] = translationFuture;

      return await completer.future;
    } catch (e) {
      print('Translation Error: $e');
      _translations.remove(taskKey);
      _translationCompleters.remove(taskKey);
      // An unchanged string is a valid translation result in some cases.
      // Propagate actual failures so callers don't draw the source text as
      // a translation or count it against a Lite user's daily allowance.
      rethrow;
    }
  }

  /// ML Kit model repairs in flight, per language; see
  /// [_translateRepairingModels].
  static final Map<String, Future<void>> _repairs = {};

  /// Languages whose model was already repaired in this process.
  static final Set<String> _repaired = {};

  @visibleForTesting
  static void resetModelRepairs() {
    _repairs.clear();
    _repaired.clear();
  }

  /// ML Kit's error when a model it reports as downloaded has missing or
  /// empty files. `isModelDownloaded` stays true for such a model, so the
  /// "download if needed" check above never fixes it and every
  /// translation of the pair fails until the model is deleted.
  @visibleForTesting
  static bool isMissingModelFiles(Object error) =>
      error is PlatformException && (error.message ?? '').toLowerCase().contains('model files not found');

  /// Translates [text] with the current translator. When ML Kit's model
  /// files turn out to be missing (an install cut short, e.g. by a full
  /// disk: on the test emulator every ar_en file was 0 bytes), deletes the
  /// models of [languages] and downloads them again, as ML Kit's own error
  /// says to, then retries once. Concurrent translations share one repair.
  /// A language is repaired at most once per process, so a repair that
  /// doesn't help can't re-download on every tick; a failed repair has
  /// already deleted the model, so the next translation downloads it
  /// through the usual "not downloaded" path.
  Future<String> _translateRepairingModels(String text, List<String> languages) async {
    final translator = _translator!;
    try {
      return await translator.translateText(text);
    } catch (e) {
      if (!isMissingModelFiles(e)) rethrow;
      final pending = <Future<void>>[];
      final started = <String>[];
      for (final l in languages.toSet()) {
        // English is built into ML Kit: there is no English model to repair.
        if (l == TranslateLanguage.english.bcpCode || _repaired.contains(l)) continue;
        final running = _repairs[l];
        if (running != null) {
          pending.add(running);
          continue;
        }
        started.add(l);
        pending.add(_repairs[l] = _repairModel(l));
      }
      if (pending.isEmpty) rethrow;
      if (started.isNotEmpty) {
        print('Translation: ML Kit model files for $started are missing; deleting and downloading again');
        OverlayService().showToast(deviceAppLocalizations().downloading_language_model_toast);
      }
      await Future.wait(pending);
      return await translator.translateText(text);
    }
  }

  Future<void> _repairModel(String language) async {
    try {
      final modelService = ModelDownloadService();
      await modelService.deleteModel(language);
      await modelService.downloadModelWithFallback(language);
      _repaired.add(language);
    } finally {
      _repairs.remove(language);
    }
  }

  // Generate a unique key for translation tasks
  String _generateTaskKey(String text, String sourceLanguage, String targetLanguage) {
    return '$text|$sourceLanguage|$targetLanguage|${DateTime.now().millisecondsSinceEpoch}';
  }

  // Method to cancel a specific translation task
  Future<void> cancelTranslation(String text, String sourceLanguage, String targetLanguage) async {
    final taskKey = _translations.keys.firstWhere(
      (key) => key.startsWith('$text|$sourceLanguage|$targetLanguage'),
      orElse: () => '',
    );

    if (taskKey.isNotEmpty) {
      final completer = _translationCompleters[taskKey];
      if (completer != null && !completer.isCompleted) {
        print('Translation: Attempting to cancel specific translation task');

        // DO NOT close the translator here to interrupt, as it causes a fatal ML Kit crash if a translation is ongoing.
        // The result will simply be discarded since we complete the completer early.

        // Complete the completer with the original text to signal cancellation
        completer.complete(text);

        // Remove the task from tracking
        _translations.remove(taskKey);
        _translationCompleters.remove(taskKey);
      }
    }
  }

  // Method to cancel all ongoing translations
  Future<void> cancelAllTranslations() async {
    print('Translation: Cancelling all ongoing translations');
    final keys = List<String>.from(_translations.keys);
    for (final key in keys) {
      final completer = _translationCompleters[key];
      if (completer != null && !completer.isCompleted) {
        completer.complete('');
      }
    }
    // DO NOT close the translator here, to prevent ML Kit crash for ongoing translations.
    _translations.clear();
    _translationCompleters.clear();
  }

  // Get current number of ongoing translations
  int get ongoingTranslationsCount => _translations.length;

  // Cleanup method to close resources
  void dispose() {
    cancelAllTranslations();
    _translator?.close();
  }
}
