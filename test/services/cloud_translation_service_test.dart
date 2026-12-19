import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:screen_translate/services/cloud_translation_service.dart';

class _FakeHttpClient extends http.BaseClient {
  _FakeHttpClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
      handler;
  http.BaseRequest? lastRequest;
  String? lastBody;
  int callCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    callCount++;
    lastRequest = request;
    if (request is http.Request) lastBody = request.body;
    return handler(request);
  }
}

http.StreamedResponse _ndjson(List<String> lines, {int status = 200}) {
  final bytes = utf8.encode(lines.map((l) => '$l\n').join());
  // Split into awkward chunks, including inside multi-byte characters.
  final chunks = <List<int>>[];
  var offset = 0;
  for (final size in [1, 2, 3, 5, 8, 13, 21]) {
    if (offset >= bytes.length) break;
    final end = (offset + size).clamp(0, bytes.length);
    chunks.add(bytes.sublist(offset, end));
    offset = end;
  }
  if (offset < bytes.length) chunks.add(bytes.sublist(offset));
  return http.StreamedResponse(
    Stream.fromIterable(chunks),
    status,
    headers: {'content-type': 'application/x-ndjson'},
  );
}

CloudTranslationService _service(_FakeHttpClient client) =>
    CloudTranslationService(
      client: client,
      endpoint: Uri.parse('https://example.test/v1/translate/stream'),
      apiKeyProvider: () => 'test-key',
      installIdProvider: () async => 'install-123',
      idleTimeout: const Duration(seconds: 2),
    );

