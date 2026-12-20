import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_translate/services/model_download_service.dart';
import 'package:screen_translate/services/translation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a failed quick translation does not return the source as a result',
      () async {
    final service = TranslationService();

    await expectLater(
      service.translateText(
        text: 'Source text',
        sourceLanguage: 'unsupported',
        targetLanguage: 'en',
      ),
      throwsArgumentError,
    );
  });

  test('an ML Kit failure propagates and the next attempt can succeed',
      () async {
    const channel = MethodChannel('google_mlkit_on_device_translator');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var attempts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'nlp#manageLanguageModelModels':
          return true;
        case 'nlp#startLanguageTranslator':
          if (++attempts == 1) throw PlatformException(code: 'mlkit_failure');
          return 'Tokyo';
        default:
          throw MissingPluginException(call.method);
      }
    });
    final service = TranslationService();
    Future<String> translate() => service.translateText(
          text: 'Tokyo',
          sourceLanguage: 'en',
          targetLanguage: 'id',
        );

    await expectLater(
      translate(),
      throwsA(isA<PlatformException>()
          .having((error) => error.code, 'code', 'mlkit_failure')),
    );
    expect(await translate(), 'Tokyo');
  });

  group('ML Kit model with missing files', () {
    const channel = MethodChannel('google_mlkit_on_device_translator');
    const overlay = MethodChannel('com.lomoware.screen_translate/overlay');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<String> toasts;
    // What ML Kit threw on the emulator, where every ar_en file was 0 bytes
    // while isModelDownloaded('ar') still returned true.
    final missingFiles = PlatformException(
      code: 'error translating',
      message: 'com.google.mlkit.common.MlKitException: Translation model '
          'files not found. Make sure to call downloadModelIfNeeded and if '
          'that fails, delete the models and retry.',
    );
    late List<String> modelTasks;
    late bool filesPresent;
    late int translateCalls;
    late Future<QuickDownloadReading?> Function(String) originalProbe;

    setUp(() {
      TranslationService.resetModelRepairs();
      modelTasks = [];
      filesPresent = false;
      translateCalls = 0;
      toasts = [];
      messenger.setMockMethodCallHandler(overlay, (call) async {
        if (call.method == 'showToast') toasts.add('${(call.arguments as Map)['text']}');
        return null;
      });
      originalProbe = ModelDownloadService.quickProgressProbe;
      ModelDownloadService.quickProgressProbe = (_) async => null;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'nlp#manageLanguageModelModels':
            final args = call.arguments as Map;
            final task = args['task'] as String;
            if (task == 'check') return true; // ML Kit: "downloaded"
            modelTasks.add('$task ${args['model']}');
            if (task == 'download') filesPresent = true;
            return 'success';
          case 'nlp#startLanguageTranslator':
            translateCalls++;
            await Future<void>.delayed(Duration.zero);
            if (!filesPresent) throw missingFiles;
            return 'The weather is nice today';
          case 'nlp#closeLanguageTranslator':
            return null;
          default:
            throw MissingPluginException(call.method);
        }
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(overlay, null);
      ModelDownloadService.quickProgressProbe = originalProbe;
      TranslationService.resetModelRepairs();
    });

    Future<String> translate(TranslationService service) =>
        service.translateText(
          text: 'الطقس جميل اليوم',
          sourceLanguage: 'ar',
          targetLanguage: 'en',
        );

    test('recognizes ML Kit\'s error and nothing else', () {
      expect(TranslationService.isMissingModelFiles(missingFiles), isTrue);
      expect(
          TranslationService.isMissingModelFiles(
              PlatformException(code: 'mlkit_failure')),
          isFalse);
      expect(TranslationService.isMissingModelFiles(StateError('x')), isFalse);
    });

    test('deletes and downloads the model again, then translates', () async {
      expect(await translate(TranslationService()), 'The weather is nice today');
      // English is built in: only the Arabic model is repaired.
      expect(modelTasks, ['delete ar', 'download ar']);
      expect(translateCalls, 2);
      expect(toasts, hasLength(1), reason: 'tells the user a model is downloading');
    });

    test('concurrent translations share one repair', () async {
      final service = TranslationService();
      final results = await Future.wait([
        translate(service),
        service.translateText(
            text: 'السوق القديم', sourceLanguage: 'ar', targetLanguage: 'en'),
      ]);
      expect(results, everyElement('The weather is nice today'));
      expect(modelTasks, ['delete ar', 'download ar']);
    });

    test('repairs a language once per process; later failures propagate',
        () async {
      final service = TranslationService();
      expect(await translate(service), 'The weather is nice today');
      filesPresent = false; // the repair did not help
      await expectLater(
          translate(service),
          throwsA(predicate(TranslationService.isMissingModelFiles,
              'ML Kit\'s missing model files error')));
      expect(modelTasks, ['delete ar', 'download ar']);
    });

    test('other ML Kit failures are not treated as missing files', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'nlp#manageLanguageModelModels') {
          final args = call.arguments as Map;
          if (args['task'] != 'check') modelTasks.add('${args['task']}');
          return true;
        }
        if (call.method == 'nlp#startLanguageTranslator') {
          throw PlatformException(code: 'mlkit_failure');
        }
        return null;
      });
      await expectLater(translate(TranslationService()),
          throwsA(isA<PlatformException>()));
      expect(modelTasks, isEmpty);
    });
  });
}
