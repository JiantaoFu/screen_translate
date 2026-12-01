import 'dart:typed_data';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:logging/logging.dart';
import '../models/ocr_result.dart';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import '../utils/color_utils.dart';
import 'dart:async';
import 'dart:io';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'firebase_remote_config_service.dart';
import 'line_rereader.dart';

extension ColorAdaptation on Color {
  // Determine if a color is considered "light"
  bool isLight() {
    // Consider a color dark if its luminance is below 0.3
    return computeLuminance() >= 0.3;
  }

  // Create a contrasting color for text overlay
  Color getContrastColor() {
    return isLight() ? Colors.black.withOpacity(0.7) : Colors.white.withOpacity(0.7);
  }

  String toLoggableString() {
    return '#${red.toRadixString(16).padLeft(2, '0')}${green.toRadixString(16).padLeft(2, '0')}${blue.toRadixString(16).padLeft(2, '0')}';
  }
}

class OCRService {
  TextRecognizer? _textRecognizer;
  TextRecognitionScript? _currentScript;
  final Logger _logger = Logger('OCRService');

  static const double overlapThreshold = 0.1;
  static const double PADDING = 5.0;

  /// Whether two locally-sampled background colors are close enough to
  /// plausibly be the same bubble/container. Tolerant enough to absorb
  /// anti-aliasing and stray glyph-pixel contamination in the sample, but
  /// tight enough to separate genuinely different backgrounds (e.g. a chat
  /// screen's alternating message-bubble colors).
  bool _colorsSimilar(Color? a, Color? b, {double threshold = 35}) {
    if (a == null || b == null) return true;
    final dr = a.red - b.red;
    final dg = a.green - b.green;
    final db = a.blue - b.blue;
    return sqrt((dr * dr + dg * dg + db * db).toDouble()) < threshold;
  }

  TextRecognitionScript getScriptForLanguage(String languageCode) {
    switch (languageCode) {
      case 'zh':
        return TextRecognitionScript.chinese;
      case 'hi':
      case 'mr':
        return TextRecognitionScript.devanagiri;
      // ML Kit has no Thai recognizer. Its Devanagari one finds Thai lines
      // best (22 of 24 on the emulator; Latin 14, Korean 19), and
      // DownloadedLineRecognizer reads them.
      case 'th':
        return TextRecognitionScript.devanagiri;
      case 'ja':
        return TextRecognitionScript.japanese;
      case 'ko':
        return TextRecognitionScript.korean;
      default:
        return TextRecognitionScript.latin;
    }
  }

  TextRecognizer getTextRecognizer(TextRecognitionScript script) {
    // Reuse existing recognizer if script matches
    if (_textRecognizer != null && _currentScript == script) {
      return _textRecognizer!;
    }

    // Close and create new if different
    _textRecognizer?.close();
    _currentScript = script;
    _textRecognizer = TextRecognizer(script: script);
    return _textRecognizer!;
  }

  /// Iteratively merges spatially-close OCR blocks into paragraphs. Shared
  /// by processImage() (live screen capture) and processFile() (static
  /// image translation) — previously duplicated in both, which is exactly
  /// how a threshold tweak meant for both paths could end up applied to
  /// only one.
  /// A block's text with vertical CJK columns in reading order.
  ///
  /// ML Kit sometimes returns a whole vertical speech bubble as one block
  /// whose lines (columns) are ordered left to right, but vertical Japanese
  /// and Chinese read right to left, so the sentence reached the translator
  /// backwards ("壊している / ロボットが街を / たすけて" → "It is destroyed.
  /// Take the robot or town!"). Lines are reordered only when every line is a
  /// tall column; horizontal text keeps ML Kit's order.
  @visibleForTesting
  static String readingOrderText(List<(String, Rect)> lines, TextRecognitionScript script) {
    final cjk = script == TextRecognitionScript.japanese || script == TextRecognitionScript.chinese;
    final vertical = lines.length > 1 && lines.every((l) => l.$2.height > l.$2.width * 1.5);
    if (!cjk || !vertical) return lines.map((l) => l.$1).join('\n');
    final sorted = [...lines]..sort((a, b) => b.$2.center.dx.compareTo(a.$2.center.dx));
    return sorted.map((l) => l.$1).join('\n');
  }

