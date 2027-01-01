import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Validates and normalizes a proxy string for Chromium/WebView2 `--proxy-server`.
///
/// Only accepts `host:port` or `[ipv6]:port` with a port in `1..65535`.
/// Returns `null` for null, empty, scheme-prefixed, or malformed values.
String? sanitizeWebViewProxy(String? proxy) {
  const hostLabel = r'[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?';
  const host = '$hostLabel(?:\\.$hostLabel)*\\.?';
  const ipv6 = r'\[[0-9a-fA-F:.]+\]';
  final value = proxy?.trim();
  if (value == null || !RegExp('^(?:$host|$ipv6):[0-9]+\$').hasMatch(value)) {
    return null;
  }
  final uri = Uri.tryParse('http://$value');
  if (uri == null || uri.port < 1 || uri.port > 65535) return null;
  return value;
}

/// Ensures the WebView2 user-data directory exists before launching WebView2.
void ensureWebViewDataFolder(String path) {
  final dir = Directory(path);
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
  }
}

/// Checks whether the Microsoft Edge WebView2 runtime is installed.
Future<bool> isWindowsWebViewAvailable() async {
  try {
    final version = await WebViewEnvironment.getAvailableVersion();
    return version != null && version.trim().isNotEmpty;
  } catch (_) {
    return false;
  }
}

class _EnvEntry {
  _EnvEntry(this.environment, this.proxy);

  final WebViewEnvironment environment;
  final String? proxy;
  int activeWindows = 0;
}

class _WindowsWebViewEnvironmentPool {
  static final Map<String, _EnvEntry> _entries = {};
  static final Map<String, Future<void>> _locks = {};

  static String _key(String folder) => folder.toLowerCase();

  static Future<T> _synchronized<T>(
    String key,
    Future<T> Function() action,
  ) {
    final prev = _locks[key] ?? Future<void>.value();
    final completer = Completer<void>();
    final next = prev.whenComplete(() => completer.future);
    _locks[key] = next;
    return prev.then((_) async {
      try {
        return await action();
      } finally {
        if (identical(_locks[key], next)) {
          _locks.remove(key);
        }
        completer.complete();
      }
    });
  }

  static Future<WebViewEnvironment> acquire(
    String userDataFolder, {
    String? proxy,
  }) {
    final key = _key(userDataFolder);
    return _synchronized(key, () async {
      ensureWebViewDataFolder(userDataFolder);
      final cleanProxy = sanitizeWebViewProxy(proxy);
      final existing = _entries[key];

      if (existing != null) {
        if (existing.proxy == cleanProxy || existing.activeWindows > 0) {
          existing.activeWindows++;
          return existing.environment;
        }
        _entries.remove(key);
        try {
          await existing.environment.dispose();
        } catch (_) {}
      }

      final env = await WebViewEnvironment.create(
        settings: WebViewEnvironmentSettings(
          userDataFolder: userDataFolder,
          additionalBrowserArguments:
              cleanProxy == null ? null : '--proxy-server=$cleanProxy',
        ),
      );
      final entry = _EnvEntry(env, cleanProxy)..activeWindows = 1;
      _entries[key] = entry;
      return env;
    });
  }

  static Future<void> release(String userDataFolder) {
    final key = _key(userDataFolder);
    return _synchronized(key, () async {
      final entry = _entries[key];
      if (entry == null) return;
      if (entry.activeWindows > 0) {
        entry.activeWindows--;
      }
      if (entry.activeWindows == 0) {
        _entries.remove(key);
        try {
          await entry.environment.dispose();
        } catch (_) {}
      }
    });
  }
}

/// Extracts canonical `scheme://host:port` origin for HTTP/HTTPS URLs, or `null` otherwise.
String? extractHttpOrigin(String? rawUrl) {
  final value = rawUrl?.trim();
  if (value == null || value.isEmpty) return null;
  final uri = Uri.tryParse(value);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return null;
  final defaultPort = scheme == 'https' ? 443 : 80;
  final port = uri.hasPort ? uri.port : defaultPort;
  if (port < 1 || port > 65535) return null;
  final formattedHost =
      host.contains(':') && !host.startsWith('[') ? '[$host]' : host;
  return '$scheme://$formattedHost:$port';
}

const _httpContentEncodings = {'gzip', 'deflate', 'br', 'zstd'};

