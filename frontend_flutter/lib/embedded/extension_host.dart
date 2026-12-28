import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:pica_comic/foundation/windows_webview.dart';
import 'package:path/path.dart' as p;
import 'package:synchronized/synchronized.dart';

typedef JsonMap = Map<String, dynamic>;

const _maxStdoutLineBytes = 66 * 1024 * 1024;
const _maxStderrLineBytes = 16 * 1024;
final _uaControlChars = RegExp(r'[\x00-\x08\x0A-\x1F\x7F]');

String _sanitizeUa(String raw) => raw.replaceAll(_uaControlChars, '').trim();

Stream<String> _boundedLines(
  Stream<List<int>> source, {
  required int maxBytes,
  required bool truncateOnOverflow,
}) async* {
  final buffer = BytesBuilder(copy: false);
  var discarding = false;
  var lastWasCr = false;

  String emitLine() {
    final bytes = buffer.takeBytes();
    return utf8.decode(bytes, allowMalformed: true);
  }

  await for (final chunk in source) {
    var start = 0;
    for (var i = 0; i < chunk.length; i++) {
      if (chunk[i] == 0x0A) {
        if (discarding) {
          discarding = false;
          lastWasCr = false;
          yield emitLine();
        } else {
          var end = i;
          if (end > start && chunk[end - 1] == 0x0D) {
            end--;
          } else if (end == start && lastWasCr && buffer.isNotEmpty) {
            final prev = buffer.takeBytes();
            buffer.add(prev.sublist(0, prev.length - 1));
          }
          if (end > start) {
            final segLen = end - start;
            final room = maxBytes - buffer.length;
            if (segLen > room) {
              if (!truncateOnOverflow) {
                throw StateError('图源运行时单行输出超过 $maxBytes 字节上限');
              }
              if (room > 0) {
                buffer.add(chunk.sublist(start, start + room));
              }
            } else {
              buffer.add(chunk.sublist(start, end));
            }
          }
          lastWasCr = false;
          yield emitLine();
        }
        start = i + 1;
      }
    }
    if (start < chunk.length && !discarding) {
      final segLen = chunk.length - start;
      final room = maxBytes - buffer.length;
      if (segLen > room) {
        if (!truncateOnOverflow) {
          throw StateError('图源运行时单行输出超过 $maxBytes 字节上限');
        }
        if (room > 0) {
          buffer.add(chunk.sublist(start, start + room));
        }
        discarding = true;
        lastWasCr = false;
      } else {
        buffer.add(chunk.sublist(start));
        lastWasCr = chunk.last == 0x0D;
      }
    }
  }
  if (buffer.isNotEmpty) {
    if (lastWasCr) {
      final prev = buffer.takeBytes();
      if (prev.isNotEmpty && prev.last == 0x0D) {
        yield utf8.decode(prev.sublist(0, prev.length - 1),
            allowMalformed: true);
        return;
      }
      yield utf8.decode(prev, allowMalformed: true);
      return;
    }
    yield emitLine();
  }
}

/// Single-reader, serialized-writer IPC channel for an extension worker process.
///
/// Ensures `stdout` is read sequentially by a single listener while routing
/// nested `jsCall` / `intercept` sub-replies during active `web` actions without
/// interleaving or deadlocking against the outer command loop.
class WorkerIpcChannel {
  WorkerIpcChannel({
    required Stream<String> lines,
    required Future<void> Function(JsonMap message) writeMessage,
    String Function()? diagnosticProvider,
  })  : _writeMessage = writeMessage,
        _diagnosticProvider = diagnosticProvider {
    _sub = lines.listen(
      _onLine,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: false,
    );
  }

