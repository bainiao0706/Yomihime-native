import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/embedded/bookshelf.dart';
import 'package:pica_comic/embedded/classic_detail_page.dart';
import 'package:pica_comic/embedded/classic_more_pages.dart';
import 'package:pica_comic/embedded/extension_host.dart' show JsonMap;
import 'package:pica_comic/embedded/library.dart';

class _BusyDownloadLibrary extends Library {
  _BusyDownloadLibrary(super.home);

  final gate = Completer<void>();

  @override
  int get chapterWorkerLimit => 12;

  @override
  Future<void> download(JsonMap book, JsonMap ch) => gate.future;
}

class _FakeRecLibrary extends Library {
  _FakeRecLibrary(
    super.home, {
    required this.fakeSources,
    required this.resultsBySource,
  });

  final List<JsonMap> fakeSources;
  final Map<String, ({List<JsonMap> items, String? error})> resultsBySource;

  @override
  List<JsonMap> get sources => fakeSources;

  @override
  Stream<({JsonMap source, List<JsonMap> items, String? error, int index})>
      globalSearchStream(
    String query, {
    List<String>? sourceIds,
    bool includeHidden = false,
    Duration perSourceTimeout = const Duration(seconds: 20),
    bool Function()? isCancelled,
  }) async* {
    final targets = sourceIds == null
        ? fakeSources
        : fakeSources.where((s) => sourceIds.contains(s['id'])).toList();
    for (var i = 0; i < targets.length; i++) {
      final src = targets[i];
      final res = resultsBySource[src['id'] as String] ??
          (items: const <JsonMap>[], error: null);
      yield (source: src, items: res.items, error: res.error, index: i);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final prevOverrides = HttpOverrides.current;

  setUpAll(() {
    HttpOverrides.global = null;
  });

  tearDownAll(() {
    HttpOverrides.global = prevOverrides;
  });

  late Directory dir;
  late Library lib;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('embedded_module4_ui_');
    lib = Library(dir);
  });

  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  });

  Future<void> pumpAtSize(
    WidgetTester tester,
    Size size,
    Widget child, {
    bool settle = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: child));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('batch download leaves detail and queue controls interactive',
      (tester) async {
    final busy = _BusyDownloadLibrary(dir.createTempSync('busy'));
    addTearDown(busy.dispose);
    busy.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': 'Batch',
          'url': '/batch',
          'cover': '',
          'labels': <String>[],
          'chapters': List.generate(102, (i) => {
                'name': 'Chapter $i',
                'url': '/batch/$i',
                'ordinal': i,
                'added': i + 1,
                'page': 1,
                'total': 1,
                'visited': 0,
                'finished': 0,
                'bookmark': 0,
                'marked': 0,
              }),
        }
      ],
    });
    final id = busy.books.first['id'] as int;
    await pumpAtSize(tester, const Size(1280, 900), EmbeddedMangaDetailPage(
      library: busy,
      bookId: id,
      onReadChapter: (_, __) async {},
      onNotice: (_) {},
    ));
    await tester.tap(find.byTooltip('批量下载章节'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载全部未下载 (102)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(busy.downloadQueue, hasLength(102));
    expect(find.byType(ListTile, skipOffstage: false).evaluate().length,
        lessThan(30));
    await tester.tap(find.byTooltip('下载队列 · 下载中 12 · 等待 90 · 失败 0'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('暂停全部下载'));
    await tester.pump();
    expect(busy.downloadsPaused, isTrue);
    expect(busy.downloadQueue.where((t) => t.status == 'paused'), hasLength(90));
    busy.gate.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('large download queue builds visible tasks on demand', (tester) async {
    lib.pauseDownloads();
    final book = <String, dynamic>{'source': '10', 'id': 1, 'title': 'Batch'};
    final chapters = List.generate(102, (i) => <String, dynamic>{
      'id': i + 1,
      'name': 'Chapter ${i + 1}',
    });
    expect(lib.enqueueChapters(book, chapters), 102);
    await pumpAtSize(tester, const Size(1000, 720),
        EmbeddedDownloadQueuePage(library: lib));
    expect(find.byType(ListTile, skipOffstage: false).evaluate().length,
        inInclusiveRange(1, 20));
    await tester.enterText(find.byType(TextField), 'Chapter 102');
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  void seedCalendarBooks(Library target) {
    final now = DateTime.now();
    // Overdue book: 2 chapters 5 days apart, latest 10 days ago -> overdue by 5 days
    final overdueLatest =
        now.subtract(const Duration(days: 10)).microsecondsSinceEpoch;
    final overduePrev =
        now.subtract(const Duration(days: 15)).microsecondsSinceEpoch;
    // Upcoming book: 2 chapters 7 days apart, latest 2 days ago -> due in 5 days
    final upcomingLatest =
        now.subtract(const Duration(days: 2)).microsecondsSinceEpoch;
    final upcomingPrev =
        now.subtract(const Duration(days: 9)).microsecondsSinceEpoch;
    // Insufficient sample book: only 1 chapter
    final singleAdded =
        now.subtract(const Duration(days: 3)).microsecondsSinceEpoch;

    target.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': 'Overdue Comic',
          'url': '/overdue',
          'cover': '',
          'labels': <String>[],
          'chapters': [
            {
              'name': 'Ch 1',
              'url': '/overdue/1',
              'ordinal': 0,
              'added': overduePrev,
              'page': 1,
              'total': 1,
              'visited': 0,
              'finished': 0,
              'bookmark': 0,
              'marked': 0,
            },
            {
              'name': 'Ch 2',
              'url': '/overdue/2',
              'ordinal': 1,
              'added': overdueLatest,
              'page': 1,
              'total': 1,
              'visited': 0,
              'finished': 0,
              'bookmark': 0,
              'marked': 0,
            },
          ],
        },
        {
          'source': '42',
          'title': 'Upcoming Comic',
          'url': '/upcoming',
          'cover': '',
          'labels': <String>[],
          'chapters': [
            {
              'name': 'Ch 1',
              'url': '/upcoming/1',
              'ordinal': 0,
              'added': upcomingPrev,
              'page': 1,
              'total': 1,
              'visited': 0,
              'finished': 0,
              'bookmark': 0,
              'marked': 0,
            },
            {
              'name': 'Ch 2',
              'url': '/upcoming/2',
              'ordinal': 1,
              'added': upcomingLatest,
              'page': 1,
              'total': 1,
              'visited': 0,
              'finished': 0,
              'bookmark': 0,
              'marked': 0,
            },
          ],
        },
        {
          'source': '42',
          'title': 'Single Chapter Comic',
          'url': '/single',
          'cover': '',
          'labels': <String>[],
          'chapters': [
            {
              'name': 'Ch 1',
              'url': '/single/1',
              'ordinal': 0,
              'added': singleAdded,
              'page': 1,
              'total': 1,
              'visited': 0,
              'finished': 0,
              'bookmark': 0,
              'marked': 0,
            },
          ],
        },
      ],
    });
    for (final row in target.rows('SELECT id, url, added FROM chapters')) {
      target.db.execute(
        'INSERT OR REPLACE INTO chapter_meta(chapter, uploaded) VALUES(?, ?)',
        [row['id'], row['added']],
      );
    }
  }

  for (final size in const [Size(800, 600), Size(1280, 800)]) {
    testWidgets(
      'A10/B10/B15 UpdateCalendar renders help, month switch, groups at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        seedCalendarBooks(lib);
        await pumpAtSize(
          tester,
          size,
          EmbeddedUpdateCalendarPage(
            library: lib,
            onOpenBook: (_) async {},
            onUpdate: () async {},
          ),
        );

        expect(find.text('已逾期'), findsOneWidget);
        expect(find.text('样本不足'), findsOneWidget);
        expect(find.text('今天'), findsOneWidget);

        // Open A10 help dialog and verify median explanation.
        await tester.tap(find.byTooltip('如何估算更新日期？'));
        await tester.pumpAndSettle();
        expect(find.text('如何估算更新日期？'), findsOneWidget);
        expect(find.textContaining('中位数'), findsOneWidget);
        await tester.tap(find.text('知道了'));
        await tester.pumpAndSettle();

        // Month switcher navigation works without overflow.
        await tester.tap(find.byTooltip('下个月'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('今天'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'B15 SyncBackupPage renders cleanly with weekly intervals at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        lib.setOption('interval.backup', '168');
        lib.setOption('interval.dav', '168');
        await pumpAtSize(
          tester,
          size,
          EmbeddedSyncBackupPage(library: lib),
        );
        await tester.scrollUntilVisible(
          find.textContaining('每周（168 小时）'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.textContaining('每周（168 小时）'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('B11 Recommendations distinguishes noAvailableSources, partialFailure, allFailed, and empty',
      (tester) async {
    final seed = <String, dynamic>{
      'id': 1,
      'source': 'src_seed',
      'url': '/seed',
      'title': 'Seed Manga',
      'favorite': 1,
    };

    // 1) No available sources
    final noSrcDir = Directory.systemTemp.createTempSync('rec_nosrc_');
    final noSrcLib = _FakeRecLibrary(
      noSrcDir,
      fakeSources: const [],
      resultsBySource: const {},
    );
    addTearDown(() async {
      await noSrcLib.host.close();
      noSrcLib.dispose();
      if (noSrcDir.existsSync()) await noSrcDir.delete(recursive: true);
    });
    await pumpAtSize(
      tester,
      const Size(1280, 800),
      EmbeddedRecommendationsPage(
        key: const ValueKey('rec-nosrc'),
        library: noSrcLib,
        seedBook: seed,
        onOpenBook: (_) async {},
      ),
    );
    await tester.tap(find.byTooltip('推荐来源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跨源搜索'));
    await tester.pumpAndSettle();
    expect(find.text('无可用图源'), findsOneWidget);

    // 2) Partial failure preserves succeeded results and shows retry button
    final partialDir = Directory.systemTemp.createTempSync('rec_part_');
    final partialLib = _FakeRecLibrary(
      partialDir,
      fakeSources: const [
        {'id': 's1', 'name': 'GoodSource', 'lang': 'zh'},
        {'id': 's2', 'name': 'BadSource', 'lang': 'zh'},
      ],
      resultsBySource: const {
        's1': (
          items: [
            {'title': 'Seed Manga Match', 'url': '/match1', 'cover': ''},
          ],
          error: null,
        ),
        's2': (items: [], error: 'HTTP 503'),
      },
    );
    addTearDown(() async {
      await partialLib.host.close();
      partialLib.dispose();
      if (partialDir.existsSync()) await partialDir.delete(recursive: true);
    });
    await pumpAtSize(
      tester,
      const Size(800, 600),
      EmbeddedRecommendationsPage(
        key: const ValueKey('rec-partial'),
        library: partialLib,
        seedBook: seed,
        onOpenBook: (_) async {},
      ),
    );
    await tester.tap(find.byTooltip('推荐来源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跨源搜索'));
    await tester.pumpAndSettle();
    expect(find.textContaining('部分图源查询失败（1/2）'), findsOneWidget);
    expect(find.text('重试失败图源'), findsOneWidget);
    expect(find.text('Seed Manga Match'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 2b) Partial failure with 0 items from succeeding source still shows retry
    final partialEmptyDir =
        Directory.systemTemp.createTempSync('rec_partempty_');
    final partialEmptyLib = _FakeRecLibrary(
      partialEmptyDir,
      fakeSources: const [
        {'id': 's1', 'name': 'EmptyGood', 'lang': 'zh'},
        {'id': 's2', 'name': 'BadSource', 'lang': 'zh'},
      ],
      resultsBySource: const {
        's1': (items: [], error: null),
        's2': (items: [], error: 'HTTP 502'),
      },
    );
    addTearDown(() async {
      await partialEmptyLib.host.close();
      partialEmptyLib.dispose();
      if (partialEmptyDir.existsSync()) {
        await partialEmptyDir.delete(recursive: true);
      }
    });
    await pumpAtSize(
      tester,
      const Size(1280, 800),
      EmbeddedRecommendationsPage(
        key: const ValueKey('rec-partial-empty'),
        library: partialEmptyLib,
        seedBook: seed,
        onOpenBook: (_) async {},
      ),
    );
    await tester.tap(find.byTooltip('推荐来源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跨源搜索'));
    await tester.pumpAndSettle();
    expect(find.textContaining('部分图源查询失败（1/2）'), findsOneWidget);
    expect(find.text('重试失败图源'), findsOneWidget);

    // 3) All failed shows error state & retry button
    final allFailDir = Directory.systemTemp.createTempSync('rec_allfail_');
    final allFailLib = _FakeRecLibrary(
      allFailDir,
      fakeSources: const [
        {'id': 's1', 'name': 'FailA', 'lang': 'zh'},
      ],
      resultsBySource: const {
        's1': (items: [], error: 'timeout'),
      },
    );
    addTearDown(() async {
      await allFailLib.host.close();
      allFailLib.dispose();
      if (allFailDir.existsSync()) await allFailDir.delete(recursive: true);
    });
    await pumpAtSize(
      tester,
      const Size(1280, 800),
      EmbeddedRecommendationsPage(
        key: const ValueKey('rec-allfail'),
        library: allFailLib,
        seedBook: seed,
        onOpenBook: (_) async {},
      ),
    );
    await tester.tap(find.byTooltip('推荐来源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跨源搜索'));
    await tester.pumpAndSettle();
    expect(find.text('全部图源查询失败'), findsOneWidget);
    expect(find.text('重试全部'), findsOneWidget);

    // 4) Truly empty (all succeed with 0 items)
    final emptyDir = Directory.systemTemp.createTempSync('rec_empty_');
    final emptyLib = _FakeRecLibrary(
      emptyDir,
      fakeSources: const [
        {'id': 's1', 'name': 'QuietSource', 'lang': 'zh'},
      ],
      resultsBySource: const {
        's1': (items: [], error: null),
      },
    );
    addTearDown(() async {
      await emptyLib.host.close();
      emptyLib.dispose();
      if (emptyDir.existsSync()) await emptyDir.delete(recursive: true);
    });
    await pumpAtSize(
      tester,
      const Size(1280, 800),
      EmbeddedRecommendationsPage(
        key: const ValueKey('rec-empty'),
        library: emptyLib,
        seedBook: seed,
        onOpenBook: (_) async {},
      ),
    );
    await tester.tap(find.byTooltip('推荐来源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跨源搜索'));
    await tester.pumpAndSettle();
    expect(find.text('暂无推荐结果'), findsOneWidget);
  });

  test('B14 checkAllRepoUpdates checks without downloading or installing plugins',
      () async {
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    var apkDownloads = 0;
    srv.listen((req) async {
      if (req.uri.path.endsWith('/index.min.json')) {
        req.response.write(jsonEncode([
          {
            'name': 'Demo',
            'pkg': 'eu.kanade.tachiyomi.extension.zh.demo',
            'apk': 'demo.apk',
            'lang': 'zh',
            'code': 2,
            'version': '1.2',
            'sources': [
              {'id': '123', 'name': 'Demo', 'lang': 'zh'}
            ]
          }
        ]));
      } else {
        apkDownloads++;
        req.response.statusCode = 404;
      }
      await req.response.close();
    });

    lib.addRepo('http://127.0.0.1:${srv.port}/index.min.json');
    final check = await lib.checkAllRepoUpdates();
    expect(check.checked, 1);
    expect(check.errors, isEmpty);
    expect(apkDownloads, 0);
  }, skip: !Platform.isWindows);

  for (final size in const [Size(800, 600), Size(1280, 800)]) {
    testWidgets(
      'B15 5 main tabs render cleanly (empty & populated), Ctrl+K and right-click menu at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        // Empty library: verify all 5 tabs render without overflow or errors.
        for (var tab = 0; tab < 5; tab++) {
          await pumpAtSize(
            tester,
            size,
            Bookshelf(
              key: ValueKey('b15-empty-tab-$tab-${size.width}'),
              tab: tab,
              library: lib,
            ),
          );
          expect(tester.takeException(), isNull,
              reason: 'Empty tab $tab threw/overflowed at $size');
        }

        // Seed populated library with source, chapters, history, download queue, and update errors.
        seedCalendarBooks(lib);
        final book = lib.books.first;
        final bookId = book['id'] as int;
        final ch = lib.chapters(bookId).first;
        lib.progress(ch['id'] as int, 1, 1, finished: true);
        lib.recordUpdateError(book['title'].toString(), 'HTTP 503',
            bookId: bookId);
        lib.pauseDownloads();
        lib.enqueueDownload(book, ch);

        for (var tab = 0; tab < 5; tab++) {
          await pumpAtSize(
            tester,
            size,
            Bookshelf(
              key: ValueKey('b15-full-tab-$tab-${size.width}'),
              tab: tab,
              library: lib,
            ),
          );
          expect(tester.takeException(), isNull,
              reason: 'Populated tab $tab threw/overflowed at $size');
        }

        // On tab 0 (bookshelf): test Ctrl+K quick switcher focus & Escape dismiss.
        await pumpAtSize(
          tester,
          size,
          Bookshelf(
            key: ValueKey('b15-ctrlk-${size.width}'),
            tab: 0,
            library: lib,
          ),
        );
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
        expect(tester.takeException(), isNull);

        // Right-click context menu on a bookshelf card opens and dismisses cleanly.
        final cardFinder = find.text(book['title'].toString()).first;
        await tester.ensureVisible(cardFinder);
        await tester.pumpAndSettle();
        final center = tester.getCenter(cardFinder);
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.addPointer(location: center);
        await gesture.down(center);
        await gesture.up();
        await tester.pumpAndSettle();
        await gesture.removePointer();
        // Dismiss context menu if open.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'B15 Detail & remaining tool pages render cleanly at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        // Empty states for queue, downloaded, errors.
        await pumpAtSize(
          tester,
          size,
          EmbeddedDownloadQueuePage(library: lib),
        );
        expect(tester.takeException(), isNull);

        await pumpAtSize(
          tester,
          size,
          EmbeddedDownloadedMangasPage(
            library: lib,
            onOpenBook: (_) async {},
          ),
        );
        expect(tester.takeException(), isNull);

        await pumpAtSize(
          tester,
          size,
          EmbeddedUpdateErrorsPage(
            library: lib,
            onOpenBook: (_) async {},
          ),
        );
        expect(tester.takeException(), isNull);

        // Populate data for detail, queue, stats, and errors.
        seedCalendarBooks(lib);
        final book = lib.books.first;
        final bookId = book['id'] as int;
        final ch = lib.chapters(bookId).first;
        lib.progress(ch['id'] as int, 1, 1, finished: true);
        lib.recordUpdateError(book['title'].toString(), 'timeout',
            bookId: bookId);
        lib.pauseDownloads();
        lib.enqueueDownload(book, ch);

        await pumpAtSize(
          tester,
          size,
          EmbeddedMangaDetailPage(
            library: lib,
            bookId: bookId,
            onReadChapter: (_, __) async {},
          ),
          settle: false,
        );
        expect(find.text(book['title'].toString()), findsWidgets);
        expect(tester.takeException(), isNull);

        await pumpAtSize(
          tester,
          size,
          EmbeddedDownloadQueuePage(library: lib),
        );
        expect(tester.takeException(), isNull);

        await pumpAtSize(
          tester,
          size,
          EmbeddedStatsPage(library: lib),
        );
        expect(tester.takeException(), isNull);

        await pumpAtSize(
          tester,
          size,
          EmbeddedUpdateErrorsPage(
            library: lib,
            onOpenBook: (_) async {},
          ),
        );
        expect(find.textContaining(book['title'].toString()), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
