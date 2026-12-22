import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:screen_translate/l10n/app_localizations.dart';
import 'package:screen_translate/main.dart';
import 'package:screen_translate/providers/translation_provider.dart';
import 'package:screen_translate/screens/home_screen.dart';
import 'package:screen_translate/screens/onboarding_screen.dart';
import 'package:screen_translate/screens/translation_settings_screen.dart';
import 'package:screen_translate/services/onboarding_gate.dart';
import 'package:screen_translate/services/overlay_service.dart';
import 'package:screen_translate/services/review_prompt_service.dart';
import 'package:screen_translate/services/translation_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../mocks/fake_services.dart';

class _Overlay extends Fake implements OverlayService {
  bool granted = false;
  int requests = 0;

  @override
  Future<bool> checkOverlayPermission() async => granted;

  @override
  Future<bool> requestOverlayPermission() async {
    requests++;
    return true;
  }
}

void main() {
  late _Overlay overlay;
  late TranslationProvider provider;
  late FakeTranslationService quick;
  late FakeCloudTranslationService cloud;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ReviewPromptService.resetSessionForTest();
    overlay = _Overlay();
  });

  final primary = find.byKey(const Key('onboarding_primary'));
  final skip = find.byKey(const Key('onboarding_skip'));
  Finder primarySays(String text) => find.descendant(of: primary, matching: find.text(text));

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> host(WidgetTester tester, Widget child,
      {Locale locale = const Locale('en'), Size size = const Size(1080, 2400)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    quick = FakeTranslationService();
    cloud = FakeCloudTranslationService();
    provider = TranslationProvider(null, FakeOCRService(), quick as TranslationService,
        FakeOverlayService(),
        onnxTranslationService: FakeOnnxTranslationService(), cloudTranslationService: cloud);
    await tester.pumpWidget(MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ChangeNotifierProvider.value(value: provider, child: child),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2)); // the overlay check's polling
  }

  Future<void> firstRun(WidgetTester tester, {Locale locale = const Locale('en')}) => host(
        tester,
        OnboardingThenHome(home: const Text('HOME'), overlayService: overlay),
        locale: locale,
      );

  Future<void> toModeStep(WidgetTester tester) async {
    await tap(tester, primary); // translate the sample
    await tap(tester, primary); // continue
    await tap(tester, skip); // overlay
    await tap(tester, primary); // capture
    expect(find.text('Choose how to translate'), findsOneWidget);
  }

  Future<String?> state() async =>
      (await SharedPreferences.getInstance()).getString(OnboardingGate.prefState);

  testWidgets('the app opens the guide only when told to', (tester) async {
    await tester.pumpWidget(const ScreenTranslateApp(showOnboarding: true));
    await tester.pump();
    expect(find.byType(OnboardingScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    expect(OnboardingScreen.isOpen, isFalse);
  });

  testWidgets('Cloud agreed to in the real app is still on at the home screen', (tester) async {
    // The app creates its provider lazily, on the guide's first use of it.
    // main() has loaded the preferences by then, which decides the order the
    // provider's own load and the choice below finish in.
    await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ScreenTranslateApp(showOnboarding: true));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await toModeStep(tester);
    await tester.tap(primarySays('Agree and use Cloud'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final home = tester.element(find.byType(HomeScreen));
    // The provider sits above HomeScreen.
    expect(home.read<TranslationProvider>().translationMode, TranslationMode.cloud);
  });

  testWidgets('the sample translates with no permission, engine or network', (tester) async {
    await firstRun(tester);
    expect(find.text(SampleTranslation.japanese[0]), findsOneWidget);
    await tap(tester, primary);
    expect(find.text("Wait! Don't open that door!"), findsOneWidget);
    expect(find.text(SampleTranslation.japanese[0]), findsNothing);
    await tap(tester, find.text('Show original'));
    expect(find.text(SampleTranslation.japanese[0]), findsOneWidget);
    expect([overlay.requests, quick.callCount, cloud.callCount], [0, 0, 0]);
  });

  testWidgets('a Japanese user sees an English sample', (tester) async {
    await firstRun(tester, locale: const Locale('ja'));
    expect(find.text(SampleTranslation.english[0]), findsOneWidget);
    await tap(tester, primary);
    expect(find.text(SampleTranslation.japanese[0]), findsOneWidget);
  });

  testWidgets('skip on the first step goes home and is remembered', (tester) async {
    await firstRun(tester);
    await tap(tester, skip);
    expect(find.text('HOME'), findsOneWidget);
    expect(await state(), OnboardingGate.done);
    expect(provider.translationMode, TranslationMode.onDevice);
  });

  testWidgets('overlay step opens settings and sees the grant on return', (tester) async {
    await firstRun(tester);
    await tap(tester, primary);
    await tap(tester, primary);
    expect(find.text('Not allowed yet'), findsOneWidget);
    expect(find.textContaining('Find Screen Translate in the list'), findsOneWidget);

    await tap(tester, primarySays('Go to Settings'));
    expect(overlay.requests, 1);
    // Back without granting: still there, still skippable.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Not allowed yet'), findsOneWidget);
    expect(skip, findsOneWidget);

    overlay.granted = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Allowed'), findsOneWidget);
    await tap(tester, primarySays('Continue'));
    expect(find.text('Allow screen capture'), findsOneWidget);
  });

  testWidgets('Cloud is only suggested until the user agrees to it', (tester) async {
    await firstRun(tester);
    await toModeStep(tester);
    // The disclosure is in view next to the choice.
    expect(find.textContaining('Cloud sends recognized text to our server (translate.wtao.top), which passes it to Groq'), findsOneWidget);
    expect(provider.translationMode, TranslationMode.onDevice);
    await tap(tester, primarySays('Agree and use Cloud'));
    expect(provider.translationMode, TranslationMode.cloud);
    expect(find.text('HOME'), findsOneWidget);
    expect(await state(), OnboardingGate.done);
  });

  testWidgets('skipping the mode step does not turn Cloud on', (tester) async {
    await firstRun(tester);
    await toModeStep(tester);
    await tap(tester, skip);
    expect(find.text('HOME'), findsOneWidget);
    expect(provider.translationMode, TranslationMode.onDevice);
    expect(await state(), OnboardingGate.done);
  });

  testWidgets('Quick is two taps away', (tester) async {
    await firstRun(tester);
    await toModeStep(tester);
    await tap(tester, find.byKey(const Key('onboarding_mode_onDevice')));
    await tap(tester, primarySays('Use Quick'));
    expect(provider.translationMode, TranslationMode.onDevice);
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('system Back returns to the previous step', (tester) async {
    await firstRun(tester);
    await tap(tester, primary);
    await tap(tester, primary);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Read any app in your language'), findsOneWidget);
  });

  testWidgets('reopened, it keeps the mode in use unless another is picked', (tester) async {
    await host(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => ChangeNotifierProvider.value(
              value: provider,
              child: OnboardingScreen(
                  overlayService: overlay, onDone: () => Navigator.of(context).pop()),
            ),
          )),
          child: const Text('open'),
        ),
      ),
    );
    provider.setTranslationMode(TranslationMode.onnx);
    await tap(tester, find.text('open'));
    expect(OnboardingScreen.isOpen, isTrue);
    await toModeStep(tester);
    await tap(tester, primarySays('Continue'));
    expect(provider.translationMode, TranslationMode.onnx);
    expect(find.text('open'), findsOneWidget);
    expect(OnboardingScreen.isOpen, isFalse);
  });

  testWidgets('Settings can open the guide again', (tester) async {
    // Wide: the test font's square glyphs overflow a language row otherwise.
    await host(tester, const TranslationSettingsScreen(), size: const Size(2100, 2400));
    await tester.scrollUntilVisible(find.byKey(const Key('open_setup_guide')), 200,
        scrollable: find.byType(Scrollable).first);
    await tap(tester, find.byKey(const Key('open_setup_guide')));
    expect(find.byType(OnboardingScreen), findsOneWidget);
  });

  testWidgets('no overflow on a small phone in any language', (tester) async {
    for (final locale in AppLocalizations.supportedLocales) {
      await tester.pumpWidget(const SizedBox());
      SharedPreferences.setMockInitialValues({});
      await host(tester, OnboardingScreen(firstRun: true, onDone: () {}, overlayService: overlay),
          locale: locale);
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      await tester.pumpAndSettle();
      for (final f in [primary, primary, skip, primary]) {
        expect(tester.takeException(), isNull, reason: '$locale');
        await tap(tester, f);
      }
      expect(tester.takeException(), isNull, reason: '$locale mode step');
    }
  });
}
