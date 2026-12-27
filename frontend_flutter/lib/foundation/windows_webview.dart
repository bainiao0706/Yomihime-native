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

/// Shares the per-source profile with the user's interactive sign-in window.
class SourceBrowser {
  SourceBrowser(this.folder, {this.proxy});
  final String folder;
  final String? proxy;
  HeadlessInAppWebView? _view;
  InAppWebViewController? _controller;
  Completer<String>? _pendingLoad;
  final List<UserScript> _pendingScripts = [];
  bool _allowAboutBlank = false;
  bool _leased = false;

  UnmodifiableListView<UserScript>? _buildInitialUserScripts() {
    if (_pendingScripts.isEmpty) return null;
    return UnmodifiableListView<UserScript>(
      List<UserScript>.of(_pendingScripts),
    );
  }

  void _handleLoadStop(WebUri? uri) {
    final pending = _pendingLoad;
    if (pending == null || pending.isCompleted || uri == null) return;
    final value = uri.toString();
    if (!_allowAboutBlank && value == 'about:blank') return;
    pending.complete(value);
  }

  Future<String> load(Uri url, String ua, Map<String, String> headers,
      {String? document, String mimeType = 'text/html'}) async {
    if (!['https', 'http'].contains(url.scheme) ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty) {
      throw const FormatException('图源只支持 HTTP 或 HTTPS 网页');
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
    final cleanUa = ua.replaceAll(RegExp(r'[\r\n]'), '').trim();
    final filteredHeaders = <String, String>{
      for (final entry in headers.entries)
        if (entry.key.toLowerCase() != 'user-agent') entry.key: entry.value,
    };
    final mobile =
        RegExp('Mobile|Android|iPhone', caseSensitive: false).hasMatch(cleanUa);
    // NavigateToString always reports about:blank on Windows. Supply the
    // original document at its base URL so relative scripts and load events work.
    final documentUrl = url.removeFragment();
    var served = false;
    final view = HeadlessInAppWebView(
      initialSize: mobile ? const Size(390, 844) : const Size(1280, 900),
      webViewEnvironment: env,
      initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          useShouldInterceptRequest: document != null,
          isInspectable: false,
          userAgent: cleanUa.isEmpty ? null : cleanUa,
          javaScriptCanOpenWindowsAutomatically: false),
      shouldInterceptRequest: document == null ? null : (_, request) async {
        if (served || request.url.removeFragment() != documentUrl) return null;
        served = true;
        return WebResourceResponse(
          contentType: '${mimeType.split(';').first}; charset=utf-8',
          contentEncoding: '',
          headers: const {'Cache-Control': 'no-store'},
          data: utf8.encode(document),
        );
      },
      initialUrlRequest: URLRequest(
          url: WebUri(url.toString()),
          headers: {
            ...filteredHeaders,
            if (cleanUa.isNotEmpty) 'User-Agent': cleanUa,
          }),
      initialUserScripts: _buildInitialUserScripts(),
      onWebViewCreated: (controller) {
        _controller = controller;
      },
      onLoadStop: (_, uri) => _handleLoadStop(uri),
    );
    _view = view;
    try {
      await view.run();
      final loaded = await ready.future.timeout(const Duration(seconds: 18));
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
        return load(uri, ua, const {}, document: data, mimeType: mimeType);
      }
      parsedBase = WebUri(uri.toString());
    }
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
        return await ready.future.timeout(const Duration(seconds: 18));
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
        isInspectable: false,
        javaScriptCanOpenWindowsAutomatically: false,
      ),
      initialData: InAppWebViewInitialData(
        data: data,
        mimeType: mimeType,
        encoding: encoding,
        baseUrl: parsedBase,
      ),
      initialUserScripts: _buildInitialUserScripts(),
      onWebViewCreated: (created) {
        _controller = created;
      },
      onLoadStop: (_, uri) => _handleLoadStop(uri),
    );
    _view = view;
    try {
      await view.run();
      return await ready.future.timeout(const Duration(seconds: 18));
    } finally {
      if (identical(_pendingLoad, ready)) _pendingLoad = null;
    }
  }

  Future<String> stopLoading() async {
    final controller = _controller;
    _pendingLoad = null;
    if (controller == null) return '';
    await controller.stopLoading();
    return '';
  }

  Future<String> reload() async {
    final controller = _controller;
    if (controller == null) throw StateError('WebView2 未就绪');
    final currentUrl = (await controller.getUrl())?.toString() ?? '';
    final ready = Completer<String>();
    _pendingLoad = ready;
    _allowAboutBlank = currentUrl.isEmpty || currentUrl == 'about:blank';
    try {
      await controller.reload();
      return await ready.future.timeout(const Duration(seconds: 18));
    } finally {
      if (identical(_pendingLoad, ready)) _pendingLoad = null;
    }
  }

  Future<String> postUrl(
    Uri url,
    Uint8List postData, {
    String? ua,
  }) async {
    if (!['https', 'http'].contains(url.scheme) ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty) {
      throw const FormatException('图源只支持 HTTP 或 HTTPS 网页');
    }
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
        return await ready.future.timeout(const Duration(seconds: 18));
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
        isInspectable: false,
        userAgent: cleanUa.isEmpty ? null : cleanUa,
        javaScriptCanOpenWindowsAutomatically: false,
      ),
      initialUrlRequest: request,
      initialUserScripts: _buildInitialUserScripts(),
      onWebViewCreated: (created) {
        _controller = created;
      },
      onLoadStop: (_, uri) => _handleLoadStop(uri),
    );
    _view = view;
    try {
      await view.run();
      return await ready.future.timeout(const Duration(seconds: 18));
    } finally {
      if (identical(_pendingLoad, ready)) _pendingLoad = null;
    }
  }

  Future<String> goBack() async {
    final controller = _controller;
    if (controller == null) return '';
    if (!await controller.canGoBack()) {
      return (await controller.getUrl())?.toString() ?? '';
    }
    final ready = Completer<String>();
    _pendingLoad = ready;
    _allowAboutBlank = true;
    try {
      await controller.goBack();
      try {
        return await ready.future.timeout(const Duration(seconds: 10));
      } on TimeoutException {
        return (await controller.getUrl())?.toString() ?? '';
      }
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
    _pendingLoad = null;
    final view = _view;
    final leased = _leased;
    _view = null;
    _leased = false;
    _controller = null;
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