  final Future<void> Function(JsonMap message) _writeMessage;
  final String Function()? _diagnosticProvider;
  final _writeLock = Lock();
  final _subLock = Lock();
  final _outerQueue = Queue<JsonMap>();
  Completer<JsonMap>? _outerWaiter;
  Completer<JsonMap>? _pendingSub;
  StreamSubscription<String>? _sub;
  Object? _streamError;
  bool _streamDone = false;
  bool _acceptingSubRequests = false;
  bool _closed = false;

  static bool _isSubReply(JsonMap message) =>
      message.containsKey('jsResult') ||
      message.containsKey('jsError') ||
      message.containsKey('interceptResult');

  String _diag() => _diagnosticProvider?.call() ?? '';

  void _onLine(String raw) {
    if (_closed) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (e) {
      _failAll(StateError('图源运行时返回了无效响应。${_diag()}'));
      return;
    }
    if (decoded is! JsonMap) {
      _failAll(StateError('图源运行时返回了无效响应。${_diag()}'));
      return;
    }
    final pendingSub = _pendingSub;
    if (pendingSub != null && !pendingSub.isCompleted && _isSubReply(decoded)) {
      pendingSub.complete(decoded);
      return;
    }
    final waiter = _outerWaiter;
    if (waiter != null && !waiter.isCompleted) {
      _outerWaiter = null;
      waiter.complete(decoded);
    } else {
      _outerQueue.addLast(decoded);
    }
  }

  void _onError(Object error) {
    if (_closed) return;
    _failAll(error);
  }

  void _onDone() {
    if (_closed) return;
    _streamDone = true;
    _failAll(StateError('图源运行时超时或已退出。${_diag()}'));
  }

  void _failAll(Object error) {
    _streamError ??= error;
    final pendingSub = _pendingSub;
    if (pendingSub != null && !pendingSub.isCompleted) {
      pendingSub.completeError(error);
    }
    final waiter = _outerWaiter;
    if (waiter != null && !waiter.isCompleted) {
      _outerWaiter = null;
      waiter.completeError(error);
    }
  }

  Future<void> write(JsonMap message, {required Duration timeout}) =>
      _writeLock.synchronized(() async {
        if (_closed) {
          throw StateError('图源运行时超时或已退出。${_diag()}');
        }
        await _writeMessage(message).timeout(timeout);
      });

  Future<JsonMap> readNext({required Duration timeout}) async {
    if (_outerQueue.isNotEmpty) {
      return _outerQueue.removeFirst();
    }
    final err = _streamError;
    if (err != null) {
      throw err;
    }
    if (_streamDone || _closed) {
      throw StateError('图源运行时超时或已退出。${_diag()}');
    }
    final waiter = Completer<JsonMap>();
    _outerWaiter = waiter;
    try {
      return await waiter.future.timeout(timeout);
    } finally {
      if (identical(_outerWaiter, waiter)) {
        _outerWaiter = null;
      }
    }
  }

  void beginWebAction() {
    _acceptingSubRequests = true;
  }

  Future<void> endWebAction({Duration drainTimeout = const Duration(seconds: 2)}) async {
    _acceptingSubRequests = false;
    try {
      await _subLock.synchronized(() async {}).timeout(drainTimeout);
    } on TimeoutException {
      final pendingSub = _pendingSub;
      if (pendingSub != null && !pendingSub.isCompleted) {
        pendingSub.completeError(StateError('WebView 子请求等待超时'));
      }
    }
  }

  Future<JsonMap> sendSubRequest(
    JsonMap message, {
    required Duration timeout,
  }) {
    if (!_acceptingSubRequests || _closed || _streamDone || _streamError != null) {
      return Future<JsonMap>.error(StateError('当前没有活动的网页请求'));
    }
    return _subLock.synchronized(() async {
      if (!_acceptingSubRequests || _closed || _streamDone || _streamError != null) {
        throw StateError('当前没有活动的网页请求');
      }
      if (timeout <= Duration.zero) {
        throw StateError('图源运行时超时或已退出。${_diag()}');
      }
      final completer = Completer<JsonMap>();
      _pendingSub = completer;
      try {
        await write(message, timeout: timeout);
        return await completer.future.timeout(timeout);
      } finally {
        if (identical(_pendingSub, completer)) {
          _pendingSub = null;
        }
      }
    });
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _acceptingSubRequests = false;
    _failAll(StateError('图源运行时超时或已退出。${_diag()}'));
    final sub = _sub;
    _sub = null;
    if (sub != null) {
      await sub.cancel().catchError((_) {});
    }
  }
}

