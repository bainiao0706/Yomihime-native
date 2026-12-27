import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/foundation/follow_updates.dart';
import 'package:pica_comic/foundation/local_favorites.dart';
import 'package:pica_comic/network/cloudflare.dart';
import 'package:pica_comic/network/cookie_jar.dart';
import 'package:pica_comic/network/jm_network/jm_models.dart' show JmComicInfo;
import 'package:pica_comic/network/nhentai_network/nhentai_main_network.dart';
import 'package:pica_comic/network/res.dart';
import 'package:pica_comic/pages/reader/comic_reading_page.dart';

class _Cookies extends Fake implements SingleInstanceCookieJar {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    App.dataPath =
        Directory.systemTemp.createTempSync('yomihime-comments-').path;
  });

  test('series conversion accepts missing and partially invalid entries', () {
    expect(JmComicInfo.jsonMapToSeries(null), isEmpty);
    expect(JmComicInfo.jsonMapToSeries({'2': 9, 'bad': 'ignore', '1': null}),
        {2: '9', 1: ''});
  });

  test('blank saved user agent falls back to the global user agent', () async {
    final original = appdata.implicitData[3];
    final dio = Dio();
    addTearDown(() {
      appdata.implicitData[3] = original;
      dio.close();
    });
    dio.interceptors.add(CloudflareInterceptor());
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      handler.resolve(Response<String>(
          requestOptions: options,
          data: options.headers['user-agent'],
          statusCode: 200));
    }));
    for (final agent in ['  ', 'sample-agent']) {
      appdata.implicitData[3] = agent;
      final result = await dio.get<String>('https://example.invalid',
          options: Options(headers: {'cookie': 'cf_clearance=fixture'}));
      expect(result.data, agent.trim().isEmpty ? effectiveWebUA : agent);
    }
  });

  testWidgets('late comment failure after leaving the reader is harmless',
      (tester) async {
    final response = Completer<Res<List<Comment>>>();
    var calls = 0;
    final source = ComicSource.named(
      name: 'fixture',
      key: 'reader-fixture',
      filePath: '',
      chapterCommentsLoader: (id, ep, page, reply) {
        calls++;
        return response.future;
      },
    );
    Widget reader() => MaterialApp(
        home: ChapterCommentsPage(
            comicId: '1',
            epId: '2',
            source: source,
            comicTitle: 'test',
            chapterTitle: 'chapter'));
    await tester.pumpWidget(reader());
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && calls == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pump();
    await tester.pumpWidget(reader());
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(calls, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    response.complete(const Res.error('offline'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('rebuild while paging does not append a page twice',
      (tester) async {
    final next = Completer<Res<List<Comment>>>();
    final pages = <int>[];
    final source = ComicSource.named(
      name: 'fixture',
      key: 'reader-fixture',
      filePath: '',
      chapterCommentsLoader: (id, ep, page, reply) async {
        pages.add(page);
        if (page == 1) return const Res(<Comment>[], subData: 2);
        return next.future;
      },
    );
    Widget reader() => MaterialApp(
        home: ChapterCommentsPage(
            comicId: '1',
            epId: '2',
            source: source,
            comicTitle: 'test',
            chapterTitle: 'chapter'));
    await tester.pumpWidget(reader());
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && pages.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pump();
    await tester.pump();
    await tester.pumpWidget(reader());
    expect(pages, [1, 2]);
    await tester.pumpWidget(const SizedBox.shrink());
    next.complete(const Res(<Comment>[], subData: 2));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  test('source error is reported without reading missing comic data', () async {
    var calls = 0;
    final source = ComicSource.named(
      name: 'fixture',
      key: 'test-source',
      filePath: '',
      loadComicInfo: (id) async {
        calls++;
        return const Res.error('source offline');
      },
    );
    ComicSource.sources.add(source);
    addTearDown(() => ComicSource.sources.remove(source));
    final item = FavoriteItemWithUpdateInfo(
      FavoriteItem(
          target: '42',
          name: 'old',
          coverPath: '',
          author: '',
          type: FavoriteType(source.intKey),
          tags: []),
      'yesterday',
      true,
      null,
    );
    final result = await updateComic(item, 'fixture');
    expect(result.updated, isFalse);
    expect(result.errorMessage, 'source offline');
    expect(calls, 3);
    expect(item.updateTime, 'yesterday');
    expect(item.hasNewUpdate, isTrue);
  });

  group('reader HTTP redirects', () {
    final client = NhentaiNetwork();
    late List<Uri> requests;
    late String? location;
    setUp(() {
      requests = [];
      location = null;
      client.cookieJar = _Cookies();
      client.dio = Dio()
        ..interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options.uri);
            final done =
                options.uri.path == '/book/next' || requests.length > 7;
            handler.resolve(Response<dynamic>(
              requestOptions: options,
              statusCode: done ? 200 : 302,
              data: 'done',
              headers: Headers.fromMap({
                if (location != null) 'location': [location!],
              }),
            ));
          },
        ));
    });
    tearDown(() {
      client.dio.close();
      client.cookieJar = null;
    });
    const url = 'https://example.invalid/book/start?old=1';

    test('preserves relative paths and replaces the query', () async {
      location = 'next?page=2';
      final response = await client.get(url);
      expect(response.data, 'done');
      expect(
          requests.last.toString(), 'https://example.invalid/book/next?page=2');
      expect(requests, hasLength(2));
    });
    for (final target in [null, url, 'https://other.invalid/path']) {
      test('stops before following invalid or unsafe location $target',
          () async {
        location = target;
        expect((await client.get(url)).error, isTrue);
        expect(requests, hasLength(1));
      });
    }
    test('limits the number of distinct hops', () async {
      location = 'deeper/start';
      expect((await client.get(url)).error, isTrue);
      expect(requests.length, lessThanOrEqualTo(6));
    });
  });
}
