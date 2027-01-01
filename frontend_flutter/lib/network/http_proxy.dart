import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show debugPrint;
import '../foundation/app.dart';

class HttpProxyRequest {
  String host;
  int port;

  var sni = <String>[];

  final void Function() stop;

  HttpProxyRequest(this.host, this.port, this.stop);
}

class _HttpProxyHandler {
  static const int _maxHeaderBytes = 16 * 1024;
  static const int _maxPendingBytes = 1024 * 1024;
  static const int _backpressureFlushBytes = 256 * 1024;
  static const Duration _connectTimeout = Duration(seconds: 15);

  final List<int> _headerBytes = <int>[];
  final List<Uint8List> _pendingClientData = <Uint8List>[];
  int _pendingBytes = 0;
  int _clientBytesSinceFlush = 0;
  int _upstreamBytesSinceFlush = 0;
  bool _clientFlushing = false;
  bool _upstreamFlushing = false;
  final int listenPort;
  late Socket client;
  Socket? serverSocket;
  StreamSubscription<Uint8List>? _clientSub;
  StreamSubscription<Uint8List>? _upstreamSub;
  bool _headersParsed = false;
  bool _closed = false;

  _HttpProxyHandler(this.listenPort);

  void handle(Socket c, void Function(HttpProxyRequest request) onRequest) {
    client = c;
    _clientSub = client.listen(
      (Uint8List data) {
        if (_closed) return;
        if (_headersParsed) {
          final upstream = serverSocket;
          if (upstream != null) {
            upstream.add(data);
            _clientBytesSinceFlush += data.length;
            if (!_clientFlushing &&
                _clientBytesSinceFlush >= _backpressureFlushBytes) {
              _clientFlushing = true;
              _clientBytesSinceFlush = 0;
              _clientSub?.pause();
              unawaited(upstream.flush().then((_) {
                _clientFlushing = false;
                if (!_closed) _clientSub?.resume();
              }, onError: (_) {
                _clientFlushing = false;
                close(abort: true);
              }));
            }
          } else {
            _pendingBytes += data.length;
            if (_pendingBytes > _maxPendingBytes) {
              close(abort: true);
              return;
            }
            _pendingClientData.add(data);
          }
          return;
        }
        _headerBytes.addAll(data);
        if (_headerBytes.length > _maxHeaderBytes) {
          _sendErrorAndClose(
              431, 'Request Header Fields Too Large', 'Header too large');
          return;
        }
        final headerEnd = _findHeaderEnd(_headerBytes);
        if (headerEnd == null) {
          return;
        }
        _headersParsed = true;
        final (endIndex, bodyStart) = headerEnd;
        if (bodyStart < _headerBytes.length) {
          final rest = Uint8List.fromList(_headerBytes.sublist(bodyStart));
          _pendingBytes += rest.length;
          _pendingClientData.add(rest);
        }
        final headerText =
            utf8.decode(_headerBytes.sublist(0, endIndex), allowMalformed: true);
        _headerBytes.clear();

        final firstLine = headerText.split(RegExp(r'\r?\n')).first.trim();
        final parts = firstLine.split(RegExp(r'\s+'));
        if (parts.length < 2 || parts[0] != 'CONNECT') {
          _sendErrorAndClose(
              400, 'Bad Request', 'Bad Request: Invalid Request');
          return;
        }
        final parsed = _parseHostPort(parts[1]);
        if (parsed == null) {
          _sendErrorAndClose(
              400, 'Bad Request', 'Bad Request: Invalid Authority');
          return;
        }
        final (host, port) = parsed;
        if (_isSelfLoopback(host, port)) {
          _sendErrorAndClose(
              403, 'Forbidden', 'Forbidden: Self-loopback CONNECT blocked');
          return;
        }
        bool stop = false;
        final request = HttpProxyRequest(host, port, () {
          stop = true;
        });
        onRequest(request);
        if (stop) {
          close();
          return;
        }
        if (_isSelfLoopback(request.host, request.port)) {
          _sendErrorAndClose(
              403, 'Forbidden', 'Forbidden: Self-loopback CONNECT blocked');
          return;
        }
        _clientSub?.pause();
        unawaited(forward(request.host, request.port));
      },
      onDone: close,
      onError: (_) => close(abort: true),
      cancelOnError: true,
    );
  }

