import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:dart_sentencepiece_tokenizer/dart_sentencepiece_tokenizer.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'onnx_crash_guard.dart';

// ─── Language pair metadata ──────────────────────────────────────────────────

/// Supported OPUS-MT language pairs for on-device ONNX inference.
///
/// Keys follow the HuggingFace model name convention (without the
/// "Helsinki-NLP/" prefix) and match the ZIP filename on the download server.
class OnnxLangPair {
  final String key;
  final String sourceBcp;
  final String targetBcp;
  final String displayName;
  /// If true, download fp16 ONNX files instead of quantized (for models that
  /// don't have a _quantized variant on onnx-community).
  final bool useFp16;
  /// If set, download this pair from "huggingface.co/<customRepo>/<key>/"
  /// instead of the default "huggingface.co/onnx-community/<key>/onnx/" —
  /// used for pairs we've converted and hosted ourselves (not available
  /// pre-converted on onnx-community). Files are expected flat (no "onnx/"
  /// subfolder) and always use the "_quantized" suffix.
  final String? customRepo;
  /// True when source and target use separate vocabularies (`vocab.json` for
  /// source, `target_vocab.json` for target), as in QuickMT (EOLE) models.
  final bool hasTargetVocab;
  /// True when the pack includes a `config.json` specifying special token IDs
  /// (e.g. `decoder_start_token_id`, `add_source_eos`, `moses_tokenize`).
  final bool hasConfigJson;
  /// True for packs used exclusively as a hop inside [kSupportedOnnxPivotPairs]
  /// (e.g. `quickmt-ko-en` for `ko → en → th`) so they do not duplicate or
  /// replace an existing direct pair in pickers or backward-compatible lookups.
  final bool pivotOnly;

  const OnnxLangPair({
    required this.key,
    required this.sourceBcp,
    required this.targetBcp,
    required this.displayName,
    this.useFp16 = false,
    this.customRepo,
    this.hasTargetVocab = false,
    this.hasConfigJson = false,
    this.pivotOnly = false,
  });

