import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/services.dart';
import 'package:pica_comic/foundation/log.dart';
import '../base.dart';
import '../foundation/app.dart';

// Diagnostic output is metadata-only, including errors and verbose mode.
String _networkTarget(RequestOptions options) {
  final method = options.method.toUpperCase();
  final verb = RegExp(r'^[A-Z]{1,16}$').hasMatch(method) ? method : 'HTTP';
  final path = Uri.tryParse(options.path);
  final source = path != null && path.hasAuthority
      ? path
      : Uri.tryParse(options.baseUrl);
  final host = source?.host ?? '';
  return '$verb ${host.isEmpty ? "<unknown>" : host}';
}

class MyLogInterceptor extends Interceptor {
  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    LogManager.addLog(LogLevel.error, 'Network',
        '${_networkTarget(err.requestOptions)} ${err.type.name} '
        '${err.response?.statusCode ?? "no response"}');
    switch(err.type) {
      case DioExceptionType.badResponse:
        var statusCode = err.response?.statusCode;
        if(statusCode != null){
          err = err.copyWith(message: "Invalid Status Code: $statusCode. "
              "${_getStatusCodeInfo(statusCode)}");
        }
      case DioExceptionType.connectionTimeout:
        err = err.copyWith(message: "Connection Timeout");
      case DioExceptionType.receiveTimeout:
        err = err.copyWith(message: "Receive Timeout: "
            "This indicates that the server is too busy to respond");
      case DioExceptionType.unknown:
        if(err.toString().contains("Connection terminated during handshake")) {
          err = err.copyWith(message: "Connection terminated during handshake: "
              "This may be caused by the firewall blocking the connection "
              "or your requests are too frequent.");
        } else if (err.toString().contains("Connection reset by peer")) {
          err = err.copyWith(message: "Connection reset by peer: "
              "The error is unrelated to app, please check your network.");
        }
      default: {}
    }
    handler.next(err);
  }

  static const errorMessages = <int, String>{
    400: "The Request is invalid.",
    401: "The Request is unauthorized.",
    403: "No permission to access the resource. Check your account or network.",
    404: "Not found.",
    429: "Too many requests. Please try again later.",
  };

  String _getStatusCodeInfo(int? statusCode){
    if(statusCode != null && statusCode >= 500) {
      return "This is server-side error, please try again later. "
          "Do not report this issue.";
    } else {
      return errorMessages[statusCode] ?? "";
    }
  }

  @override
  void onResponse(
      Response<dynamic> response, ResponseInterceptorHandler handler) {
    final success = response.statusCode != null && response.statusCode! < 400;
    if (!success || LogManager.verboseNetwork) {
      LogManager.addLog(
          success ? LogLevel.info : LogLevel.error,
          'Network',
          'Response ${_networkTarget(response.requestOptions)} ${response.statusCode}');
    }
    handler.next(response);
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.connectTimeout ??= const Duration(seconds: 15);
    options.receiveTimeout ??= const Duration(seconds: 15);
    options.sendTimeout ??= const Duration(seconds: 15);
    handler.next(options);
  }
}

class AppHttpAdapter implements HttpClientAdapter{
  HttpClientAdapter? adapter;

  final bool http2;

  AppHttpAdapter(this.http2);

  static Future<HttpClientAdapter> createAdapter(bool http2) async{
    return IOHttpClientAdapter();
  }

  @override
  void close({bool force = false}) {
    adapter?.close(force: force);
  }


  static const Set<String> _idempotentMethods = {'GET', 'HEAD', 'OPTIONS'};
  static const int _maxRedirects = 5;
  static const int _maxRetries = 2;
  static const int _maxBufferedBodyBytes = 10 * 1024 * 1024;
  static const Duration _maxRetryAfterDelay = Duration(seconds: 10);

  static String? _cachedRulePath;
  static DateTime? _cachedRuleModified;
  static int? _cachedRuleSize;
  static Map<String, dynamic>? _cachedRuleConfig;

