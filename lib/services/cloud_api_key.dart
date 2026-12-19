/// Obfuscated built-in cloud credential.
///
/// This is not a security boundary: anything shipped in an app can be
/// extracted. It only avoids a plaintext credential in source control;
/// server-side rate limits are the abuse control.
library;

const _part0 = <int>[41, 131, 218, 71, 239, 81, 138, 33, 176, 182, 125, 130];
const _part1 = <int>[11, 70, 233, 86, 254, 32, 150, 255, 92, 240, 62, 168];
const _part2 = <int>[251, 89, 169, 8, 178, 201, 95, 226, 14, 138, 15];
const _part3 = <int>[252, 56, 184, 204, 79, 225, 120, 162, 37, 142, 194];

String cloudTranslationApiKey() {
  final parts = [_part0, _part1, _part2, _part3];
  final length = parts.fold<int>(0, (sum, part) => sum + part.length);
  final bytes = List<int>.filled(length, 0);
  for (var i = 0; i < length; i++) {
    bytes[i] =
        parts[i % parts.length][i ~/ parts.length] ^ ((0x5a + i * 37) & 0xff);
  }
  return String.fromCharCodes(bytes);
}