/// A private pipe to a process that only hosts extension code. No listening port.
class ExtensionHost {
  ExtensionHost(
    this.home, {
    String? bundle,
    this.requestTimeout = const Duration(seconds: 75),
    this.proxyProvider,
    this.userAgentProvider,
    this.conservativeProvider,
    this.conservativeIntervalMsProvider,
    this.conservativeThrottleImagesProvider,
    this.onDiagnostic,
  }) : bundle = bundle ??
            p.join(
                File(Platform.resolvedExecutable).parent.path, 'plugins-jvm');
  final Directory home;
  final String bundle;
  final Duration requestTimeout;
  final String? Function()? proxyProvider;
  final ({String ua, bool force}) Function()? userAgentProvider;
  final bool Function()? conservativeProvider;
  final int Function()? conservativeIntervalMsProvider;
  final bool Function()? conservativeThrottleImagesProvider;
  final void Function(String line)? onDiagnostic;
  final _lock = Lock();
  final _loaded = <String, List<JsonMap>>{};
  final _sessions = <String>{};
  String profile = '0';
  Process? _worker;
  String? _activeProxy;
  String _activeUa = '';
  bool _activeUaForce = false;
  bool _activeConservative = false;
  int _activeConservativeIntervalMs = 800;
  bool _activeConservativeThrottleImages = false;
  bool _workerExited = false;
  WorkerIpcChannel? _ipc;
  StreamSubscription<String>? _stderrSub;
  String _diagnostic = '';

  static int clampConservativeIntervalMs(int value) => value.clamp(100, 10000);

  bool _effectiveConservative() => conservativeProvider?.call() ?? false;
  int _effectiveConservativeIntervalMs() =>
      clampConservativeIntervalMs(conservativeIntervalMsProvider?.call() ?? 800);
  bool _effectiveConservativeThrottleImages() =>
      conservativeThrottleImagesProvider?.call() ?? false;

  /// Builds JVM launch arguments for the worker process.
  List<String> buildJvmArgs({
    required String? proxy,
    required ({String ua, bool force}) uaConfig,
    required bool conservative,
    required int conservativeIntervalMs,
    required bool conservativeThrottleImages,
  }) {
    final clampedInterval = clampConservativeIntervalMs(conservativeIntervalMs);
    return [
      '-Dfile.encoding=UTF-8',
      '-Dstdout.encoding=UTF-8',
      '-XX:TieredStopAtLevel=1',
      '-Xmx512m',
      '-Dsuwayomi.tachidesk.config.server.rootDir=${home.path}',
      if (proxy != null) '-Dyomihime.proxy=$proxy',
      if (uaConfig.ua.isNotEmpty) '-Dyomihime.ua=${uaConfig.ua}',
      if (uaConfig.ua.isNotEmpty && uaConfig.force) '-Dyomihime.uaForce=true',
      if (conservative) '-Dyomihime.conservative=true',
      '-Dyomihime.conservativeIntervalMs=$clampedInterval',
      '-Dyomihime.conservativeThrottleImages=$conservativeThrottleImages',
      '-cp',
      p.join(bundle, 'lib', '*'),
      'yomihime.WorkerKt',
    ];
  }

  /// Returns the current clamped conservative-mode configuration from providers.
  ({bool enabled, int intervalMs, bool throttleImages})
      effectiveConservativeConfig() => (
            enabled: _effectiveConservative(),
            intervalMs: _effectiveConservativeIntervalMs(),
            throttleImages: _effectiveConservativeThrottleImages(),
          );

