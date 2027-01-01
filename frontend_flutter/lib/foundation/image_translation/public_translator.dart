import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pica_comic/foundation/image_translation/rate_limiter.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/foundation/def.dart' show webUA;
import 'package:pica_comic/network/app_dio.dart';

/// Translates recognized bubble texts through Google Translate's free endpoint,
/// which needs no account and no API key.
///
/// This exists for readers who have no LLM service to point the app at. It is
/// plain machine translation: no system prompt, no glossary, no cross-page
/// context — each line is translated on its own. Quality is below a decent LLM,
/// but setup is nothing.
///
/// The endpoint takes one request per batch of lines and answers with exactly
/// one result per line, in order. That 1:1 alignment is what the render stage
/// needs, so a response whose length does not match the request is rejected
/// rather than mapped onto the wrong bubbles.
abstract class PublicTranslator {
  static const _endpoints = <String>[
    'https://translate.googleapis.com/translate_a/t',
    'https://clients5.google.com/translate_a/t',
  ];

  /// Selects the plain-text, one-result-per-line response shape. Paired with
  /// `sl=auto`, which lets the service detect the source language — the caller
  /// does not supply one.
  static const _client = 'dict-chrome-ex';

  /// Per-request caps. The service accepts far more, but a big request that
  /// fails takes every line in it down, and a page's bubbles are cheap to split.
  static const _maxLinesPerRequest = 64;
  static const _maxCharsPerRequest = 6000;

  static const _connectTimeout = Duration(seconds: 15);

  /// Hard transport-level bound per request. Responses normally land in a few
  /// seconds; this only has to stop a stalled socket from holding the caller's
  /// concurrency slot, which would otherwise freeze every page queued behind it.
  static const requestTimeout = Duration(seconds: 45);

  /// Wall-clock ceiling for one [translate] call including chunks and retries.
  static const totalBudget = Duration(minutes: 4);

  /// Translates [texts] into [targetLang], preserving order and length.
  ///
  /// [onSuccess] / [onRateLimited] report back to the caller's concurrency
  /// estimator so this engine backs off the same way the LLM path does.
  /// Throws when a chunk cannot be translated, so the caller fails the page and
  /// a later pass retries it.
  static Future<List<String>> translate(
    List<String> texts,
    String targetLang, {
    String sourceLang = 'auto',
    void Function()? onSuccess,
    void Function()? onRateLimited,
  }) async {
    if (texts.isEmpty) return const [];
    var source = _sourceCode(sourceLang);
    var target = _targetCode(targetLang);
    var normalized = [for (var t in texts) normalizeLine(t)];
    var giveUpAt = DateTime.now().add(totalBudget);
    var results = <String>[];
    for (var chunk in _chunks(normalized)) {
      results.addAll(
        await _translateChunk(
          chunk,
          source,
          target,
          giveUpAt,
          onSuccess: onSuccess,
          onRateLimited: onRateLimited,
        ),
      );
    }
    if (results.length != texts.length) {
      throw Exception(
        'Google 翻译返回行数不匹配（${results.length}/${texts.length}）',
      );
    }
    return results;
  }

  /// Normalizes internal manga line breaks so Google Translate sees coherent phrases.
  static String normalizeLine(String raw) {
    return raw
        .replaceAll('\r\n', ' ')
        .replaceAll('\n', ' ')
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .trim();
  }

  @visibleForTesting
  static String sourceCodeForTest(String sourceLang) => _sourceCode(sourceLang);

  /// Splits [texts] so no request carries too many lines or too much text.
  /// A single over-long line still goes out alone rather than being cut.
  @visibleForTesting
  static List<List<String>> chunksForTest(List<String> texts) => _chunks(texts);

  /// [_parse] for tests: alignment is the invariant that matters here, so the
  /// accepted shapes and the length check are pinned directly.
  @visibleForTesting
  static List<String> parseForTest(Object? body, int count) =>
      _parse(body, count);

  static List<List<String>> _chunks(List<String> texts) {
    var chunks = <List<String>>[];
    var current = <String>[];
    var chars = 0;
    for (var text in texts) {
      if (current.isNotEmpty &&
          (current.length >= _maxLinesPerRequest ||
              chars + text.length > _maxCharsPerRequest)) {
        chunks.add(current);
        current = <String>[];
        chars = 0;
      }
      current.add(text);
      chars += text.length;
    }
    if (current.isNotEmpty) chunks.add(current);
    return chunks;
  }

