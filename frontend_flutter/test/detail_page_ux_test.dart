import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/embedded/bangumi_card.dart';
import 'package:pica_comic/embedded/classic_detail_page.dart';
import 'package:pica_comic/embedded/extension_host.dart' show JsonMap;
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/foundation/bangumi.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';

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
  late bool prevConsoleMode;
  String? lastClipboard;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('detail_page_ux_');
    lib = Library(dir);
    prevConsoleMode = XboxGamepadService.instance.console.value;
    XboxGamepadService.instance.console.value = false;
    lastClipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map?;
        lastClipboard = args?['text'] as String?;
      }
      if (call.method == 'Clipboard.getData') {
        return <String, dynamic>{'text': lastClipboard};
      }
      return null;
    });
  });

  tearDown(() async {
    XboxGamepadService.instance.console.value = prevConsoleMode;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    await lib.host.close();
    lib.dispose();
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  });

  int seedBook({
    String title = 'Test Manga Title',
    String author = 'Author One',
    String artist = 'Artist Two',
    String description = 'A very detailed manga synopsis for testing layout.',
    List<String> genres = const ['Action', 'Fantasy'],
    String note = '',
    String cover = '',
    int status = 1,
    int chapterCount = 24,
    bool inProgress = true,
    List<Map<String, dynamic>>? customChapters,
  }) {
    lib.merge({
      'format': 'yomihime/1',
      'books': [
        {
          'source': '42',
          'title': title,
          'url': '/book/${title.hashCode}',
          'cover': cover,
          'labels': <String>[],
          'chapters': customChapters ??
              List.generate(
                chapterCount,
                (i) => {
                  'name': 'Chapter ${i + 1}',
                  'url': '/local/$title/$i',
                  'ordinal': i,
                  'added': i + 1,
                  'page': inProgress && i == 0 ? 5 : 1,
                  'total': 20,
                  'visited': inProgress && i == 0 ? 1000 : 0,
                  'finished': 0,
                  'bookmark': 0,
                  'marked': 0,
                },
              ),
        }
      ],
    });
    final id = lib.books.first['id'] as int;
    lib.db.execute(
      'INSERT OR REPLACE INTO book_meta(book, author, artist, description, genres, status, note) '
      'VALUES(?, ?, ?, ?, ?, ?, ?)',
      [id, author, artist, description, jsonEncode(genres), status, note],
    );
    return id;
  }

  Future<void> pumpDetail(
    WidgetTester tester, {
    required int bookId,
    Size size = const Size(1280, 900),
    Future<void> Function(String query)? onOpenGlobalSearch,
    Future<void> Function(JsonMap book)? onOpenMigrate,
    Future<void> Function(JsonMap book)? onOpenRecommendations,
    Future<void> Function(JsonMap book)? onOpenWebViewVerify,
    Future<void> Function(JsonMap book)? onManageCategories,
    Future<void> Function(JsonMap book)? onEditNote,
    Future<void> Function(JsonMap book)? onOpenTrackers,
    void Function(String message)? onNotice,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: EmbeddedMangaDetailPage(
          library: lib,
          bookId: bookId,
          onReadChapter: (_, __) async {},
          onOpenGlobalSearch: onOpenGlobalSearch,
          onOpenMigrate: onOpenMigrate,
          onOpenRecommendations: onOpenRecommendations,
          onOpenWebViewVerify: onOpenWebViewVerify,
          onManageCategories: onManageCategories,
          onEditNote: onEditNote,
          onOpenTrackers: onOpenTrackers,
          onNotice: onNotice,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'console overview includes score, source genres and synopsis without scrolling',
    (tester) async {
      XboxGamepadService.instance.console.value = true;
      const title = '拼死迴避全滅結局。隊伍的精神出了問題。';
      final id = seedBook(
        title: title,
        author: '雨糸雀、縞',
        artist: '雨糸雀、縞',
        description: '从日本转生而来的冒险者，为了保护同伴，挺身挡下魔物的致命攻击。' * 8,
        genres: const ['日本', '冒险', '轻小说', '奇幻'],
        chapterCount: 16,
      );
      final key = Bangumi.cacheKey('42', '/book/${title.hashCode}');
      await tester.runAsync(() async {
        final fake = Bangumi(
          cacheDirectory: Directory('${lib.home.path}/ratings'),
          adult: true,
          request: (_, __) async => {
            'type': 1,
            'id': 42,
            'name': title,
            'tags': [
              for (final tag in ['后宫', '奇幻', '病娇化']) {'name': tag},
            ],
            'rating': {
              'score': 5.9,
              'total': 17,
              'rank': 0,
              'count': {'5': 7, '6': 10},
            },
          },
        );
        await fake.load(key, title, bind: 42);
        await Bangumi.forLibrary(lib.home).load(key, title);
      });
      for (final size in [
        const Size(1280, 720),
        const Size(1280, 800),
        const Size(1706, 1066),
      ]) {
        await pumpDetail(tester, bookId: id, size: size);
        expect(find.byType(BangumiCard), findsNothing);
        for (final finder in [
          find.byKey(ValueKey('console-detail-cover-$id-0')),
          find.text('简介'),
          find.text('轻小说'),
          find.text('评分'),
          find.text('5.9分'),
          find.textContaining('目录 · 16 话'),
        ]) {
          final rect = tester.getRect(finder);
          expect(rect.top, greaterThanOrEqualTo(0));
          expect(
            rect.bottom,
            lessThanOrEqualTo(size.height - 46),
            reason: '$size $finder $rect',
          );
        }
        final authorRect = tester.getRect(find.text('雨糸雀、縞'));
        final statusRect = tester.getRect(find.text('连载中'));
        final ratingLabelRect = tester.getRect(find.text('评分'));
        final ratingValueRect = tester.getRect(find.text('5.9分'));
        expect(ratingLabelRect.left, greaterThan(authorRect.right));
        expect(ratingValueRect.left, greaterThan(statusRect.right));
        expect(tester.takeException(), isNull);
      }

      // Tapping the compact rating box opens the full BangumiCard dialog.
      await tester.tap(find.text('5.9分'));
      await tester.pumpAndSettle();
      expect(find.text('评分详情'), findsOneWidget);
      expect(find.byType(BangumiCard), findsOneWidget);
      expect(find.text('病娇化'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('返回'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BangumiCard), findsNothing);
    },
  );

  testWidgets(
    'console detail compact rating box shows fallback when rating is unavailable or zero',
    (tester) async {
      XboxGamepadService.instance.console.value = true;
      const title = 'No Rating Test Manga';
      final id = seedBook(
        title: title,
        author: 'No Score Author',
        artist: 'No Score Author',
        genres: const ['Slice of Life'],
        chapterCount: 4,
      );
      final key = Bangumi.cacheKey('42', '/book/${title.hashCode}');
      await tester.runAsync(() async {
        final fake = Bangumi(
          cacheDirectory: Directory('${lib.home.path}/ratings'),
          adult: true,
          request: (_, __) async => {
            'type': 1,
            'id': 99,
            'name': title,
            'tags': const [],
            'rating': {
              'score': 0,
              'total': 0,
              'rank': 0,
              'count': const {},
            },
          },
        );
        await fake.load(key, title, bind: 99);
        await Bangumi.forLibrary(lib.home).load(key, title);
      });

      await pumpDetail(tester, bookId: id, size: const Size(1280, 800));
      expect(find.byType(BangumiCard), findsNothing);
      expect(find.text('评分'), findsOneWidget);
      expect(find.text('暂无数据'), findsOneWidget);
      final authorRect = tester.getRect(find.text('No Score Author'));
      final fallbackRect = tester.getRect(find.text('暂无数据'));
      expect(fallbackRect.left, greaterThan(authorRect.right));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('classic detail hides AppBar title at top and reveals on scroll',
      (tester) async {
    final id = seedBook(title: 'Unique Hero Title');
    await pumpDetail(tester, bookId: id);

    // At top: only hero title is rendered (no duplicate in AppBar).
    expect(find.text('Unique Hero Title'), findsOneWidget);

    // Scroll down past 120px threshold.
    final listView = find.byType(ListView);
    expect(listView, findsOneWidget);
    await tester.drag(listView, const Offset(0, -320));
    await tester.pumpAndSettle();

    // AppBar title now appears.
    final appBarTitle = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('Unique Hero Title'),
    );
    expect(appBarTitle, findsOneWidget);
  });

  testWidgets('classic detail title and split author/artist trigger search and copy',
      (tester) async {
    final searches = <String>[];
    final notices = <String>[];
    final id = seedBook(
      title: 'Interactive Manga',
      author: 'Writer A',
      artist: 'Drawer B',
    );
    await pumpDetail(
      tester,
      bookId: id,
      onOpenGlobalSearch: (q) async => searches.add(q),
      onNotice: notices.add,
    );

    // Tap title -> global search.
    await tester.tap(find.text('Interactive Manga'));
    await tester.pump();
    expect(searches, ['Interactive Manga']);

    // Tap author and distinct artist pills separately -> global search.
    expect(find.byIcon(Icons.person_outline), findsOneWidget);
    expect(find.byIcon(Icons.brush_outlined), findsOneWidget);

    await tester.tap(find.text('Writer A'));
    await tester.pump();
    await tester.tap(find.text('Drawer B'));
    await tester.pump();
    expect(searches, ['Interactive Manga', 'Writer A', 'Drawer B']);

    // Long-press author -> clipboard copy + notice.
    await tester.longPress(find.text('Writer A'));
    await tester.pump();
    expect(lastClipboard, 'Writer A');
    expect(notices, contains('已复制：Writer A'));

    // Long-press title -> clipboard copy.
    await tester.longPress(find.text('Interactive Manga'));
    await tester.pump();
    expect(lastClipboard, 'Interactive Manga');
  });

  testWidgets('classic detail deduplicates equal author and artist',
      (tester) async {
    final id = seedBook(author: 'Same Creator', artist: 'Same Creator');
    await pumpDetail(tester, bookId: id);

    expect(find.text('Same Creator'), findsOneWidget);
    expect(find.byIcon(Icons.person_outline), findsOneWidget);
    expect(find.byIcon(Icons.brush_outlined), findsNothing);
  });

  testWidgets('console detail wide layout shows single title, cover, preview, interactive metadata, and continue reading',
      (tester) async {
    XboxGamepadService.instance.console.value = true;
    final searches = <String>[];
    final notices = <String>[];
    final id = seedBook(
      title: 'Console Hero Book',
      author: 'Console Author',
      artist: 'Console Artist',
      genres: const ['Sci-Fi', 'Adventure'],
      chapterCount: 6,
      inProgress: true,
    );

    await pumpDetail(
      tester,
      bookId: id,
      size: const Size(1280, 800),
      onOpenGlobalSearch: (q) async => searches.add(q),
      onNotice: notices.add,
    );

    // Exactly one title rendered (duplicate removed from left column).
    expect(find.text('Console Hero Book'), findsOneWidget);
    // Cover sits above title, and title sits above primary action box.
    final coverFinder = find.byKey(ValueKey('console-detail-cover-$id-0'));
    final titleFinder = find.text('Console Hero Book');
    final continueFinder = find.text('继续阅读');
    expect(coverFinder, findsOneWidget);
    expect(titleFinder, findsOneWidget);
    expect(continueFinder, findsOneWidget);
    final coverRect = tester.getRect(coverFinder);
    final titleRect = tester.getRect(titleFinder);
    final continueRect = tester.getRect(continueFinder);
    expect(titleRect.top, greaterThanOrEqualTo(coverRect.bottom - 4));
    expect(titleRect.bottom, lessThan(continueRect.top));
    // Preview pill and catalog header visible.
    expect(find.textContaining('目录 · 6 话'), findsOneWidget);
    expect(find.text('Xbox'), findsOneWidget);
    expect(find.text('Xbox / View'), findsNothing);

    // Enlarged author/artist/source/status/bookshelf meta pills.
    final authorText = tester.widget<Text>(find.text('Console Author'));
    final artistText = tester.widget<Text>(find.text('Console Artist'));
    final sourceText = tester.widget<Text>(find.text('42'));
    final statusText = tester.widget<Text>(find.text('连载中'));
    final shelfTexts = tester.widgetList<Text>(find.text('已在书架')).toList();
    expect(shelfTexts, isNotEmpty);
    expect(authorText.style?.fontSize, greaterThanOrEqualTo(14.5));
    expect(artistText.style?.fontSize, greaterThanOrEqualTo(14.5));
    expect(sourceText.style?.fontSize, greaterThanOrEqualTo(13.5));
    expect(statusText.style?.fontSize, greaterThanOrEqualTo(13.5));
    for (final t in shelfTexts) {
      expect(t.style?.fontSize, greaterThanOrEqualTo(13.5));
    }

    // Interactive title, author, artist, and genre chips.
    await tester.tap(find.text('Console Hero Book'));
    await tester.pump();
    await tester.tap(find.text('Console Author'));
    await tester.pump();
    await tester.tap(find.text('Console Artist'));
    await tester.pump();
    await tester.ensureVisible(find.text('Sci-Fi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sci-Fi'));
    await tester.pump();
    expect(searches, [
      'Console Hero Book',
      'Console Author',
      'Console Artist',
      'Sci-Fi',
    ]);

    // Hold author copies name.
    await tester.longPress(find.text('Console Author'));
    await tester.pump();
    expect(lastClipboard, 'Console Author');
    expect(notices, contains('已复制：Console Author'));

    expect(tester.takeException(), isNull);
  });

  testWidgets('console detail narrow layout renders cleanly without duplicate title or overflow',
      (tester) async {
    XboxGamepadService.instance.console.value = true;
    final id = seedBook(
      title: 'Narrow Console Book',
      author: 'Solo Author',
      artist: 'Solo Author',
      genres: const ['Slice of Life'],
      chapterCount: 4,
      inProgress: false,
    );

    await pumpDetail(
      tester,
      bookId: id,
      size: const Size(700, 900),
      onOpenGlobalSearch: (_) async {},
    );

    expect(find.text('Narrow Console Book'), findsOneWidget);
    expect(find.text('Solo Author'), findsOneWidget);
    expect(find.text('开始阅读'), findsOneWidget);
    expect(find.byKey(ValueKey('console-detail-cover-$id-0')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'console detail 720p, 800p and 1080p keep cover, title, actions, synopsis, and tags above the fold',
      (tester) async {
    XboxGamepadService.instance.console.value = true;
    final id = seedBook(
      title: 'Viewport Test Book',
      description: 'Line one of synopsis. Line two of synopsis. Line three.',
      genres: const ['Action', 'Sci-Fi'],
      chapterCount: 4,
      inProgress: true,
    );

    for (final size in [
      const Size(1280, 720),
      const Size(1280, 800),
      const Size(1920, 1080),
    ]) {
      await pumpDetail(tester, bookId: id, size: size);

      final coverRect =
          tester.getRect(find.byKey(ValueKey('console-detail-cover-$id-0')));
      final titleRect = tester.getRect(find.text('Viewport Test Book'));
      final actionRect = tester.getRect(find.text('继续阅读'));
      final synopsisRect = tester.getRect(find.text('简介'));
      final tagRect = tester.getRect(find.text('Action'));

      // Cover frame spans the full left column width (no narrow dead columns).
      final expectedLeftW = (size.width * 0.34).clamp(300.0, 400.0);
      expect(coverRect.width, closeTo(expectedLeftW, 1.0));
      expect(coverRect.height, inInclusiveRange(240.0, 480.0));
      expect(titleRect.top, greaterThanOrEqualTo(coverRect.bottom - 4));
      expect(titleRect.bottom, lessThan(actionRect.top));
      expect(actionRect.bottom, lessThan(synopsisRect.top));
      expect(synopsisRect.bottom, lessThan(tagRect.top));
      // Cover, title, and primary action fit above the bottom edge with zero overflow.
      expect(actionRect.bottom, lessThan(size.height));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
      'console detail cover fills rounded frame edge-to-edge with BoxFit.cover and no blurred backdrop',
      (tester) async {
    XboxGamepadService.instance.console.value = true;
    const coverUrl = 'https://example.invalid/console-cover.png';
    // Minimal valid 1x1 PNG.
    final pngBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    );
    final cacheKey =
        sha256.convert(utf8.encode(jsonEncode(['42', coverUrl]))).toString();
    final cacheFile = File(
      '${dir.path}${Platform.pathSeparator}cache${Platform.pathSeparator}covers${Platform.pathSeparator}$cacheKey.img',
    );
    cacheFile.parent.createSync(recursive: true);
    cacheFile.writeAsBytesSync(pngBytes);

    final id = seedBook(
      title: 'Full Bleed Cover Book',
      cover: coverUrl,
      chapterCount: 2,
    );

    // Warm the in-memory cover cache outside FakeAsync so disk I/O completes cleanly.
    await tester.runAsync(() => lib.coverBytes(lib.books.first));

    await pumpDetail(tester, bookId: id, size: const Size(1280, 800));

    final coverFinder = find.byKey(ValueKey('console-detail-cover-$id-0'));
    expect(coverFinder, findsOneWidget);

    final coverImages = tester
        .widgetList<Image>(
          find.descendant(of: coverFinder, matching: find.byType(Image)),
        )
        .toList();
    expect(coverImages, hasLength(1));
    expect(coverImages.single.fit, BoxFit.cover);
    expect(coverImages.single.alignment, Alignment.topCenter);
    expect(coverImages.single.width, double.infinity);
    expect(coverImages.single.height, double.infinity);
    expect(
      coverImages.where((img) => img.fit == BoxFit.contain),
      isEmpty,
    );
    expect(
      find.descendant(of: coverFinder, matching: find.byType(ImageFiltered)),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'console detail shows note card, dup banner, sort/filter/scanlator/batch controls, and multi-select bar',
      (tester) async {
    XboxGamepadService.instance.console.value = true;
    var noteEdited = 0;
    final id = seedBook(
      title: 'Control Parity Book',
      note: 'Remember to read volume 2 next week',
      customChapters: [
        {
          'name': 'Ch 1 (Group A)',
          'url': '/dup/1a',
          'ordinal': 0,
          'added': 100,
          'page': 5,
          'total': 20,
          'visited': 1000,
          'finished': 0,
          'bookmark': 1,
          'marked': 0,
        },
        {
          'name': 'Ch 1 (Group B)',
          'url': '/dup/1b',
          'ordinal': 1,
          'added': 200,
          'page': 1,
          'total': 20,
          'visited': 0,
          'finished': 1,
          'bookmark': 0,
          'marked': 0,
        },
        {
          'name': 'Ch 2 (Group A)',
          'url': '/dup/2a',
          'ordinal': 2,
          'added': 300,
          'page': 1,
          'total': 18,
          'visited': 0,
          'finished': 0,
          'bookmark': 0,
          'marked': 0,
        },
      ],
    );
    final chs = lib.chapters(id);
    lib.db.execute(
      'INSERT OR REPLACE INTO chapter_meta(chapter, number, marked, scanlator, uploaded) VALUES(?, ?, 0, ?, ?)',
      [chs[0]['id'], 1.0, 'Group A', 1700000000000],
    );
    lib.db.execute(
      'INSERT OR REPLACE INTO chapter_meta(chapter, number, marked, scanlator, uploaded) VALUES(?, ?, 0, ?, ?)',
      [chs[1]['id'], 1.0, 'Group B', 1700100000000],
    );
    lib.db.execute(
      'INSERT OR REPLACE INTO chapter_meta(chapter, number, marked, scanlator, uploaded) VALUES(?, ?, 0, ?, ?)',
      [chs[2]['id'], 2.0, 'Group A', 1700200000000],
    );

    await pumpDetail(
      tester,
      bookId: id,
      size: const Size(1280, 800),
      onEditNote: (_) async => noteEdited++,
    );

    // Note card is shown and tappable.
    expect(find.text('笔记'), findsOneWidget);
    expect(find.text('Remember to read volume 2 next week'), findsOneWidget);
    await tester.ensureVisible(find.text('Remember to read volume 2 next week'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remember to read volume 2 next week'));
    await tester.pump();
    expect(noteEdited, 1);

    // Duplicate warning banner & pill badge.
    expect(find.textContaining('检测到 2 条重复章节'), findsOneWidget);
    expect(find.text('重复'), findsNWidgets(2));

    // Chapter card read progress & scanlator metadata.
    expect(find.textContaining('读至 5/20'), findsOneWidget);
    expect(find.textContaining('Group A'), findsWidgets);

    // Catalog bar collapsed into 3 compact pills: 排序, 筛选, 批量.
    expect(find.text('排序 · 倒序'), findsOneWidget);
    expect(find.text('筛选'), findsOneWidget);
    expect(find.text('批量'), findsOneWidget);
    expect(find.text('倒序'), findsNothing);
    expect(find.text('来源'), findsNothing);
    expect(find.text('全部'), findsNothing);
    expect(find.text('未读'), findsNothing);
    expect(find.text('已下载'), findsNothing);
    expect(find.text('已书签'), findsNothing);
    expect(find.text('重复 (2)'), findsNothing);
    expect(find.text('汉化组'), findsNothing);
    expect(find.text('批量操作'), findsNothing);

    // Open sort menu -> shows direction & field options, toggle direction.
    await tester.tap(find.text('排序 · 倒序'));
    await tester.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('正序'), findsOneWidget);
    expect(find.text('倒序'), findsOneWidget);
    expect(find.text('来源'), findsOneWidget);
    expect(find.text('序号'), findsOneWidget);
    expect(find.text('日期'), findsOneWidget);
    await tester.tap(find.text('正序'));
    await tester.pumpAndSettle();
    expect(find.text('排序 · 正序'), findsOneWidget);

    // Change sort field via sort menu.
    await tester.tap(find.text('排序 · 正序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('序号'));
    await tester.pumpAndSettle();
    expect(find.text('排序 · 序号 正序'), findsOneWidget);

    // Open filter menu -> shows all filter & scanlator options, filter by bookmarked.
    await tester.tap(find.text('筛选'));
    await tester.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('未读'), findsOneWidget);
    expect(find.text('已下载'), findsOneWidget);
    expect(find.text('已书签'), findsOneWidget);
    expect(find.text('重复 (2)'), findsOneWidget);
    expect(find.text('汉化组筛选'), findsOneWidget);
    await tester.tap(find.text('已书签'));
    await tester.pumpAndSettle();
    expect(find.text('筛选 (1)'), findsOneWidget);
    expect(find.textContaining('目录 · 1/3 话'), findsOneWidget);

    // Reset filter to all.
    await tester.tap(find.text('筛选 (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.text('筛选'), findsOneWidget);
    expect(find.textContaining('目录 · 3 话'), findsOneWidget);

    // Open batch menu & enter multi-select mode.
    await tester.tap(find.text('批量'));
    await tester.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('进入多选模式'), findsOneWidget);
    await tester.tap(find.text('进入多选模式'));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 话'), findsOneWidget);
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 3 话'), findsOneWidget);
    await tester.tap(find.text('退出多选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 3 话'), findsNothing);

    // Chapter long-press opens native showPadMenu with PC chapter actions.
    await tester.longPress(find.text('Ch 1 (Group A)'));
    await tester.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('阅读此话'), findsOneWidget);
    expect(find.text('取消书签'), findsOneWidget);
    expect(find.text('标为已读'), findsOneWidget);
    expect(find.text('此话及之前已读'), findsOneWidget);
    expect(find.text('此话及之前未读'), findsOneWidget);
    expect(find.text('此话及之后已读'), findsOneWidget);
    expect(find.text('导出 PDF'), findsOneWidget);
    expect(find.text('清除此章历史'), findsOneWidget);
    expect(find.text('复制章节名'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('console detail Xbox/View menu exposes all PC callbacks',
      (tester) async {
    XboxGamepadService.instance.console.value = true;
    final id = seedBook(title: 'Full Menu Book', chapterCount: 2);
    await pumpDetail(
      tester,
      bookId: id,
      size: const Size(1280, 720),
      onOpenGlobalSearch: (_) async {},
      onOpenMigrate: (_) async {},
      onOpenRecommendations: (_) async {},
      onOpenWebViewVerify: (_) async {},
      onManageCategories: (_) async {},
      onEditNote: (_) async {},
      onOpenTrackers: (_) async {},
    );

    expect(XboxGamepadService.instance.detailMenus.single(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('刷新元数据与章节'), findsOneWidget);
    expect(find.text('刷新封面'), findsOneWidget);
    expect(find.text('分类管理'), findsOneWidget);
    expect(find.text('编辑备注'), findsOneWidget);
    expect(find.text('迁移作品'), findsOneWidget);
    expect(find.text('网页验证'), findsOneWidget);
    expect(find.text('在浏览器打开'), findsOneWidget);
    expect(find.text('下载队列'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('追踪进度'), findsOneWidget);
    expect(find.text('相关推荐'), findsOneWidget);
    expect(find.text('全局搜索同名'), findsOneWidget);
    expect(find.text('复制标题'), findsOneWidget);
    expect(find.text('鼠标模式'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