  /// Returns `true` when the active worker must be restarted for the desired config.
  bool shouldRestartWorker({
    required String? desiredProxy,
    required ({String ua, bool force}) uaConfig,
    required bool conservative,
    required int conservativeIntervalMs,
    required bool conservativeThrottleImages,
    String? profileId,
    bool? hasActiveWorker,
    String? activeProxy,
    String? activeUa,
    bool? activeUaForce,
    bool? activeConservative,
    int? activeConservativeIntervalMs,
    bool? activeConservativeThrottleImages,
  }) {
    if (!(hasActiveWorker ?? (_worker != null))) return false;
    return _workerExited ||
        (profileId != null && profile != profileId) ||
        (activeProxy ?? _activeProxy) != desiredProxy ||
        (activeUa ?? _activeUa) != uaConfig.ua ||
        (activeUaForce ?? _activeUaForce) != uaConfig.force ||
        (activeConservative ?? _activeConservative) != conservative ||
        (activeConservativeIntervalMs ?? _activeConservativeIntervalMs) !=
            conservativeIntervalMs ||
        (activeConservativeThrottleImages ?? _activeConservativeThrottleImages) !=
            conservativeThrottleImages;
  }

  ({String ua, bool force}) _effectiveUserAgentConfig() {
    final cfg = userAgentProvider?.call();
    if (cfg == null) return (ua: '', force: false);
    final clean = _sanitizeUa(cfg.ua);
    return (ua: clean, force: clean.isNotEmpty && cfg.force);
  }

  static final Object _requestTimeoutKey = Object();

  /// Runs [action] with a per-request worker IPC timeout override.
  static Future<T> withRequestTimeout<T>(
    Duration timeout,
    Future<T> Function() action,
  ) =>
      runZoned(
        action,
        zoneValues: {_requestTimeoutKey: timeout},
      );

  Duration _effectiveTimeout(Duration? explicit) {
    if (explicit != null && explicit > Duration.zero) {
      return explicit;
    }
    return requestTimeout;
  }