bool _isTextualMimeType(String mime) {
  final lower = mime.toLowerCase();
  return lower.startsWith('text/') ||
      lower == 'application/javascript' ||
      lower == 'application/x-javascript' ||
      lower == 'application/json' ||
      lower == 'application/xml' ||
      lower == 'application/xhtml+xml' ||
      lower.endsWith('+json') ||
      lower.endsWith('+xml');
}

/// Converts a worker `interceptResult` map into a Windows-safe [WebResourceResponse].
///
/// `flutter_inappwebview_windows` (`web_resource_response.cpp`) writes
/// `contentEncoding` directly to the HTTP `Content-Encoding` header, so charsets
/// like `utf-8` are placed in `contentType` instead of `contentEncoding`.
WebResourceResponse buildWebResourceResponseFromMap(Map<String, dynamic> map) {
  final rawMime = (map['mimeType'] as String?)?.trim() ?? '';
  final rawEnc = (map['encoding'] as String?)?.trim() ?? '';
  final rawStatus = map['statusCode'];
  var statusCode = rawStatus is int
      ? rawStatus
      : (rawStatus is num ? rawStatus.toInt() : 200);
  if (statusCode < 100 || statusCode > 599 || (statusCode >= 300 && statusCode <= 399)) {
    statusCode = 200;
  }
  final rawReason = (map['reasonPhrase'] as String?)?.trim() ?? '';
  final reasonPhrase = rawReason.isNotEmpty ? rawReason : 'OK';
  final rawHeaders = map['headers'];
  final headers = <String, String>{};
  String? headerContentType;
  String? headerContentEncoding;
  if (rawHeaders is Map) {
    for (final entry in rawHeaders.entries) {
      final k = entry.key?.toString();
      final v = entry.value?.toString();
      if (k == null || v == null || k.isEmpty) continue;
      final lower = k.toLowerCase();
      if (lower == 'content-type') {
        headerContentType = v;
      } else if (lower == 'content-encoding') {
        headerContentEncoding = v;
      } else {
        headers[k] = v;
      }
    }
  }
  var contentType = rawMime.isNotEmpty ? rawMime : (headerContentType ?? '');
  final encLower = rawEnc.toLowerCase();
  String contentEncoding = headerContentEncoding ?? '';
  if (encLower.isNotEmpty) {
    if (_httpContentEncodings.contains(encLower)) {
      contentEncoding = encLower;
    } else if (contentType.isNotEmpty &&
        !contentType.toLowerCase().contains('charset=') &&
        _isTextualMimeType(contentType.split(';').first.trim())) {
      contentType = '$contentType; charset=$rawEnc';
    }
  }
  final rawData = map['dataBase64'];
  final bytes = rawData is String && rawData.isNotEmpty
      ? base64Decode(rawData)
      : Uint8List(0);
  return WebResourceResponse(
    contentType: contentType,
    contentEncoding: contentEncoding,
    statusCode: statusCode,
    reasonPhrase: reasonPhrase,
    headers: headers,
    data: bytes,
  );
}

typedef SourceJsCallHandler = Future<dynamic> Function(
  String iface,
  String method,
  List<dynamic> args,
  String origin, {
  required String requestUrl,
  required bool isMainFrame,
  required int navigationId,
});

typedef SourceInterceptHandler = Future<Map<String, dynamic>?> Function(
  String url,
  String method,
  Map<String, String> headers,
  bool isForMainFrame, {
  required int navigationId,
  required bool mainFrameReliable,
});

/// Shares the per-source profile with the user's interactive sign-in window.
class SourceBrowser {
  SourceBrowser(
    this.folder, {
    this.proxy,
    this.onJsCall,
    this.onInterceptRequest,
  });

  /// `flutter_inappwebview_windows` (`web_resource_request.cpp:47`) hardcodes
  /// `isForMainFrame = true` for all intercepted requests, including
  /// subresources. Callers must not treat `isForMainFrame` as proof of
  /// main-frame identity.
  static const bool interceptMainFrameReliable = false;

  /// Decides whether an existing headless WebView2 controller can be reused
  /// for a [load] call so native back/forward history is preserved.
  static bool canReuseControllerForLoad({
    required bool hasController,
    required bool hasSyntheticDocument,
    required bool controllerSyntheticDocumentMode,
    required bool controllerUsesIntercept,
    required bool needsIntercept,
    required String? controllerProxy,
    required String? desiredProxy,
    required bool controllerMobile,
    required bool desiredMobile,
  }) {
    if (!hasController) return false;
    if (hasSyntheticDocument || controllerSyntheticDocumentMode) return false;
    if (controllerProxy != desiredProxy) return false;
    if (needsIntercept && !controllerUsesIntercept) return false;
    if (controllerMobile != desiredMobile) return false;
    return true;
  }

