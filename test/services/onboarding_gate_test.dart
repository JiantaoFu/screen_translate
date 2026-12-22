import 'package:flutter_test/flutter_test.dart';
import 'package:screen_translate/services/onboarding_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<bool> launch({bool overlay = false}) =>
      OnboardingGate.shouldShow(overlayGranted: () async => overlay);

  test('a new install gets the guide until it is done, then never again', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await launch(), isTrue);

    // Closed halfway: by now the launch has written other preferences and
    // the permission may be on, which must not pass for an existing user.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('activation_first_seen_ms', 1);
    expect(await launch(overlay: true), isTrue);

    await OnboardingGate.markDone();
    expect(await launch(), isFalse);
  });

  test('an updating user is not sent through it, now or later', () async {
    SharedPreferences.setMockInitialValues({'activation_first_seen_ms': 1});
    expect(await launch(), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(OnboardingGate.prefState), OnboardingGate.done);
    expect(await launch(), isFalse);
  });

  test('overlay permission already granted means an existing user', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await launch(overlay: true), isFalse);
  });

  test('unreadable state goes to the home screen', () async {
    expect(
      await OnboardingGate.shouldShow(
        overlayGranted: () async => false,
        prefs: () => Future.error(StateError('no prefs')),
      ),
      isFalse,
    );
  });
}
