import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:dio/dio.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/pages/webview.dart';

import '../base.dart';
import 'cookie_jar.dart';

class CloudflareException implements DioException {
  final String url;

  CloudflareException(this.url);

  @override
  String toString() {
    return "CloudflareException: $url";
  }

  static CloudflareException? fromString(String message) {
    var match = RegExp(r"CloudflareException: (.+)").firstMatch(message);
    if (match == null) return null;
    return CloudflareException(match.group(1)!);
  }

  @override
  DioException copyWith(
      {RequestOptions? requestOptions,
      Response<dynamic>? response,
      DioExceptionType? type,
      Object? error,
      StackTrace? stackTrace,
      String? message}) {
    return this;
  }

  @override
  Object? get error => this;

  @override
  String? get message => toString();

  @override
  RequestOptions get requestOptions => RequestOptions();

  @override
  Response? get response => null;

  @override
  StackTrace get stackTrace => StackTrace.empty;

  @override
  DioExceptionType get type => DioExceptionType.badResponse;

  @override
  DioExceptionReadableStringBuilder? stringBuilder;
}

class CloudflareInterceptor extends Interceptor {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    String? cookieValue;
    String? uaKey;
    for (final entry in options.headers.entries) {
      final lower = entry.key.toLowerCase();
      if (lower == 'cookie') {
        cookieValue = entry.value?.toString();
      } else if (lower == 'user-agent') {
        uaKey = entry.key;
      }
    }
    if (cookieValue != null && cookieValue.contains('cf_clearance')) {
      final savedAgent = appdata.implicitData[3].trim();
      options.headers[uaKey ?? 'user-agent'] =
          savedAgent.isEmpty ? effectiveWebUA : savedAgent;
    }
    handler.next(options);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    if (err.response?.statusCode == 403) {
      handler.next(_check(err.response!) ?? err);
    } else {
      handler.next(err);
    }
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    if (response.statusCode == 403) {
      var err = _check(response);
      if (err != null) {
        handler.reject(err);
        return;
      }
    }
    handler.next(response);
  }

  CloudflareException? _check(Response response) {
    if (response.headers['cf-mitigated']?.firstOrNull == "challenge") {
      return CloudflareException(response.requestOptions.uri.toString());
    }
    return null;
  }
}