  static String _blockText(TextBlock block, TextRecognitionScript script,
          [Map<TextLine, String>? reread]) =>
      readingOrderText(
          [for (final l in block.lines) (reread?[l] ?? l.text, l.boundingBox)], script);

  /// Every line read again by [rereader] (see [LineRereader]), or null
  /// without one. A failure keeps ML Kit's text, i.e. today's behaviour.
  Future<Map<TextLine, String>?> _rereadLines(
      RecognizedText text, LumaImage? image, LineRereader? rereader) async {
    if (rereader == null || image == null) return null;
    final lines = [for (final b in text.blocks) ...b.lines];
    if (lines.isEmpty) return null;
    try {
      final sw = Stopwatch()..start();
      final texts = await rereader.reread(image, [for (final l in lines) l.boundingBox]);
      _logger.info('OCR: re-read ${lines.length} lines in ${sw.elapsedMilliseconds}ms');
      return {for (var i = 0; i < lines.length; i++) lines[i]: texts[i]};
    } catch (e) {
      _logger.warning('OCR: re-reading lines failed: $e');
      return null;
    }
  }

  /// Lines that [rereader] finds and reads itself (scripts no ML Kit
  /// recognizer finds the lines of), each as (text, box); null when ML
  /// Kit's lines are used instead. A failure reads nothing: ML Kit would
  /// only return the same text unreadable.
  Future<List<(String, Rect)>?> _ownLines(LumaImage? image, LineRereader? rereader) async {
    if (rereader == null || !rereader.findsLines) return null;
    if (image == null) return const [];
    try {
      final sw = Stopwatch()..start();
      final lines = await rereader.findLines(image);
      if (lines == null) return null;
      final found = sw.elapsedMilliseconds;
      final texts = await rereader.reread(image, lines);
      _logger.info('OCR: found ${lines.length} lines in ${found}ms, '
          're-read ${lines.length} lines in ${sw.elapsedMilliseconds - found}ms');
      return [
        for (var i = 0; i < lines.length; i++)
          if (texts[i].isNotEmpty) (texts[i], lines[i]),
      ];
    } catch (e) {
      _logger.warning('OCR: finding lines failed: $e');
      return const [];
    }
  }

  /// [decoded] as one luma byte per pixel.
  static LumaImage lumaOf(img.Image decoded) {
    final out = Uint8List(decoded.width * decoded.height);
    var i = 0;
    for (final px in decoded) {
      out[i++] = ((px.r * 299 + px.g * 587 + px.b * 114) / 1000 * 255 / px.maxChannelValue)
          .round()
          .clamp(0, 255);
    }
    return LumaImage(decoded.width, decoded.height, out);
  }

  @visibleForTesting
  List<OCRResult> mergeNearbyBlocksForTest(
    List<OCRResult> blocks,
    TextRecognitionScript script, {
    double mergeAggressiveness = 1.5,
  }) => _mergeNearbyBlocks(blocks, script, mergeAggressiveness);