  bool _isSelfLoopback(String host, int port) {
    if (port != listenPort) return false;
    var lower = host.trim().toLowerCase();
    if (lower.startsWith('[') && lower.endsWith(']')) {
      lower = lower.substring(1, lower.length - 1);
    }
    lower = lower.replaceAll(RegExp(r'\.+$'), '');
    if (lower == 'localhost' ||
        lower.endsWith('.localhost') ||
        lower == '0.0.0.0' ||
        lower == '::' ||
        lower == '::1' ||
        lower.startsWith('127.')) {
      return true;
    }
    final addr = InternetAddress.tryParse(lower);
    if (addr != null) {
      if (addr.isLoopback) return true;
      final bytes = addr.rawAddress;
      if (addr.type == InternetAddressType.IPv4 &&
          bytes.length == 4 &&
          (bytes[0] == 0 || bytes[0] == 127)) {
        return true;
      }
      if (addr.type == InternetAddressType.IPv6 && bytes.length == 16) {
        if (bytes.every((x) => x == 0)) return true;
        final isV4Mapped = bytes.sublist(0, 10).every((x) => x == 0) &&
            bytes[10] == 0xff &&
            bytes[11] == 0xff;
        if (isV4Mapped && (bytes[12] == 0 || bytes[12] == 127)) {
          return true;
        }
      }
    }
    // Check decimal/hex/octal single-integer IPv4 forms (e.g. 2130706433, 0x7f000001).
    int? numeric;
    if (lower.startsWith('0x') && lower.length > 2) {
      numeric = int.tryParse(lower.substring(2), radix: 16);
    } else if (lower.startsWith('0') && lower.length > 1 && !lower.contains('.')) {
      numeric = int.tryParse(lower.substring(1), radix: 8);
    } else if (RegExp(r'^[0-9]+$').hasMatch(lower)) {
      numeric = int.tryParse(lower, radix: 10);
    }
    if (numeric != null && numeric >= 0 && numeric <= 0xffffffff) {
      final firstOctet = (numeric >> 24) & 0xff;
      if (firstOctet == 0 || firstOctet == 127) return true;
    }
    return false;
  }

  (int, int)? _findHeaderEnd(List<int> buf) {
    for (int i = 0; i < buf.length - 1; i++) {
      if (i <= buf.length - 4 &&
          buf[i] == 13 &&
          buf[i + 1] == 10 &&
          buf[i + 2] == 13 &&
          buf[i + 3] == 10) {
        return (i, i + 4);
      }
      if (buf[i] == 10 && buf[i + 1] == 10) {
        return (i, i + 2);
      }
    }
    return null;
  }

  (String, int)? _parseHostPort(String authority) {
    if (authority.startsWith('[')) {
      final closeBracket = authority.indexOf(']');
      if (closeBracket <= 1) return null;
      final host = authority.substring(1, closeBracket);
      final rest = authority.substring(closeBracket + 1);
      if (!rest.startsWith(':')) return null;
      final port = int.tryParse(rest.substring(1));
      if (port == null || port < 1 || port > 65535) return null;
      return (host, port);
    }
    final lastColon = authority.lastIndexOf(':');
    if (lastColon <= 0 || lastColon == authority.length - 1) return null;
    final host = authority.substring(0, lastColon);
    final port = int.tryParse(authority.substring(lastColon + 1));
    if (port == null || port < 1 || port > 65535) return null;
    return (host, port);
  }

  void _sendErrorAndClose(int status, String reason, String body) {
    try {
      final bodyBytes = utf8.encode(body);
      client.write('HTTP/1.1 $status $reason\r\n'
          'Content-Type: text/plain\r\n'
          'Content-Length: ${bodyBytes.length}\r\n'
          'Connection: close\r\n\r\n'
          '$body');
      unawaited(client.flush().whenComplete(close).catchError((_) => close()));
    } catch (_) {
      close();
    }
  }