  @override
  bool operator ==(Object other) =>
      other is OnnxLangPair && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

const List<OnnxLangPair> kSupportedOnnxPairs = [
  // ── CJK ──────────────────────────────────────────────────────────────────
  OnnxLangPair(
    key: 'opus-mt-en-zh',
    sourceBcp: 'en',
    targetBcp: 'zh',
    displayName: 'English → Chinese',
  ),
  OnnxLangPair(
    key: 'opus-mt-zh-en',
    sourceBcp: 'zh',
    targetBcp: 'en',
    displayName: 'Chinese → English',
  ),
  OnnxLangPair(
    key: 'opus-mt-ja-en',
    sourceBcp: 'ja',
    targetBcp: 'en',
    displayName: 'Japanese → English',
  ),
  OnnxLangPair(
    key: 'opus-mt-ko-en',
    sourceBcp: 'ko',
    targetBcp: 'en',
    displayName: 'Korean → English',
    useFp16: true, // onnx-community only has fp16 for this pair
  ),
  // ── Southeast Asia ───────────────────────────────────────────────────────
  OnnxLangPair(
    key: 'opus-mt-th-en',
    sourceBcp: 'th',
    targetBcp: 'en',
    displayName: 'Thai → English',
    useFp16: true,
  ),
  OnnxLangPair(
    key: 'opus-mt-vi-en',
    sourceBcp: 'vi',
    targetBcp: 'en',
    displayName: 'Vietnamese → English',
  ),
  OnnxLangPair(
    key: 'opus-mt-id-en',
    sourceBcp: 'id',
    targetBcp: 'en',
    displayName: 'Indonesian → English',
    useFp16: true,
  ),
  // ── Europe ───────────────────────────────────────────────────────────────
  OnnxLangPair(
    key: 'opus-mt-de-en',
    sourceBcp: 'de',
    targetBcp: 'en',
    displayName: 'German → English',
  ),
  // Self-hosted mirror of Xenova's quantized es→en (172 MB): the
  // onnx-community quantized pack leaves the embedding unquantized
  // (438 MB). Spanish → English is the top Cloud pair (2026-12-22..30),
  // so its offline pack should not be the joint-largest download.
  // Existing downloads keep working; only new downloads shrink.
  OnnxLangPair(
    key: 'opus-mt-es-en',
    sourceBcp: 'es',
    targetBcp: 'en',
    displayName: 'Spanish → English',
    customRepo: 'fuji246/small-translation',
  ),
  // Portuguese → English was the only top-5 Cloud pair with no offline
  // pack. No dedicated opus-mt-pt-en exists; Helsinki's ROMANCE→en model
  // covers pt (and es/fr/it/ro) with no source-language token. Mirrored
  // from Xenova's quantized export (172 MB), quality spot-checked
  // 2027-01-01 (5/5 pt sentences correct, greedy).
  OnnxLangPair(
    key: 'opus-mt-pt-en',
    sourceBcp: 'pt',
    targetBcp: 'en',
    displayName: 'Portuguese → English',
    customRepo: 'fuji246/small-translation',
  ),
  OnnxLangPair(
    key: 'opus-mt-fr-en',
    sourceBcp: 'fr',
    targetBcp: 'en',
    displayName: 'French → English',
  ),
  OnnxLangPair(
    key: 'opus-mt-ru-en',
    sourceBcp: 'ru',
    targetBcp: 'en',
    displayName: 'Russian → English',
  ),
  // Self-hosted mirror of Xenova's quantized it→en (196 MB): onnx-community's
  // quantized pack leaves the 80k-vocab embedding unquantized (525 MB) and
  // even its fp16 is 385 MB. Play feedback (2026-12-28) asked for
  // Italian → Spanish; this pack plus en→es serves it as a pivot and adds
  // direct Italian → English.
  OnnxLangPair(
    key: 'opus-mt-it-en',
    sourceBcp: 'it',
    targetBcp: 'en',
    displayName: 'Italian → English',
    customRepo: 'fuji246/small-translation',
  ),
  // ── Self-hosted (not on onnx-community) ─────────────────────────────────
  OnnxLangPair(
    key: 'opus-mt-ja-es',
    sourceBcp: 'ja',
    targetBcp: 'es',
    displayName: 'Japanese → Spanish',
    customRepo: 'fuji246/small-translation',
  ),
  // Also doubles as the second hop of the zh->es pivot below.
  OnnxLangPair(
    key: 'opus-mt-en-es',
    sourceBcp: 'en',
    targetBcp: 'es',
    displayName: 'English → Spanish',
    customRepo: 'fuji246/small-translation',
  ),
  OnnxLangPair(
    key: 'opus-mt-ja-pt',
    sourceBcp: 'ja',
    targetBcp: 'pt',
    displayName: 'Japanese → Portuguese',
    customRepo: 'fuji246/small-translation',
  ),
  // Also doubles as the second hop of the zh->pt pivot below. It's the
  // "tc-big" (larger) Transformer variant since no classic-sized en->pt
  // model exists.
  OnnxLangPair(
    key: 'opus-mt-tc-big-en-pt',
    sourceBcp: 'en',
    targetBcp: 'pt',
    displayName: 'English → Portuguese',
    customRepo: 'fuji246/small-translation',
  ),
  // ── QuickMT (CC-BY-4.0, self-hosted INT8 ONNX with KV cache) ────────────
  OnnxLangPair(
    key: 'quickmt-en-th',
    sourceBcp: 'en',
    targetBcp: 'th',
    displayName: 'English → Thai',
    customRepo: 'fuji246/small-translation',
    hasTargetVocab: true,
    hasConfigJson: true,
  ),
  // First hop for the ko → en → th pivot. Kept pivotOnly so existing
  // opus-mt-ko-en packs continue working without duplicate ko → en entries.
  OnnxLangPair(
    key: 'quickmt-ko-en',
    sourceBcp: 'ko',
    targetBcp: 'en',
    displayName: 'Korean → English',
    customRepo: 'fuji246/small-translation',
    hasTargetVocab: true,
    hasConfigJson: true,
    pivotOnly: true,
  ),
];

/// In-app CC BY 4.0 attribution notice required by QuickMT models.
const String kQuickMtAttributionTitle = 'Offline Model Attribution (CC BY 4.0)';
const String kQuickMtAttributionText =
    'Thai offline translation packs (English → Thai, Korean → Thai) use QuickMT '
    '(quickmt/quickmt-en-th and quickmt/quickmt-ko-en), converted to INT8 ONNX '
    'with KV cache for on-device inference, licensed under CC BY 4.0 '
    '(https://creativecommons.org/licenses/by/4.0/).';

/// In-app attribution for the OPUS-MT offline packs. The base models are
/// Helsinki-NLP (University of Helsinki); the onnx-community ONNX
/// conversions the app downloads are licensed CC BY 4.0.
const String kOpusMtAttributionText =
    'Most offline translation packs use OPUS-MT models by Helsinki-NLP '
    '(University of Helsinki, https://huggingface.co/Helsinki-NLP), in '
    'ONNX conversions by onnx-community '
    '(https://huggingface.co/onnx-community), licensed under CC BY 4.0 '
    '(https://creativecommons.org/licenses/by/4.0/).';

OnnxLangPair? findOnnxPair(String source, String target) {
  try {
    return kSupportedOnnxPairs.firstWhere(
      (pair) => !pair.pivotOnly && pair.sourceBcp == source && pair.targetBcp == target,
    );
  } catch (_) {
    return null;
  }
}

// ─── Pivot pairs (chained translation via an intermediate language) ────────

/// A translation pair served by chaining two existing ONNX pairs through a
/// shared pivot language — used when no direct model exists for the
/// requested language pair (e.g. no usable zh→es model exists, but
/// zh→en and en→es do).
/// Download size of each pack (all five files) in MB, measured on Hugging
/// Face on 2026-10-01. Settings used to say "~50 MB each"; the real packs are
/// 230–553 MB (ja→en is 414 MB), which matters on mobile data.
const Map<String, int> kOnnxPackDownloadMb = {
  'opus-mt-en-zh': 438,
  'opus-mt-zh-en': 438,
  'opus-mt-ja-en': 414,
  'opus-mt-ko-en': 337,
  'opus-mt-th-en': 330,
  'opus-mt-vi-en': 374,
  'opus-mt-id-en': 305,
  'opus-mt-de-en': 399,
  'opus-mt-es-en': 172,
  'opus-mt-pt-en': 172,
  'opus-mt-fr-en': 407,
  'opus-mt-ru-en': 425,
  'opus-mt-it-en': 196,
  'opus-mt-ja-es': 230,
  'opus-mt-en-es': 238,
  'opus-mt-ja-pt': 237,
  'opus-mt-tc-big-en-pt': 553,
  'quickmt-en-th': 260,
  'quickmt-ko-en': 260,
};

class OnnxPivotPair {
  final String sourceBcp;
  final String targetBcp;
  final String displayName;
  final String firstHopKey;
  final String secondHopKey;

  const OnnxPivotPair({
    required this.sourceBcp,
    required this.targetBcp,
    required this.displayName,
    required this.firstHopKey,
    required this.secondHopKey,
  });

