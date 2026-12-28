import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'services/onnx_translation_service.dart';
import 'package:provider/provider.dart';
import 'screens/home_screen.dart';
import 'providers/translation_provider.dart';
import 'services/ocr_service.dart';
import 'services/translation_service.dart';
import 'services/overlay_service.dart';
import 'services/firebase_analytics_service.dart';
import 'services/activation_tracker.dart';
import 'services/accessibility_funnel_reporter.dart';
import 'services/firebase_remote_config_service.dart';
import 'services/startup_tasks.dart';
import 'package:logging/logging.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:screen_translate/l10n/app_localizations.dart';
import 'package:screen_translate/l10n/locale_resolution.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'firebase_options.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'services/review_prompt_service.dart';
import 'services/onboarding_gate.dart';
import 'screens/onboarding_screen.dart';
import 'app_flavor.dart';
import 'lite/lite_gate.dart';

Future<void> main() async {
  Logger.root.level = Level.ALL;
  Logger.root.onRecord.listen((record) {
    print('${record.loggerName}: ${record.level.name}: ${record.time}: ${record.message}');
  });
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(
      ['QuickMT (quickmt-en-th, quickmt-ko-en)'],
      kQuickMtAttributionText,
    );
    yield const LicenseEntryWithLineBreaks(
      ['OPUS-MT (Helsinki-NLP / onnx-community)'],
      kOpusMtAttributionText,
    );
  });
  // paid or lite (a local method call, no network).
  await AppFlavorConfig.resolve();

  // Run the app UI immediately so the user never gets stuck on the splash screen/logo!
  //
  // The one thing it waits for is whether to open the setup guide (local
  // preferences, no network): it has to be decided before the steps below
  // write any preferences. See OnboardingGate.
  final showOnboarding = Platform.isAndroid &&
      await OnboardingGate.shouldShow(
        overlayGranted: OverlayService().checkOverlayPermission,
      ).timeout(const Duration(seconds: 2), onTimeout: () => false);
  runApp(ScreenTranslateApp(showOnboarding: showOnboarding));

  // Lite: daily quota + Play Billing (restores purchases). Independent of
  // Firebase so the limit and Pro work even when Firebase can't start; the
  // limit itself is read from Remote Config whenever it's needed.
  Future(() async {
    try {
      await LiteGate.initForApp();
    } catch (e) {
      print('Lite: billing init failed: $e');
    }
  });

  // Initialize Firebase and other network-dependent background services
  // asynchronously. Each step is isolated, and the steps that report the
  // start of a session come before the slow ones — see runStartupTasks.
  Future(() => runStartupTasks(backgroundStartupTasks()));
}

/// Background startup, in the order it has to happen in.
///
/// Firebase first because everything below talks to it, then crash
/// reporting, then everything that reports this launch to analytics, and
/// only then the steps that can take their time (the previous-run crash
/// check reads prefs; Remote Config fetches over the network).
List<StartupTask> backgroundStartupTasks() => [
      const StartupTask('Firebase', _initFirebase),
      const StartupTask('crash reporting', _initCrashReporting),
      StartupTask(
        'analytics',
        () => FirebaseAnalyticsService().init(),
        timeout: const Duration(seconds: 5),
      ),
      StartupTask(
        'app_opened',
        () => FirebaseAnalyticsService().trackAppOpen(),
        timeout: const Duration(seconds: 5),
      ),
      StartupTask(
        'activation first-seen',
        () => ActivationTracker.instance.recordAppOpen(),
        timeout: const Duration(seconds: 5),
      ),
      if (Platform.isAndroid)
        StartupTask(
          'accessibility funnel',
          () => AccessibilityFunnelReporter.instance.report(),
          timeout: const Duration(seconds: 5),
        ),
      const StartupTask('previous-run crash check', _recordPreviousCrash),
      // Remote Config's own fetch timeout is 20 s, so anything shorter here
      // cuts it off before it can give up on its own. It runs last, where
      // taking that long costs nothing.
      const StartupTask(
        'Remote Config',
        _initRemoteConfig,
        timeout: Duration(seconds: 25),
      ),
    ];

Future<void> _initFirebase() async {
  try {
    // firebase_options.dart is the paid app's config. Lite initializes from
    // its own src/lite/google-services.json; without that file this throws
    // and the lite app runs without Firebase.
    // No .timeout here: StartupTask already wraps every step, and its
    // default is the same 10 s the inline version used.
    await (AppFlavorConfig.isLite
        ? Firebase.initializeApp()
        : Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform));
  } on FirebaseException catch (e) {
    // The Android FlutterFire plugin auto-initializes the default
    // Firebase app from google-services.json via a native
    // ContentProvider before this Dart call ever runs, so this throws
    // "duplicate-app" on every launch — not a real failure, just means
    // the app is already there and usable. Anything else is a real error
    // and should still be reported as a failed step.
    if (e.code != 'duplicate-app') rethrow;
    print('Background Services: Firebase already initialized natively, continuing.');
  }
}

/// Crash reporting — this was previously a total blind spot: the only error
/// signal anywhere in the app was a manually-called trackError() that
/// nothing actually invoked, so native crashes and uncaught Dart exceptions
/// were invisible. Wiring both error channels (Flutter framework errors and
/// everything else, e.g. errors in async callbacks/isolates) is the standard
/// FlutterFire pattern.
Future<void> _initCrashReporting() async {
  await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(true);
  FlutterError.onError = (details) {
    // Undecodable images (bad bytes / unsupported format) are recoverable
    // UI errors, not app crashes; keep them visible as non-fatal.
    if (details.library == 'image resource service') {
      FirebaseCrashlytics.instance.recordFlutterError(details);
      return;
    }
    FirebaseCrashlytics.instance.recordFlutterFatalError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
    return true;
  };
}

/// A crash on the previous run marks this device as having had an error, so
/// the in-app review prompt never asks it.
Future<void> _recordPreviousCrash() async {
  if (await FirebaseCrashlytics.instance.didCrashOnPreviousExecution()) {
    final prefs = await SharedPreferences.getInstance();
    await ReviewPromptService(prefs).recordError();
  }
}

Future<void> _initRemoteConfig() async {
  final remoteConfig = FirebaseRemoteConfigService();
  await remoteConfig.init();
  remoteConfig.logAllValues();
}

class ScreenTranslateApp extends StatelessWidget {
  /// Open the first-run setup guide instead of the home screen.
  final bool showOnboarding;

  const ScreenTranslateApp({super.key, this.showOnboarding = false});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppFlavorConfig.launcherName,
      debugShowCheckedModeBanner: false,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      localeResolutionCallback: resolveAppLocale,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      home: Builder(
        builder: (context) => MultiProvider(
          providers: [
            ChangeNotifierProvider(
              create: (context) => TranslationProvider(
                context,
                OCRService(),
                TranslationService(),
                OverlayService(),
              ),
            ),
          ],
          child: showOnboarding
              ? const OnboardingThenHome(home: HomeScreen())
              : const HomeScreen(),
        ),
      ),
    );
  }
}