  /// Normalizes a URL by stripping its fragment for main-document intercept
  /// deduplication.
  static String normalizeUrlForDedup(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    final hashIdx = trimmed.indexOf('#');
    return hashIdx >= 0 ? trimmed.substring(0, hashIdx) : trimmed;
  }

  /// Builds the metadata map forwarded for an intercepted resource request.
  static Map<String, dynamic> buildInterceptMetadata({
    required String url,
    required String method,
    required Map<String, String> headers,
    required bool isForMainFrame,
    required int navigationId,
  }) =>
      {
        'url': url,
        'method': method,
        'headers': headers,
        'isForMainFrame': isForMainFrame,
        'mainFrameReliable': interceptMainFrameReliable,
        'navigationId': navigationId,
      };

  final String folder;
  final String? proxy;
  SourceJsCallHandler? onJsCall;
  SourceInterceptHandler? onInterceptRequest;
  HeadlessInAppWebView? _view;
  InAppWebViewController? _controller;
  Completer<String>? _pendingLoad;
  final List<UserScript> _pendingScripts = [];
  bool _allowAboutBlank = false;
  bool _leased = false;
  bool _controllerUsesIntercept = false;
  bool _controllerSyntheticDocumentMode = false;
  String _controllerUa = '';
  bool _controllerMobile = false;
  String? _controllerProxy;
  int _navigationId = 0;
  int? _dedupMainDocNavId;
  String? _dedupMainDocUrl;
  String _activeDocumentUrl = '';

  int get currentNavigationId => _navigationId;
  String get activeDocumentUrl => _activeDocumentUrl;

  int _beginNavigation({
    int? navigationId,
    String? mainDocAlreadyInterceptedUrl,
  }) {
    final nextId = navigationId ?? (_navigationId + 1);
    _navigationId = nextId;
    if (mainDocAlreadyInterceptedUrl != null &&
        mainDocAlreadyInterceptedUrl.isNotEmpty) {
      _dedupMainDocNavId = nextId;
      _dedupMainDocUrl = normalizeUrlForDedup(mainDocAlreadyInterceptedUrl);
    } else {
      _dedupMainDocNavId = null;
      _dedupMainDocUrl = null;
    }
    return nextId;
  }

  void _handleLoadStart(WebUri? uri) {
    _activeDocumentUrl = uri?.toString() ?? '';
  }

  void _attachJsBridge(InAppWebViewController controller) {
    _controller = controller;
    controller.addJavaScriptHandler(
      handlerName: 'yomihimeJsBridge',
      callback: (JavaScriptHandlerFunctionData data) async {
        final handler = onJsCall;
        if (handler == null) {
          throw StateError('JS bridge handler is not configured');
        }
        if (!data.isMainFrame) {
          throw StateError('JS bridge is restricted to the main frame');
        }
        final args = data.args;
        if (args.length < 2) {
          throw const FormatException('Invalid JS bridge arguments');
        }
        final rawOrigin = data.origin.toString();
        final rawRequestUrl = data.requestUrl.toString();
        final trimmedOrigin = rawOrigin.trim();
        final normalizedOrigin = extractHttpOrigin(rawOrigin) ??
            (trimmedOrigin.isEmpty ? extractHttpOrigin(rawRequestUrl) : null);
        if (normalizedOrigin == null) {
          throw StateError('JS bridge origin cannot be verified: $rawOrigin');
        }
        final iface = args[0]?.toString() ?? '';
        final method = args[1]?.toString() ?? '';
        final rawCallArgs = args.length >= 3 ? args[2] : const <dynamic>[];
        final callArgs = rawCallArgs is List
            ? List<dynamic>.from(rawCallArgs)
            : const <dynamic>[];
        final navId = _navigationId;
        return handler(
          iface,
          method,
          callArgs,
          normalizedOrigin,
          requestUrl: rawRequestUrl,
          isMainFrame: data.isMainFrame,
          navigationId: navId,
        );
      },
    );
  }

