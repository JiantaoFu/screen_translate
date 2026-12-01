import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:screen_translate/services/line_detector.dart';
import 'package:screen_translate/services/line_rereader.dart';

void main() {
  group('TextLineDetector.inputSize', () {
    test('long side becomes 960, both sides multiples of 32', () {
      expect(TextLineDetector.inputSize(1080, 2400), (448, 960));
      expect(TextLineDetector.inputSize(2400, 1080), (960, 448));
    });

    test('never below 32', () {
      expect(TextLineDetector.inputSize(10, 2000), (32, 960));
    });
  });

  test('inputTensor normalizes gray per channel with ImageNet mean/std', () {
    final image = LumaImage(2, 2, Uint8List.fromList([255, 255, 255, 255]));
    final t = TextLineDetector.inputTensor(image, 2, 2);
    expect(t.length, 12);
    expect(t[0], closeTo((1 - 0.485) / 0.229, 1e-5));
    expect(t[4], closeTo((1 - 0.456) / 0.224, 1e-5));
    expect(t[8], closeTo((1 - 0.406) / 0.225, 1e-5));
  });

  group('TextLineDetector.boxesFromProbMap', () {
    Float32List map(int w, int h, List<(int, int, int, int, double)> blobs) {
      final m = Float32List(w * h);
      for (final (l, t, r, b, v) in blobs) {
        for (var y = t; y < b; y++) {
          for (var x = l; x < r; x++) {
            m[y * w + x] = v;
          }
        }
      }
      return m;
    }

    test('one box per region, grown by the unclip distance, top to bottom', () {
      final boxes = TextLineDetector.boxesFromProbMap(
          map(100, 60, [(10, 40, 90, 50, 0.9), (10, 10, 50, 20, 0.9)]), 100, 60);
      expect(boxes.length, 2);
      // 40 x 10 region: d = 40 * 10 * 1.5 / (2 * 50) = 6.
      expect(boxes[0], const Rect.fromLTRB(4, 4, 56, 26));
      // 80 x 10 region: d = 80 * 10 * 1.5 / (2 * 90) = 6.67.
      expect(boxes[1].left, closeTo(10 - 6.667, 1e-3));
      expect(boxes[1].bottom, closeTo(50 + 6.667, 1e-3));
    });

    test('drops faint regions and specks', () {
      final boxes = TextLineDetector.boxesFromProbMap(
          map(100, 60, [(10, 10, 50, 20, 0.5), (70, 40, 72, 42, 0.9)]), 100, 60);
      expect(boxes, isEmpty);
    });

    test('regions touching only at a corner stay apart', () {
      final boxes = TextLineDetector.boxesFromProbMap(
          map(40, 40, [(0, 0, 10, 10, 0.9), (10, 10, 20, 20, 0.9)]), 40, 40);
      expect(boxes.length, 2);
    });
  });
}