  List<OCRResult> _mergeNearbyBlocks(
    List<OCRResult> initialResults,
    TextRecognitionScript script,
    double mergeAggressiveness,
  ) {
    // Busy/cluttered screens (e.g. a home screen full of widgets and app
    // icons) produce many small, unrelated text blocks that happen to sit
    // close together in a tight grid. Merging those the same way we'd
    // merge lines of a real paragraph glues unrelated labels into
    // nonsense (e.g. "Battery Scale Your Social Eana"). A genuinely
    // translatable passage (game UI, comic bubble, document) rarely
    // produces more than a couple dozen blocks per screen, so scale
    // aggressiveness down as block count rises.
    final effectiveMergeAggressiveness = initialResults.length > 25
        ? mergeAggressiveness * 0.4
        : initialResults.length > 15
            ? mergeAggressiveness * 0.7
            : mergeAggressiveness;

    // Spatial Block Merging Algorithm
    // Iteratively merge blocks that are spatially close to each other
    bool merged;
    do {
      merged = false;
      for (int i = 0; i < initialResults.length; i++) {
        for (int j = i + 1; j < initialResults.length; j++) {
          final a = initialResults[i];
          final b = initialResults[j];

          // Calculate distance between bounding boxes
          final dx = max(0.0, max(a.x - (b.x + b.width), b.x - (a.x + a.width)));
          final dy = max(0.0, max(a.y - (b.y + b.height), b.y - (a.y + a.height)));
          final distance = sqrt(dx * dx + dy * dy);

          // Use each block's ORIGINAL glyph size, not recomputed from the
          // current (possibly already-merged) bounding box — see the
          // fontSize doc comment on OCRResult for why that recomputation
          // causes a runaway merge cascade on multi-line paragraphs.
          final fontSizeA = a.fontSize;
          final fontSizeB = b.fontSize;

          // 智能合并算法 (Smart Merging Algorithm):
          // 如果两个文本块在 X 轴上投影有重叠 (overlapX)，说明它们垂直堆叠，
          // 是"段内换行"还是"两个段落"的候选。如果在 Y 轴上重叠 (overlapY)，
          // 说明它们左右相邻，通常是 ML Kit 因字体/样式变化把同一行拆成了
          // 两块。如果完全对角线 (无任何轴向重叠)，大概率属于两个不同的
          // 相邻气泡，此时大幅度收紧合并阈值。
          final overlapX = dx == 0.0;
          final overlapY = dy == 0.0;

          // Vertical stacking (overlapX) gets its own, tighter multiplier
          // instead of sharing the same generous one as horizontal
          // same-line fragments. Typical intra-paragraph line spacing
          // (the gap between two wrapped lines of the same paragraph) is
          // well under one line height, while a genuine paragraph break
          // usually adds at least a full extra line's worth of space —
          // the old shared threshold (up to 1.5x line height either way)
          // was loose enough to glue separate paragraphs together
          // whenever a layout's paragraph spacing happened to be modest.
          // Same-row fragments keep the full aggressiveness since ML
          // Kit's mid-line splits are normally just a few pixels apart.
          final double thresholdMultiplier;
          if (overlapX) {
            thresholdMultiplier = effectiveMergeAggressiveness * 0.6;
          } else if (overlapY) {
            thresholdMultiplier = effectiveMergeAggressiveness;
          } else {
            thresholdMultiplier = effectiveMergeAggressiveness * 0.3;
          }
          final threshold = min(fontSizeA, fontSizeB) * thresholdMultiplier;

          // Refuse to merge across a visible background change — this is
          // what actually separates chat bubbles (e.g. alternating
          // sender colors) or comic speech bubbles from each other even
          // when they're spatially close enough to otherwise pass as one
          // paragraph. Without this, a busy chat screen merges fragments
          // of unrelated messages into nonsense (confirmed from a real
          // screenshot: "O quê? Sentindo-se inseguro ab qual show você
          // assistência" is two different messages glued together).
          final sameBackground = _colorsSimilar(a.backgroundColor, b.backgroundColor);

          if (distance < threshold && sameBackground) {
            // Merge these two blocks!
            String mergedText;

            // Determine concatenation order
            if ((a.y - b.y).abs() > min(a.height, b.height) * 0.5) {
              // Vertical alignment: top-to-bottom
              mergedText = a.y < b.y ? '${a.text}\n${b.text}' : '${b.text}\n${a.text}';
            } else {
              // Horizontal alignment:
              // For Japanese/Chinese manga, vertical text reads Right-to-Left
              // So if it's primarily vertical script (height > width), smaller X means it comes AFTER larger X.
              // We'll use a simple heuristic: if a is to the left of b, and it's CJK, it might be R-to-L.
              // But appending with a space is safest.
              if (script == TextRecognitionScript.japanese || script == TextRecognitionScript.chinese) {
                 mergedText = a.x > b.x ? '${a.text}\n${b.text}' : '${b.text}\n${a.text}';
              } else {
                 mergedText = a.x < b.x ? '${a.text} ${b.text}' : '${b.text} ${a.text}';
              }
            }

            final newLeft = min(a.x, b.x);
            final newTop = min(a.y, b.y);
            final newRight = max(a.x + a.width, b.x + b.width);
            final newBottom = max(a.y + a.height, b.y + b.height);

            _logger.info('Merging blocks: {${a.text}} and {${b.text}} -> {${mergedText}}');

            initialResults[i] = OCRResult(
              text: mergedText,
              x: newLeft,
              y: newTop,
              width: newRight - newLeft,
              height: newBottom - newTop,
              overlayColor: a.overlayColor,
              backgroundColor: a.backgroundColor,
              isLight: a.isLight,
              imgWidth: a.imgWidth,
              imgHeight: a.imgHeight,
              fontSize: min(a.fontSize, b.fontSize),
            );

            initialResults.removeAt(j);
            merged = true;
            break; // Break inner loop to restart with new boundaries
          }
        }
        if (merged) break; // Break outer loop to restart
      }
    } while (merged);

    return initialResults;
  }