  Future<WebResourceResponse?> _forwardInterceptRequest(
    WebResourceRequest request,
  ) async {
    final handler = onInterceptRequest;
    if (handler == null) return null;
    final reqUrl = request.url.toString();
    final reqMethod = request.method ?? 'GET';
    final navId = _navigationId;
    if (_dedupMainDocNavId == navId &&
        _dedupMainDocUrl != null &&
        reqMethod.toUpperCase() == 'GET' &&
        normalizeUrlForDedup(reqUrl) == _dedupMainDocUrl) {
      _dedupMainDocUrl = null;
      return null;
    }
    final headers = <String, String>{
      if (request.headers != null) ...request.headers!,
    };
    final result = await handler(
      reqUrl,
      reqMethod,
      headers,
      // Note: flutter_inappwebview_windows hardcodes isForMainFrame = true in
      // web_resource_request.cpp:47 even for subresource requests.
      request.isForMainFrame ?? true,
      navigationId: navId,
      mainFrameReliable: interceptMainFrameReliable,
    );
    if (result == null) return null;
    return buildWebResourceResponseFromMap(result);
  }

  UnmodifiableListView<UserScript>? _buildInitialUserScripts() {
    if (_pendingScripts.isEmpty) return null;
    return UnmodifiableListView<UserScript>(
      List<UserScript>.of(_pendingScripts),
    );
  }