  OnnxLangPair get firstHop =>
      kSupportedOnnxPairs.firstWhere((p) => p.key == firstHopKey);
  OnnxLangPair get secondHop =>
      kSupportedOnnxPairs.firstWhere((p) => p.key == secondHopKey);
}

const List<OnnxPivotPair> kSupportedOnnxPivotPairs = [
  // ── Into Spanish, via en→es ──────────────────────────────────────────────
  // Every X→en pack the app already ships chains with opus-mt-en-es to serve
  // X→es, so Spanish is no longer limited to two direct packs (ja→es, en→es)
  // plus zh→es. Asked for in Play feedback (2026-12-28): "más paquetes de
  // idiomas al español, como por ejemplo coreano a español". Someone who
  // already downloaded an X→en pack only needs en→es (238 MB) on top of it.
  // Each entry below costs nothing to host: both hops already exist.
  OnnxPivotPair(
    sourceBcp: 'zh',
    targetBcp: 'es',
    displayName: 'Chinese → Spanish',
    firstHopKey: 'opus-mt-zh-en',
    secondHopKey: 'opus-mt-en-es',
  ),
  // opus-mt-ko-en, not quickmt-ko-en: the opus pack is the one the direct
  // ko→en entry uses, so a user who already downloaded Korean gets ko→es
  // without a second Korean pack, and the CC-BY QuickMT notice keeps
  // covering Thai alone.
  OnnxPivotPair(
    sourceBcp: 'ko',
    targetBcp: 'es',
    displayName: 'Korean → Spanish',
    firstHopKey: 'opus-mt-ko-en',
    secondHopKey: 'opus-mt-en-es',
  ),
  OnnxPivotPair(
    sourceBcp: 'th',
    targetBcp: 'es',
    displayName: 'Thai → Spanish',
    firstHopKey: 'opus-mt-th-en',
    secondHopKey: 'opus-mt-en-es',
  ),
  OnnxPivotPair(
    sourceBcp: 'vi',
    targetBcp: 'es',
    displayName: 'Vietnamese → Spanish',
    firstHopKey: 'opus-mt-vi-en',
    secondHopKey: 'opus-mt-en-es',
  ),
  OnnxPivotPair(
    sourceBcp: 'id',
    targetBcp: 'es',
    displayName: 'Indonesian → Spanish',
    firstHopKey: 'opus-mt-id-en',
    secondHopKey: 'opus-mt-en-es',
  ),
  OnnxPivotPair(
    sourceBcp: 'de',
    targetBcp: 'es',
    displayName: 'German → Spanish',
    firstHopKey: 'opus-mt-de-en',
    secondHopKey: 'opus-mt-en-es',
  ),
  OnnxPivotPair(
    sourceBcp: 'fr',
    targetBcp: 'es',
    displayName: 'French → Spanish',
    firstHopKey: 'opus-mt-fr-en',
    secondHopKey: 'opus-mt-en-es',
  ),
  OnnxPivotPair(
    sourceBcp: 'ru',
    targetBcp: 'es',
    displayName: 'Russian → Spanish',
    firstHopKey: 'opus-mt-ru-en',
    secondHopKey: 'opus-mt-en-es',
  ),
  OnnxPivotPair(
    sourceBcp: 'it',
    targetBcp: 'es',
    displayName: 'Italian → Spanish',
    firstHopKey: 'opus-mt-it-en',
    secondHopKey: 'opus-mt-en-es',
  ),
  OnnxPivotPair(
    sourceBcp: 'pt',
    targetBcp: 'es',
    displayName: 'Portuguese → Spanish',
    firstHopKey: 'opus-mt-pt-en',
    secondHopKey: 'opus-mt-en-es',
  ),
  // ── Other targets ────────────────────────────────────────────────────────
  OnnxPivotPair(
    sourceBcp: 'zh',
    targetBcp: 'pt',
    displayName: 'Chinese → Portuguese',
    firstHopKey: 'opus-mt-zh-en',
    secondHopKey: 'opus-mt-tc-big-en-pt',
  ),
  OnnxPivotPair(
    sourceBcp: 'ko',
    targetBcp: 'th',
    displayName: 'Korean → Thai',
    firstHopKey: 'quickmt-ko-en',
    secondHopKey: 'quickmt-en-th',
  ),
];

OnnxPivotPair? findOnnxPivotPair(String source, String target) {
  try {
    return kSupportedOnnxPivotPairs
        .firstWhere((p) => p.sourceBcp == source && p.targetBcp == target);
  } catch (_) {
    return null;
  }
}

// ─── Loaded model bundle ─────────────────────────────────────────────────────

/// Parsed runtime configuration for an ONNX translation model.
///
/// Defaults match the legacy MarianMT / OPUS-MT convention so existing packs
/// without a `config.json` behave identically.
@visibleForTesting
class OnnxModelConfig {
  final int unkId;
  final int eosId;
  final int padId;
  final int? bosId;
  final int decoderStartTokenId;
  final bool addSourceEos;
  final bool mosesTokenize;
  final double minNewTokensFraction;
  final double repetitionPenalty;

  const OnnxModelConfig({
    required this.unkId,
    required this.eosId,
    required this.padId,
    this.bosId,
    required this.decoderStartTokenId,
    required this.addSourceEos,
    required this.mosesTokenize,
    required this.minNewTokensFraction,
    required this.repetitionPenalty,
  });

  factory OnnxModelConfig.fromVocabAndJson({
    required Map<String, int> sourceVocab,
    Map<String, dynamic>? configJson,
    required bool defaultMosesTokenize,
  }) {
    int? readInt(String key) => (configJson?[key] as num?)?.toInt();
    bool? readBool(String key) => configJson?[key] as bool?;
    double? readDouble(String key) => (configJson?[key] as num?)?.toDouble();

    final unkId = readInt('unk_token_id') ?? sourceVocab['<unk>'] ?? 1;
    final eosId = readInt('eos_token_id') ?? sourceVocab['</s>'] ?? 0;
    final padId = readInt('pad_token_id') ??
        sourceVocab['<pad>'] ??
        sourceVocab['<blank>'] ??
        (sourceVocab.length - 1);
    final bosId = readInt('bos_token_id');
    // Marian convention: decoder_start_token_id == pad_token_id.
    // QuickMT (EOLE) explicitly sets decoder_start_token_id = 2 ("<s>").
    final decoderStartTokenId = readInt('decoder_start_token_id') ?? padId;
    final addSourceEos = readBool('add_source_eos') ?? true;
    final mosesTokenize = readBool('moses_tokenize') ?? defaultMosesTokenize;
    final minNewTokensFraction =
        readDouble('min_new_tokens_fraction') ?? _kMinLengthFraction;
    final repetitionPenalty = readDouble('repetition_penalty') ?? 1.3;

    return OnnxModelConfig(
      unkId: unkId,
      eosId: eosId,
      padId: padId,
      bosId: bosId,
      decoderStartTokenId: decoderStartTokenId,
      addSourceEos: addSourceEos,
      mosesTokenize: mosesTokenize,
      minNewTokensFraction: minNewTokensFraction,
      repetitionPenalty: repetitionPenalty,
    );
  }
}

class _OnnxModelBundle {
  final OrtSession encoder;
  final OrtSession decoder;
  final OrtSession decoderWithPast;