  Future<List<OCRResult>> processImage(
    Map<String, dynamic> imageData,
    TextRecognitionScript script,
    {bool? drawDebugBoxes, int? minTextLength, double mergeAggressiveness = 1.5,
     LineRereader? rereader}
  ) async {
    try {
      // Get configuration from Firebase Remote Config
      final remoteConfig = FirebaseRemoteConfigService();
      drawDebugBoxes ??= remoteConfig.isDebugOCRBoxesEnabled();
      minTextLength ??= remoteConfig.getOCRMinTextLength();

      _logger.info('Starting image processing');

      final Uint8List imageBytes = imageData['bytes'];
      final int width = imageData['width'];
      final int height = imageData['height'];

      // Debug: log image vs screen sizes and devicePixelRatio
      final window = WidgetsBinding.instance.window;
      final physicalScreenW = window.physicalSize.width.toInt();
      final physicalScreenH = window.physicalSize.height.toInt();
      final devicePixelRatio = window.devicePixelRatio;
      _logger.info('Image size: ${width}x${height}');
      _logger.info('Screen physical size: ${physicalScreenW}x${physicalScreenH}, devicePixelRatio=$devicePixelRatio');

      // Get system paddings (status bar / navbar) in physical pixels
      final paddingTop = window.viewPadding.top;
      final paddingBottom = window.viewPadding.bottom;
      _logger.info('Window viewPadding: top=${paddingTop}, bottom=${paddingBottom}');
      // Content area height (where the app content is laid out)
      final contentHeight = physicalScreenH - paddingTop.toInt() - paddingBottom.toInt();
      _logger.info('Content area height: $contentHeight');

      final InputImage image = InputImage.fromBytes(
        bytes: imageBytes,
        metadata: InputImageMetadata(
          size: Size(width.toDouble(), height.toDouble()),
          rotation: InputImageRotation.rotation0deg,
          format: InputImageFormat.nv21,
          bytesPerRow: width,
        ),
      );

      // NV21 starts with the full-resolution luma plane.
      final luma = imageBytes.length >= width * height && width > 0
          ? LumaImage(width, height, Uint8List.sublistView(imageBytes, 0, width * height))
          : null;
      RecognizedText? recognizedText;
      var blocks = await _ownLines(luma, rereader);
      if (blocks == null) {
        _logger.info('OCR: Processing image with ML Kit');
        recognizedText = await getTextRecognizer(script).processImage(image);
        final reread = await _rereadLines(recognizedText, luma, rereader);
        blocks = [for (final b in recognizedText.blocks) (_blockText(b, script, reread), b.boundingBox)];
      }

      final List<OCRResult> initialResults = [];

      for (final (blockText, boundingBox) in blocks) {

        // Only add if text is not empty, meets minimum length, and box is valid
        if (blockText.trim().isNotEmpty &&
            blockText.trim().length >= minTextLength &&
            boundingBox.width > 0 &&
            boundingBox.height > 0) {
          // Sample a little outside the tight OCR box (which hugs the
          // glyphs) so this catches the surrounding bubble/container color
          // rather than mostly text-ink pixels. Used below to stop the
          // merge algorithm from gluing together text that sits on visibly
          // different backgrounds — e.g. a chat screen's alternating
          // message-bubble colors — even when the boxes are close enough
          // spatially that they'd otherwise look like one paragraph.
          // Pad by glyph size, not box height: a vertical (manga) column
          // is tall, and height-based padding reached past its bubble.
          final pad = min(boundingBox.width, boundingBox.height) * 0.3;
          final localColor = ColorUtils.extractSurroundColorFromNV21(
            imageBytes, width, height, boundingBox, pad,
          );
          initialResults.add(OCRResult(
            text: blockText,
            x: boundingBox.left,
            y: boundingBox.top,
            width: boundingBox.width,
            height: boundingBox.height,
            backgroundColor: localColor,
            imgWidth: width.toDouble(),
            imgHeight: height.toDouble(),
          ));
        }
      }

      final results = _mergeNearbyBlocks(initialResults, script, mergeAggressiveness);

      // Sample each final (post-merge) box's own background locally rather
      // than using one dominant color for the whole screen — a home screen
      // full of widgets has wildly different local backgrounds behind each
      // piece of text, and a single global color clashed with most of them.
      for (final result in results) {
        final localColor = ColorUtils.extractRegionColorFromNV21(
          imageBytes, width, height, result.x, result.y, result.width, result.height,
        );
        result.backgroundColor = localColor;
        result.overlayColor = localColor.getContrastColor();
        result.isLight = localColor.isLight();
      }

      _logger.info('OCR: Found ${results.length} text blocks');

      // Optional: Draw and save bounding boxes for debugging
      if (drawDebugBoxes && recognizedText != null) {
        final debugImagePath = await drawAndSaveBoundingBoxes(
          imageBytes,
          width,
          height,
          recognizedText.blocks
        );

        if (debugImagePath != null) {
          _logger.info('Debug bounding boxes image saved at: $debugImagePath');
        }
      }

      return results;
    } catch (e) {
      _logger.severe('OCR Error: $e');
      return [];
    }
  }