  void close({bool abort = false}) {
    if (_closed) return;
    _closed = true;
    try {
      final upstream = serverSocket;
      unawaited(_clientSub?.cancel().catchError((_) {}));
      unawaited(_upstreamSub?.cancel().catchError((_) {}));
      if (abort) {
        client.destroy();
        upstream?.destroy();
      } else {
        unawaited(client.close().catchError((_) {}));
        if (upstream != null) {
          unawaited(upstream.close().catchError((_) {}));
        }
      }
    } catch (_) {
      //
    } finally {
      serverSocket = null;
      _upstreamSub = null;
      _pendingClientData.clear();
      _pendingBytes = 0;
    }
  }

  Future<void> forward(String host, int port) async {
    try {
      final upstream =
          await Socket.connect(host, port, timeout: _connectTimeout);
      if (_closed) {
        upstream.destroy();
        return;
      }
      serverSocket = upstream;
      client.write('HTTP/1.1 200 Connection Established\r\n\r\n');
      await client.flush();
      if (_closed) {
        upstream.destroy();
        return;
      }
      _upstreamSub = upstream.listen(
        (event) {
          if (!_closed) {
            client.add(event);
            _upstreamBytesSinceFlush += event.length;
            if (!_upstreamFlushing &&
                _upstreamBytesSinceFlush >= _backpressureFlushBytes) {
              _upstreamFlushing = true;
              _upstreamBytesSinceFlush = 0;
              _upstreamSub?.pause();
              unawaited(client.flush().then((_) {
                _upstreamFlushing = false;
                if (!_closed) _upstreamSub?.resume();
              }, onError: (_) {
                _upstreamFlushing = false;
                close(abort: true);
              }));
            }
          }
        },
        onDone: close,
        onError: (_) => close(abort: true),
        cancelOnError: true,
      );
      for (final chunk in _pendingClientData) {
        if (!_closed) {
          upstream.add(chunk);
        }
      }
      _pendingClientData.clear();
      _pendingBytes = 0;
      if (!_closed) {
        _clientSub?.resume();
      }
    } catch (_) {
      if (!_closed) {
        _sendErrorAndClose(502, 'Bad Gateway', 'Bad Gateway');
      }
    }
  }
}

typedef RequestHandler = void Function(HttpProxyRequest request);

class HttpProxyServer {
  HttpProxyServer(this.handler, this.port);

  final RequestHandler handler;

  final int port;

  ServerSocket? socket;

  Future<void> run() async {
    await runZonedGuarded(() async {
      socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
      socket?.listen(
          (event) => _HttpProxyHandler(port).handle(event, handler));
    }, (error, stack) async {
      debugPrint(error.toString());
      debugPrint(stack.toString());
    });
  }

  Future<void> close() async {
    try {
      await socket?.close();
    } catch (_) {
      //
    } finally {
      socket = null;
    }
  }

  static Isolate? _server;
  static SendPort? _shutdownPort;
  static Future<void> _startChain = Future<void>.value();

  static Future<void> _stopCurrentServer() async {
    final isolate = _server;
    final shutdownPort = _shutdownPort;
    _server = null;
    _shutdownPort = null;
    if (shutdownPort != null) {
      final ackPort = ReceivePort();
      try {
        shutdownPort.send(ackPort.sendPort);
        await ackPort.first.timeout(const Duration(milliseconds: 500));
      } catch (_) {
        // Fallback to isolate kill below
      } finally {
        ackPort.close();
      }
    }
    isolate?.kill(priority: Isolate.immediate);
  }

  static Future<void> startServer() {
    final next = _startChain.then((_) async {
      await _stopCurrentServer();
      final readyPort = ReceivePort();
      _server = await Isolate.spawn<(String, SendPort)>(
        _proxyIsolateEntry,
        (App.dataPath, readyPort.sendPort),
      );
      try {
        final controlPort =
            await readyPort.first.timeout(const Duration(seconds: 5));
        if (controlPort is SendPort) {
          _shutdownPort = controlPort;
        }
      } catch (_) {
        // Isolate failed to start or send control port
      } finally {
        readyPort.close();
      }
    });
    _startChain = next.catchError((_) {});
    return next;
  }

