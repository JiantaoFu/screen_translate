import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
