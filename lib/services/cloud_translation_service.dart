import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_api_key.dart';

enum CloudTranslationFailureKind {
  unauthorized,
  rateLimited,
  unavailable,
  invalid,
  cancelled,
  partial,
}

/// A typed failure from the built-in cloud translator. The provider uses
/// [kind] to decide whether to fall back to Quick; it never shows [message]
/// directly in the overlay.
class CloudTranslationException implements Exception {
  const CloudTranslationException(
    this.kind,
    this.message, {
    this.statusCode,
    this.retryAfter,
    this.completedIndices = const {},
  });

  final CloudTranslationFailureKind kind;
  final String message;
  final int? statusCode;
  final Duration? retryAfter;

  /// Indices that were already emitted before a partial failure.
  final Set<int> completedIndices;

  @override
  String toString() => 'CloudTranslationException($kind, $message)';
}

/// One streamed result. For a single-text request the server sends token
/// deltas; [translation] is the cumulative text so far and [isDelta] is
/// true until the authoritative final update for that index.
class CloudTranslationUpdate {
  const CloudTranslationUpdate({
    required this.index,
    required this.translation,
    this.isDelta = false,
    this.engine,
  });

  final int index;
  final String translation;
  final bool isDelta;
  final String? engine;
}

/// Built-in cloud translation via translate.wtao.top.
///
/// The whole screen is sent as one numbered batch (chunked only when it
/// exceeds the API limits), so the model sees neighbouring bubbles as
/// context. Results stream back per completed bubble. Callers must merge
/// OCR fragments from the same bubble before calling: the OCR layer already
/// does that spatial merge and vertical-column reading-order handling.
class CloudTranslationService {
  CloudTranslationService({
    http.Client? client,
    Uri? endpoint,
    String Function()? apiKeyProvider,
    Future<String> Function()? installIdProvider,
    this.idleTimeout = const Duration(seconds: 12),
    this.connectTimeout = const Duration(seconds: 15),
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _endpoint = endpoint ??
            Uri.parse('https://translate.wtao.top/v1/translate/stream'),
        _apiKeyProvider = apiKeyProvider ?? cloudTranslationApiKey,
        _installIdProvider = installIdProvider ?? _loadOrCreateInstallId;

  final http.Client _client;
  final bool _ownsClient;
  final Uri _endpoint;
  final String Function() _apiKeyProvider;
  final Future<String> Function() _installIdProvider;

  /// Maximum silence between stream events before giving up. This is an
  /// idle timeout, not a total timeout: a full manga page legitimately
  /// takes ~11s while events keep arriving.
  final Duration idleTimeout;
  final Duration connectTimeout;

  static const _installIdPref = 'cloudTranslationInstallId';
  static const _maxTextsPerRequest = 50;
  static const _maxCharsPerText = 2000;
  static const _maxCharsPerRequest = 12000;
  static const _cacheSize = 200;

  final LinkedHashMap<String, String> _cache = LinkedHashMap();
  int _generation = 0;
  final Map<StreamSubscription<List<int>>, StreamController<List<int>>>
      _activeStreams = {};
  String? _lastEngine;

  /// Engine reported by the most recent completed request
  /// (`hy-mt2` or `libretranslate`), for diagnostics/analytics.
  String? get lastEngine => _lastEngine;

  static const supportedLanguages = <String>{
    'en',
    'zh',
    'zh-TW',
    'ja',
    'ko',
    'es',
    'fr',
    'de',
    'ru',
    'pt',
    'it',
    'ar',
    'hi',
    'th',
    'vi',
    'id',
    'ms',
    'tl',
    'my',
    'km',
    'lo',
    'ne',
    'si',
    'mn',
    'nl',
    'pl',
    'tr',
    'uk',
    'sv',
    'da',
    'fi',
    'no',
    'cs',
    'el',
    'hu',
    'ro',
    'bg',
    'hr',
    'sr',
    'sk',
    'sl',
    'lt',
    'lv',
    'et',
    'he',
    'fa',
    'ur',
    'bn',
    'ta',
    'te',
    'ml',
    'kn',
    'mr',
    'pa',
    'gu',
    'sw',
    'am',
    'ka',
    'hy',
    'az',
    'kk',
    'uz',
  };

  @visibleForTesting
  static String normalizeLanguageCode(String code) {
    final normalized = code.trim().replaceAll('_', '-').toLowerCase();
    return switch (normalized) {
      'zh-cn' || 'zh-hans' || 'zh-sg' => 'zh',
      'zh-tw' || 'zh-hant' || 'zh-hk' || 'zh-mo' => 'zh-TW',
      'fil' => 'tl',
      'iw' => 'he',
      'in' => 'id',
      'nb' => 'no',
      'ji' => 'yi',
      _ => normalized,
    };
  }

  static bool supportsLanguagePair(String source, String target) {
    final s = normalizeLanguageCode(source);
    final t = normalizeLanguageCode(target);
    return (s == 'auto' || supportedLanguages.contains(s)) &&
        supportedLanguages.contains(t);
  }

  /// Splits [indices] into API-sized chunks. Oversize single texts are
  /// returned in [oversize] instead of being sent.
  @visibleForTesting
  static ({List<List<int>> chunks, Set<int> oversize}) chunkIndices(
    List<String> texts,
    List<int> indices,
  ) {
    final chunks = <List<int>>[];
    final oversize = <int>{};
    var current = <int>[];
    var currentChars = 0;
    for (final index in indices) {
      final length = texts[index].length;
      if (length > _maxCharsPerText) {
        oversize.add(index);
        continue;
      }
      if (current.isNotEmpty &&
          (current.length >= _maxTextsPerRequest ||
              currentChars + length > _maxCharsPerRequest)) {
        chunks.add(current);
        current = <int>[];
        currentChars = 0;
      }
      current.add(index);
      currentChars += length;
    }
    if (current.isNotEmpty) chunks.add(current);
    return (chunks: chunks, oversize: oversize);
  }

  /// Incremental NDJSON parser: safe when a JSON line (or a multi-byte
  /// UTF-8 character) is split across network chunks.
  @visibleForTesting
  static Stream<Map<String, dynamic>> parseNdjson(
    Stream<List<int>> bytes,
  ) async* {
    await for (final line
        in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('NDJSON event is not an object');
      }
      yield decoded;
    }
  }

  /// Idle (not total) timeout for a stream. `Stream.timeout` does not
  /// reliably fire on an async* source that has not yielded yet, so the
  /// timer is managed explicitly and reset on every event.
  static Stream<T> _withIdleTimeout<T>(Stream<T> source, Duration idle) {
    late StreamController<T> controller;
    StreamSubscription<T>? subscription;
    Timer? timer;
    void arm() {
      timer?.cancel();
      timer = Timer(idle, () {
        controller
            .addError(TimeoutException('No stream event for $idle', idle));
        subscription?.cancel();
        controller.close();
      });
    }

    controller = StreamController<T>(
      onListen: () {
        arm();
        subscription = source.listen(
          (event) {
            arm();
            controller.add(event);
          },
          onError: (Object e, StackTrace st) {
            timer?.cancel();
            controller.addError(e, st);
          },
          onDone: () {
            timer?.cancel();
            controller.close();
          },
        );
      },
      onCancel: () {
        // Not awaited: cancelling the parser generator can itself wait on
        // the response stream, which would block error delivery.
        timer?.cancel();
        subscription?.cancel();
      },
    );
    return controller.stream;
  }

  String _cacheKey(String text, String source, String target) =>
      '$source\u0000$target\u0000$text';

  String? _cacheGet(String key) {
    final value = _cache.remove(key);
    if (value != null) _cache[key] = value;
    return value;
  }

  void _cachePut(String key, String value) {
    _cache.remove(key);
    _cache[key] = value;
    while (_cache.length > _cacheSize) {
      _cache.remove(_cache.keys.first);
    }
  }

  static Future<String> _loadOrCreateInstallId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_installIdPref);
    if (existing != null && existing.isNotEmpty) return existing;
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // UUID version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // UUID variant
    String hex(int start, int end) => bytes
        .sublist(start, end)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final id =
        '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
    await prefs.setString(_installIdPref, id);
    return id;
  }

  void _checkGeneration(int generation) {
    if (generation != _generation) {
      throw const CloudTranslationException(
        CloudTranslationFailureKind.cancelled,
        'Cloud translation cancelled',
      );
    }
  }

  /// Streams translations for [texts] in input-index terms. Cached and
  /// empty texts are emitted immediately; the rest arrive as the server
  /// completes each bubble. Throws [CloudTranslationException] after any
  /// already-emitted updates if some indices could not be translated.
  Stream<CloudTranslationUpdate> translateBatchStream({
    required List<String> texts,
    required String sourceLanguage,
    required String targetLanguage,
  }) async* {
    final generation = _generation;
    final source = normalizeLanguageCode(sourceLanguage);
    final target = normalizeLanguageCode(targetLanguage);
    if (!supportsLanguagePair(source, target)) {
      throw CloudTranslationException(
        CloudTranslationFailureKind.invalid,
        'Unsupported cloud language pair: $source -> $target',
      );
    }

    final completed = <int>{};
    final misses = <int>[];
    for (var i = 0; i < texts.length; i++) {
      _checkGeneration(generation);
      if (texts[i].trim().isEmpty) {
        completed.add(i);
        yield CloudTranslationUpdate(index: i, translation: texts[i]);
        continue;
      }
      final cached = _cacheGet(_cacheKey(texts[i], source, target));
      if (cached != null) {
        completed.add(i);
        yield CloudTranslationUpdate(index: i, translation: cached);
      } else {
        misses.add(i);
      }
    }
    if (misses.isEmpty) return;

    final chunked = chunkIndices(texts, misses);
    final failed = <int>{...chunked.oversize};
    Object? firstError;

    for (final chunk in chunked.chunks) {
      _checkGeneration(generation);
      try {
        await for (final update in _translateChunk(
          texts: texts,
          indices: chunk,
          source: source,
          target: target,
          generation: generation,
        )) {
          if (!update.isDelta) {
            completed.add(update.index);
            _cachePut(
              _cacheKey(texts[update.index], source, target),
              update.translation,
            );
          }
          yield update;
        }
      } on CloudTranslationException catch (e) {
        if (e.kind == CloudTranslationFailureKind.cancelled) rethrow;
        firstError ??= e;
        failed.addAll(chunk.where((i) => !completed.contains(i)));
        // Auth/rate-limit failures will hit every chunk the same way;
        // stop instead of hammering the API with the remaining chunks.
        if (e.kind == CloudTranslationFailureKind.unauthorized ||
            e.kind == CloudTranslationFailureKind.rateLimited) {
          failed.addAll(misses.where((i) => !completed.contains(i)));
          break;
        }
      }
    }

    if (failed.isNotEmpty) {
      final cause = firstError;
      throw CloudTranslationException(
        completed.isEmpty && cause is CloudTranslationException
            ? cause.kind
            : CloudTranslationFailureKind.partial,
        cause is CloudTranslationException
            ? cause.message
            : 'Some texts could not be translated by cloud',
        statusCode:
            cause is CloudTranslationException ? cause.statusCode : null,
        retryAfter:
            cause is CloudTranslationException ? cause.retryAfter : null,
        completedIndices: Set.unmodifiable(completed),
      );
    }
  }

  Stream<CloudTranslationUpdate> _translateChunk({
    required List<String> texts,
    required List<int> indices,
    required String source,
    required String target,
    required int generation,
  }) async* {
    final installId = await _installIdProvider();
    _checkGeneration(generation);

    final request = http.Request('POST', _endpoint)
      ..headers.addAll({
        'Authorization': 'Bearer ${_apiKeyProvider()}',
        'Content-Type': 'application/json',
        'Accept': 'application/x-ndjson',
        'X-Install-Id': installId,
      })
      ..body = jsonEncode({
        'source': source,
        'target': target,
        'texts': [for (final i in indices) texts[i]],
      });

    final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(connectTimeout);
    } on TimeoutException {
      throw const CloudTranslationException(
        CloudTranslationFailureKind.unavailable,
        'Cloud translation connection timed out',
      );
    } catch (e) {
      if (e is CloudTranslationException) rethrow;
      throw CloudTranslationException(
        CloudTranslationFailureKind.unavailable,
        'Cloud translation network error: $e',
      );
    }
    _checkGeneration(generation);

    if (response.statusCode != 200) {
      // Error bodies are small JSON; drain a bounded prefix for the code.
      final bodyBytes = await response.stream
          .take(16)
          .fold<List<int>>(<int>[], (all, chunk) => all..addAll(chunk)).timeout(
              idleTimeout,
              onTimeout: () => <int>[]);
      var code = '';
      try {
        final decoded = jsonDecode(utf8.decode(bodyBytes));
        if (decoded is Map && decoded['error'] is String) {
          code = decoded['error'] as String;
        }
      } catch (_) {
        // Non-JSON error body; the status code is enough.
      }
      final retryAfterSeconds =
          int.tryParse(response.headers['retry-after'] ?? '');
      throw CloudTranslationException(
        switch (response.statusCode) {
          401 || 403 => CloudTranslationFailureKind.unauthorized,
          429 => CloudTranslationFailureKind.rateLimited,
          400 || 413 => CloudTranslationFailureKind.invalid,
          _ => CloudTranslationFailureKind.unavailable,
        },
        'Cloud translation HTTP ${response.statusCode}'
        '${code.isEmpty ? '' : ' ($code)'}',
        statusCode: response.statusCode,
        retryAfter: retryAfterSeconds == null
            ? null
            : Duration(seconds: retryAfterSeconds),
      );
    }

    final completedLocal = <int>{};
    final deltaBuffers = <int, StringBuffer>{};
    var sawDone = false;
    // Forward through a controller so cancelAll() can cut the connection
    // immediately instead of waiting for the next event / idle timeout.
    final controller = StreamController<List<int>>();
    final subscription = response.stream.listen(
      controller.add,
      onError: controller.addError,
      onDone: controller.close,
    );
    _activeStreams[subscription] = controller;
    try {
      await for (final event
          in _withIdleTimeout(parseNdjson(controller.stream), idleTimeout)) {
        _checkGeneration(generation);
        if (event['error'] != null) {
          throw CloudTranslationException(
            CloudTranslationFailureKind.unavailable,
            'Cloud engine failed mid-stream: ${event['error']}',
            completedIndices: {
              for (final local in completedLocal) indices[local]
            },
          );
        }
        if (event['done'] == true) {
          sawDone = true;
          _lastEngine = event['engine'] as String?;
          // Single-text streams carry the authoritative full text here.
          final full = event['translation'];
          if (full is String && indices.length == 1) {
            completedLocal.add(0);
            yield CloudTranslationUpdate(
              index: indices[0],
              translation: full,
              engine: _lastEngine,
            );
          }
          continue;
        }
        final localIndex = event['index'];
        if (localIndex is! int ||
            localIndex < 0 ||
            localIndex >= indices.length) {
          throw const CloudTranslationException(
            CloudTranslationFailureKind.unavailable,
            'Cloud stream returned an out-of-range index',
          );
        }
        final delta = event['delta'];
        final translation = event['translation'];
        if (delta is String) {
          final buffer = deltaBuffers.putIfAbsent(localIndex, StringBuffer.new);
          buffer.write(delta);
          yield CloudTranslationUpdate(
            index: indices[localIndex],
            translation: buffer.toString(),
            isDelta: true,
          );
        } else if (translation is String) {
          completedLocal.add(localIndex);
          yield CloudTranslationUpdate(
            index: indices[localIndex],
            translation: translation,
          );
        }
      }
    } on TimeoutException {
      throw CloudTranslationException(
        CloudTranslationFailureKind.unavailable,
        'Cloud translation stream went idle',
        completedIndices: {for (final local in completedLocal) indices[local]},
      );
    } on CloudTranslationException {
      rethrow;
    } catch (e) {
      throw CloudTranslationException(
        CloudTranslationFailureKind.unavailable,
        'Cloud translation stream error: $e',
        completedIndices: {for (final local in completedLocal) indices[local]},
      );
    } finally {
      _activeStreams.remove(subscription);
      // Not awaited: closing the forwarding controller can wait on the
      // parser subscription that is itself unwinding through this finally.
      unawaited(subscription.cancel());
      if (!controller.isClosed) unawaited(controller.close());
    }
    _checkGeneration(generation);

    if (!sawDone || completedLocal.length != indices.length) {
      throw CloudTranslationException(
        CloudTranslationFailureKind.partial,
        'Cloud stream ended before all translations arrived',
        completedIndices: {for (final local in completedLocal) indices[local]},
      );
    }
  }

  /// Collects [translateBatchStream] into a list. Throws
  /// [CloudTranslationException] if any index is missing; callers that can
  /// use partial results should consume the stream directly.
  Future<List<String>> translateBatch({
    required List<String> texts,
    required String sourceLanguage,
    required String targetLanguage,
  }) async {
    final results = List<String?>.filled(texts.length, null);
    await for (final update in translateBatchStream(
      texts: texts,
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
    )) {
      if (!update.isDelta) results[update.index] = update.translation;
    }
    if (results.any((r) => r == null)) {
      throw const CloudTranslationException(
        CloudTranslationFailureKind.partial,
        'Cloud translation returned incomplete results',
      );
    }
    return results.cast<String>();
  }

  Future<String> translateText({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
  }) async {
    final results = await translateBatch(
      texts: [text],
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
    );
    return results.single;
  }

  /// Invalidates in-flight streams (screen changed / translation stopped).
  /// Already-emitted updates stay valid; no further events are delivered
  /// and the underlying response subscription is cancelled by the
  /// generator unwinding.
  void cancelAll() {
    _generation++;
    for (final entry in _activeStreams.entries.toList()) {
      entry.key.cancel();
      if (!entry.value.isClosed) entry.value.close();
    }
    _activeStreams.clear();
  }

  void dispose() {
    cancelAll();
    if (_ownsClient) _client.close();
  }
}