  /// Segments raw text into SentencePiece *pieces* (strings). Only used for
  /// tokenization of the source language — the resulting piece strings must
  /// still be mapped through [vocab] to get the model's actual token IDs.
  final SentencePieceTokenizer sourceTokenizer;

  /// Source piece string -> model token ID (from `vocab.json`).
  final Map<String, int> vocab;

  /// Inverse of target vocabulary (`target_vocab.json` when present, otherwise
  /// `vocab.json`), for decoding generated token IDs back to pieces.
  final Map<int, String> idToPiece;

  final OnnxModelConfig config;

  int get unkId => config.unkId;
  int get eosId => config.eosId;
  int get padId => config.padId;
  int? get bosId => config.bosId;
  int get decoderStartTokenId => config.decoderStartTokenId;

  const _OnnxModelBundle({
    required this.encoder,
    required this.decoder,
    required this.decoderWithPast,
    required this.sourceTokenizer,
    required this.vocab,
    required this.idToPiece,
    required this.config,
  });

  Future<void> dispose() async {
    await encoder.close();
    await decoder.close();
    await decoderWithPast.close();
  }
}

// ─── Constants ─────────────────────────────────────────────────────────────────

/// Floor/ceiling for the generation length cap — see [_maxNewTokensFor].
const int _kMaxNewTokensFloor = 64;
const int _kMaxNewTokensCeiling = 256;

/// Scales the generation cap with input length so long merged OCR blocks
/// don't get silently cut off mid-sentence, while keeping the tight 64-token
/// cap (fast decode) for the short single-line text screen-OCR usually
/// produces.
int _maxNewTokensFor(int inputTokenCount) {
  return (inputTokenCount * 3).clamp(_kMaxNewTokensFloor, _kMaxNewTokensCeiling);
}

/// Fraction of the source token count that must be generated before EOS is
/// allowed. Verified against the real ONNX model: pure greedy decoding will
/// otherwise sometimes jump straight to EOS after translating only the
/// "easy" tail of a longer/compound source sentence (e.g. "I am building X,
/// and looking for Y" translates only the "looking for Y" half), silently
/// dropping earlier clauses with no error or indication.
const double _kMinLengthFraction = 0.5;

int _minNewTokensFor(int inputTokenCount) {
  return (inputTokenCount * _kMinLengthFraction).ceil().clamp(1, 1 << 30);
}

// ─── Moses English pre-tokenizer ─────────────────────────────────────────────

/// Matches a URL so it can be protected from punctuation-splitting below.
final RegExp _kUrlPattern = RegExp(r'https?://\S+');

/// Trailing punctuation that commonly attaches to a URL in prose (e.g. the
/// comma in "see https://example.com, thanks") but isn't actually part of it.
const String _kUrlTrailingPunctuation = '.,;:!?)]}"\'';

/// Applies a subset of the Moses tokenizer rules that the opus-mt-en-zh model
/// was trained with.  Without this step, SentencePiece produces wrong token IDs
/// and the translation quality degrades significantly.
///
/// Rules implemented (matching sacremoses behaviour for English source):
///  - Separate punctuation from adjacent words with spaces
///  - Expand common English contractions (n't, 've, 're, 'll, 'm, 's, 'd)
///  - Collapse multiple spaces and strip leading/trailing whitespace
///
/// URLs are protected from the punctuation-splitting step. Verified against
/// the real ONNX model: splitting "https://example.com" into stray
/// "http", "s", ":", "/", "/" fragments produces an encoder input so far
/// outside the model's training distribution that it silently drops
/// unrelated nearby clauses from the translation entirely (not just mangles
/// the URL itself) -- this isn't cosmetic, it corrupts the whole sentence.
String _mosesTokenizeEnglish(String text) {
  // 1. Unicode normalise (collapse no-break spaces etc.)
  final normalized = text.replaceAll(' ', ' ').replaceAll('​', '');

  // 2. Split into URL / non-URL segments, applying punctuation-splitting and
  //    contraction expansion only to the non-URL parts.
  final buffer = StringBuffer();
  int lastEnd = 0;
  for (final match in _kUrlPattern.allMatches(normalized)) {
    buffer.write(_splitPunctuationAndContractions(normalized.substring(lastEnd, match.start)));

    // Strip trailing punctuation off the greedy \S+ URL match -- it belongs
    // to the surrounding sentence, not the URL -- then split it normally.
    var url = match.group(0)!;
    var trailing = '';
    while (url.isNotEmpty && _kUrlTrailingPunctuation.contains(url[url.length - 1])) {
      trailing = url[url.length - 1] + trailing;
      url = url.substring(0, url.length - 1);
    }
    buffer.write(' $url ');
    buffer.write(_splitPunctuationAndContractions(trailing));

    lastEnd = match.end;
  }
  buffer.write(_splitPunctuationAndContractions(normalized.substring(lastEnd)));

  // 3. Collapse runs of whitespace and trim
  return buffer.toString().replaceAll(RegExp(r' {2,}'), ' ').trim();
}

/// Punctuation-spacing + contraction-expansion rules, applied only to
/// non-URL segments of the source text -- see [_mosesTokenizeEnglish].
String _splitPunctuationAndContractions(String text) {
  // Separate punctuation with spaces (Moses rule: add space before & after)
  //    Handled characters: . , ! ? ; : ( ) [ ] { } " -
  //    We deliberately skip apostrophe here -- handled separately below.
  var s = text.replaceAllMapped(
    RegExp(r'([.,!?;:(\[\]{}"\-])'),
    (m) => ' ${m[0]} ',
  );

  // English contractions -- must come after punctuation separation so that
  // the apostrophe is still attached to the word.
  // Order matters: longer suffixes first.
  final contractions = [
    (RegExp(r"n't", caseSensitive: false), " n't"),
    (RegExp(r"'ve", caseSensitive: false), " 've"),
    (RegExp(r"'re", caseSensitive: false), " 're"),
    (RegExp(r"'ll", caseSensitive: false), " 'll"),
    (RegExp(r"'m",  caseSensitive: false), " 'm"),
    (RegExp(r"'s",  caseSensitive: false), " 's"),
    (RegExp(r"'d",  caseSensitive: false), " 'd"),
  ];
  for (final (pattern, replacement) in contractions) {
    s = s.replaceAll(pattern, replacement);
  }

  return s;
}

// ─── Marian language-prefix token IDs ────────────────────────────────────────────

/// Token IDs for the language-direction prefix that MarianMT models require.
///
/// opus-mt-en-zh is multilingual and uses a shared source+target vocabulary.
/// The tokenizer prepends a special token (e.g. `>>cmn_Hans<<`) as the FIRST
/// source token to tell the model which language to generate.
/// Without this prefix the model defaults to the most probable Chinese
/// token (ID 18 = "\u548c" = "和") and produces garbage.
///
/// Token IDs sourced from the vocab.json of onnx-community/opus-mt-en-zh.
/// key  ->  prefix-token-id  (null means no prefix needed)
const Map<String, int?> _kLangPrefixTokenId = {
  'opus-mt-en-zh': 5,   // >>cmn_Hans<< (token 5 in shared vocab)
};


class _ModelLRUCache {
  final int maxSize;
  final _map = LinkedHashMap<String, _OnnxModelBundle>();

