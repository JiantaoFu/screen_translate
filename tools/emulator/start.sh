#!/usr/bin/env bash
# Installs the x86_64 debug APK (SKIP_INSTALL=1 to reuse the installed one),
# grants overlay/accessibility without the settings UIs, and starts a live
# translation session through the screen-capture consent dialog.
# CAPTURE=app shares one app (the harness in the other flavor's install)
# instead of the entire screen; see common.sh.
# Taps are for the 1080x2400 Medium_Phone AVD.
source "$(dirname "$0")/common.sh"
install_apk() { # install_apk <apk>
  [ -f "$1" ] || { echo "FAIL start: $1 missing (see tools/emulator/README.md)"; exit 1; }
  if ! install_output=$($A install -r "$1" 2>&1); then
    printf '%s\n' "$install_output"
    echo "FAIL start: APK installation failed; refusing to test an older install"
    exit 1
  fi
  printf '%s\n' "$install_output" | tail -1
}
if [ "$SKIP_INSTALL" != 1 ]; then
  install_apk "$APK"
  [ "$CAPTURE" = app ] && install_apk "$HARNESS_APK"
fi
$A shell appops set $PKG SYSTEM_ALERT_WINDOW allow
$A shell settings put secure enabled_accessibility_services "$PKG/com.lomoware.screen_translate.ScrollDetectionAccessibilityService"
$A shell settings put secure accessibility_enabled 1
$A shell settings put system accelerometer_rotation 0
$A shell settings put system user_rotation 0
$A shell am force-stop $PKG
# The harness text is English. Only text in the source language's script is
# translated, so pin the pair (and Quick mode) instead of using whatever the
# app last saved.
# SOURCE_LANG/TARGET_LANG override it (cyrcheck.sh: Russian to English).
$PY "$ROOT/tools/emulator/set_prefs.py" "$SERIAL" sourceLanguage=${SOURCE_LANG:-en} \
  targetLanguage=${TARGET_LANG:-zh} translationMode=onDevice >/dev/null
if [ "$CAPTURE" = app ]; then
  # The app to share must be in recents before the dialog opens.
  $A shell am force-stop $HARNESS_PKG
  harness static
  sleep 5
fi
$A shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 14
$A logcat -c
# By text: lite adds a free-allowance row and an Unlock Pro button to the
# home screen, which moves this button. The fixed tap this replaced was
# tuned to paid and in lite landed on Translate Image, opening the photo
# picker.
# Polled for up to 45s on top of the sleep above: a cold start of the debug
# build (Flutter in JIT mode) took 32-40s on an emulator that had slowed
# down (swapping heavily; 5s after a restart), past the old 24s, and the
# run then failed before any capture.
$PY "$ROOT/tools/emulator/tap_text.py" "$SERIAL" 'Translate Screen' --timeout 45 || {
  echo "FAIL start: Translate Screen button not found"
  exit 1
}
sleep 3
# On a fresh install Start now explains why the app needs the screen
# before Android's consent dialog. Optional: a reused install (or one
# that already granted once) goes straight to the system dialog. Tapped
# by text, because this one is our own layout and would drift.
$PY "$ROOT/tools/emulator/tap_text.py" "$SERIAL" 'Grant Permission' --optional --timeout 6
sleep 2
# Pick full-screen capture, by text. The system dialog's height moves with
# the app name - "Share your screen with Screen Translator Lite?" wraps to
# two lines where the paid name does not - so the old fixed taps selected
# the mode correctly for paid only. In lite they left it on "Share one app"
# pointed at nothing, and capture then ran with a VirtualDisplay nothing
# ever rendered into: every check failed with "No frame available in queue"
# and no crash, which looks exactly like a broken pipeline.
# Android 14+ defaults to "Share one app"; if a device defaults to the whole
# screen there is no dropdown to open, so that tap decides whether to select.
if [ "$CAPTURE" = app ]; then
  # Keep the default. "Next" leads to "Choose app to share"; a device
  # without single-app sharing labels the button "Share screen" instead.
  $PY "$ROOT/tools/emulator/tap_text.py" "$SERIAL" 'Next' --timeout 8 || {
    echo "FAIL start: no single-app capture on this device (Android 14+ needed)"
    exit 1
  }
  sleep 3
  $PY "$ROOT/tools/emulator/tap_text.py" "$SERIAL" "$HARNESS_LABEL" --timeout 8 || {
    echo "FAIL start: '$HARNESS_LABEL' not offered in Choose app to share"
    exit 1
  }
elif $PY "$ROOT/tools/emulator/tap_text.py" "$SERIAL" 'Share one app' --timeout 6 >/dev/null 2>&1; then
  sleep 1.5
  $PY "$ROOT/tools/emulator/tap_text.py" "$SERIAL" 'Share entire screen' --timeout 6 || {
    echo "FAIL start: could not select full-screen capture"
    exit 1
  }
  sleep 1.5
fi
# The confirm button is labelled for what it does next: "Share screen" for
# the whole screen, "Next" for one app (it leads to the app picker). Same
# position either way, which is why the old coordinate tap hid the
# difference.
if [ "$CAPTURE" = app ]; then
  : # picking the app above already confirmed
elif ! $PY "$ROOT/tools/emulator/tap_text.py" "$SERIAL" 'Share screen' --timeout 8 >/dev/null 2>&1; then
  $PY "$ROOT/tools/emulator/tap_text.py" "$SERIAL" 'Next' --timeout 4 || {
    echo "FAIL start: could not confirm the capture dialog"
    exit 1
  }
fi
# Polled (up to 20s), not one look after a fixed 4s: on a slow emulator the
# service came up after the look and a running session was reported failed.
started=0
for _ in $(seq 1 10); do
  sleep 2
  $A logcat -d | grep -q 'Service started, reset stopped flag' && { started=1; break; }
done
if [ $started -eq 1 ]; then
  app_pid > "$OUT/pid"
  shared="entire screen"; [ "$CAPTURE" = app ] && shared="one app: $HARNESS_LABEL"
  echo "PASS start: live translation running, sharing $shared (pid $(cat "$OUT/pid"))"
else
  echo "FAIL start: capture service did not start"; exit 1
fi