  static Future<List<String>> _translateChunk(
    List<String> texts,
    String source,
    String target,
    DateTime giveUpAt, {
    void Function()? onSuccess,
    void Function()? onRateLimited,
  }) async {
    // Route through AppHttpAdapter so user proxy and custom DNS apply.
    var dio = Dio(
      BaseOptions(
        connectTimeout: _connectTimeout,
        sendTimeout: requestTimeout,
        receiveTimeout: requestTimeout,
        headers: {'User-Agent': webUA, 'Accept': 'application/json'},
        responseType: ResponseType.plain,
        contentType: Headers.formUrlEncodedContentType,
        validateStatus: (status) => status != null && status < 500,
      ),
    )..httpClientAdapter = AppHttpAdapter(false);
    try {
      const maxAttempts = 4;
      const maxParseAttempts = 2;
      var parseFailures = 0;
      Object? lastError;
      for (var attempt = 0; attempt < maxAttempts; attempt++) {
        HttpErrorClass? cls;
        Duration? retryAfter;
        var parseFailure = false;
        final endpoint = _endpoints[attempt % _endpoints.length];
        try {
          final remaining = giveUpAt.difference(DateTime.now());
          if (remaining <= Duration.zero) throw TimeoutException('Google 翻译请求超时');
          final limit = remaining < requestTimeout ? remaining : requestTimeout;
          final token = CancelToken();
          final response = await dio.post(
            endpoint,
            queryParameters: {'client': _client, 'sl': source, 'tl': target},
            // Repeated `q` fields, one per line. Sent as a body rather than in
            // the query string so a page full of long bubbles cannot overrun the
            // URL length limit.
            data:
                [for (var t in texts) 'q=${Uri.encodeQueryComponent(t)}'].join(
              '&',
            ),
            cancelToken: token,
          ).timeout(limit, onTimeout: () {
            token.cancel();
            throw TimeoutException('Google 翻译请求超时', limit);
          });
          var status = response.statusCode ?? 0;
          if (status == 200) {
            var parsed = _parse(response.data, texts.length);
            onSuccess?.call();
            return parsed;
          }
          lastError = Exception(
            status == 429
                ? 'Google 翻译触发频率限制（429），正在切换端点重试'
                : 'Google 翻译返回状态码 $status',
          );
          cls = classifyStatus(status);
          retryAfter = parseRetryAfter(response.headers.value('retry-after'));
        } on DioException catch (e) {
          lastError = e;
          var status = e.response?.statusCode;
          cls = status != null
              ? classifyStatus(status)
              : HttpErrorClass.transient;
          retryAfter = parseRetryAfter(
            e.response?.headers.value('retry-after'),
          );
          Log.warning('Image Translation', 'Public translation failed ($endpoint): $e');
        } on FormatException catch (e) {
          lastError = e;
          parseFailure = true;
          cls = HttpErrorClass.transient;
          Log.warning('Image Translation', 'Public translation parse failed ($endpoint): $e');
        } catch (e) {
          lastError = e;
          cls = HttpErrorClass.transient;
          Log.warning('Image Translation', 'Public translation failed ($endpoint): $e');
        }
        if (cls == HttpErrorClass.clientError || cls == HttpErrorClass.fatal) {
          break;
        }
        if (parseFailure && ++parseFailures >= maxParseAttempts) {
          break;
        }
        if (cls == HttpErrorClass.rateLimited) {
          onRateLimited?.call();
        }
        var wait = backoff(attempt, retryAfter: retryAfter);
        if (attempt + 1 == maxAttempts || DateTime.now().add(wait).isAfter(giveUpAt)) {
          break;
        }
        await Future.delayed(wait);
      }
      throw Exception('Google 翻译连接失败，请检查网络或代理设置：$lastError');
    } finally {
      dio.close(force: true);
    }
  }

  /// Reads the response into [count] translations.
  ///
  /// Two shapes are returned depending on the request: `["译文", ...]` and
  /// `[["译文","ja"], ...]` (the detected source language rides along). Both are
  /// accepted; anything else, or a length mismatch, is an error — silently
  /// padding would put a translation on the wrong bubble.
  static List<String> _parse(Object? body, int count) {
    var raw = body is String ? body : jsonEncode(body);
    dynamic decoded;
    try {
      decoded = jsonDecode(raw.trim().replaceFirst(RegExp(r"^\)\]\}'\s*"), ''));
    } catch (_) {
      throw Exception('Translation response is not JSON');
    }
    if (decoded is! List) {
      throw Exception('Unexpected translation response shape');
    }
    var results = <String>[];
    for (var item in decoded) {
      if (item is String) {
        results.add(_unescape(item));
      } else if (item is List && item.isNotEmpty && item.first is String) {
        results.add(_unescape(item.first as String));
      } else {
        throw Exception('Unexpected translation response entry');
      }
    }
    if (results.length != count) {
      throw Exception(
        'Translation response has ${results.length} entries, expected $count',
      );
    }
    if (results.any((value) => value.trim().isEmpty)) {
      throw const FormatException('Google 返回了空译文');
    }
    return results;
  }

  /// The endpoint normally answers in plain text, but has been seen to escape
  /// a few characters. Undo those so the rendered page shows the character
  /// instead of an entity.
  static String _unescape(String text) {
    if (!text.contains('&')) return text;
    return text
        .replaceAll('&#39;', "'")
        .replaceAll('&quot;', '"')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&');
  }

  static String _sourceCode(String sourceLang) {
    return switch (sourceLang) {
      'zh' => 'zh-CN',
      'zh-TW' => 'zh-TW',
      'auto' || '' => 'auto',
      _ => sourceLang,
    };
  }

  /// Maps the app's target-language codes to the endpoint's. Only Chinese
  /// differs; everything else uses the same code.
  static String _targetCode(String targetLang) {
    return switch (targetLang) {
      'zh' => 'zh-CN',
      'zh-TW' => 'zh-TW',
      _ => targetLang,
    };
  }
}
