import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'line_rereader.dart';

/// Finds text lines in any script: PaddleOCR's PP-OCRv5 mobile text
/// detector (DBNet, Apache-2.0), converted to ONNX. Downloaded on demand
/// (about 5 MB).
///
/// For scripts where no ML Kit recognizer finds the lines reliably: on
/// Arabic the best of them (Devanagari) found 16 of 23 lines on the
/// emulator, many only in part; this finds all 23, each whole.
class TextLineDetector {
  TextLineDetector._();
  static final TextLineDetector instance = TextLineDetector._();

  static const _files = ['det.onnx'];
  static const _url = '${DownloadedLineRecognizer.baseUrl}/ocr-det';

  /// The image is scaled so its long side is this (PaddleOCR's default).
  static const int longSide = 960;

  OrtSession? _session;
  Future<void>? _download;
  Future<void>? _loading;

  Future<Directory> _dir() async {
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, 'ocr_models', 'det'));
  }

  Future<bool> isDownloaded() async => modelFilesExist(await _dir(), _files);

  /// Downloads the model if needed; concurrent callers share one download.
  Future<void> ensureDownloaded() {
    return _download ??= () async {
      try {
        await downloadModelFiles(await _dir(), _url, _files);
      } catch (e) {
        _download = null; // let a later call retry
        rethrow;
      }
    }();
  }

  Future<void> _load() {
    return _loading ??= () async {
      try {
        final dir = await _dir();
        _session = await OnnxRuntime().createSession(
          p.join(dir.path, 'det.onnx'),
          options: OrtSessionOptions(providers: [OrtProvider.XNNPACK, OrtProvider.CPU]),
        );
      } catch (e) {
        _loading = null;
        rethrow;
      }
    }();
  }

  /// The text lines in [image], top to bottom, in its pixel coordinates.
  Future<List<Rect>> detect(LumaImage image) async {
    await _load();
    final session = _session!;
    final (w, h) = inputSize(image.width, image.height);
    final tensor = await OrtValue.fromList(inputTensor(image, w, h), [1, 3, h, w]);
    Map<String, OrtValue>? result;
    try {
      result = await session.run({session.inputNames.first: tensor});
      final prob = Float32List.fromList(
          [for (final v in await result.values.first.asFlattenedList()) (v as num).toDouble()]);
      final sx = image.width / w, sy = image.height / h;
      return [
        for (final r in boxesFromProbMap(prob, w, h))
          Rect.fromLTRB(max(0, r.left * sx), max(0, r.top * sy), min(image.width.toDouble(), r.right * sx),
              min(image.height.toDouble(), r.bottom * sy)),
      ];
    } finally {
      await tensor.dispose();
      for (final v in result?.values ?? const <OrtValue>[]) {
        await v.dispose();
      }
    }
  }

  /// The model's input size for a [width] x [height] image: long side
  /// [longSide], both sides multiples of 32.
  @visibleForTesting
  static (int, int) inputSize(int width, int height) {
    final s = longSide / max(width, height);
    int side(int v) => max(32, (v * s / 32).round() * 32);
    return (side(width), side(height));
  }

  static const _mean = [0.485, 0.456, 0.406];
  static const _std = [0.229, 0.224, 0.225];

  /// [image] scaled to [w] x [h] as [1, 3, h, w] floats, normalized per
  /// channel as in training (ImageNet mean/std); gray in all three.
  @visibleForTesting
  static Float32List inputTensor(LumaImage image, int w, int h) {
    final plane = w * h;
    final data = Float32List(3 * plane);
    final sx = image.width / w, sy = image.height / h;
    for (var y = 0; y < h; y++) {
      final fy = ((y + 0.5) * sy - 0.5).clamp(0.0, image.height - 1.0);
      final y0 = fy.floor(), y1 = min(y0 + 1, image.height - 1);
      final wy = fy - y0;
      for (var x = 0; x < w; x++) {
        final fx = ((x + 0.5) * sx - 0.5).clamp(0.0, image.width - 1.0);
        final x0 = fx.floor(), x1 = min(x0 + 1, image.width - 1);
        final wx = fx - x0;
        final l = image.luma;
        final top = l[y0 * image.width + x0] + (l[y0 * image.width + x1] - l[y0 * image.width + x0]) * wx;
        final bot = l[y1 * image.width + x0] + (l[y1 * image.width + x1] - l[y1 * image.width + x0]) * wx;
        final v = (top + (bot - top) * wy) / 255.0;
        final o = y * w + x;
        for (var c = 0; c < 3; c++) {
          data[c * plane + o] = (v - _mean[c]) / _std[c];
        }
      }
    }
    return data;
  }

  /// DBNet post-processing, simplified for screens (text is upright, so
  /// boxes stay axis-aligned): pixels above [thresh], 4-connected regions,
  /// each kept when its mean probability reaches [boxThresh], then grown
  /// by DBNet's "unclip" distance (area * [unclip] / perimeter), since the
  /// model is trained to mark a shrunken core of each line. In map
  /// coordinates, top to bottom.
  @visibleForTesting
  static List<Rect> boxesFromProbMap(Float32List prob, int w, int h,
      {double thresh = 0.3, double boxThresh = 0.6, double unclip = 1.5}) {
    final label = Int32List(w * h);
    final stack = <int>[];
    final boxes = <Rect>[];
    var next = 0;
    for (var start = 0; start < w * h; start++) {
      if (label[start] != 0 || prob[start] <= thresh) continue;
      next++;
      label[start] = next;
      stack.add(start);
      var minX = w, minY = h, maxX = -1, maxY = -1;
      var sum = 0.0;
      var count = 0;
      while (stack.isNotEmpty) {
        final i = stack.removeLast();
        final x = i % w, y = i ~/ w;
        sum += prob[i];
        count++;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        void visit(int j) {
          if (label[j] == 0 && prob[j] > thresh) {
            label[j] = next;
            stack.add(j);
          }
        }

        if (x > 0) visit(i - 1);
        if (x < w - 1) visit(i + 1);
        if (y > 0) visit(i - w);
        if (y < h - 1) visit(i + w);
      }
      final bw = maxX + 1 - minX, bh = maxY + 1 - minY;
      if (bw < 3 || bh < 3 || sum / count < boxThresh) continue;
      final d = bw * bh * unclip / (2 * (bw + bh));
      boxes.add(Rect.fromLTRB(minX - d, minY - d, maxX + 1 + d, maxY + 1 + d));
    }
    boxes.sort((a, b) => a.top != b.top ? a.top.compareTo(b.top) : a.left.compareTo(b.left));
    return boxes;
  }
}