  _ModelLRUCache(this.maxSize);

  _OnnxModelBundle? get(String key) {
    if (!_map.containsKey(key)) return null;
    final value = _map.remove(key)!;
    _map[key] = value;
    return value;
  }

  Future<void> put(String key, _OnnxModelBundle bundle) async {
    if (_map.containsKey(key)) {
      await _map.remove(key)!.dispose();
    } else if (_map.length >= maxSize) {
      final oldest = _map.keys.first;
      await _map.remove(oldest)!.dispose();
      debugPrint('OnnxTranslation: Evicted "$oldest" from cache');
    }
    _map[key] = bundle;
  }

  Future<void> clear() async {
    for (final bundle in _map.values) {
      await bundle.dispose();
    }
    _map.clear();
  }
}

// ─── Main service ─────────────────────────────────────────────────────────────

class OnnxTranslationService {
  final _modelCache = _ModelLRUCache(2);
  final OnnxCrashGuard crashGuard;
  final Future<String?> Function() _lowMemoryReason;

  /// Called with an `onnx_skipped` reason whenever ONNX is skipped or
  /// downgraded (the provider logs it to Analytics/Crashlytics).
  void Function(String reason)? onSkipped;

  OnnxTranslationService({OnnxCrashGuard? crashGuard, Future<String?> Function()? lowMemoryReason})
      : crashGuard = crashGuard ?? OnnxCrashGuard(),
        _lowMemoryReason = lowMemoryReason ?? _platformLowMemoryReason;

  static const _memChannel = MethodChannel('flutter_onnxruntime');

