import 'package:flutter_test/flutter_test.dart';
import 'package:screen_translate/services/onnx_translation_service.dart';

/// Guards the AI-mode language pair table. Play feedback (2026-12-28) asked
/// for more AI packs into Spanish — "coreano a español" — when every X→en
/// pack plus en→es already covered it. These checks fail if a new X→en pack
/// lands without the matching X→es route.
void main() {
  final directPairs = kSupportedOnnxPairs.where((p) => !p.pivotOnly);

  bool routeExists(String source, String target) =>
      findOnnxPair(source, target) != null ||
      findOnnxPivotPair(source, target) != null;

  test('every pivot hop names a pack that exists', () {
    final keys = kSupportedOnnxPairs.map((p) => p.key).toSet();
    for (final pivot in kSupportedOnnxPivotPairs) {
      expect(keys, contains(pivot.firstHopKey), reason: pivot.displayName);
      expect(keys, contains(pivot.secondHopKey), reason: pivot.displayName);
      // firstHop/secondHop use firstWhere and throw on a typo'd key.
      expect(() => pivot.firstHop, returnsNormally, reason: pivot.displayName);
      expect(() => pivot.secondHop, returnsNormally, reason: pivot.displayName);
    }
  });

  test('pivot hops chain through a shared language and go somewhere new', () {
    for (final pivot in kSupportedOnnxPivotPairs) {
      expect(pivot.sourceBcp, isNot(pivot.targetBcp), reason: pivot.displayName);
      expect(pivot.firstHop.sourceBcp, pivot.sourceBcp, reason: pivot.displayName);
      expect(pivot.secondHop.targetBcp, pivot.targetBcp, reason: pivot.displayName);
      expect(pivot.firstHop.targetBcp, pivot.secondHop.sourceBcp,
          reason: '${pivot.displayName}: hops do not meet');
    }
  });

  test('no pivot shadows a direct pack', () {
    for (final pivot in kSupportedOnnxPivotPairs) {
      expect(findOnnxPair(pivot.sourceBcp, pivot.targetBcp), isNull,
          reason: '${pivot.displayName} already has a direct pack');
    }
  });

  test('one route per pair', () {
    final seen = <String>{};
    for (final pair in directPairs) {
      expect(seen.add('${pair.sourceBcp}-${pair.targetBcp}'), isTrue,
          reason: 'duplicate direct pair ${pair.key}');
    }
    final seenPivots = <String>{};
    for (final pivot in kSupportedOnnxPivotPairs) {
      expect(seenPivots.add('${pivot.sourceBcp}-${pivot.targetBcp}'), isTrue,
          reason: 'duplicate pivot ${pivot.displayName}');
    }
  });

  test('every language that can reach English can also reach Spanish', () {
    for (final pair in directPairs.where((p) => p.targetBcp == 'en')) {
      if (pair.sourceBcp == 'es') continue; // es→es is not a pair
      expect(routeExists(pair.sourceBcp, 'es'), isTrue,
          reason: '${pair.sourceBcp}→en exists but ${pair.sourceBcp}→es does not; '
              'add a pivot through opus-mt-en-es');
    }
  });

  test('Korean to Spanish goes through English, reusing the ko→en pack', () {
    final pivot = findOnnxPivotPair('ko', 'es');
    expect(pivot, isNotNull);
    expect(pivot!.firstHopKey, 'opus-mt-ko-en');
    expect(pivot.secondHopKey, 'opus-mt-en-es');
    // Not quickmt-ko-en: the direct ko→en entry uses the opus pack, so a user
    // who already downloaded Korean does not need a second Korean pack, and
    // the CC-BY QuickMT notice keeps covering Thai alone.
    expect(kQuickMtAttributionText, isNot(contains('Spanish')));
  });

  test('Italian reaches English directly and Spanish via pivot', () {
    final direct = findOnnxPair('it', 'en');
    expect(direct, isNotNull);
    expect(direct!.key, 'opus-mt-it-en');
    // Self-hosted Xenova quantized mirror (196 MB), not onnx-community fp16.
    expect(direct.useFp16, isFalse);
    expect(direct.customRepo, 'fuji246/small-translation');
    expect(kOnnxPackDownloadMb['opus-mt-it-en'], 196);
    final pivot = findOnnxPivotPair('it', 'es');
    expect(pivot, isNotNull);
    expect(pivot!.firstHopKey, 'opus-mt-it-en');
    expect(pivot.secondHopKey, 'opus-mt-en-es');
  });

  test('Portuguese reaches English directly and Spanish via pivot', () {
    // pt→en was the only top-5 Cloud pair (2026-12-22..30) with no
    // offline pack; served by the ROMANCE→en model mirrored from Xenova.
    final direct = findOnnxPair('pt', 'en');
    expect(direct, isNotNull);
    expect(direct!.key, 'opus-mt-pt-en');
    expect(direct.customRepo, 'fuji246/small-translation');
    expect(kOnnxPackDownloadMb['opus-mt-pt-en'], 172);
    final pivot = findOnnxPivotPair('pt', 'es');
    expect(pivot, isNotNull);
    expect(pivot!.firstHopKey, 'opus-mt-pt-en');
    expect(pivot.secondHopKey, 'opus-mt-en-es');
  });

  test('Spanish to English uses the small self-hosted mirror', () {
    final direct = findOnnxPair('es', 'en');
    expect(direct, isNotNull);
    expect(direct!.customRepo, 'fuji246/small-translation');
    // 172 MB Xenova quantized, not the 438 MB onnx-community pack.
    expect(kOnnxPackDownloadMb['opus-mt-es-en'], 172);
  });

  test('OPUS-MT attribution names Helsinki-NLP and CC BY 4.0', () {
    expect(kOpusMtAttributionText, contains('Helsinki-NLP'));
    expect(kOpusMtAttributionText, contains('onnx-community'));
    expect(kOpusMtAttributionText, contains('CC BY 4.0'));
  });
}