  Future<List<OCRResult>> processFile(
    File file,
    TextRecognitionScript script,
    {bool? drawDebugBoxes, int? minTextLength, double mergeAggressiveness = 1.5,
     LineRereader? rereader}
  ) async {
    try {
      final remoteConfig = FirebaseRemoteConfigService();
      drawDebugBoxes ??= remoteConfig.isDebugOCRBoxesEnabled();
      minTextLength ??= remoteConfig.getOCRMinTextLength();

      // Decode once for both dimensions and per-block local color sampling
      // below — a fixed black/white scheme for every block (the previous
      // approach here) gave the merge algorithm no way to tell that two
      // nearby blocks sit on visibly different backgrounds (e.g. a chat
      // screenshot's alternating message-bubble colors), so it happily
      // glued unrelated messages together. Falls back to a plain default
      // if decoding fails for any reason.
      // ML Kit first, as before, unless the rereader finds its own lines
      // (they need the decoded image): a file ML Kit rejects fails fast.
      final mlKitText = rereader?.findsLines ?? false
          ? null
          : await getTextRecognizer(script).processImage(InputImage.fromFilePath(file.path));
      final fileBytes = await file.readAsBytes();
      final decodedForColor = img.decodeImage(fileBytes);
      final decodedImage = await decodeImageFromList(fileBytes);
      final double width = decodedImage.width.toDouble();
      final double height = decodedImage.height.toDouble();
      final luma = rereader != null && decodedForColor != null ? lumaOf(decodedForColor) : null;
      var blocks = await _ownLines(luma, rereader);
      if (blocks == null) {
        final reread = await _rereadLines(mlKitText!, luma, rereader);
        blocks = [for (final b in mlKitText.blocks) (_blockText(b, script, reread), b.boundingBox)];
      }

      final List<OCRResult> initialResults = [];

      for (final (blockText, boundingBox) in blocks) {

        if (blockText.trim().isNotEmpty &&
            blockText.trim().length >= minTextLength &&
            boundingBox.width > 0 &&
            boundingBox.height > 0) {
          Color localColor = Colors.white;
          if (decodedForColor != null) {
            final pad = min(boundingBox.width, boundingBox.height) * 0.3;
            localColor = ColorUtils.extractSurroundColorFromImage(
              decodedForColor, boundingBox, pad,
            );
          }
          initialResults.add(OCRResult(
            text: blockText,
            x: boundingBox.left,
            y: boundingBox.top,
            width: boundingBox.width,
            height: boundingBox.height,
            backgroundColor: localColor,
            imgWidth: width,
            imgHeight: height,
          ));
        }
      }

      final results = _mergeNearbyBlocks(initialResults, script, mergeAggressiveness);

      // Resample each final (post-merge) box's own background locally,
      // same as processImage() above — a fresh sample of the whole merged
      // box gives a more representative color than just inheriting the
      // first sub-block's single sample.
      if (decodedForColor != null) {
        for (final result in results) {
          final localColor = ColorUtils.extractRegionColorFromImage(
            decodedForColor, result.x, result.y, result.width, result.height,
          );
          result.backgroundColor = localColor;
          result.overlayColor = localColor.getContrastColor();
          result.isLight = localColor.isLight();
        }
      }

      return results;
    } catch (e) {
      _logger.severe('OCR File Error: $e');
      return [];
    }
  }

