import 'package:flutter_test/flutter_test.dart';
import 'package:screen_translate/services/model_download_service.dart';
import 'package:screen_translate/services/onnx_translation_service.dart';

void main() {
  group('QuickMT pair & pivot registration', () {
    test('en -> th resolves directly to quickmt-en-th', () {
      final pair = findOnnxPair('en', 'th');
      expect(pair, isNotNull);
      expect(pair!.key, 'quickmt-en-th');
      expect(pair.customRepo, 'fuji246/small-translation');
      expect(pair.hasTargetVocab, isTrue);
      expect(pair.hasConfigJson, isTrue);
      expect(pair.pivotOnly, isFalse);
      expect(kOnnxPackDownloadMb['quickmt-en-th'], 260);
    });

    test('ko -> th resolves to quickmt-ko-en -> quickmt-en-th pivot', () {
      expect(findOnnxPair('ko', 'th'), isNull);
      final pivot = findOnnxPivotPair('ko', 'th');
      expect(pivot, isNotNull);
      expect(pivot!.firstHopKey, 'quickmt-ko-en');
      expect(pivot.secondHopKey, 'quickmt-en-th');
      expect(pivot.firstHop.key, 'quickmt-ko-en');
      expect(pivot.firstHop.pivotOnly, isTrue);
      expect(pivot.firstHop.hasTargetVocab, isTrue);
      expect(pivot.firstHop.hasConfigJson, isTrue);
      expect(pivot.secondHop.key, 'quickmt-en-th');
      expect(kOnnxPackDownloadMb['quickmt-ko-en'], 260);
    });

    test('ko -> en stays backward compatible with opus-mt-ko-en', () {
      final pair = findOnnxPair('ko', 'en');
      expect(pair, isNotNull);
      expect(pair!.key, 'opus-mt-ko-en');
      expect(pair.useFp16, isTrue);
    });
  });

  group('OnnxModelConfig & dual-vocab encoding/decoding', () {
    test('defaults match legacy MarianMT convention when config.json is absent', () {
      final vocab = {'</s>': 0, '<unk>': 1, '<pad>': 59999, '▁Hello': 10};
      final cfg = OnnxModelConfig.fromVocabAndJson(
        sourceVocab: vocab,
        configJson: null,
        defaultMosesTokenize: true,
      );
      expect(cfg.eosId, 0);
      expect(cfg.unkId, 1);
      expect(cfg.padId, 59999);
      expect(cfg.bosId, isNull);
      expect(cfg.decoderStartTokenId, 59999);
      expect(cfg.addSourceEos, isTrue);
      expect(cfg.mosesTokenize, isTrue);
      expect(cfg.minNewTokensFraction, 0.5);
      expect(cfg.repetitionPenalty, 1.3);

      final ids = OnnxTranslationService.encodePiecesToIds(
        ['▁Hello'],
        vocab: vocab,
        config: cfg,
      );
      expect(ids, [10, 0]);
    });

    test('parses QuickMT config.json and decodes via separate target_vocab', () {
      final srcVocab = {'<unk>': 0, '<blank>': 1, '<s>': 2, '</s>': 3, '▁Turn': 42, '▁on': 43};
      final tgtIdToPiece = {0: '<unk>', 1: '<blank>', 2: '<s>', 3: '</s>', 100: '▁เปิด', 101: 'การแจ้งเตือน'};
      final cfg = OnnxModelConfig.fromVocabAndJson(
        sourceVocab: srcVocab,
        configJson: {
          'decoder_start_token_id': 2,
          'bos_token_id': 2,
          'eos_token_id': 3,
          'pad_token_id': 1,
          'unk_token_id': 0,
          'add_source_eos': false,
          'moses_tokenize': false,
          'min_new_tokens_fraction': 0.0,
          'repetition_penalty': 1.0,
        },
        defaultMosesTokenize: true,
      );
      expect(cfg.decoderStartTokenId, 2);
      expect(cfg.bosId, 2);
      expect(cfg.eosId, 3);
      expect(cfg.padId, 1);
      expect(cfg.unkId, 0);
      expect(cfg.addSourceEos, isFalse);
      expect(cfg.mosesTokenize, isFalse);
      expect(cfg.minNewTokensFraction, 0.0);
      expect(cfg.repetitionPenalty, 1.0);

      final encoded = OnnxTranslationService.encodePiecesToIds(
        ['▁Turn', '▁on', '▁unknown_piece'],
        vocab: srcVocab,
        config: cfg,
      );
      expect(encoded, [42, 43, 0]); // no trailing EOS

      final decoded = OnnxTranslationService.decodeIdsToText(
        [2, 100, 101, 3],
        idToPiece: tgtIdToPiece,
        config: cfg,
      );
      expect(decoded, 'เปิดการแจ้งเตือน');
    });
  });

  group('Download plan & required files', () {
    test('QuickMT packs download all 7 files from fuji246/small-translation', () {
      for (final key in ['quickmt-en-th', 'quickmt-ko-en']) {
        final plan = ModelDownloadService.onnxDownloadPlan(key);
        expect(plan.baseUrl, 'https://huggingface.co/fuji246/small-translation/resolve/main/$key');
        expect(plan.filesToDownload.keys, containsAll([
          'encoder_model_quantized.onnx',
          'decoder_model_quantized.onnx',
          'decoder_with_past_model_quantized.onnx',
          'source.spm',
          'vocab.json',
          'target_vocab.json',
          'config.json',
        ]));
        expect(OnnxTranslationService.requiredFilesFor(key), containsAll([
          'encoder_model.onnx',
          'decoder_model.onnx',
          'decoder_with_past_model.onnx',
          'source.spm',
          'vocab.json',
          'target_vocab.json',
          'config.json',
        ]));
      }
    });

    test('Legacy OPUS-MT packs keep 5-file download and readiness contract', () {
      final plan = ModelDownloadService.onnxDownloadPlan('opus-mt-en-zh');
      expect(plan.baseUrl, 'https://huggingface.co/onnx-community/opus-mt-en-zh/resolve/main');
      expect(plan.filesToDownload.length, 5);
      expect(OnnxTranslationService.requiredFilesFor('opus-mt-en-zh').length, 5);
    });
  });

  group('CC-BY-4.0 attribution', () {
    test('includes required QuickMT model names and CC BY 4.0 license URL', () {
      expect(kQuickMtAttributionText, contains('quickmt/quickmt-en-th'));
      expect(kQuickMtAttributionText, contains('quickmt/quickmt-ko-en'));
      expect(kQuickMtAttributionText, contains('CC BY 4.0'));
      expect(kQuickMtAttributionText, contains('https://creativecommons.org/licenses/by/4.0/'));
    });
  });
}