void passCloudflare(CloudflareException e, void Function() onFinished) async {
  var url = e.url;
  var uri = Uri.tryParse(url);
  if (uri == null ||
      uri.host.isEmpty ||
      (uri.scheme.toLowerCase() != 'http' &&
          uri.scheme.toLowerCase() != 'https')) {
    Log.error("Cloudflare", "Invalid Cloudflare challenge URL: $url");
    onFinished();
    return;
  }

  Future<void> saveCookies(Map<String, String> cookies) async {
    final jar = SingleInstanceCookieJar.instance;
    if (jar == null) {
      Log.error("Cloudflare", "Cookie jar is not initialized");
      return;
    }
    final isHttps = uri.scheme.toLowerCase() == 'https';
    await jar.saveFromResponse(
      uri,
      cookies.entries.map((entry) {
        final cookie = io.Cookie(entry.key, entry.value)
          ..path = '/'
          ..secure = isHttps;
        if (entry.key == 'cf_clearance') {
          cookie.httpOnly = true;
        }
        return cookie;
      }).toList(),
    );
  }

  // windows version of package `flutter_inappwebview` cannot get some cookies
  // Using DesktopWebview instead
  if (App.isLinux) {
    bool finished = false;
    bool checking = false;
    var webview = DesktopWebview(
      initialUrl: url,
      onTitleChange: (title, controller) async {
        if (finished || checking) return;
        checking = true;
        try {
          final currentHref = await controller
              .evaluateJavascript("window.location ? window.location.href : ''");
          String cleanedHref = '';
          if (currentHref != null) {
            final trimmed = currentHref.trim();
            if (trimmed.startsWith('"') && trimmed.endsWith('"')) {
              try {
                cleanedHref = jsonDecode(trimmed).toString();
              } catch (_) {
                cleanedHref = trimmed.substring(1, trimmed.length - 1);
              }
            } else {
              cleanedHref = trimmed;
            }
          }
          final currentUri = Uri.tryParse(cleanedHref);
          final scheme = currentUri?.scheme.toLowerCase();
          if (currentUri == null ||
              (scheme != 'http' && scheme != 'https') ||
              currentUri.origin != uri.origin) {
            return;
          }
          var head =
              await controller.evaluateJavascript("document.head.innerHTML") ??
                  "";
          var body =
              await controller.evaluateJavascript("document.body.innerHTML") ??
                  "";
          var isChallenging = head.contains('#challenge-success-text') ||
              head.contains("#challenge-error-text") ||
              head.contains("#challenge-form") ||
              body.contains("challenge-platform") ||
              body.contains("window._cf_chl_opt");
          if (!isChallenging && !finished) {
            Log.info(
              "Cloudflare",
              "Cloudflare is passed due to there is no challenge css",
            );
            var ua = controller.userAgent;
            if (ua != null && ua.trim().isNotEmpty) {
              appdata.implicitData[3] = ua;
              appdata.writeImplicitData();
            }
            var cookiesMap = await controller.getCookies(url);
            final cfValue = cookiesMap['cf_clearance'];
            if (cfValue == null || cfValue.isEmpty) {
              return;
            }
            finished = true;
            await saveCookies(cookiesMap);
            controller.close();
            onFinished();
          }
        } finally {
          checking = false;
        }
      },
      onClose: () {
        if (!finished) {
          finished = true;
          onFinished();
        }
      },
    );
    webview.open();
  } else {
    bool success = false;
    bool closed = false;
    bool checking = false;
    Timer? timer;
    Future<void> check(InAppWebViewController controller) async {
      if (closed || success || checking) return;
      checking = true;
      try {
        final currentUrl = await controller.getUrl();
        final currentUri =
            currentUrl == null ? null : Uri.tryParse(currentUrl.toString());
        final currentScheme = currentUri?.scheme.toLowerCase();
        if (currentUri == null ||
            (currentScheme != 'http' && currentScheme != 'https') ||
            currentUri.origin != uri.origin) {
          return;
        }
        // Background challenge scripts can remain on the normal website.
        // Check active challenge UI, not script URLs in the page's HTML.
        final ready = await controller.evaluateJavascript(source: """
          document.readyState !== 'loading' &&
          !document.querySelector('#challenge-form, #challenge-running') &&
          !window._cf_chl_opt
        """);
        if (ready != true || closed) return;
        var cookies = await controller.getCookies(url) ?? [];
        if (!cookies.any((cookie) =>
            cookie.name == 'cf_clearance' && cookie.value.isNotEmpty)) {
          return;
        }
        final ua = await controller.getUA();
        if (closed || success) return;
        if (ua != null) {
          appdata.implicitData[3] = ua;
          appdata.writeImplicitData();
        }
        await SingleInstanceCookieJar.instance?.saveFromResponse(uri, cookies);
        success = true;
        timer?.cancel();
        App.globalBack();
      } catch (error) {
        if (!closed) Log.error("Cloudflare", error.toString());
      } finally {
        checking = false;
      }
    }

    try {
      await App.globalTo(
        () => AppWebview(
          initialUrl: url,
          singlePage: true,
          onTitleChange: (title, controller) => unawaited(check(controller)),
          onLoadStop: (controller) => unawaited(check(controller)),
          onStarted: (controller) {
            timer?.cancel();
            timer = Timer.periodic(const Duration(milliseconds: 750),
                (_) => unawaited(check(controller)));
          },
        ),
      );
    } finally {
      closed = true;
      timer?.cancel();
      onFinished();
    }
  }
}