  // Utility method to convert NV21 to RGB using image package
  Uint8List convertNV21toRGB(
    Uint8List nv21Bytes,
    int width,
    int height
  ) {
    try {
      _logger.info('Converting NV21 to RGB: $width x $height');
      _logger.info('Input NV21 bytes length: ${nv21Bytes.length}');

      // Validate input - match Kotlin's size calculation
      final expectedNV21Size = width * height + 2 * ((height + 1) ~/ 2) * ((width + 1) ~/ 2);
      if (nv21Bytes.length != expectedNV21Size) {
        _logger.severe('Invalid NV21 byte array size. '
          'Expected $expectedNV21Size, got ${nv21Bytes.length}');
        return Uint8List(0);
      }

      // Create an image from raw bytes
      final image = img.Image(width: width, height: height);

      // Manual NV21 to RGB conversion
      for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
          // Y component index
          final yIndex = y * width + x;

          // UV component indices
          final uvIndex = width * height + (y >> 1) * width + (x & ~1);

          // Safely access Y, U, V components
          final yComponent = nv21Bytes[yIndex] & 0xFF;
          final uComponent = nv21Bytes[uvIndex] & 0xFF;
          final vComponent = nv21Bytes[uvIndex + 1] & 0xFF;

          // YUV to RGB conversion
          final c = yComponent - 16;
          final d = uComponent - 128;
          final e = vComponent - 128;

          final r = (298 * c + 409 * e + 128) >> 8;
          final g = (298 * c - 100 * d - 208 * e + 128) >> 8;
          final b = (298 * c + 516 * d + 128) >> 8;

          // Clamp and set pixel
          final rClamped = r.clamp(0, 255);
          final gClamped = g.clamp(0, 255);
          final bClamped = b.clamp(0, 255);

          image.setPixelRgb(x, y, rClamped, gClamped, bClamped);
        }
      }

      // Convert to PNG bytes
      final pngBytes = img.encodePng(image);