void main() {
  group('parseNdjson', () {
    test('handles lines and UTF-8 split across chunks', () async {
      final bytes = utf8.encode(
          '{"index":0,"translation":"待って"}\n{"done":true,"engine":"hy-mt2"}\n');
      final events = await CloudTranslationService.parseNdjson(
        Stream.fromIterable([
          bytes.sublist(0, 31),
          bytes.sublist(31, 33), // inside a multi-byte character
          bytes.sublist(33),
        ]),
      ).toList();
      expect(events, [
        {'index': 0, 'translation': '待って'},
        {'done': true, 'engine': 'hy-mt2'},
      ]);
    });
  });

  group('language codes', () {
    test('normalizes aliases and rejects unsupported pairs', () {
      expect(CloudTranslationService.normalizeLanguageCode('zh-Hans'), 'zh');
      expect(CloudTranslationService.normalizeLanguageCode('zh_HK'), 'zh-TW');
      expect(CloudTranslationService.normalizeLanguageCode('fil'), 'tl');
      expect(CloudTranslationService.supportsLanguagePair('ja', 'en'), isTrue);
      expect(CloudTranslationService.supportsLanguagePair('auto', 'zh-TW'),
          isTrue);
      expect(CloudTranslationService.supportsLanguagePair('af', 'en'), isFalse);
    });
  });

  group('chunkIndices', () {
    test('splits by count and chars, isolates oversize texts', () {
      final texts = [
        ...List.filled(51, 'a'),
        'x' * 2001,
        ...List.filled(8, 'y' * 1500),
        'z' * 1500,
      ];
      final result = CloudTranslationService.chunkIndices(
          texts, List.generate(texts.length, (i) => i));
      expect(result.oversize, {51});
      expect(result.chunks.first.length, 50);
      expect(result.chunks.map((c) => c.length), [50, 8, 2]);
    });
  });

  group('translateBatchStream', () {
    test('sends auth/install headers and streams batch results', () async {
      final client = _FakeHttpClient((_) async => _ndjson([
            '{"index":0,"translation":"Wait!"}',
            '{"index":1,"translation":"Sorry."}',
            '{"done":true,"engine":"hy-mt2","count":2,"latency_ms":10}',
          ]));
      final service = _service(client);

      final updates = await service.translateBatchStream(
        texts: ['待って！', 'ごめん'],
        sourceLanguage: 'ja',
        targetLanguage: 'en',
      ).toList();

      expect(updates.map((u) => u.translation), ['Wait!', 'Sorry.']);
      expect(service.lastEngine, 'hy-mt2');
      expect(client.lastRequest!.headers['Authorization'], 'Bearer test-key');
      expect(client.lastRequest!.headers['X-Install-Id'], 'install-123');
      final body = jsonDecode(client.lastBody!) as Map<String, dynamic>;
      expect(body['source'], 'ja');
      expect(body['texts'], ['待って！', 'ごめん']);
    });

    test('single text accumulates deltas and final text wins', () async {
      final client = _FakeHttpClient((_) async => _ndjson([
            '{"index":0,"delta":"老"}',
            '{"index":0,"delta":"灯塔"}',
            '{"done":true,"engine":"hy-mt2","count":1,"translation":"老灯塔。"}',
          ]));
      final updates = await _service(client).translateBatchStream(
        texts: ['The old lighthouse.'],
        sourceLanguage: 'en',
        targetLanguage: 'zh',
      ).toList();
      expect(updates.map((u) => (u.translation, u.isDelta)), [
        ('老', true),
        ('老灯塔', true),
        ('老灯塔。', false),
      ]);
    });

    test('cached and empty texts do not hit the network again', () async {
      final client = _FakeHttpClient((_) async => _ndjson([
            '{"index":0,"translation":"Wait!"}',
            '{"done":true,"engine":"hy-mt2","count":1}',
          ]));
      final service = _service(client);
      await service.translateBatch(
          texts: ['待って！'], sourceLanguage: 'ja', targetLanguage: 'en');
      final second = await service.translateBatch(
          texts: ['待って！', ''], sourceLanguage: 'ja', targetLanguage: 'en');
      expect(second, ['Wait!', '']);
      expect(client.callCount, 1);
    });

    test('maps HTTP errors to typed failures', () async {
      for (final (status, kind) in [
        (401, CloudTranslationFailureKind.unauthorized),
        (429, CloudTranslationFailureKind.rateLimited),
        (503, CloudTranslationFailureKind.unavailable),
      ]) {
        final client = _FakeHttpClient((_) async => http.StreamedResponse(
              Stream.value(utf8.encode('{"error":"nope"}')),
              status,
              headers: {'retry-after': '7'},
            ));
        await expectLater(
          _service(client).translateBatch(
              texts: ['hi'], sourceLanguage: 'en', targetLanguage: 'ja'),
          throwsA(isA<CloudTranslationException>()
              .having((e) => e.kind, 'kind', kind)
              .having((e) => e.statusCode, 'statusCode', status)),
        );
      }
    });

    test('mid-stream error keeps emitted results and reports partial',
        () async {
      final client = _FakeHttpClient((_) async => _ndjson([
            '{"index":0,"translation":"Wait!"}',
            '{"error":"engine_failed"}',
          ]));
      final updates = <CloudTranslationUpdate>[];
      await expectLater(
        _service(client).translateBatchStream(
          texts: ['待って！', 'ごめん'],
          sourceLanguage: 'ja',
          targetLanguage: 'en',
        ).forEach(updates.add),
        throwsA(isA<CloudTranslationException>()
            .having((e) => e.kind, 'kind', CloudTranslationFailureKind.partial)
            .having((e) => e.completedIndices, 'completed', {0})),
      );
      expect(updates.single.translation, 'Wait!');
    });

    test('idle stream times out as unavailable', () async {
      final controller = StreamController<List<int>>();
      final client = _FakeHttpClient(
          (_) async => http.StreamedResponse(controller.stream, 200));
      final service = CloudTranslationService(
        client: client,
        apiKeyProvider: () => 'test-key',
        installIdProvider: () async => 'install-123',
        idleTimeout: const Duration(milliseconds: 50),
      );
      await expectLater(
        service.translateBatch(
            texts: ['hi'], sourceLanguage: 'en', targetLanguage: 'ja'),
        throwsA(isA<CloudTranslationException>().having(
            (e) => e.kind, 'kind', CloudTranslationFailureKind.unavailable)),
      );
      await controller.close();
    });

    test('cancelAll invalidates an in-flight stream', () async {
      final controller = StreamController<List<int>>();
      final client = _FakeHttpClient(
          (_) async => http.StreamedResponse(controller.stream, 200));
      final service = _service(client);
      final future = service.translateBatchStream(
          texts: ['hi'], sourceLanguage: 'en', targetLanguage: 'ja').toList();
      await pumpEventQueue();
      service.cancelAll();
      controller.add(utf8.encode('{"index":0,"delta":"や"}\n'));
      await expectLater(
        future,
        throwsA(isA<CloudTranslationException>().having(
            (e) => e.kind, 'kind', CloudTranslationFailureKind.cancelled)),
      );
      await controller.close();
    });
  });
}
