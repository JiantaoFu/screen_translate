import 'package:screen_translate/services/onnx_crash_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_translate/services/cloud_translation_service.dart';
import 'package:screen_translate/services/llm_translation_service.dart';
import 'package:screen_translate/services/ocr_service.dart';
import 'package:screen_translate/services/onnx_translation_service.dart';
import 'package:screen_translate/services/overlay_service.dart';
import 'package:screen_translate/services/translation_service.dart';

// Hand-written fakes (no build_runner): only the members the provider
// actually touches in these tests are implemented; anything else throws
// UnimplementedError from Fake, which surfaces unexpected calls.

class FakeTranslationService extends Fake implements TranslationService {
  int callCount = 0;

  @override
  Future<String> translateText({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
  }) async {
    callCount++;
    return 'ML Kit translated: $text';
  }
}

class FakeOnnxTranslationService extends Fake implements OnnxTranslationService {
  int callCount = 0;
  bool shouldThrowNotReady = false;
  bool shouldThrowUnsupported = false;
  Object? throwError;
  final OnnxCrashGuard guard = OnnxCrashGuard();

  @override
  OnnxCrashGuard get crashGuard => guard;

  @override
  void Function(String reason)? onSkipped;

  @override
  Future<String> translateText({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
  }) async {
    callCount++;
    if (shouldThrowNotReady) {
      throw const OnnxModelNotReadyException('opus-mt-en-zh');
    }
    if (shouldThrowUnsupported) {
      throw UnsupportedError('Not supported');
    }
    if (throwError != null) throw throwError!;
    return 'ONNX translated: $text';
  }

  @override
  Future<void> dispose() async {}
}

class FakeLLMTranslationService extends Fake implements LLMTranslationService {
  @override
  void dispose() {}
}

class FakeOCRService extends Fake implements OCRService {
  @override
  void dispose() {}
}

class FakeOverlayService extends Fake implements OverlayService {}


class FakeCloudTranslationService extends Fake
    implements CloudTranslationService {
  int callCount = 0;
  int cancelCount = 0;
  Object? throwError;

  /// Indices that fail (simulating a partial cloud result); the rest are
  /// emitted as streamed updates before the error is thrown.
  Set<int> failingIndices = {};
  List<String> lastTexts = [];

  @override
  Stream<CloudTranslationUpdate> translateBatchStream({
    required List<String> texts,
    required String sourceLanguage,
    required String targetLanguage,
  }) async* {
    callCount++;
    lastTexts = texts;
    if (throwError != null) throw throwError!;
    for (var i = 0; i < texts.length; i++) {
      if (failingIndices.contains(i)) continue;
      yield CloudTranslationUpdate(
          index: i, translation: 'Cloud translated: ${texts[i]}');
    }
    if (failingIndices.isNotEmpty) {
      throw const CloudTranslationException(
        CloudTranslationFailureKind.partial,
        'partial failure',
      );
    }
  }

  @override
  Future<String> translateText({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
  }) async {
    callCount++;
    lastTexts = [text];
    if (throwError != null) throw throwError!;
    return 'Cloud translated: $text';
  }

  @override
  void cancelAll() => cancelCount++;

  @override
  void dispose() {}
}