      _logger.info('Converted PNG bytes length: ${pngBytes.length}');
      return Uint8List.fromList(pngBytes);
    } catch (e, stackTrace) {
      _logger.severe('Error converting NV21 to RGB', e, stackTrace);
      return Uint8List(0);
    }
  }

  Future<ui.Image?> drawBoundingBoxes(
    Uint8List imageBytes,
    int width,
    int height,
    List<TextBlock> blocks
  ) async {
    try {
      _logger.info('Drawing bounding boxes: Image bytes length ${imageBytes.length}');

      // Validate image bytes
      if (imageBytes.isEmpty) {
        _logger.severe('Empty image bytes array');
        return null;
      }

      // Decode the original image
      final originalImage = await decodeImageFromList(imageBytes);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);

      // Draw the original image, scaled to fit
      canvas.drawImage(originalImage, Offset.zero, Paint());

      // Draw bounding boxes
      final boxPaint = Paint()
        ..color = Colors.red.withOpacity(0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0;

      final textPaintFill = Paint()
        ..color = Colors.black.withOpacity(0.7);

      for (final block in blocks) {
        final rect = block.boundingBox;

        // Draw bounding box
        canvas.drawRect(
          Rect.fromLTWH(
            rect.left,
            rect.top,
            rect.width,
            rect.height
          ),
          boxPaint
        );

        // Draw text background
        final textRect = Rect.fromLTWH(
          rect.left,
          rect.top - 20,
          rect.width,
          20
        );
        canvas.drawRect(textRect, textPaintFill);

        // Draw text
        final textPainter = TextPainter(
          text: TextSpan(
            text: block.text,
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
            )
          ),
          textDirection: TextDirection.ltr
        )..layout(maxWidth: rect.width);

        textPainter.paint(
          canvas,
          Offset(rect.left, rect.top - 20)
        );
      }

      // Finish recording and convert to image
      final picture = recorder.endRecording();
      return picture.toImage(width, height);
    } catch (e, stackTrace) {
      _logger.severe('Error drawing bounding boxes', e, stackTrace);
      return null;
    }
  }

  Future<String?> drawAndSaveBoundingBoxes(
    Uint8List imageBytes,
    int width,
    int height,
    List<TextBlock> blocks
  ) async {
    try {
      // Convert NV21 to RGB/PNG
      final convertedBytes = convertNV21toRGB(imageBytes, width, height);

      if (convertedBytes.isEmpty) {
        _logger.severe('Failed to convert NV21 to RGB');
        return null;
      }

      final debugImage = await drawBoundingBoxes(convertedBytes, width, height, blocks);

      if (debugImage == null) {
        _logger.severe('Failed to create debug image');
        return null;
      }

      // Convert ui.Image to ByteData with PNG format
      final byteData = await debugImage.toByteData(format: ui.ImageByteFormat.png);

      if (byteData == null) {
        _logger.severe('Failed to convert debug image to ByteData');
        return null;
      }

      // Validate byte data
      final uint8List = byteData.buffer.asUint8List();
      if (uint8List.isEmpty) {
        _logger.severe('Generated image byte data is empty');
        return null;
      }

      // Get external files directory
      final directory = await getExternalStorageDirectory();
      if (directory == null) {
        _logger.severe('Failed to get external storage directory');
        return null;
      }

      // Create previews subdirectory
      final previewsDir = Directory('${directory.path}/previews');
      if (!previewsDir.existsSync()) {
        previewsDir.createSync(recursive: true);
      }

      // Generate a unique filename
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final filename = 'ocr_debug_${timestamp}.png';
      final file = File('${previewsDir.path}/$filename');

      // Write image bytes to file
      await file.writeAsBytes(uint8List);

      final filePath = file.path;
      _logger.info('Debug bounding boxes image saved: $filePath');
      return filePath;
    } catch (e, stackTrace) {
      _logger.severe('Error saving debug bounding boxes', e, stackTrace);
      return null;
    }
  }

  // Calculate overlap percentage between two rectangles
  double _calculateOverlap(Rect a, Rect b) {
    final intersect = a.intersect(b);
    if (intersect.isEmpty) return 0.0;

    final overlapArea = intersect.width * intersect.height;
    final minArea = min(a.width * a.height, b.width * b.height);

    return overlapArea / minArea;
  }

  // Adjust position of a rectangle to avoid overlap
  Rect _adjustPosition(Rect newBox, Rect existing) {
    // If boxes overlap vertically, adjust y position
    if (newBox.left < existing.right && newBox.right > existing.left) {
      if (newBox.top < existing.top) {
        // Place above if there's room
        return Rect.fromLTWH(
          newBox.left,
          max(0, existing.top - newBox.height - PADDING),
          newBox.width,
          newBox.height,
        );
      } else {
        // Place below
        return Rect.fromLTWH(
          newBox.left,
          existing.bottom + 5,
          newBox.width,
          newBox.height,
        );
      }
    }
    // If boxes overlap horizontally, adjust x position
    else if (newBox.top < existing.bottom && newBox.bottom > existing.top) {
      if (newBox.left < existing.left) {
        // Place to the left if there's room
        return Rect.fromLTWH(
          max(0, existing.left - newBox.width - PADDING),
          newBox.top,
          newBox.width,
          newBox.height,
        );
      } else {
        // Place to the right
        return Rect.fromLTWH(
          existing.right + 5,
          newBox.top,
          newBox.width,
          newBox.height,
        );
      }
    }
    return newBox;
  }

  void dispose() {
    _textRecognizer?.close();
    _textRecognizer = null;
  }
}