  static Map<String, dynamic>? _loadRuleConfig() {
    final path = "${App.dataPath}/rule.json";
    try {
      final file = File(path);
      if (!file.existsSync()) {
        _cachedRulePath = path;
        _cachedRuleModified = null;
        _cachedRuleSize = null;
        _cachedRuleConfig = null;
        return null;
      }
      final modified = file.lastModifiedSync();
      final size = file.lengthSync();
      if (_cachedRulePath == path &&
          _cachedRuleModified == modified &&
          _cachedRuleSize == size &&
          _cachedRuleConfig != null) {
        return _cachedRuleConfig;
      }
      final decoded = const JsonDecoder().convert(file.readAsStringSync());
      if (decoded is Map<String, dynamic>) {
        _cachedRulePath = path;
        _cachedRuleModified = modified;
        _cachedRuleSize = size;
        _cachedRuleConfig = decoded;
        return decoded;
      }
      return null;
    } catch (e) {
      LogManager.addLog(
          LogLevel.error, "Network", "Failed to read rule.json: ${e.runtimeType}");
      return null;
    }
  }

  /// 直接使用ip访问绕过sni
  bool changeHost(RequestOptions options) {
    final config = _loadRuleConfig();
    if (config == null) {
      return false;
    }
    final sni = config["sni"];
    final rule = config["rule"];
    final host = options.uri.host.toLowerCase();
    if (sni is List && rule is Map) {
      final matchesSni =
          sni.any((e) => e is String && e.toLowerCase() == host);
      if (!matchesSni) return false;
      String? mappedIp;
      for (final entry in rule.entries) {
        if (entry.key is String &&
            (entry.key as String).toLowerCase() == host &&
            entry.value is String) {
          mappedIp = entry.value as String;
          break;
        }
      }
      if (mappedIp != null) {
        final rewritten = options.uri.replace(host: mappedIp);
        options.path = rewritten.toString();
        options.baseUrl = '';
        return true;
      }
    }
    return false;
  }

  bool _canRetry(RequestOptions o, Stream<Uint8List>? requestStream) {
    return requestStream == null &&
        _idempotentMethods.contains(o.method.toUpperCase());
  }

