import 'dart:typed_data';
import 'package:pica_comic/base.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/network/app_dio.dart';

class _RedirectAdapter extends AppHttpAdapter {
  _RedirectAdapter() : super(false);

  @override
  bool changeHost(RequestOptions options) => true;
}

class _MemoryTransport implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? body,
      Future<void>? cancelFuture) async {
    requests.add(options);
    if (requests.length > 2) return ResponseBody.fromString('', 200);
    return ResponseBody.fromString('', 302, headers: {
      'location': [requests.length == 1 ? '/same' : 'https://other.example/']
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  tearDown(() {
    LogManager.clear();
    LogManager.syncVerboseNetwork(false);
  });

  test('redirects retain credentials only for the original origin', () async {
    final old = appdata.settings[58];
    addTearDown(() => appdata.settings[58] = old);
    appdata.settings[58] = '1';
    final transport = _MemoryTransport();
    final adapter = _RedirectAdapter()..adapter = transport;
    final request = RequestOptions(path: 'https://example.org/start', headers: {
      'Authorization': 'private',
      'Proxy-Authorization': 'private',
      'CoOkIe': 'private',
      'X-API-KEY': 'private',
      'X-Auth-Token': 'private',
      'Referer': 'private',
      'Accept': 'image/png',
    });
    await adapter.fetchOnce(request, null, null);
    expect(transport.requests, hasLength(3));
    expect(transport.requests[1].headers.values.where((v) => v == 'private'),
        hasLength(6));
    expect(transport.requests.last.headers.values, isNot(contains('private')));
    expect(transport.requests.last.headers['Accept'], 'image/png');
    expect(request.headers['Authorization'], 'private');
  });

  test('log exports and old sessions apply the same privacy rules', () {
    const content = 'Authorization: Bearer privateToken\n'
        'Cookie: id=privateCookie\n'
        'https://user:privatePassword@example.org/path?key=privateKey#privateFragment';
    Log.info('client\nrequest', content);
    final previous =
        LogManager.parse('info network 2026-01-01 00:00:00.000 \n$content\n\n');
    expect(previous, hasLength(1));
    for (final logs in [Log.logs, previous]) {
      expect(Log.exportText(logs), isNot(contains('private')));
      expect(logs.single.content, contains('example.org'));
      expect(logs.single.title, isNot(contains('\n')));
    }
  });

  test('verbose Dio diagnostics omit header values, payloads and URL paths',
      () {
    LogManager.syncVerboseNetwork(true);
    final request = RequestOptions(
      path: 'https://example.org/privatePath?key=privateQuery',
      headers: {'X-Api-Key': 'privateKey'},
    );
    final response = Response<String>(
      requestOptions: request,
      statusCode: 200,
      data: 'privateBody',
      headers: Headers.fromMap({
        'Other': ['privateHeader']
      }),
    );
    MyLogInterceptor().onResponse(response, ResponseInterceptorHandler());
    expect(response.data, 'privateBody');
    expect(Log.logs.single.content, 'Response GET example.org 200');
  });
}