  void _cancelPendingLoad(Object error) {
    final pending = _pendingLoad;
    _pendingLoad = null;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(error);
    }
  }

  Future<String> _waitForLoad(Completer<String> ready, int seconds) async {
    try {
      return await ready.future.timeout(Duration(seconds: seconds));
    } on TimeoutException {
      // A late stop cannot be attributed to the next navigation on this view.
      if (identical(_pendingLoad, ready)) {
        _pendingLoad = null;
        await dispose();
      }
      rethrow;
    }
  }

  void _handleLoadStop(WebUri? uri) {
    final pending = _pendingLoad;
    if (pending == null || pending.isCompleted || uri == null) return;
    final value = uri.toString();
    if (!_allowAboutBlank && value == 'about:blank') return;
    pending.complete(value);
  }

  Future<String> load(
    Uri url,
    String ua,
    Map<String, String> headers, {
    String? document,
    String mimeType = 'text/html',
    int? navigationId,
    bool mainDocumentAlreadyIntercepted = false,
  }) async {
    if (!['https', 'http'].contains(url.scheme) ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty) {
      throw const FormatException('图源只支持 HTTP 或 HTTPS 网页');
    }
    final cleanUa = ua.replaceAll(RegExp(r'[\r\n]'), '').trim();
    final filteredHeaders = <String, String>{
      for (final entry in headers.entries)
        if (entry.key.toLowerCase() != 'user-agent') entry.key: entry.value,
    };
    final mobile =
        RegExp('Mobile|Android|iPhone', caseSensitive: false).hasMatch(cleanUa);
    final desiredProxy = sanitizeWebViewProxy(proxy);
    final needsIntercept = document != null || onInterceptRequest != null;
    final urlRequest = URLRequest(
      url: WebUri(url.toString()),
      headers: {
        ...filteredHeaders,
        if (cleanUa.isNotEmpty) 'User-Agent': cleanUa,
      },
    );

    _beginNavigation(
      navigationId: navigationId,
      mainDocAlreadyInterceptedUrl:
          (document == null && mainDocumentAlreadyIntercepted)
              ? url.toString()
              : null,
    );

    final existingController = _controller;
    if (canReuseControllerForLoad(
      hasController: existingController != null,
      hasSyntheticDocument: document != null,
      controllerSyntheticDocumentMode: _controllerSyntheticDocumentMode,
      controllerUsesIntercept: _controllerUsesIntercept,
      needsIntercept: needsIntercept,
      controllerProxy: _controllerProxy,
      desiredProxy: desiredProxy,
      controllerMobile: _controllerMobile,
      desiredMobile: mobile,
    )) {
      if (cleanUa.isNotEmpty && cleanUa != _controllerUa) {
        await existingController!.setSettings(
          settings: InAppWebViewSettings(userAgent: cleanUa),
        );
        _controllerUa = cleanUa;
      }
      final ready = Completer<String>();
      _pendingLoad = ready;
      _allowAboutBlank = false;
      try {
        await existingController!.loadUrl(urlRequest: urlRequest);
        final loaded = await _waitForLoad(ready, 18);
        if (Platform.environment['YOMIHIME_LIVE_TEST'] == '1') {
          final report = await _controller?.evaluateJavascript(
              source:
                  '[navigator.userAgent, window.innerWidth, window.innerHeight]');
          stderr.writeln('WebView2 rendering profile $report');
        }
        return loaded;
      } finally {
        if (identical(_pendingLoad, ready)) _pendingLoad = null;
      }
    }

    await dispose();
    if (!await isWindowsWebViewAvailable()) {
      throw UnsupportedError('未检测到 Microsoft Edge WebView2 运行时，无法加载网页图源');
    }
    final env = await _WindowsWebViewEnvironmentPool.acquire(
      folder,
      proxy: proxy,
    );
    _leased = true;
    final ready = Completer<String>();
    _pendingLoad = ready;
    _allowAboutBlank = false;
    // NavigateToString always reports about:blank on Windows. Supply the
    // original document at its base URL so relative scripts and load events work.
    final documentUrl = url.removeFragment();
    var served = false;
    final view = HeadlessInAppWebView(
      initialSize: mobile ? const Size(390, 844) : const Size(1280, 900),
      webViewEnvironment: env,
      initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          useShouldInterceptRequest: needsIntercept,
          isInspectable: false,
          userAgent: cleanUa.isEmpty ? null : cleanUa,
          javaScriptCanOpenWindowsAutomatically: false),
      shouldInterceptRequest: !needsIntercept
          ? null
          : (_, request) async {
              if (document != null &&
                  !served &&
                  request.url.removeFragment() == documentUrl) {
                served = true;
                return WebResourceResponse(
                  contentType: '${mimeType.split(';').first}; charset=utf-8',
                  contentEncoding: '',
                  headers: const {'Cache-Control': 'no-store'},
                  data: utf8.encode(document),
                );
              }
              return _forwardInterceptRequest(request);
            },
      initialUrlRequest: urlRequest,
      initialUserScripts: _buildInitialUserScripts(),
      onWebViewCreated: _attachJsBridge,
      onLoadStart: (_, uri) => _handleLoadStart(uri),
      onLoadStop: (controller, uri) {
        if (identical(controller, _controller)) _handleLoadStop(uri);
      },
    );
    _view = view;
    _controllerUsesIntercept = needsIntercept;
    _controllerSyntheticDocumentMode = document != null;
    _controllerUa = cleanUa;
    _controllerMobile = mobile;
    _controllerProxy = desiredProxy;
    try {
      await view.run();
      final loaded = await _waitForLoad(ready, 18);
      if (Platform.environment['YOMIHIME_LIVE_TEST'] == '1') {
        final report = await _controller?.evaluateJavascript(
            source:
                '[navigator.userAgent, window.innerWidth, window.innerHeight]');
        stderr.writeln('WebView2 rendering profile $report');
      }
      return loaded;
    } finally {
      if (identical(_pendingLoad, ready)) _pendingLoad = null;
    }
  }

  Future<String> loadData(
    String data, {
    String? baseUrl,
    String ua = '',
    String mimeType = 'text/html',
    String encoding = 'utf-8',
    int? navigationId,
  }) async {
    final normalizedBaseUrl = baseUrl?.trim();
    WebUri? parsedBase;
    if (normalizedBaseUrl != null && normalizedBaseUrl.isNotEmpty) {
      final uri = Uri.tryParse(normalizedBaseUrl);
      if (uri == null ||
          !['https', 'http', 'about'].contains(uri.scheme) ||
          ((uri.scheme == 'http' || uri.scheme == 'https') &&
              (uri.host.isEmpty || uri.userInfo.isNotEmpty))) {
        throw const FormatException('loadData baseUrl 仅支持 HTTP、HTTPS 或 about');
      }
      if (uri.scheme != 'about') {
        return load(
          uri,
          ua,
          const {},
          document: data,
          mimeType: mimeType,
          navigationId: navigationId,
        );
      }
      parsedBase = WebUri(uri.toString());
    }
    _beginNavigation(navigationId: navigationId);
    final ready = Completer<String>();
    _pendingLoad = ready;
    _allowAboutBlank = true;
    final controller = _controller;
    if (controller != null) {
      try {
        await controller.loadData(
          data: data,
          mimeType: mimeType,
          encoding: encoding,
          baseUrl: parsedBase,
        );
        return await _waitForLoad(ready, 18);
      } finally {
        if (identical(_pendingLoad, ready)) _pendingLoad = null;
      }
    }
    await dispose();
    if (!await isWindowsWebViewAvailable()) {
      throw UnsupportedError('未检测到 Microsoft Edge WebView2 运行时，无法加载网页图源');
    }
    final env = await _WindowsWebViewEnvironmentPool.acquire(
      folder,
      proxy: proxy,
    );
    _leased = true;
    _pendingLoad = ready;
    final view = HeadlessInAppWebView(
      initialSize: const Size(1280, 900),
      webViewEnvironment: env,
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        useShouldInterceptRequest: onInterceptRequest != null,
        isInspectable: false,
        javaScriptCanOpenWindowsAutomatically: false,
      ),
      shouldInterceptRequest: onInterceptRequest == null
          ? null
          : (_, request) => _forwardInterceptRequest(request),
      initialData: InAppWebViewInitialData(
        data: data,
        mimeType: mimeType,
        encoding: encoding,
        baseUrl: parsedBase,
      ),
      initialUserScripts: _buildInitialUserScripts(),
      onWebViewCreated: _attachJsBridge,
      onLoadStart: (_, uri) => _handleLoadStart(uri),
      onLoadStop: (controller, uri) {
        if (identical(controller, _controller)) _handleLoadStop(uri);
      },
    );
    _view = view;
    _controllerUsesIntercept = onInterceptRequest != null;
    _controllerSyntheticDocumentMode = false;
    _controllerUa = '';
    _controllerMobile = false;
    _controllerProxy = sanitizeWebViewProxy(proxy);
    try {
      await view.run();
      return await _waitForLoad(ready, 18);
    } finally {
      if (identical(_pendingLoad, ready)) _pendingLoad = null;
    }
  }

  Future<String> stopLoading() async {
    final controller = _controller;
    _cancelPendingLoad(StateError('WebView2 loading stopped'));
    if (controller == null) return '';
    await controller.stopLoading();
    return '';
  }

  Future<String> reload({int? navigationId}) async {
    final controller = _controller;
    if (controller == null) throw StateError('WebView2 未就绪');
    _beginNavigation(navigationId: navigationId);
    final currentUrl = (await controller.getUrl())?.toString() ?? '';
    final ready = Completer<String>();
    _pendingLoad = ready;
    _allowAboutBlank = currentUrl.isEmpty || currentUrl == 'about:blank';
    try {
      await controller.reload();
      return await _waitForLoad(ready, 18);
    } finally {
      if (identical(_pendingLoad, ready)) _pendingLoad = null;
    }
  }

  Future<String> postUrl(
    Uri url,
    Uint8List postData, {
    String? ua,
    int? navigationId,
  }) async {
    if (!['https', 'http'].contains(url.scheme) ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty) {
      throw const FormatException('图源只支持 HTTP 或 HTTPS 网页');
    }
    _beginNavigation(navigationId: navigationId);
    final cleanUa = (ua ?? '').replaceAll(RegExp(r'[\r\n]'), '').trim();
    final request = URLRequest(
      url: WebUri(url.toString()),
      method: 'POST',
      body: postData,
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded',
        if (cleanUa.isNotEmpty) 'User-Agent': cleanUa,
      },
    );
    final controller = _controller;
    if (controller != null) {
      final ready = Completer<String>();
      _pendingLoad = ready;
      _allowAboutBlank = false;
      try {
        await controller.loadUrl(urlRequest: request);
        return await _waitForLoad(ready, 18);
      } finally {
        if (identical(_pendingLoad, ready)) _pendingLoad = null;
      }
    }
    await dispose();
    if (!await isWindowsWebViewAvailable()) {
      throw UnsupportedError('未检测到 Microsoft Edge WebView2 运行时，无法加载网页图源');
    }
    final env = await _WindowsWebViewEnvironmentPool.acquire(
      folder,
      proxy: proxy,
    );
    _leased = true;
    final ready = Completer<String>();
    _pendingLoad = ready;
    _allowAboutBlank = false;
    final mobile =
        RegExp('Mobile|Android|iPhone', caseSensitive: false).hasMatch(cleanUa);
    final view = HeadlessInAppWebView(
      initialSize: mobile ? const Size(390, 844) : const Size(1280, 900),
      webViewEnvironment: env,
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        useShouldInterceptRequest: onInterceptRequest != null,
        isInspectable: false,
        userAgent: cleanUa.isEmpty ? null : cleanUa,
        javaScriptCanOpenWindowsAutomatically: false,
      ),
      shouldInterceptRequest: onInterceptRequest == null
          ? null
          : (_, request) => _forwardInterceptRequest(request),
      initialUrlRequest: request,
      initialUserScripts: _buildInitialUserScripts(),
      onWebViewCreated: _attachJsBridge,
      onLoadStart: (_, uri) => _handleLoadStart(uri),
      onLoadStop: (controller, uri) {
        if (identical(controller, _controller)) _handleLoadStop(uri);
      },
    );
    _view = view;
    _controllerUsesIntercept = onInterceptRequest != null;
    _controllerSyntheticDocumentMode = false;
    _controllerUa = cleanUa;
    _controllerMobile = mobile;
    _controllerProxy = sanitizeWebViewProxy(proxy);
    try {
      await view.run();
      return await _waitForLoad(ready, 18);
    } finally {
      if (identical(_pendingLoad, ready)) _pendingLoad = null;
    }
  }

  Future<String> goBack({int? navigationId}) async {
    final controller = _controller;
    if (controller == null) return '';
    _beginNavigation(navigationId: navigationId);
    if (!await controller.canGoBack()) {
      return (await controller.getUrl())?.toString() ?? '';
    }
    final ready = Completer<String>();
    _pendingLoad = ready;
    _allowAboutBlank = true;
    try {
      await controller.goBack();
      return await _waitForLoad(ready, 10);
    } finally {
      if (identical(_pendingLoad, ready)) _pendingLoad = null;
    }
  }

  Future<String> goForward({int? navigationId}) async {
    final controller = _controller;
    if (controller == null) return '';
    _beginNavigation(navigationId: navigationId);
    if (!await controller.canGoForward()) {
      return (await controller.getUrl())?.toString() ?? '';
    }
    final ready = Completer<String>();
    _pendingLoad = ready;
    _allowAboutBlank = true;
    try {
      await controller.goForward();
      return await _waitForLoad(ready, 10);
    } finally {
      if (identical(_pendingLoad, ready)) _pendingLoad = null;
    }
  }

  Future<String> injectScript(String script) async {
    final userScript = UserScript(
      source: script,
      injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
    );
    _pendingScripts.add(userScript);
    final controller = _controller;
    if (controller != null) {
      await controller.addUserScript(userScript: userScript);
    }
    return '';
  }

  Future<String> evaluate(String js) async {
    if (_controller == null) throw StateError('WebView2 未就绪');
    return jsonEncode(await _controller!.evaluateJavascript(source: js));
  }

  Future<void> dispose() async {
    _cancelPendingLoad(StateError('WebView2 disposed'));
    final view = _view;
    final leased = _leased;
    _view = null;
    _leased = false;
    _controller = null;
    _controllerUsesIntercept = false;
    _controllerSyntheticDocumentMode = false;
    _controllerUa = '';
    _controllerMobile = false;
    _controllerProxy = null;
    _activeDocumentUrl = '';
    try {
      await view?.dispose();
    } finally {
      if (leased) await _WindowsWebViewEnvironmentPool.release(folder);
    }
  }
}