  List<String>? _findHeaderValues(
      Map<String, List<String>> headers, String name) {
    final lower = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lower) {
        return entry.value;
      }
    }
    return null;
  }

  Duration _parseRetryAfter(List<String>? values, int retryAttempt) {
    final fallback = Duration(seconds: 1 << retryAttempt);
    if (values == null || values.isEmpty) {
      return fallback > _maxRetryAfterDelay ? _maxRetryAfterDelay : fallback;
    }
    final raw = values.first.trim();
    final seconds = int.tryParse(raw);
    if (seconds != null) {
      if (seconds <= 0) {
        return const Duration(milliseconds: 500);
      }
      if (seconds >= _maxRetryAfterDelay.inSeconds) {
        return _maxRetryAfterDelay;
      }
      return Duration(seconds: seconds);
    }
    try {
      final target = HttpDate.parse(raw);
      final diff = target.difference(DateTime.now().toUtc());
      if (diff <= Duration.zero) {
        return const Duration(milliseconds: 500);
      }
      return diff > _maxRetryAfterDelay ? _maxRetryAfterDelay : diff;
    } catch (_) {
      return fallback > _maxRetryAfterDelay ? _maxRetryAfterDelay : fallback;
    }
  }

  void _removeHeaderCaseInsensitive(Map<String, dynamic> headers, String name) {
    final lower = name.toLowerCase();
    headers.removeWhere((key, _) => key.toLowerCase() == lower);
  }

  bool _hasHeaderCaseInsensitive(Map<String, dynamic> headers, String name) {
    final lower = name.toLowerCase();
    return headers.keys.any((key) => key.toLowerCase() == lower);
  }

  Future<bool> _delayOrCancel(Duration delay, Future<void>? cancelFuture) async {
    if (cancelFuture == null) {
      await Future<void>.delayed(delay);
      return false;
    }
    final completer = Completer<bool>();
    final timer = Timer(delay, () {
      if (!completer.isCompleted) completer.complete(false);
    });
    unawaited(cancelFuture.then((_) {
      timer.cancel();
      if (!completer.isCompleted) completer.complete(true);
    }, onError: (_) {
      timer.cancel();
      if (!completer.isCompleted) completer.complete(true);
    }));
    final cancelled = await completer.future;
    timer.cancel();
    return cancelled;
  }

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) async {
    adapter ??= await createAdapter(http2);
    final canRetry = _canRetry(o, requestStream);
    int retry = 0;
    while (true) {
      try {
        final res = await fetchOnce(o, requestStream, cancelFuture);
        if (res.statusCode == 429 && canRetry && retry < _maxRetries) {
          final delay = _parseRetryAfter(
              _findHeaderValues(res.headers, 'retry-after'), retry);
          unawaited(res.stream.drain<void>().catchError((_) {}));
          LogManager.addLog(
              LogLevel.error,
              "Network",
              "${_networkTarget(o)}\nHTTP 429 Too Many Requests. "
                  "Retrying in ${delay.inMilliseconds}ms...");
          retry++;
          if (await _delayOrCancel(delay, cancelFuture)) {
            throw DioException.requestCancelled(
              requestOptions: o,
              reason: 'Request cancelled during retry backoff',
            );
          }
          continue;
        }
        return res;
      } catch (e) {
        if (e is DioException && e.type == DioExceptionType.cancel) {
          rethrow;
        }
        if (!canRetry) {
          rethrow;
        }
        Duration delay = Duration(seconds: 1 << retry);
        if (e is DioException && e.response?.statusCode != null) {
          final code = e.response!.statusCode!;
          if (code == 429) {
            if (retry >= _maxRetries) {
              rethrow;
            }
            delay = _parseRetryAfter(
                e.response!.headers['retry-after'], retry);
          } else if (code >= 400 && code < 500) {
            rethrow;
          }
        }
        if (retry >= _maxRetries) {
          rethrow;
        }
        LogManager.addLog(LogLevel.error, "Network",
            "${_networkTarget(o)}\n${e.runtimeType}\nRetrying...");
        retry++;
        final boundedDelay =
            delay > _maxRetryAfterDelay ? _maxRetryAfterDelay : delay;
        if (await _delayOrCancel(boundedDelay, cancelFuture)) {
          throw DioException.requestCancelled(
            requestOptions: o,
            reason: 'Request cancelled during retry backoff',
          );
        }
      }
    }
  }

  Future<ResponseBody> fetchOnce(RequestOptions o,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    var options = o.copyWith(headers: Map<String, dynamic>.from(o.headers));
    if (LogManager.verboseNetwork) {
      LogManager.addLog(LogLevel.info, 'Network', _networkTarget(options));
    }
    if (appdata.settings[58] == "0") {
      return checkCookie(
          await adapter!.fetch(options, requestStream, cancelFuture));
    }
    var currentUri = options.uri;
    if (!changeHost(options)) {
      return checkCookie(
          await adapter!.fetch(options, requestStream, cancelFuture));
    }
    String hostHeaderFor(Uri uri) {
      final isDefaultPort = !uri.hasPort ||
          (uri.scheme.toLowerCase() == 'https' && uri.port == 443) ||
          (uri.scheme.toLowerCase() == 'http' && uri.port == 80);
      return isDefaultPort ? uri.host : '${uri.host}:${uri.port}';
    }

    if (!_hasHeaderCaseInsensitive(options.headers, "host")) {
      options.headers["host"] = hostHeaderFor(currentUri);
    }
    options.followRedirects = false;
    List<int>? bufferedBody;
    bool bodyTooLargeForReplay = false;
    Stream<Uint8List>? activeStream = requestStream;
    if (requestStream != null &&
        !_idempotentMethods.contains(options.method.toUpperCase())) {
      final rawContentLength = _findHeaderValues(
        options.headers.map((k, v) => MapEntry(k, [v.toString()])),
        'content-length',
      )?.first;
      final declaredLength =
          rawContentLength == null ? null : int.tryParse(rawContentLength.trim());
      if (declaredLength != null && declaredLength > _maxBufferedBodyBytes) {
        bodyTooLargeForReplay = true;
      } else {
        final builder = BytesBuilder(copy: false);
        final iterator = StreamIterator<Uint8List>(requestStream);
        while (await iterator.moveNext()) {
          final chunk = iterator.current;
          if (builder.length + chunk.length > _maxBufferedBodyBytes) {
            bodyTooLargeForReplay = true;
            final prefix = builder.takeBytes();
            final overflowChunk = chunk;
            activeStream = (() async* {
              if (prefix.isNotEmpty) yield prefix;
              yield overflowChunk;
              try {
                while (await iterator.moveNext()) {
                  yield iterator.current;
                }
              } finally {
                await iterator.cancel();
              }
            })();
            break;
          }
          builder.add(chunk);
        }
        if (!bodyTooLargeForReplay) {
          await iterator.cancel();
          bufferedBody = builder.takeBytes();
          activeStream =
              Stream<Uint8List>.value(Uint8List.fromList(bufferedBody));
        }
      }
    }
    var res = await adapter!.fetch(options, activeStream, cancelFuture);
    final visited = <String>{currentUri.removeFragment().toString()};
    int redirectCount = 0;
    while (res.statusCode >= 300 && res.statusCode < 400) {
      final locationValues = _findHeaderValues(res.headers, 'location');
      if (locationValues == null || locationValues.isEmpty) {
        break;
      }
      final rawLocation = locationValues.first.trim();
      if (rawLocation.isEmpty) {
        break;
      }
      redirectCount++;
      if (redirectCount > _maxRedirects) {
        unawaited(res.stream.drain<void>().catchError((_) {}));
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.unknown,
          message: 'Exceeded maximum redirect limit ($_maxRedirects)',
        );
      }
      Uri nextUri;
      try {
        nextUri = currentUri.resolve(rawLocation);
      } catch (_) {
        break;
      }
      final scheme = nextUri.scheme.toLowerCase();
      if (scheme != 'http' && scheme != 'https') {
        unawaited(res.stream.drain<void>().catchError((_) {}));
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.unknown,
          message: 'Blocked redirect to unsupported scheme: $scheme',
        );
      }
      if (!visited.add(nextUri.removeFragment().toString())) {
        unawaited(res.stream.drain<void>().catchError((_) {}));
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.unknown,
          message: 'Redirect loop detected',
        );
      }
      final isCrossOrigin = scheme != currentUri.scheme.toLowerCase() ||
          nextUri.host.toLowerCase() != currentUri.host.toLowerCase() ||
          nextUri.port != currentUri.port;
      final nextHeaders = Map<String, dynamic>.from(options.headers);
      if (isCrossOrigin) {
        for (final name in const [
          'authorization',
          'proxy-authorization',
          'cookie',
          'x-api-key',
          'x-auth-token',
          'referer',
        ]) {
          _removeHeaderCaseInsensitive(nextHeaders, name);
        }
      }
      _removeHeaderCaseInsensitive(nextHeaders, 'host');
      final status = res.statusCode;
      String nextMethod = options.method.toUpperCase();
      Stream<Uint8List>? nextStream;
      if (status == 303) {
        if (nextMethod != 'HEAD') nextMethod = 'GET';
        _removeHeaderCaseInsensitive(nextHeaders, 'content-type');
        _removeHeaderCaseInsensitive(nextHeaders, 'content-length');
      } else if (status == 307 || status == 308) {
        if (bodyTooLargeForReplay) {
          unawaited(res.stream.drain<void>().catchError((_) {}));
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.unknown,
            message:
                'Request body exceeds redirect replay buffer limit (${_maxBufferedBodyBytes ~/ (1024 * 1024)} MB)',
          );
        }
        if (bufferedBody != null) {
          nextStream = Stream<Uint8List>.value(Uint8List.fromList(bufferedBody));
        }
      } else if ((status == 301 || status == 302) && nextMethod == 'POST') {
        nextMethod = 'GET';
        _removeHeaderCaseInsensitive(nextHeaders, 'content-type');
        _removeHeaderCaseInsensitive(nextHeaders, 'content-length');
      }
      unawaited(res.stream.drain<void>().catchError((_) {}));
      currentUri = nextUri;
      options = options.copyWith(
        method: nextMethod,
        path: nextUri.toString(),
        baseUrl: '',
        headers: nextHeaders,
        followRedirects: false,
      );
      if (changeHost(options) &&
          !_hasHeaderCaseInsensitive(options.headers, 'host')) {
        options.headers['host'] = hostHeaderFor(currentUri);
      }
      res = await adapter!.fetch(options, nextStream, cancelFuture);
    }
    return checkCookie(res);
  }

  /// 检查cookie是否合法, 去除无效cookie
  ResponseBody checkCookie(ResponseBody res){
    if(res.headers["set-cookie"] == null){
      return res;
    }

    var cookies = <String>[];

    var invalid = <String>[];

    for(var cookie in res.headers["set-cookie"]!){
      try{
        Cookie.fromSetCookieValue(cookie);
        cookies.add(cookie);
      }
      catch(e){
       invalid.add(cookie);
      }
    }

    if(cookies.isNotEmpty){
      res.headers["set-cookie"] = cookies;
    }
    else{
      res.headers.remove("set-cookie");
    }

    if(invalid.isNotEmpty){
      res.headers["invalid-cookie"] = invalid;
    }

    return res;
  }
}

Dio logDio([BaseOptions? options, bool http2 = false]) {
  var dio = Dio(options)..interceptors.add(MyLogInterceptor());
  dio.httpClientAdapter = AppHttpAdapter(http2);
  return dio;
}


