#!/usr/bin/env bash
# Usage: rereadcheck.sh ru|th|ar
# A source script ML Kit has no recognizer for: each line one of its
# recognizers finds (for Arabic, the downloaded line detector,
# TextLineDetector) is read again by a downloaded line model
# (DownloadedLineRecognizer in lib/services/line_rereader.dart). Restarts the
# session with <lang> -> English, shows the harness's two pages in that
# language and requires English translations of both.
# OCR_MODEL_DIR=<dir with rec.onnx, dict.txt[, det.onnx]> installs the
# model (and the detector) directly instead of letting the app download it.
# Screenshots: $OUT/reread_<lang>_p{0,1}.png
source "$(dirname "$0")/common.sh"
lang=${1:?usage: rereadcheck.sh ru|th|ar}
case $lang in
  ru) model=eslav ;;
  th) model=th ;;
  ar) model=ar ;;
  *) echo "FAIL reread: unknown language $lang"; exit 1 ;;
esac
if [ -n "${OCR_MODEL_DIR:-}" ]; then
  for f in rec.onnx dict.txt; do $A push "$OCR_MODEL_DIR/$f" /data/local/tmp/$f >/dev/null 2>&1; done
  $A shell run-as $PKG sh -c "'mkdir -p files/ocr_models/$model && cp /data/local/tmp/rec.onnx /data/local/tmp/dict.txt files/ocr_models/$model/'"
  if [ -f "$OCR_MODEL_DIR/det.onnx" ]; then
    $A push "$OCR_MODEL_DIR/det.onnx" /data/local/tmp/det.onnx >/dev/null 2>&1
    $A shell run-as $PKG sh -c "'mkdir -p files/ocr_models/det && cp /data/local/tmp/det.onnx files/ocr_models/det/'"
  fi
fi
# `start.sh | tail -1 || exit 1` never exited (a pipe's status is tail's),
# so a session that failed to start was reported as 0/6 words, like an OCR
# failure.
start_out=$(SOURCE_LANG=$lang TARGET_LANG=en SKIP_INSTALL=1 bash "$(dirname "$0")/start.sh" 2>&1)
start_rc=$?
echo "$start_out" | tail -1
if [ $start_rc -ne 0 ]; then
  echo "$start_out" | grep -E '^FAIL' | head -3
  echo "FAIL reread $lang: the session did not start"
  exit 1
fi

page() { # page <n> <keywords...>: shows page n; prints "<found>/<wanted> <boxes> <re-read time>"
  local n=$1; shift
  $A logcat -c
  harness static --es lang "$lang" --ei page "$n"
  local L found=0 shown
  for _ in $(seq 1 30); do  # first time includes downloading the model
    sleep 2
    L=$($A logcat -d)
    shown=$(echo "$L" | grep -c 'onStartCommand show: text')
    [ "$shown" -ge 1 ] && break
  done
  sleep 3
  L=$($A logcat -d)
  $A exec-out screencap -p > "$OUT/reread_${lang}_p$n.png"
  local text
  # The overlay log cuts the text short; the translation log has all of it.
  text=$(echo "$L" | grep 'Translation: Translated text:' | tr 'A-Z' 'a-z')
  for k in "$@"; do echo "$text" | grep -q "$k" && found=$((found + 1)); done
  echo "$found/$# $(echo "$L" | grep -c 'onStartCommand show: text') $(echo "$L" | grep -oE '(found [0-9]* lines in [0-9]*ms, )?re-read [0-9]* lines in [0-9]*ms' | tail -1 | tr ' ' '_')"
}

# The same two pages in each language (MotionTestActivity RU_/TH_/AR_PAGES).
r0=$(page 0 weather market river brother camera window)
r1=$(page 1 train station teacher library dinner recipe)
crashes=$($A logcat -d | grep -c 'FATAL EXCEPTION')
detail="page0 words/boxes: ${r0} page1: ${r1} crashes=$crashes"
ok() { local f=${1%%/*}; [ "$f" -ge 3 ]; }
if ok "$r0" && ok "$r1" && [ "$crashes" -eq 0 ]; then
  echo "PASS reread $lang: $detail"
else
  echo "FAIL reread $lang: $detail"; exit 1
fi
