import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Decides whether this launch opens the first-run setup guide.
///
/// New installs get it until they finish or skip it. Anyone who already used
/// the app never does: they are recognised by saved preferences (every
/// earlier version writes some on its first launch) or by the overlay
/// permission being granted, and are marked as done on the spot.
///
/// [shouldShow] therefore has to run before anything else in this launch
/// writes preferences (analytics' first-seen time, the lite quota), or a new
/// install would look like an old one. main() awaits it before runApp.
class OnboardingGate {
  const OnboardingGate._();

  /// 'pending' once the guide was due, 'done' once finished, skipped or not
  /// needed. 'pending' keeps an install that was closed halfway from being
  /// taken for an existing user on its next launch.
  static const prefState = 'onboarding_state';
  static const pending = 'pending';
  static const done = 'done';

  /// Never throws; anything unreadable goes to the home screen as before.
  static Future<bool> shouldShow({
    required Future<bool> Function() overlayGranted,
    Future<SharedPreferences> Function() prefs = SharedPreferences.getInstance,
  }) async {
    try {
      final p = await prefs();
      final state = p.getString(prefState);
      if (state != null) return state == pending;
      final existingUser = p.getKeys().isNotEmpty || await overlayGranted();
      await p.setString(prefState, existingUser ? done : pending);
      return !existingUser;
    } catch (e) {
      debugPrint('Onboarding: state unavailable, skipping: $e');
      return false;
    }
  }

  static Future<void> markDone() async {
    try {
      await (await SharedPreferences.getInstance()).setString(prefState, done);
    } catch (e) {
      debugPrint('Onboarding: could not save completion: $e');
    }
  }
}