  static void _proxyIsolateEntry((String, SendPort) args) async {
    final (dataPath, mainSendPort) = args;
    final controlPort = ReceivePort();
    mainSendPort.send(controlPort.sendPort);

    final rulePath = "$dataPath/rule.json";
    DateTime? cachedModified;
    Map<String, dynamic>? cachedRule;

    Map<String, dynamic>? loadRule() {
      try {
        final file = File(rulePath);
        if (!file.existsSync()) {
          cachedModified = null;
          cachedRule = null;
          return null;
        }
        final modified = file.lastModifiedSync();
        if (cachedModified == modified && cachedRule != null) {
          return cachedRule;
        }
        final decoded = const JsonDecoder().convert(file.readAsStringSync());
        if (decoded is Map<String, dynamic>) {
          cachedModified = modified;
          cachedRule = decoded;
          return decoded;
        }
        return null;
      } catch (_) {
        return cachedRule;
      }
    }

    final initialJson = loadRule();
    final rawPort = initialJson?["port"];
    final parsedPort = rawPort is int
        ? rawPort
        : (rawPort is String ? int.tryParse(rawPort) : null);
    final port = (parsedPort != null && parsedPort >= 1 && parsedPort <= 65535)
        ? parsedPort
        : 7891;

    final server = HttpProxyServer((request) {
      final json = loadRule();
      final ruleMap = json?["rule"];
      if (ruleMap is Map && ruleMap[request.host] is String) {
        request.host = ruleMap[request.host] as String;
      }
    }, port);
    await server.run();

    controlPort.listen((message) async {
      await server.close();
      controlPort.close();
      if (message is SendPort) {
        message.send(true);
      }
    });
  }

  static void reload() {
    unawaited(startServer());
  }

  static void createConfigFile(){
    var file = File("${App.dataPath}/rule.json");
    if(!file.existsSync()){
      var rule = {
    "port": 7891,
    "rule": {
        "picaapi.picacomic.com": "104.20.42.9",
        "img.picacomic.com": "104.20.42.9",
        "storage1.picacomic.com": "104.20.42.9",
        "storage-b.picacomic.com": "104.20.42.9",
        "e-hentai.org": "172.67.2.238",
        "exhentai.org": "178.175.129.251",
        "s.exhentai.org": "89.39.106.43",
        "api.e-hentai.org": "5.79.104.110",
        "forums.e-hentai.org": "94.100.18.243",
        "ehgt.org": "89.39.106.43",
        "www.wnacg.com": "104.26.12.109",
        "nhentai.net": "104.26.4.188",
        "i1.nhentai.net": "77.247.178.1",
        "i2.nhentai.net": "77.247.178.1",
        "i3.nhentai.net": "77.247.178.1",
        "i4.nhentai.net": "77.247.178.1",
        "i9.nhentai.net": "77.247.178.1",
        "t1.nhentai.net": "77.247.178.1",
        "t2.nhentai.net": "77.247.178.1",
        "t3.nhentai.net": "77.247.178.1",
        "t4.nhentai.net": "77.247.178.1",
        "t9.nhentai.net": "77.247.178.1",
        "t4.qy0.ru": "104.20.44.182",
        "hitomi.la": "198.251.80.166",
        "ltn.gold-usergeneratedcontent.net": "216.230.225.130",
        "atn.gold-usergeneratedcontent.net": "216.230.225.130",
        "btn.gold-usergeneratedcontent.net": "66.187.78.242",
        "tn.gold-usergeneratedcontent.net":  "66.187.18.242",
        "w1.gold-usergeneratedcontent.net": "a1.gold-usergeneratedcontent.net",
        "w2.gold-usergeneratedcontent.net": "a2.gold-usergeneratedcontent.net"
    },
    "sni": [
        "e-hentai.org",
        "exhentai.org",
        "s.exhentai.org",
        "api.e-hentai.org",
        "forums.e-hentai.org",
        "ehgt.org"
    ]
      };
      var spaces = ' ' * 4;
      var encoder = JsonEncoder.withIndent(spaces);
      file.writeAsStringSync(encoder.convert(rule));
    }
  }
}