import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/foundation/windows_webview.dart';

void main() {
  group('extractHttpOrigin', () {
    test('normalizes http/https origins with effective ports', () {
      expect(
        extractHttpOrigin('https://example.com/a/b?c=1'),
        'https://example.com:443',
      );
      expect(
        extractHttpOrigin('http://EXAMPLE.COM/'),
        'http://example.com:80',
      );
      expect(
        extractHttpOrigin('https://example.com:8443/page'),
        'https://example.com:8443',
      );
      expect(
        extractHttpOrigin('http://[::1]:8080/x'),
        'http://[::1]:8080',
      );
    });

    test('rejects unsafe or non-http origins', () {
      expect(extractHttpOrigin('about:blank'), isNull);
      expect(extractHttpOrigin('file:///C:/foo.html'), isNull);
      expect(extractHttpOrigin('data:text/html,hi'), isNull);
      expect(extractHttpOrigin('javascript:alert(1)'), isNull);
      expect(extractHttpOrigin(''), isNull);
      expect(extractHttpOrigin(null), isNull);
    });
  });

  group('buildWebResourceResponseFromMap', () {
    test('moves charset into contentType and leaves contentEncoding empty', () {
      final resp = buildWebResourceResponseFromMap({
        'mimeType': 'application/javascript',
        'encoding': 'utf-8',
        'statusCode': 200,
        'reasonPhrase': 'OK',
        'headers': {
          'X-Test': 'yes',
          'Content-Type': 'text/plain',
          'Content-Encoding': 'br',
        },
        'dataBase64': base64Encode(utf8.encode('console.log(1);')),
      });
      expect(resp.contentType, 'application/javascript; charset=utf-8');
      expect(resp.contentEncoding, 'br');
      expect(resp.statusCode, 200);
      expect(resp.reasonPhrase, 'OK');
      expect(resp.headers, {'X-Test': 'yes'});
      expect(utf8.decode(resp.data!), 'console.log(1);');
    });

    test('preserves real HTTP content encodings and normalizes invalid status', () {
      final resp = buildWebResourceResponseFromMap({
        'mimeType': 'image/png',
        'encoding': 'gzip',
        'statusCode': 302,
        'reasonPhrase': '',
        'dataBase64': '',
      });
      expect(resp.contentType, 'image/png');
      expect(resp.contentEncoding, 'gzip');
      expect(resp.statusCode, 200);
      expect(resp.reasonPhrase, 'OK');
      expect(resp.data, isEmpty);
    });
  });

  group('WorkerIpcChannel', () {
    test('routes nested jsCall and intercept replies without interleaving', () async {
      final inbound = StreamController<String>();
      final sent = <JsonMap>[];
      late final WorkerIpcChannel ipc;
      ipc = WorkerIpcChannel(
        lines: inbound.stream,
        writeMessage: (msg) async {
          sent.add(msg);
          if (msg['jsCall'] == true) {
            scheduleMicrotask(() {
              inbound.add(jsonEncode({'jsResult': 42}));
            });
          } else if (msg['intercept'] == true) {
            scheduleMicrotask(() {
              final url = msg['url'];
              inbound.add(jsonEncode({
                'interceptResult': url == 'https://example.com/a.js'
                    ? {'mimeType': 'application/javascript', 'dataBase64': ''}
                    : null,
              }));
            });
          }
        },
      );

      inbound.add(jsonEncode({'web': 'load', 'id': 1, 'value': 'https://example.com'}));
      final webReq = await ipc.readNext(timeout: const Duration(seconds: 2));
      expect(webReq['web'], 'load');

      ipc.beginWebAction();
      // Issue overlapping jsCall + two intercepts (including a null intercept result).
      final results = await Future.wait([
        ipc.sendSubRequest(
          {'jsCall': true, 'id': 1, 'interface': 'bridge', 'method': 'add', 'args': [20, 22]},
          timeout: const Duration(seconds: 2),
        ),
        ipc.sendSubRequest(
          {'intercept': true, 'id': 1, 'url': 'https://example.com/a.js', 'method': 'GET'},
          timeout: const Duration(seconds: 2),
        ),
        ipc.sendSubRequest(
          {'intercept': true, 'id': 1, 'url': 'https://example.com/b.png', 'method': 'GET'},
          timeout: const Duration(seconds: 2),
        ),
      ]);
      expect(results[0]['jsResult'], 42);
      expect(results[1]['interceptResult'], isA<Map<String, dynamic>>());
      expect(results[2].containsKey('interceptResult'), isTrue);
      expect(results[2]['interceptResult'], isNull);

      await ipc.endWebAction();
      await ipc.write({'result': 'https://example.com'}, timeout: const Duration(seconds: 2));

      // Late sub-request after endWebAction must fail immediately.
      expect(
        () => ipc.sendSubRequest({'jsCall': true}, timeout: const Duration(seconds: 1)),
        throwsA(isA<StateError>()),
      );

      // Final outer message still arrives cleanly.
      inbound.add(jsonEncode({'data': 'done'}));
      final finalReply = await ipc.readNext(timeout: const Duration(seconds: 2));
      expect(finalReply['data'], 'done');

      expect(sent.length, 4);
      await ipc.close();
      await inbound.close();
    });

    test('fails pending sub-request immediately when worker stream closes', () async {
      final inbound = StreamController<String>();
      final ipc = WorkerIpcChannel(
        lines: inbound.stream,
        writeMessage: (_) async {},
      );
      ipc.beginWebAction();
      final future = ipc.sendSubRequest(
        {'jsCall': true},
        timeout: const Duration(seconds: 5),
      );
      await inbound.close();
      await expectLater(future, throwsA(isA<StateError>()));
      await ipc.close();
    });
  });

  group('ExtensionHost A04 conservative settings wiring', () {
    test('defaults, clamping, JVM flags, and restart detection', () {
      var conservative = true;
      var intervalMs = 1200;
      var throttleImages = true;
      final host = ExtensionHost(
        Directory.systemTemp,
        bundle: 'C:\\fake-bundle',
        conservativeProvider: () => conservative,
        conservativeIntervalMsProvider: () => intervalMs,
        conservativeThrottleImagesProvider: () => throttleImages,
      );

      expect(ExtensionHost.clampConservativeIntervalMs(0), 100);
      expect(ExtensionHost.clampConservativeIntervalMs(-50), 100);
      expect(ExtensionHost.clampConservativeIntervalMs(800), 800);
      expect(ExtensionHost.clampConservativeIntervalMs(50000), 10000);

      final defaultHost = ExtensionHost(Directory.systemTemp, bundle: 'C:\\fake');
      expect(defaultHost.effectiveConservativeConfig(), (
        enabled: false,
        intervalMs: 800,
        throttleImages: false,
      ));

      expect(host.effectiveConservativeConfig(), (
        enabled: true,
        intervalMs: 1200,
        throttleImages: true,
      ));

      final args = host.buildJvmArgs(
        proxy: null,
        uaConfig: (ua: '', force: false),
        conservative: true,
        conservativeIntervalMs: 50,
        conservativeThrottleImages: true,
      );
      expect(args, contains('-Dyomihime.conservative=true'));
      expect(args, contains('-Dyomihime.conservativeIntervalMs=100'));
      expect(args, contains('-Dyomihime.conservativeThrottleImages=true'));

      final argsHigh = host.buildJvmArgs(
        proxy: null,
        uaConfig: (ua: '', force: false),
        conservative: false,
        conservativeIntervalMs: 99999,
        conservativeThrottleImages: false,
      );
      expect(argsHigh, isNot(contains('-Dyomihime.conservative=true')));
      expect(argsHigh, contains('-Dyomihime.conservativeIntervalMs=10000'));
      expect(argsHigh, contains('-Dyomihime.conservativeThrottleImages=false'));

      // Restart detection when no changes.
      expect(
        host.shouldRestartWorker(
          desiredProxy: null,
          uaConfig: (ua: '', force: false),
          conservative: true,
          conservativeIntervalMs: 1200,
          conservativeThrottleImages: true,
          hasActiveWorker: true,
          activeProxy: null,
          activeUa: '',
          activeUaForce: false,
          activeConservative: true,
          activeConservativeIntervalMs: 1200,
          activeConservativeThrottleImages: true,
        ),
        isFalse,
      );

      // Restart detection when interval changes.
      expect(
        host.shouldRestartWorker(
          desiredProxy: null,
          uaConfig: (ua: '', force: false),
          conservative: true,
          conservativeIntervalMs: 600,
          conservativeThrottleImages: true,
          hasActiveWorker: true,
          activeProxy: null,
          activeUa: '',
          activeUaForce: false,
          activeConservative: true,
          activeConservativeIntervalMs: 1200,
          activeConservativeThrottleImages: true,
        ),
        isTrue,
      );

      // Restart detection when image throttling changes.
      expect(
        host.shouldRestartWorker(
          desiredProxy: null,
          uaConfig: (ua: '', force: false),
          conservative: true,
          conservativeIntervalMs: 1200,
          conservativeThrottleImages: false,
          hasActiveWorker: true,
          activeProxy: null,
          activeUa: '',
          activeUaForce: false,
          activeConservative: true,
          activeConservativeIntervalMs: 1200,
          activeConservativeThrottleImages: true,
        ),
        isTrue,
      );

      conservative = false;
      intervalMs = 500;
      throttleImages = false;
      expect(host.effectiveConservativeConfig(), (
        enabled: false,
        intervalMs: 500,
        throttleImages: false,
      ));
    });
  });
}