  Future<dynamic> _send(JsonMap request,
      {String? profileId, Duration? timeout}) async {
    final desired = sanitizeWebViewProxy(proxyProvider?.call());
    final uaCfg = _effectiveUserAgentConfig();
    final conservative = _effectiveConservative();
    final conservativeIntervalMs = _effectiveConservativeIntervalMs();
    final conservativeThrottleImages = _effectiveConservativeThrottleImages();
    if (shouldRestartWorker(
      desiredProxy: desired,
      uaConfig: uaCfg,
      conservative: conservative,
      conservativeIntervalMs: conservativeIntervalMs,
      conservativeThrottleImages: conservativeThrottleImages,
    )) {
      await _stop();
    }
    if (_worker == null) {
      final java = p.join(bundle, 'jre', 'bin', 'java.exe');
      if (!File(java).existsSync()) {
        throw StateError('未找到随包图源运行时。请使用含 plugins-jvm 的完整安装包。');
      }
      await home.create(recursive: true);
      _diagnostic = '';
      final worker = await Process.start(
          java,
          buildJvmArgs(
            proxy: desired,
            uaConfig: uaCfg,
            conservative: conservative,
            conservativeIntervalMs: conservativeIntervalMs,
            conservativeThrottleImages: conservativeThrottleImages,
          ),
          workingDirectory: home.path,
          mode: ProcessStartMode.normal);
      _worker = worker;
      _activeProxy = desired;
      _activeUa = uaCfg.ua;
      _activeUaForce = uaCfg.force;
      _activeConservative = conservative;
      _activeConservativeIntervalMs = conservativeIntervalMs;
      _activeConservativeThrottleImages = conservativeThrottleImages;
      _workerExited = false;
      unawaited(worker.exitCode.then((_) {
        if (identical(_worker, worker)) _workerExited = true;
      }));
      _stderrSub = _boundedLines(
        worker.stderr,
        maxBytes: _maxStderrLineBytes,
        truncateOnOverflow: true,
      ).listen(
        (s) {
          if (identical(_worker, worker) && s.isNotEmpty) {
            _diagnostic = s.substring(0, s.length.clamp(0, 300));
            try {
              onDiagnostic?.call(s);
            } catch (_) {}
          }
        },
        onError: (_) {},
      );
      _ipc = WorkerIpcChannel(
        lines: _boundedLines(
          worker.stdout,
          maxBytes: _maxStdoutLineBytes,
          truncateOnOverflow: false,
        ),
        writeMessage: (message) async {
          worker.stdin.add(utf8.encode('${jsonEncode(message)}\n'));
          await worker.stdin.flush();
        },
        diagnosticProvider: () => _diagnostic,
      );
    }
    final ipc = _ipc!;
    final activeProfile = profileId ?? profile;
    late JsonMap reply;
    final views = <int, SourceBrowser>{};
    try {
      final effectiveTimeout = _effectiveTimeout(timeout);
      final watch = Stopwatch()..start();
      Duration remainingTimeout() {
        final remaining = effectiveTimeout - watch.elapsed;
        if (remaining <= Duration.zero) {
          throw StateError('图源运行时超时或已退出。$_diagnostic');
        }
        return remaining;
      }

      Duration subRequestTimeout() {
        final remaining = remainingTimeout();
        return remaining < const Duration(seconds: 10)
            ? remaining
            : const Duration(seconds: 10);
      }

      await ipc.write(request, timeout: remainingTimeout());
      while (true) {
        final decoded = await ipc.readNext(timeout: remainingTimeout());
        reply = decoded;
        if (reply['web'] == null) break;
        final src = request['source'];
        if (src == null ||
            reply['source'] != src ||
            int.tryParse(src) == null) {
          throw StateError('网页请求与图源不匹配');
        }
        final viewId = reply['id'];
        final webValue = reply['value'];
        final ua = reply['ua'];
        final rawHeaders = reply['headers'];
        if (viewId is! int ||
            webValue is! String ||
            (ua != null && ua is! String) ||
            (rawHeaders != null && rawHeaders is! Map)) {
          throw StateError('网页请求参数无效');
        }
        final ack = <String, dynamic>{};
        ipc.beginWebAction();
        try {
          final view = views.putIfAbsent(
            viewId,
            () => SourceBrowser(
              p.join(home.path, 'webview', '$src-$activeProfile'),
              proxy: desired,
              onJsCall: (iface, method, args, origin) async {
                final subReply = await ipc.sendSubRequest(
                  {
                    'jsCall': true,
                    'id': viewId,
                    'interface': iface,
                    'method': method,
                    'args': args,
                    'origin': origin,
                  },
                  timeout: subRequestTimeout(),
                );
                if (subReply['jsError'] != null) {
                  throw StateError(subReply['jsError'].toString());
                }
                return subReply['jsResult'];
              },
              onInterceptRequest:
                  (url, method, headers, isForMainFrame) async {
                try {
                  final subReply = await ipc.sendSubRequest(
                    {
                      'intercept': true,
                      'id': viewId,
                      'url': url,
                      'method': method,
                      'headers': headers,
                      'isForMainFrame': isForMainFrame,
                    },
                    timeout: subRequestTimeout(),
                  );
                  final result = subReply['interceptResult'];
                  if (result is JsonMap) return result;
                  if (result is Map) return Map<String, dynamic>.from(result);
                  return null;
                } catch (_) {
                  return null;
                }
              },
            ),
          );
          final replyUa = _sanitizeUa((ua as String?) ?? '');
          final effectiveUa = (uaCfg.force && uaCfg.ua.isNotEmpty)
              ? uaCfg.ua
              : (replyUa.isNotEmpty ? replyUa : uaCfg.ua);
          Future<String> runWebAction() {
            switch (reply['web']) {
              case 'load':
                return view.load(
                    Uri.parse(webValue),
                    effectiveUa,
                    rawHeaders == null
                        ? const <String, String>{}
                        : Map<String, String>.from(rawHeaders as Map));
              case 'eval':
                return view.evaluate(webValue);
              case 'stop':
                return view.stopLoading();
              case 'reload':
                return view.reload();
              case 'loadData':
                final payload = jsonDecode(webValue);
                if (payload is! Map) {
                  throw const FormatException('loadData 参数无效');
                }
                final data = payload['data'];
                if (data is! String) {
                  throw const FormatException('loadData 缺少 data 字段');
                }
                final baseUrl = payload['baseUrl'];
                final mimeType = payload['mimeType'];
                final encoding = payload['encoding'];
                return view.loadData(
                  data,
                  ua: effectiveUa,
                  baseUrl:
                      baseUrl is String && baseUrl.isNotEmpty ? baseUrl : null,
                  mimeType: mimeType is String && mimeType.isNotEmpty
                      ? mimeType
                      : 'text/html',
                  encoding: encoding is String && encoding.isNotEmpty
                      ? encoding
                      : 'utf-8',
                );
              case 'postUrl':
                final payload = jsonDecode(webValue);
                if (payload is! Map) {
                  throw const FormatException('postUrl 参数无效');
                }
                final rawUrl = payload['url'];
                final rawData = payload['data'];
                if (rawUrl is! String || rawUrl.isEmpty) {
                  throw const FormatException('postUrl 缺少 url 字段');
                }
                final postBytes = rawData is String && rawData.isNotEmpty
                    ? base64Decode(rawData)
                    : Uint8List(0);
                return view.postUrl(
                  Uri.parse(rawUrl),
                  postBytes,
                  ua: effectiveUa,
                );
              case 'goBack':
                return view.goBack();
              case 'goForward':
                return view.goForward();
              case 'injectScript':
                return view.injectScript(webValue);
              default:
                throw StateError('不支持的网页请求动作: ${reply['web']}');
            }
          }
          final webAction = reply['web'] as String?;
          ack['result'] =
              await runWebAction().timeout(const Duration(seconds: 22));
          if ((webAction == 'load' ||
                  webAction == 'reload' ||
                  webAction == 'loadData' ||
                  webAction == 'postUrl' ||
                  webAction == 'goBack' ||
                  webAction == 'goForward') &&
              (effectiveTimeout - watch.elapsed) > const Duration(seconds: 3)) {
            try {
              final rawMeta = await view
                  .evaluate(
                    '(() => { let status = null; try { const n = performance.getEntriesByType("navigation")[0]; if (n && typeof n.responseStatus === "number" && n.responseStatus > 0) status = n.responseStatus; } catch (_) {} return { title: typeof document.title === "string" ? document.title : null, status }; })()',
                  )
                  .timeout(const Duration(seconds: 2));
              final meta = jsonDecode(rawMeta);
              if (meta is Map) {
                final title = meta['title'];
                if (title is String && title.isNotEmpty) {
                  ack['title'] = title;
                }
                final status = meta['status'];
                if (status is int && status > 0) {
                  ack['status'] = status;
                } else if (status is num && status.toInt() > 0) {
                  ack['status'] = status.toInt();
                }
              }
            } catch (_) {}
          }
        } catch (e) {
          ack['error'] = e.toString();
        } finally {
          await ipc.endWebAction();
        }
        await ipc.write(ack, timeout: remainingTimeout());
      }
    } catch (_) {
      await _stop();
      rethrow;
    } finally {
      for (final view in views.values) {
        try {
          await view.dispose().timeout(const Duration(seconds: 4));
        } catch (_) {}
      }
    }
    if (reply['error'] != null) throw StateError(reply['error']);
    return reply['data'];
  }

