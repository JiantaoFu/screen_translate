import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:screen_translate/services/line_rereader.dart';
import 'package:screen_translate/services/ocr_service.dart';

void main() {
  group('DownloadedLineRecognizer.forLanguage', () {
    test('East Slavic languages share one model', () {
      final ru = DownloadedLineRecognizer.forLanguage('ru')!;
      expect(ru.model.key, 'eslav');
      expect(DownloadedLineRecognizer.forLanguage('uk')!.model, same(ru.model));
      expect(DownloadedLineRecognizer.forLanguage('be')!.model, same(ru.model));
    });

    test('Thai has its own model', () {
      expect(DownloadedLineRecognizer.forLanguage('th')!.model.key, 'th');
    });

    test('Arabic and Persian share the right-to-left model, which finds its own lines', () {
      final ar = DownloadedLineRecognizer.forLanguage('ar')!;
      final fa = DownloadedLineRecognizer.forLanguage('fa')!;
      expect(ar.model, same(fa.model));
      expect(ar.model.rtl, isTrue);
      expect(ar.model.detectsLines, isTrue);
      expect((ar.language, fa.language), ('ar', 'fa'));
      expect(DownloadedLineRecognizer.forLanguage('th')!.model.detectsLines, isFalse);
    });

    test('Urdu is not offered: the Arabic model reads it poorly', () {
      expect(DownloadedLineRecognizer.forLanguage('ur'), isNull);
    });

    test('scripts ML Kit reads need none', () {
      for (final code in ['en', 'ja', 'zh', 'ko', 'hi', 'de']) {
        expect(DownloadedLineRecognizer.forLanguage(code), isNull, reason: code);
      }
    });

    test('each language belongs to one model', () {
      final all = [for (final m in DownloadedLineRecognizer.models) ...m.languages];
      expect(all.toSet().length, all.length);
    });
  });

  test('Thai lines are found by the Devanagari recognizer, not Latin', () {
    // Latin missed 10 of 24 Thai lines on the emulator; Devanagari 2.
    expect(OCRService().getScriptForLanguage('th'), TextRecognitionScript.devanagiri);
    expect(OCRService().getScriptForLanguage('ru'), TextRecognitionScript.latin);
  });

  group('DownloadedLineRecognizer.ctcDecode', () {
    const dict = ['П', 'р', 'и', 'в', 'е', 'т', '!'];

    test('collapses repeats, drops blanks, maps the id after the dictionary to a space', () {
      // П П _ р и в в е т ␠ !   (ids: 1-based; 0 blank; 8 space)
      final ids = [1, 1, 0, 2, 3, 4, 4, 5, 6, 8, 7];
      expect(DownloadedLineRecognizer.ctcDecode(ids, dict), 'Привет !');
    });

    test('a blank between equal ids keeps both letters', () {
      expect(DownloadedLineRecognizer.ctcDecode([4, 0, 4], dict), 'вв');
    });

    test('ids outside the dictionary are ignored and spaces trimmed', () {
      expect(DownloadedLineRecognizer.ctcDecode([8, 1, 99, 8], dict), 'П');
    });
  });

  group('DownloadedLineRecognizer.cropLine', () {
    test('scales the line, with a margin, to 48 px high', () {
      final image = LumaImage(400, 200, Uint8List(400 * 200));
      final crop = DownloadedLineRecognizer.cropLine(image, const Rect.fromLTWH(100, 80, 200, 24));
      expect(crop.height, 48);
      // 212 x 32 after the margins (rows 76..108), scaled to 48 high.
      expect(crop.width, (212 * 48 / 32).round());
      expect(crop.luma.length, crop.width * 48);
    });

    test('keeps dark text dark and the background light', () {
      final w = 300, h = 100;
      final luma = Uint8List(w * h)..fillRange(0, w * h, 240);
      for (var y = 40; y < 60; y++) {
        for (var x = 100; x < 120; x++) {
          luma[y * w + x] = 10;
        }
      }
      final crop = DownloadedLineRecognizer.cropLine(
          LumaImage(w, h, luma), const Rect.fromLTWH(90, 40, 120, 20));
      final values = crop.luma.toList()..sort();
      expect(values.first, lessThan(40));
      expect(values.last, greaterThan(220));
    });

    test('without the margin, crops exactly the box (detector boxes have their own)', () {
      final image = LumaImage(400, 200, Uint8List(400 * 200));
      final crop = DownloadedLineRecognizer.cropLine(image, const Rect.fromLTWH(100, 80, 200, 24), margin: false);
      expect(crop.width, (200 * 48 / 24).round());
    });

    test('a line at the image edge stays inside it', () {
      final image = LumaImage(50, 30, Uint8List(50 * 30));
      final crop = DownloadedLineRecognizer.cropLine(image, const Rect.fromLTWH(0, 0, 50, 30));
      expect(crop.height, 48);
    });
  });

  group('DownloadedLineRecognizer.visualToLogical', () {
    test('reverses a right-to-left line read left to right', () {
      // "مرحبا" as read on screen, left to right.
      expect(DownloadedLineRecognizer.visualToLogical('ابحرم'), 'مرحبا');
    });

    test('keeps numbers and Latin words in their own order', () {
      // On screen: "45 :ةقاطلا / 120 :ةحصلا" read left to right.
      expect(DownloadedLineRecognizer.visualToLogical('45 :ةقاطلا / 120 :ةحصلا'), 'الصحة: 120 / الطاقة: 45');
      expect(DownloadedLineRecognizer.visualToLogical('LINE ربع'), 'عبر LINE');
      expect(DownloadedLineRecognizer.visualToLogical('2.5 رادصإ'), 'إصدار 2.5');
    });
  });

  group('DownloadedLineRecognizer.normalize', () {
    test('Arabic uses kaf, not the Persian keheh', () {
      expect(DownloadedLineRecognizer.normalize('\u06A9يف', 'ar'), '\u0643يف');
    });

    test('Persian uses keheh and Farsi yeh', () {
      expect(DownloadedLineRecognizer.normalize('\u0643تاب خيلى', 'fa'), '\u06A9تاب خ\u06CCل\u06CC');
    });

    test('other languages are left alone', () {
      expect(DownloadedLineRecognizer.normalize('\u0643', 'ru'), '\u0643');
    });
  });

  test('batchTensor normalizes to [-1, 1] in three channels and pads with 0', () {
    final a = LumaImage(2, 48, Uint8List(2 * 48)..fillRange(0, 96, 255));
    final t = DownloadedLineRecognizer.batchTensor([a], 3);
    const plane = 48 * 3;
    expect(t.length, 3 * plane);
    expect(t[0], closeTo(1.0, 1e-6));
    expect(t[plane], closeTo(1.0, 1e-6));
    expect(t[2 * plane + 1], closeTo(1.0, 1e-6));
    expect(t[2], 0.0); // column 2 is padding
  });

  test('OCRService.lumaOf weighs channels like Rec. 601', () {
    final image = img.Image(width: 2, height: 1);
    image.setPixelRgb(0, 0, 255, 255, 255);
    image.setPixelRgb(1, 0, 0, 255, 0);
    final luma = OCRService.lumaOf(image);
    expect(luma.luma, [255, 150]);
  });
}