  /// Loading a pack needs a few hundred MB; on a low-RAM device or when the
  /// system is already short on memory the process can be OOM-killed.
  static Future<String?> _platformLowMemoryReason() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _memChannel.invokeMethod<String>('lowMemoryReason');
    } catch (_) {
      return null;
    }
  }

  Future<Directory> _modelDir(String langPairKey) async {
    final appSupport = await getApplicationSupportDirectory();
    return Directory(p.join(appSupport.path, 'onnx_models', langPairKey));
  }

  /// Required local filenames for [langPairKey] on disk.
  @visibleForTesting
  static List<String> requiredFilesFor(String langPairKey) {
    final pair = kSupportedOnnxPairs.where((p) => p.key == langPairKey).firstOrNull;
    return [
      'encoder_model.onnx',
      'decoder_model.onnx',
      'decoder_with_past_model.onnx',
      'source.spm',
      'vocab.json',
      if (pair?.hasTargetVocab ?? false) 'target_vocab.json',
      if (pair?.hasConfigJson ?? false) 'config.json',
    ];
  }

  /// Returns true when all required model files are present on disk.
  Future<bool> isModelReady(String langPairKey) async {
    final dir = await _modelDir(langPairKey);
    if (!await dir.exists()) return false;
    for (final f in requiredFilesFor(langPairKey)) {
      if (!await File(p.join(dir.path, f)).exists()) return false;
    }
    return true;
  }

  // ── Loading ───────────────────────────────────────────────────────────────

  /// ONNX Runtime's default (ALL) optimization level fails to initialize
  /// the fp16 packs (ko-en, th-en, id-en): "Attempting to get index by a
  /// name which does not exist: InsertedPrecisionFreeCast_...", so those
  /// packs never translated anything. EXTENDED loads them; other packs keep
  /// the default.
  @visibleForTesting
  static String? graphOptimizationLevelFor(String langPairKey) {
    final pair = kSupportedOnnxPairs.where((p) => p.key == langPairKey).firstOrNull;
    return (pair?.useFp16 ?? false) ? 'extended' : null;
  }

  @visibleForTesting
  static List<OrtProvider> providersFor({required bool xnnpack}) =>
      xnnpack ? [OrtProvider.XNNPACK, OrtProvider.CPU] : [OrtProvider.CPU];

  Future<List<OrtSession>> _createSessions(
      OnnxRuntime ort, Directory dir, String langPairKey, {required bool xnnpack}) async {
    final sessionOptions = OrtSessionOptions(
      providers: providersFor(xnnpack: xnnpack),
      graphOptimizationLevel: graphOptimizationLevelFor(langPairKey),
    );
    final created = <OrtSession>[];
    try {
      // createSession(path) is the correct API for file-system paths
      for (final f in ['encoder_model.onnx', 'decoder_model.onnx', 'decoder_with_past_model.onnx']) {
        created.add(await ort.createSession(p.join(dir.path, f), options: sessionOptions));
      }
      return created;
    } catch (_) {
      for (final s in created) {
        try { await s.close(); } catch (_) {}
      }
      rethrow;
    }
  }

  Future<_OnnxModelBundle> _loadModel(String langPairKey) async {
    final cached = _modelCache.get(langPairKey);
    if (cached != null) return cached;

    debugPrint('OnnxTranslation: Loading "$langPairKey"...');
    final dir = await _modelDir(langPairKey);
    final ort = OnnxRuntime();

    // XNNPACK is a CPU-optimized kernel backend that's a reliable win for
    // already-quantized (int8) models like ours — unlike NNAPI, which
    // delegates to whatever NPU/GPU driver the device ships and can
    // silently fall back to (slower) per-node CPU execution, or even
    // underperform outright, on transformer graphs many OEM drivers don't
    // fully support. Listing CPU after it is just the required fallback
    // for any op XNNPACK itself doesn't implement — ORT handles that
    // per-node automatically.
    // After a native crash inside ONNX (see OnnxCrashGuard) XNNPACK is
    // dropped: SIGILLs in libonnxruntime.so point at CPU-specific kernels.
    final useXnnpack = !await crashGuard.cpuOnly();
    if (!useXnnpack) onSkipped?.call('crash_marker_cpu');
    List<OrtSession> sessions;
    try {
      sessions = await _createSessions(ort, dir, langPairKey, xnnpack: useXnnpack);
    } catch (e) {
      if (!useXnnpack) rethrow;
      debugPrint('OnnxTranslation: XNNPACK load failed ($e), retrying on CPU');
      onSkipped?.call('xnnpack_load_failed_cpu');
      sessions = await _createSessions(ort, dir, langPairKey, xnnpack: false);
    }
    final [encoder, decoder, decoderWithPast] = sessions;

    // source.spm is used only for *segmentation* into pieces (strings); the
    // resulting pieces are then mapped through vocab.json below to get the
    // model's real token IDs — the .spm file's own internal piece IDs do NOT
    // match the ONNX model's embedding table and must never be used directly.
    final sourceTokenizer = SentencePieceTokenizer.fromModelFileSync(
      p.join(dir.path, 'source.spm'),
    );

    final vocabJson = jsonDecode(
      await File(p.join(dir.path, 'vocab.json')).readAsString(),
    ) as Map<String, dynamic>;
    final vocab = <String, int>{
      for (final entry in vocabJson.entries) entry.key: (entry.value as num).toInt(),
    };

    final targetVocabFile = File(p.join(dir.path, 'target_vocab.json'));
    final Map<int, String> idToPiece;
    if (await targetVocabFile.exists()) {
      final targetVocabJson =
          jsonDecode(await targetVocabFile.readAsString()) as Map<String, dynamic>;
      idToPiece = <int, String>{
        for (final entry in targetVocabJson.entries)
          (entry.value as num).toInt(): entry.key,
      };
    } else {
      idToPiece = <int, String>{
        for (final entry in vocab.entries) entry.value: entry.key,
      };
    }

    final configFile = File(p.join(dir.path, 'config.json'));
    Map<String, dynamic>? configJson;
    if (await configFile.exists()) {
      configJson =
          jsonDecode(await configFile.readAsString()) as Map<String, dynamic>;
    }
    final pair = kSupportedOnnxPairs.where((p) => p.key == langPairKey).firstOrNull;
    final config = OnnxModelConfig.fromVocabAndJson(
      sourceVocab: vocab,
      configJson: configJson,
      defaultMosesTokenize: pair?.sourceBcp == 'en',
    );

    final bundle = _OnnxModelBundle(
      encoder: encoder,
      decoder: decoder,
      decoderWithPast: decoderWithPast,
      sourceTokenizer: sourceTokenizer,
      vocab: vocab,
      idToPiece: idToPiece,
      config: config,
    );
    await _modelCache.put(langPairKey, bundle);
    debugPrint('OnnxTranslation: "$langPairKey" loaded.');
    return bundle;
  }

  // ── Public API ────────────────────────────────────────────────────────────

  /// Translate [text] using a locally-stored ONNX MarianMT model.
  ///
  /// Falls back to a pivot pair (e.g. zh→en→es) when no direct model exists
  /// for the requested language pair — see [kSupportedOnnxPivotPairs].
  ///
  /// Throws [OnnxModelNotReadyException] when the model hasn't been downloaded.
  Future<String> translateText({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
  }) async {
    if (await crashGuard.disabled()) {
      throw const OnnxUnavailableException('crash_marker_disabled');
    }
    return crashGuard.guard(() => _translate(text, sourceLanguage, targetLanguage));
  }

  Future<String> _translate(String text, String sourceLanguage, String targetLanguage) async {
    final pair = findOnnxPair(sourceLanguage, targetLanguage);
    if (pair == null) {
      final pivot = findOnnxPivotPair(sourceLanguage, targetLanguage);
      if (pivot == null) {
        throw UnsupportedError(
            'OnnxTranslation: No model for $sourceLanguage → $targetLanguage');
      }
      final intermediate = await _translateWithPair(text, pivot.firstHop);
      return _translateWithPair(intermediate, pivot.secondHop);
    }
    return _translateWithPair(text, pair);
  }

  Future<String> _translateWithPair(String text, OnnxLangPair pair) async {
    if (!await isModelReady(pair.key)) {
      throw OnnxModelNotReadyException(pair.key);
    }
    if (_modelCache.get(pair.key) == null) {
      final reason = await _lowMemoryReason();
      if (reason != null) throw OnnxUnavailableException(reason);
    }
    final bundle = await _loadModel(pair.key);
    // Look up the language-prefix token ID for this model pair (may be null).
    final langPrefixId = _kLangPrefixTokenId[pair.key];
    return _runInference(
        bundle: bundle,
        sourceText: text,
        langPrefixId: langPrefixId,
        isEnglishSource: pair.sourceBcp == 'en');
  }

  // ── Encoder-decoder loop ──────────────────────────────────────────────────

  static Future<String> _runInference({
    required _OnnxModelBundle bundle,
    required String sourceText,
    int? langPrefixId,
    required bool isEnglishSource,
  }) async {
    final sw = Stopwatch()..start();
    debugPrint('[ONNX] Translating "$sourceText"');

    // ── 1. Tokenize source ────────────────────────────────────────────────────
    // Moses pre-tokenize first (sacremoses normalization for English) — only
    // valid for an actual English source. Applying English punctuation-
    // splitting/contraction rules to e.g. Chinese or Japanese source text
    // (whenever it contains ordinary ASCII punctuation, which real
    // screenshots do constantly) feeds the model an input outside its
    // training distribution and silently degrades translation quality with
    // no visible error.
    final preprocessed =
        (isEnglishSource && bundle.config.mosesTokenize) ? _mosesTokenizeEnglish(sourceText) : sourceText;
    debugPrint('[ONNX] Pre-tokenized: "$preprocessed"');

    final pieces = bundle.sourceTokenizer.tokenize(preprocessed);
    debugPrint('[ONNX] SPM pieces (${pieces.length}): $pieces');
    if (pieces.isEmpty) return '';

    final inputIds = encodePiecesToIds(
      pieces,
      vocab: bundle.vocab,
      config: bundle.config,
      langPrefixId: langPrefixId,
    );
    debugPrint('[ONNX] Vocab-mapped tokens: $inputIds');
    final attnMask = List<int>.filled(inputIds.length, 1);

    // Greedy decoding with no beam search will happily emit EOS after only
    // translating the "easy" tail of a longer/compound sentence, silently
    // dropping earlier clauses (verified: forcing a minimum length recovers
    // the dropped content without needing full beam search). Block EOS until
    // minNewTokensFraction of source length has been generated (0 for QuickMT).
    final minNewTokens = bundle.config.minNewTokensFraction <= 0
        ? 0
        : (inputIds.length * bundle.config.minNewTokensFraction).floor();
    final maxNewTokens = _maxNewTokensFor(inputIds.length);

    final inputIdsTensor = await OrtValue.fromList(
        Int64List.fromList(inputIds), [1, inputIds.length]);
    final attnMaskTensor = await OrtValue.fromList(
        Int64List.fromList(attnMask), [1, attnMask.length]);
    final decStartTensor = await OrtValue.fromList(
        Int64List.fromList([bundle.decoderStartTokenId]), [1, 1]);

    // All OrtValues that must be freed at the end
    final toRelease = <OrtValue>[inputIdsTensor, attnMaskTensor, decStartTensor];

    // ── 2. Encoder ────────────────────────────────────────────────────────────
    // Build inputs strictly from session.inputNames
    final encMap = <String, OrtValue>{};
    for (final name in bundle.encoder.inputNames) {
      if (name.contains('input_ids'))      encMap[name] = inputIdsTensor;
      else if (name.contains('attention_mask')) encMap[name] = attnMaskTensor;
    }
    final encOut = await bundle.encoder.run(
      encMap.isNotEmpty ? encMap : {'input_ids': inputIdsTensor, 'attention_mask': attnMaskTensor},
    );

    // The encoder's primary output is last_hidden_state (or the first output)
    final encHidden = encOut['last_hidden_state'] ??
        (encOut.isNotEmpty ? encOut.values.first : null);
    for (final v in encOut.values) {
      if (v != null && v != encHidden) toRelease.add(v);
    }
    if (encHidden != null) toRelease.add(encHidden);
    if (encHidden == null) {
      for (final v in toRelease) v.dispose();
      return '';
    }

    // ── 3. First decoder step ─────────────────────────────────────────────────
    // decoder_model inputs: input_ids, encoder_hidden_states, encoder_attention_mask
    final dec1Map = <String, OrtValue>{};
    for (final name in bundle.decoder.inputNames) {
      if (name == 'input_ids' || name.contains('input_ids')) {
        dec1Map[name] = decStartTensor;
      } else if (name.contains('hidden_states') || name.contains('encoder_hidden')) {
        dec1Map[name] = encHidden;
      } else if (name.contains('attention_mask')) {
        dec1Map[name] = attnMaskTensor;
      }
    }
    final firstOut = await bundle.decoder.run(
      dec1Map.isNotEmpty ? dec1Map : {
        'input_ids': decStartTensor,
        'encoder_hidden_states': encHidden,
        'encoder_attention_mask': attnMaskTensor,
      },
    );

    final logits0 = firstOut['logits'] ??
        (firstOut.isNotEmpty ? firstOut.values.first : null);
    if (logits0 == null) {
      for (final v in toRelease) v.dispose();
      for (final v in firstOut.values) { v?.dispose(); }
      return '';
    }

    final List<int> generated = [];
    final firstToken = await _argmaxLast(logits0, generated,
        eosId: bundle.eosId,
        padId: bundle.padId,
        minNewTokens: minNewTokens,
        repetitionPenalty: bundle.config.repetitionPenalty);
    generated.add(firstToken);
    debugPrint('[ONNX] Step 0 -> token $firstToken');

    // Extract past_key_values from first decoder output
    var pastKV = _renamePresentToPast(firstOut);
    for (final v in firstOut.values) {
      if (v != null && v != logits0 && !pastKV.containsValue(v)) toRelease.add(v);
    }
    toRelease.add(logits0);

    // ── 4. Autoregressive loop ────────────────────────────────────────────────
    // decoder_with_past inputs: input_ids, encoder_attention_mask, past_key_values.*
    // NOTE: decoder_with_past does NOT take encoder_hidden_states — those are
    //       already "baked into" the past encoder key/values.
    // Cap scales with input length: a fixed 64-token cap silently truncates
    // (no ellipsis, no error — it just stops) once the OCR merging step
    // glues multiple lines/bubbles into one longer source text.
    //
    // Also stop on padId: verified against the real opus-mt-id-en model that
    // it can start oscillating between a real word and the PAD token
    // mid-generation on very short/low-information inputs (e.g. a bare
    // "Halo" greeting) — PAD is never a legitimate generated token, and left
    // unchecked this loops all the way to maxNewTokens, producing a wall of
    // repeated garbage once PAD is stripped back out at decode time.
    for (int step = 1; step < maxNewTokens; step++) {
      if (generated.last == bundle.eosId || generated.last == bundle.padId) break;

      final stepTok = await OrtValue.fromList(
          Int64List.fromList([generated.last]), [1, 1]);

      // Build strictly from session.inputNames
      final stepMap = <String, OrtValue>{};
      for (final name in bundle.decoderWithPast.inputNames) {
        if (pastKV.containsKey(name)) {
          stepMap[name] = pastKV[name]!;
        } else if (name == 'input_ids' || name.contains('input_ids')) {
          stepMap[name] = stepTok;
        } else if (name.contains('attention_mask')) {
          // encoder_attention_mask — use the source attention mask
          stepMap[name] = attnMaskTensor;
        }
        // encoder_hidden_states is intentionally NOT passed to decoder_with_past
      }

      final stepOut = await bundle.decoderWithPast.run(
        stepMap.isNotEmpty ? stepMap : {
          'input_ids': stepTok,
          'encoder_attention_mask': attnMaskTensor,
          ...pastKV,
        },
      );

      final stepLogits = stepOut['logits'] ??
          (stepOut.isNotEmpty ? stepOut.values.first : null);
      if (stepLogits == null) {
        for (final v in stepOut.values) { v?.dispose(); }
        toRelease.add(stepTok);
        break;
      }

      final nextToken = await _argmaxLast(stepLogits, generated,
          eosId: bundle.eosId,
          padId: bundle.padId,
          minNewTokens: minNewTokens,
          repetitionPenalty: bundle.config.repetitionPenalty);
      generated.add(nextToken);
      debugPrint('[ONNX] Step $step -> token $nextToken');

      // Rotate past_key_values: new replaces old
      final newPastKV = _renamePresentToPast(stepOut);
      for (final key in pastKV.keys) {
        if (newPastKV.containsKey(key)) {
          pastKV[key]?.dispose(); // release old KV that was just replaced
        } else {
          newPastKV[key] = pastKV[key]!; // keep encoder KV (doesn't change)
        }
      }
      pastKV = newPastKV;

      toRelease.add(stepTok);
      toRelease.add(stepLogits);
      for (final v in stepOut.values) {
        if (v != null && v != stepLogits && !pastKV.containsValue(v)) {
          toRelease.add(v);
        }
      }
    }

    // ── 5. Release all tensors ─────────────────────────────────────────────────
    for (final v in toRelease) { v.dispose(); }
    for (final v in pastKV.values) { v.dispose(); }

    // ── 6. Decode output token IDs ─────────────────────────────────────────────
    // Map generated IDs back to pieces via target_vocab.json (or vocab.json for
    // shared-vocab MarianMT models), NOT via target.spm internal piece IDs.
    final result = decodeIdsToText(
      generated,
      idToPiece: bundle.idToPiece,
      config: bundle.config,
    );
    debugPrint('[ONNX] Done in ${sw.elapsedMilliseconds}ms -> "$result"');
    return result;
  }

  /// Maps SentencePiece pieces to model input token IDs according to [config].
  @visibleForTesting
  static List<int> encodePiecesToIds(
    List<String> pieces, {
    required Map<String, int> vocab,
    required OnnxModelConfig config,
    int? langPrefixId,
  }) {
    var inputIds = [for (final piece in pieces) vocab[piece] ?? config.unkId];
    if (langPrefixId != null) {
      inputIds = [langPrefixId, ...inputIds];
    }
    if (config.addSourceEos) {
      inputIds = [...inputIds, config.eosId];
    }
    return inputIds;
  }

  /// Decodes generated token IDs into clean output text using [idToPiece].
  @visibleForTesting
  static String decodeIdsToText(
    List<int> generated, {
    required Map<int, String> idToPiece,
    required OnnxModelConfig config,
  }) {
    final specialIds = <int>{
      config.eosId,
      config.padId,
      config.unkId,
      if (config.bosId != null) config.bosId!,
    };
    final cleanIds = generated.where((id) => !specialIds.contains(id)).toList();
    if (cleanIds.isEmpty) return '';
    return cleanIds
        .map((id) => idToPiece[id] ?? '')
        .join()
        .replaceAll('▁', ' ')
        .trim();
  }

  /// Greedy argmax at the last token position of logits with repetition
  /// penalty.
  ///
  /// - EOS is suppressed until [minNewTokens] tokens have been generated —
  ///   without this, greedy decoding will happily jump straight to EOS after
  ///   translating only the "easy" tail of a longer/compound sentence,
  ///   silently dropping earlier clauses.
  /// - PAD is always excluded from candidates, not just treated as a stop
  ///   signal after the fact. Verified against the real opus-mt-ja-pt model:
  ///   its PAD logit can be the single highest-scoring candidate at the very
  ///   FIRST decode step (a quantization artifact), which — if only handled
  ///   as a post-hoc stop condition — produces an empty translation instead
  ///   of forcing the decoder toward the real next-best (actual) token.
  static Future<int> _argmaxLast(
    OrtValue logits,
    List<int> generated, {
    required int eosId,
    required int padId,
    required int minNewTokens,
    double repetitionPenalty = 1.3,
  }) async {
    final rawData = await logits.asFlattenedList();
    final vocabSize = logits.shape[2];
    final offset = rawData.length - vocabSize;
    final generatedSet = generated.toSet();
    final suppressEos = generated.length < minNewTokens;

    int best = 0;
    double bestVal = double.negativeInfinity;

    for (int i = 0; i < vocabSize; i++) {
      if (i == padId) continue;
      if (i == eosId && suppressEos) continue;
      double val = (rawData[offset + i] as num).toDouble();
      if (repetitionPenalty > 1.0 && generatedSet.contains(i)) {
        val = val < 0 ? val * repetitionPenalty : val / repetitionPenalty;
      }
      if (val > bestVal) { bestVal = val; best = i; }
    }
    return best;
  }

  /// Renames "present.X" → "past_key_values.X" for decoder_with_past.
  static Map<String, OrtValue> _renamePresentToPast(
      Map<String, OrtValue?> outputs) {
    return {
      for (final entry in outputs.entries)
        if (entry.key.startsWith('present.') && entry.value != null)
          entry.key.replaceFirst('present.', 'past_key_values.'): entry.value!,
    };
  }


  Future<void> dispose() async {
    await _modelCache.clear();
  }
}

// ─── Exception ────────────────────────────────────────────────────────────────

class OnnxModelNotReadyException implements Exception {
  final String langPairKey;
  const OnnxModelNotReadyException(this.langPairKey);

  @override
  String toString() =>
      'OnnxModelNotReadyException: Model "$langPairKey" is not downloaded yet.';
}

/// ONNX is skipped on this device (repeated native crashes or low memory);
/// callers fall back to ML Kit.
class OnnxUnavailableException implements Exception {
  final String reason;
  const OnnxUnavailableException(this.reason);

  @override
  String toString() => 'OnnxUnavailableException: $reason';
}