  Future<List<JsonMap>> _load(String path, {Duration? timeout}) async {
    if (_loaded.containsKey(path)) return _loaded[path]!;
    final result =
        await _send({'op': 'load', 'jar': path}, timeout: timeout) as List;
    return _loaded[path] = result.cast<JsonMap>();
  }

  Future<String> ping() => _lock.synchronized(() async {
        if (_worker != null && _workerExited) {
          await _stop();
        }
        return await _send({'op': 'ping'}) as String;
      });

  Future<JsonMap> signature(String path) => _lock.synchronized(() async {
        // Inspect signatures in an isolated worker session and release locks immediately.
        await _stop();
        try {
          final result = await _send({'op': 'signature', 'path': path});
          if (result is! JsonMap) {
            throw const FormatException('插件签名检查返回无效数据');
          }
          return result;
        } finally {
          await _stop();
        }
      });

  Future<JsonMap> readBackup(String path) => _lock.synchronized(() async {
        // Never expose the backup to an extension loaded in a previous session.
        await _stop();
        try {
          return await _send({'op': 'backup', 'path': path}) as JsonMap;
        } finally {
          await _stop();
        }
      });

  Future<List<JsonMap>> readProtoRepo(String path) =>
      _lock.synchronized(() async {
        await _stop();
        try {
          final result = await _send({'op': 'proto_repo', 'path': path});
          if (result is! List) {
            throw const FormatException('插件仓库解析返回无效数据');
          }
          return result.cast<JsonMap>();
        } finally {
          await _stop();
        }
      });