/// Standalone native Win32 WebView2 browser window backed by
/// `flutter_inappwebview`'s `InAppBrowser` (`WindowType.WINDOW`).
///
/// Unlike `desktop_webview_window` (whose `webview_window.cc` unconditionally
/// creates a second `flutter::FlutterViewController(0, 0, project)` causing
/// `flutter_windows.dll` Access Violation `0xc0000005` on Windows), this runs
/// WebView2 directly inside a pure Win32 window with no secondary Flutter engine.
class WindowsWebViewWindow extends InAppBrowser {
  WindowsWebViewWindow._({
    required this.userDataFolder,
    required WebViewEnvironment environment,
    this.onUrlChanged,
    this.onTitleChangedCallback,
  })  : _environment = environment,
        super(webViewEnvironment: environment);

  final String userDataFolder;
  final WebViewEnvironment _environment;

  void Function(String url)? onUrlChanged;
  void Function(String title)? onTitleChangedCallback;

  final Completer<void> _closeCompleter = Completer<void>();
  bool _closed = false;
  bool _closing = false;
  bool _released = false;

  /// Completes when the native browser window finishes closing.
  Future<void> get onClose => _closeCompleter.future;

  bool get isClosed => _closed;

  void _markClosed() {
    if (!_released) {
      _released = true;
      unawaited(_WindowsWebViewEnvironmentPool.release(userDataFolder));
    }
    _closed = true;
    if (!_closeCompleter.isCompleted) {
      _closeCompleter.complete();
    }
  }

