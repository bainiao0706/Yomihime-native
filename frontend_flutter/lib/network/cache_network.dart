import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:pica_comic/foundation/cache_manager.dart';
import 'package:pica_comic/network/cookie_jar.dart';
import 'package:pica_comic/network/http_client.dart';
import 'app_dio.dart';

///缓存网络请求, 仅提供get方法, 其它的没有意义
class CachedNetwork {
  Future<String> _buildCacheKey(
      String url, BaseOptions options, CookieJarSql? cookieJar) async {
    final parts = <String>[];
    options.headers.forEach((k, v) {
      final lower = k.toLowerCase();
      if (lower == 'authorization' || lower == 'cookie') {
        parts.add('$lower=$v');
      }
    });
    if (cookieJar != null) {
      final uri = Uri.tryParse(url);
      if (uri != null) {
        final cookies = await cookieJar.loadForRequestCookieHeader(uri);
        if (cookies.isNotEmpty) {
          parts.add('jar=$cookies');
        }
      }
    }
    if (parts.isEmpty) return url;
    parts.sort();
    final hash = sha256.convert(utf8.encode(parts.join('&'))).toString();
    return '$url|auth=$hash';
  }

  Future<CachedNetworkRes<String>> get(String url, BaseOptions options,
      {CacheExpiredTime expiredTime = CacheExpiredTime.short,
      CookieJarSql? cookieJar,
      bool log = true,
      bool http2 = false}) async {
    await setNetworkProxy();
    final key = await _buildCacheKey(url, options, cookieJar);
    if (expiredTime != CacheExpiredTime.no) {
      var cache = await CacheManager().findCache(key);
      if (cache != null) {
        var file = File(cache);
        return CachedNetworkRes(await file.readAsString(), 200, url);
      }
    }
    final clonedOptions = BaseOptions(
      method: options.method,
      baseUrl: options.baseUrl,
      queryParameters: Map<String, dynamic>.from(options.queryParameters),
      connectTimeout: options.connectTimeout,
      receiveTimeout: options.receiveTimeout,
      sendTimeout: options.sendTimeout,
      headers: Map<String, dynamic>.from(options.headers),
      extra: Map<String, dynamic>.from(options.extra),
      responseType: ResponseType.bytes,
      contentType: options.contentType,
      validateStatus: options.validateStatus,
      receiveDataWhenStatusError: options.receiveDataWhenStatusError,
      followRedirects: options.followRedirects,
      maxRedirects: options.maxRedirects,
      persistentConnection: options.persistentConnection,
      preserveHeaderCase: options.preserveHeaderCase,
      requestEncoder: options.requestEncoder,
      responseDecoder: options.responseDecoder,
      listFormat: options.listFormat,
    );
    var dio = log ? logDio(clonedOptions, http2) : (Dio(clonedOptions)..httpClientAdapter = AppHttpAdapter(http2));
    if (cookieJar != null) {
      dio.interceptors.add(CookieManagerSql(cookieJar));
    }

    try {
      var res = await dio.get<Uint8List>(url);
      final data = res.data;
      if (data == null) {
        if (url.contains("random")) {
          return CachedNetworkRes(
              "", res.statusCode, res.realUri.toString(), res.headers.map);
        }
        throw Exception("Empty data");
      }
      if (expiredTime != CacheExpiredTime.no) {
        await CacheManager().writeCache(key, data, expiredTime.time);
      }
      return CachedNetworkRes(utf8.decode(data, allowMalformed: true),
          res.statusCode, res.realUri.toString(), res.headers.map);
    } finally {
      dio.close();
    }
  }

  void delete(String url) async {
    await CacheManager().delete(url);
  }
}

enum CacheExpiredTime {
  no(-1),
  short(86400000),
  long(604800000),
  persistent(0);

  ///过期时间, 单位为微秒
  final int time;

  const CacheExpiredTime(this.time);
}

class CachedNetworkRes<T> {
  T data;
  int? statusCode;
  Map<String, List<String>> headers;
  String url;

  CachedNetworkRes(this.data, this.statusCode, this.url,
      [this.headers = const {}]);
}
