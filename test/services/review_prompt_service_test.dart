import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:screen_translate/services/review_prompt_service.dart';

void main() {
  late SharedPreferences prefs;
  late DateTime now;
  late ReviewPromptService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ReviewPromptService.resetSessionForTest();
    prefs = await SharedPreferences.getInstance();
    now = DateTime.utc(2026, 10, 5, 12);
    service = ReviewPromptService(prefs, now: () => now);
  });

  /// [n] successes, the first on an earlier day unless [days] is 1.
  Future<void> succeed(int n, {int days = 2}) async {
    for (var i = 0; i < n; i++) {
      await service.recordSuccessfulTranslation();
      if (i < days - 1) now = now.add(const Duration(days: 1));
    }
  }

  void nextAppRun() => ReviewPromptService.resetSessionForTest();

  test('5 successes on 2 days, every 90 days, 3 times at most', () {
    expect(ReviewPromptService.successThreshold, 5);
    expect(ReviewPromptService.successDaysThreshold, 2);
    expect(ReviewPromptService.cooldown, const Duration(days: 90));
    expect(ReviewPromptService.maxPrompts, 3);
  });

  test('first launch: nothing recorded, never prompts', () {
    expect(service.shouldPrompt(), isFalse);
  });

  test('prompts on the 5th success, not the 4th', () async {
    await succeed(4);
    expect(service.shouldPrompt(), isFalse);
    await service.recordSuccessfulTranslation();
    expect(service.shouldPrompt(), isTrue);
  });

  test('any number of successes on the first day is not enough', () async {
    await succeed(20, days: 1);
    expect(service.successDays, 1);
    expect(service.shouldPrompt(), isFalse);
    now = now.add(const Duration(days: 1));
    await service.recordSuccessfulTranslation();
    expect(service.successDays, 2);
    expect(service.shouldPrompt(), isTrue);
  });

  test('counts persist, but each app run needs a success of its own', () async {
    await succeed(5);
    nextAppRun();
    final again = ReviewPromptService(prefs, now: () => now);
    expect(again.successCount, 5);
    expect(again.shouldPrompt(), isFalse, reason: 'cold start, nothing just worked');
    await again.recordSuccessfulTranslation();
    expect(again.shouldPrompt(), isTrue);
  });

  test('legacy permanent error flag from <= 1.2.5 no longer blocks', () async {
    await prefs.setBool(ReviewPromptService.errorFlagKey, true);
    await succeed(5);
    expect(service.shouldPrompt(), isTrue);
  });

  test('an error blocks for the rest of the app run only', () async {
    await succeed(5);
    await service.recordError();
    await service.recordSuccessfulTranslation();
    expect(service.shouldPrompt(), isFalse);
    nextAppRun();
    await service.recordSuccessfulTranslation();
    expect(service.shouldPrompt(), isTrue);
  });

  test('paywall, setup guide or explainer in this run blocks', () async {
    await succeed(5);
    ReviewPromptService.suppressForRun();
    expect(service.shouldPrompt(), isFalse);
  });

  test('at most once per 90 days', () async {
    await succeed(5);
    await service.markPromptShown();
    expect(service.shouldPrompt(), isFalse);
    now = now.add(const Duration(days: 89));
    expect(service.shouldPrompt(), isFalse);
    now = now.add(const Duration(days: 1));
    expect(service.shouldPrompt(), isTrue);
  });

  test('3 prompts in a lifetime, whatever the cooldown', () async {
    await succeed(5);
    for (var i = 0; i < 3; i++) {
      expect(service.shouldPrompt(), isTrue, reason: 'prompt ${i + 1}');
      await service.markPromptShown();
      now = now.add(const Duration(days: 91));
    }
    expect(service.promptCount, 3);
    expect(service.shouldPrompt(), isFalse);
  });

  test('a prompt by an older version counts as one', () async {
    await prefs.setInt(ReviewPromptService.lastPromptAtKey,
        now.subtract(const Duration(days: 200)).millisecondsSinceEpoch);
    expect(service.promptCount, 1);
    await service.markPromptShown();
    expect(service.promptCount, 2);
  });

  group('maybeRequestReview', () {
    Future<void> reachThreshold() => succeed(5);

    test('review API unavailable: no request, silent, not marked as shown', () async {
      await reachThreshold();
      var requested = 0;
      final logs = <String>[];
      final outcome = await service.maybeRequestReview(
        isAvailable: () async => false,
        requestReview: () async => requested++,
        log: logs.add,
      );
      expect(outcome, ReviewPromptOutcome.unavailable);
      expect(requested, 0);
      expect(service.lastPromptAt, isNull);
      expect(logs, hasLength(1), reason: 'logged only');
    });

    test('availability check throwing is treated as unavailable', () async {
      await reachThreshold();
      var requested = 0;
      final outcome = await service.maybeRequestReview(
        isAvailable: () async => throw Exception('no Play Store'),
        requestReview: () async => requested++,
        log: (_) {},
      );
      expect(outcome, ReviewPromptOutcome.unavailable);
      expect(requested, 0);
    });

    test('available: requests once and starts the cooldown', () async {
      await reachThreshold();
      var requested = 0;
      final outcome = await service.maybeRequestReview(
        isAvailable: () async => true,
        requestReview: () async => requested++,
        log: (_) {},
      );
      expect(outcome, ReviewPromptOutcome.requested);
      expect(requested, 1);
      expect(service.lastPromptAt!.millisecondsSinceEpoch, now.millisecondsSinceEpoch);
      expect(
        await service.maybeRequestReview(
          isAvailable: () async => true,
          requestReview: () async => requested++,
          log: (_) {},
        ),
        ReviewPromptOutcome.notDue,
      );
      expect(requested, 1);
    });

    test('a failing request is swallowed and not marked', () async {
      await reachThreshold();
      final outcome = await service.maybeRequestReview(
        isAvailable: () async => true,
        requestReview: () async => throw Exception('play error'),
        log: (_) {},
      );
      expect(outcome, ReviewPromptOutcome.failed);
      expect(service.lastPromptAt, isNull);
      expect(service.promptCount, 0);
      // Not tried again on every resume of the same run.
      expect(service.shouldPrompt(), isFalse);
    });

    test('not due: availability is not even checked', () async {
      var checked = false;
      final outcome = await service.maybeRequestReview(
        isAvailable: () async => checked = true,
        requestReview: () async {},
        log: (_) {},
      );
      expect(outcome, ReviewPromptOutcome.notDue);
      expect(checked, isFalse);
    });
  });
}