  /// Opens a standalone native Win32 WebView2 window for [url].
  static Future<WindowsWebViewWindow> open({
    required String url,
    required String userDataFolder,
    String title = '',
    String? proxy,
    String? userAgent,
    void Function(String url)? onUrlChanged,
    void Function(String title)? onTitleChanged,
  }) async {
    final parsedUri = Uri.tryParse(url);
    if (parsedUri == null ||
        !['https', 'http'].contains(parsedUri.scheme) ||
        parsedUri.host.isEmpty ||
        parsedUri.userInfo.isNotEmpty) {
      throw const FormatException('只支持 HTTP 或 HTTPS 网页地址');
    }
    if (!await isWindowsWebViewAvailable()) {
      throw UnsupportedError('Windows Edge WebView2 runtime is not available');
    }
    final cleanUa = userAgent?.replaceAll(RegExp(r'[\r\n]'), '').trim();
    final env = await _WindowsWebViewEnvironmentPool.acquire(
      userDataFolder,
      proxy: proxy,
    );
    final window = WindowsWebViewWindow._(
      userDataFolder: userDataFolder,
      environment: env,
      onUrlChanged: onUrlChanged,
      onTitleChangedCallback: onTitleChanged,
    );
    try {
      await window.openUrlRequest(
        urlRequest: URLRequest(url: WebUri(parsedUri.toString())),
        settings: InAppBrowserClassSettings(
          browserSettings: InAppBrowserSettings(
            windowType: WindowType.WINDOW,
            toolbarTopFixedTitle: title,
          ),
          webViewSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            isInspectable: false,
            userAgent: (cleanUa != null && cleanUa.isNotEmpty) ? cleanUa : null,
          ),
        ),
      );
      return window;
    } catch (_) {
      window._markClosed();
      rethrow;
    }
  }

  @override
  void onLoadStart(WebUri? url) {
    final value = url?.toString();
    if (value != null && value.isNotEmpty) {
      onUrlChanged?.call(value);
    }
  }

  @override
  void onUpdateVisitedHistory(WebUri? url, bool? isReload) {
    final value = url?.toString();
    if (value != null && value.isNotEmpty) {
      onUrlChanged?.call(value);
    }
  }

  @override
  void onLoadStop(WebUri? url) {
    final value = url?.toString();
    if (value != null && value.isNotEmpty) {
      onUrlChanged?.call(value);
    }
  }

  @override
  void onTitleChanged(String? title) {
    if (title != null && title.isNotEmpty) {
      onTitleChangedCallback?.call(title);
    }
  }

  @override
  void onExit() {
    _markClosed();
  }

  /// Evaluates JavaScript in the open browser window and returns a string value.
  Future<String?> evaluateJavaScript(String source) async {
    if (_closed || _closing) return null;
    final controller = webViewController;
    if (controller == null) return null;
    final result = await controller.evaluateJavascript(source: source);
    if (result == null) return null;
    if (result is String) return result;
    return jsonEncode(result);
  }

  /// Reads cookies applicable to [url] using the window's WebView2 environment.
  Future<List<Cookie>> getCookies(String url) async {
    if (_closed || _closing) return const [];
    final parsedUri = Uri.tryParse(url);
    if (parsedUri == null ||
        !['https', 'http'].contains(parsedUri.scheme) ||
        parsedUri.host.isEmpty) {
      return const [];
    }
    final controller = webViewController;
    if (controller == null) return const [];
    try {
      final manager = CookieManager.instance(webViewEnvironment: _environment);
      return await manager.getCookies(
        url: WebUri(parsedUri.toString()),
        webViewController: controller,
      );
    } catch (_) {
      return const [];
    }
  }

  /// Requests closing the native browser window safely.
  Future<void> closeWindow() async {
    if (_closed || _closing) return;
    _closing = true;
    onUrlChanged = null;
    onTitleChangedCallback = null;
    try {
      await close();
      await _closeCompleter.future.timeout(
        const Duration(seconds: 2),
        onTimeout: _markClosed,
      );
    } catch (_) {
      _markClosed();
    }
  }
}