  Future<JsonMap> inspectMeta(String path) => _lock.synchronized(() async {
        await _stop();
        try {
          final result = await _send({'op': 'meta', 'path': path});
          if (result is! JsonMap) {
            throw const FormatException('插件元数据检查返回无效数据');
          }
          return result;
        } finally {
          await _stop();
        }
      });

  Future<int> writeBackup(String path, JsonMap data) =>
      _lock.synchronized(() async {
        // Export in an isolated worker session and release locks immediately.
        await _stop();
        try {
          return await _send({'op': 'export_backup', 'path': path, 'data': data})
              as int;
        } finally {
          await _stop();
        }
      });

  Future<List<JsonMap>> inspect(String jar,
          {String? apk, String? runtime, JsonMap? entry}) =>
      _lock.synchronized(() async {
        await _stop();
        try {
          if (apk != null) {
            await _send({'op': 'convert', 'apk': apk, 'jar': jar});
          }
          if (runtime != null) await _load(runtime);
          return (await _send({
            'op': 'load',
            'jar': jar,
            if (entry != null) ...{'pkg': entry['pkg'], 'code': entry['code']}
          }) as List)
              .cast<JsonMap>();
        } finally {
          await _stop();
        }
      });

  /// Preserves the base [request] signature so test subclasses stay compatible,
  /// while propagating optional per-call timeouts via [withRequestTimeout].
  Future<dynamic> requestWithTimeout(String jar, String id, JsonMap command,
      {String? runtime,
      JsonMap? Function()? session,
      String profileId = '0',
      Duration? timeout}) {
    if (timeout != null && timeout > Duration.zero) {
      return withRequestTimeout(
        timeout,
        () => request(jar, id, command,
            runtime: runtime, session: session, profileId: profileId),
      );
    }
    return request(jar, id, command,
        runtime: runtime, session: session, profileId: profileId);
  }

  /// Aborts the currently running worker process immediately without waiting
  /// on [_lock], allowing hung IPC reads to unwind promptly.
  void abortInFlight() {
    final process = _worker;
    if (process == null) return;
    _workerExited = true;
    unawaited(_terminateProcessTree(process));
  }

  Future<dynamic> request(String jar, String id, JsonMap command,
      {String? runtime,
      JsonMap? Function()? session,
      String profileId = '0'}) {
    final rawTimeout = Zone.current[_requestTimeoutKey];
    final callTimeout =
        rawTimeout is Duration && rawTimeout > Duration.zero ? rawTimeout : null;
    final watch = callTimeout == null ? null : (Stopwatch()..start());
    Duration? remainingTimeout() {
      if (callTimeout == null || watch == null) return null;
      final remaining = callTimeout - watch.elapsed;
      if (remaining <= Duration.zero) {
        throw StateError('图源运行时超时或已退出。$_diagnostic');
      }
      return remaining;
    }

    return _lock.synchronized(() async {
      final desired = sanitizeWebViewProxy(proxyProvider?.call());
      final uaCfg = _effectiveUserAgentConfig();
      final conservative = _effectiveConservative();
      final conservativeIntervalMs = _effectiveConservativeIntervalMs();
      final conservativeThrottleImages = _effectiveConservativeThrottleImages();
      if (shouldRestartWorker(
        desiredProxy: desired,
        uaConfig: uaCfg,
        conservative: conservative,
        conservativeIntervalMs: conservativeIntervalMs,
        conservativeThrottleImages: conservativeThrottleImages,
        profileId: profileId,
      )) {
        await _stop();
      }
      profile = profileId;
      if (runtime != null && runtime != jar) {
        await _load(runtime, timeout: remainingTimeout());
      }
      await _load(jar, timeout: remainingTimeout());
      if (!_sessions.contains(id) && session != null) {
        final state = session();
        if (state != null) {
          await _send({...state, 'op': 'session', 'source': id},
              profileId: profileId, timeout: remainingTimeout());
        }
        _sessions.add(id);
      }
      return _send({...command, 'source': id},
          profileId: profileId, timeout: remainingTimeout());
    });
  }

  Future<void> _stop() async {
    final process = _worker;
    _worker = null;
    _activeProxy = null;
    _activeUa = '';
    _activeUaForce = false;
    _activeConservative = false;
    _activeConservativeIntervalMs = 800;
    _activeConservativeThrottleImages = false;
    _workerExited = false;
    _loaded.clear();
    _sessions.clear();
    final ipc = _ipc;
    _ipc = null;
    final stderrSub = _stderrSub;
    _stderrSub = null;
    try {
      if (process != null) {
        unawaited(process.stdin.close().catchError((_) {}));
        // Windows locks plugin JARs while a class loader still owns them.
        try {
          await process.exitCode.timeout(const Duration(seconds: 3));
        } on TimeoutException {
          await _terminateProcessTree(process);
          try {
            await process.exitCode.timeout(const Duration(seconds: 3));
          } on TimeoutException {
            // Best-effort termination timed out; avoid masking caller errors.
          }
        }
      }
    } finally {
      if (ipc != null) {
        unawaited(ipc.close().catchError((_) {}));
      }
      unawaited(stderrSub?.cancel().catchError((_) {}));
    }
  }

  Future<void> _terminateProcessTree(Process process) async {
    if (Platform.isWindows) {
      try {
        await Process.run(
          'taskkill',
          ['/PID', '${process.pid}', '/T', '/F'],
        ).timeout(const Duration(seconds: 3));
      } catch (_) {
        // Fall through to direct kill below.
      }
    }
    try {
      process.kill(ProcessSignal.sigkill);
    } catch (_) {}
  }

  Future<void> reloadJar(String jar) => _lock.synchronized(() async {
        if (_worker == null || _workerExited) {
          _loaded.remove(jar);
          return;
        }
        try {
          final result = await _send({'op': 'reload', 'jar': jar}) as List;
          _loaded[jar] = result.cast<JsonMap>();
          for (final s in _loaded[jar]!) {
            final sid = s['id']?.toString();
            if (sid != null) _sessions.remove(sid);
          }
        } catch (_) {
          await _stop();
        }
      });

  Future<void> close() => _lock.synchronized(_stop);
}
