import 'package:pica_comic/embedded/classic_ui.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/bookshelf.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';

// Minimal 1x1 transparent PNG bytes.
final _tinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _FakeExtensionHost extends ExtensionHost {
  _FakeExtensionHost(super.home);

  int coverRequests = 0;
  int searches = 0;
  List<JsonMap> searchResults = [];
  List<JsonMap> latestChapters = [];

  @override
  Future<dynamic> request(
    String jar,
    String source,
    JsonMap message, {
    String? runtime,
    String profileId = '0',
    JsonMap? Function()? session,
  }) async {
    final op = message['op'];
    if (op == 'filters') return <JsonMap>[];
    if (op == 'site') return <String, dynamic>{'latest': true};
    if (op == 'chapters') return latestChapters;
    if (op == 'search') {
      searches++;
      return <String, dynamic>{'items': searchResults, 'more': false};
    }
    if (op == 'image') {
      coverRequests++;
      return base64Encode(_tinyPngBytes);
    }
    throw StateError('Unexpected op in widget test: $op');
  }

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late _FakeExtensionHost fakeHost;
  late Library lib;
  late bool savedIncognito;

  setUp(() {
    savedIncognito = SuwayomiService.instance.incognitoMode;
    SuwayomiService.instance.incognitoMode = false;
    root = Directory.systemTemp.createTempSync('yomihime_wave2_ui_');
    fakeHost = _FakeExtensionHost(root);
    lib = Library(root, host: fakeHost);
  });

  tearDown(() async {
    SuwayomiService.instance.incognitoMode = savedIncognito;
    await fakeHost.close();
    lib.dispose();
    if (root.existsSync()) {
      for (var attempt = 0; attempt < 10; attempt++) {
        try {
          await root.delete(recursive: true);
          break;
        } on PathAccessException {
          if (attempt == 9) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
    }
  });

  int insertBook({
    required String source,
    required String url,
    required String title,
    String cover = '',
    int favorite = 1,
  }) {
    lib.db.execute(
      'INSERT INTO books(source, url, title, cover, favorite) VALUES(?,?,?,?,?)',
      [source, url, title, cover, favorite],
    );
    return lib.db.lastInsertRowId;
  }

  int insertChapter({
    required int bookId,
    required String url,
    required String name,
    required int ordinal,
    int? added,
    int page = 1,
    int total = 10,
    int visited = 0,
    int finished = 0,
    int bookmark = 0,
    String? offline,
    num? number,
    String scanlator = '',
  }) {
    final ts = added ?? DateTime.now().microsecondsSinceEpoch;
    lib.db.execute(
      '''INSERT INTO chapters(book, url, name, ordinal, added, active, page, total, visited, finished, bookmark, offline)
         VALUES(?,?,?,?,?,1,?,?,?,?,?,?)''',
      [
        bookId,
        url,
        name,
        ordinal,
        ts,
        page,
        total,
        visited,
        finished,
        bookmark,
        offline
      ],
    );
    final chId = lib.db.lastInsertRowId;
    if (number != null || scanlator.isNotEmpty) {
      lib.db.execute(
        'INSERT INTO chapter_meta(chapter, number, scanlator, uploaded) VALUES(?,?,?,?)',
        [chId, number, scanlator, ts],
      );
    }
    return chId;
  }

  String createOfflineChapterDir(String name) {
    final dir = Directory(p.join(root.path, 'offline', name))
      ..createSync(recursive: true);
    File(p.join(dir.path, '0.img')).writeAsBytesSync(_tinyPngBytes);
    File(p.join(dir.path, 'index.json')).writeAsStringSync('1');
    return dir.path;
  }

  void registerOnlineSource(String id, String name) {
    lib.db.execute(
      'INSERT OR IGNORE INTO plugins(jar, label, runtime) VALUES(?,?,0)',
      ['fake-$id.jar', '$name Plugin'],
    );
    lib.db.execute(
      'INSERT OR IGNORE INTO sources(id, name, lang, jar) VALUES(?,?,?,?)',
      [id, name, 'zh', 'fake-$id.jar'],
    );
  }

  Widget wrapBookshelf(int tab, {ValueChanged<int>? onSelectTab}) =>
      MaterialApp(
        home: Bookshelf(tab: tab, library: lib, onSelectTab: onSelectTab),
      );

  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  void seedSampleLibrary() {
    registerOnlineSource('src1', '测试图源');
    final now = DateTime.now();
    final yesterday = now.subtract(const Duration(days: 1));
    final older = now.subtract(const Duration(days: 5));

    final b1 = insertBook(
      source: 'src1',
      url: 'https://example.com/manga/alpha',
      title: 'Alpha Manga',
      cover: 'https://example.com/alpha.png',
    );
    final offDir = createOfflineChapterDir('chapter-alpha-1');
    insertChapter(
      bookId: b1,
      url: 'https://example.com/manga/alpha/ch1',
      name: '第 1 话',
      ordinal: 0,
      added: now.microsecondsSinceEpoch,
      visited: now.microsecondsSinceEpoch,
      page: 3,
      total: 10,
      finished: 0,
      offline: offDir,
      number: 1,
      scanlator: '汉化组A',
    );
    insertChapter(
      bookId: b1,
      url: 'https://example.com/manga/alpha/ch2-a',
      name: '第 2 话 (A)',
      ordinal: 1,
      added: yesterday.microsecondsSinceEpoch,
      finished: 0,
      number: 2,
      scanlator: '汉化组A',
    );
    insertChapter(
      bookId: b1,
      url: 'https://example.com/manga/alpha/ch2-b',
      name: '第 2 话 (B)',
      ordinal: 2,
      added: older.microsecondsSinceEpoch,
      finished: 0,
      number: 2.0,
      scanlator: '汉化组B',
    );

    final b2 = insertBook(
      source: 'src1',
      url: 'https://example.com/manga/beta',
      title: 'Beta History Only',
      cover: 'https://example.com/beta.png',
      favorite: 0,
    );
    insertChapter(
      bookId: b2,
      url: 'https://example.com/manga/beta/ch1',
      name: '序章',
      ordinal: 0,
      added: older.microsecondsSinceEpoch,
      visited: now.microsecondsSinceEpoch,
      page: 10,
      total: 10,
      finished: 1,
    );
  }

  Future<void> pumpRealIo(WidgetTester tester, {int rounds = 8}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)));
    }
    await tester.pump();
  }

  test('open folder skips a missing first download and resolves a nested CBZ', () {
    seedSampleLibrary();
    final bookId = lib.books.single['id'] as int;
    final missing = lib.downloadedBookDirectory(bookId)!;
    missing.deleteSync(recursive: true);
    expect(lib.downloadedBookDirectory(bookId), isNull);
    final parent = Directory(p.join(root.path, 'offline', '漫画 #1', '第 02 话'))
      ..createSync(recursive: true);
    lib.setCustomDownloadDir(parent.path);
    final dir = Directory(p.join(parent.path, 'chapter-2-abc'))..createSync();
    File(p.join(dir.path, 'chapter.cbz')).writeAsBytesSync([1]);
    final id = insertChapter(bookId: bookId, url: 'ch-cbz', name: '第二话',
        ordinal: 5, offline: dir.path);
    expect(lib.downloadedBookDirectory(bookId)?.path, dir.path);
    expect(lib.offlineDirectory(id)?.path, dir.path);
  });

  testWidgets('history context menu changes the selected chapter only',
      (tester) async {
    await setViewport(tester, const Size(1280, 800));
    seedSampleLibrary();
    await tester.pumpWidget(wrapBookshelf(2));
    await pumpRealIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beta History Only'),
        buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加书签'));
    await tester.pumpAndSettle();
    expect(
        lib
            .recent(history: true)
            .singleWhere((c) => c['title'] == 'Beta History Only')['bookmark'],
        1);
    expect(
        lib
            .recent(history: true)
            .singleWhere((c) => c['title'] == 'Alpha Manga')['bookmark'],
        0);
  });

  testWidgets('global shortcuts honor tab order, lock and source lookup',
      (tester) async {
    await setViewport(tester, const Size(1280, 800));
    final prefs = SuwayomiService.instance;
    final order = prefs.navTabOrder;
    final wasLocked = prefs.appLockEnabled;
    final unlocked = prefs.appUnlocked;
    addTearDown(() {
      prefs.navTabOrder = order;
      prefs.appLockEnabled = wasLocked;
      prefs.appUnlocked = unlocked;
    });
    prefs.navTabOrder = [0, 3, 2, 4, 1];
    prefs.appLockEnabled = false;
    registerOnlineSource('src1', '测试图源');
    final picked = <int>[];
    await tester.pumpWidget(wrapBookshelf(0, onSelectTab: picked.add));
    await tester.pumpAndSettle();
    Future<void> shortcut(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    await shortcut(LogicalKeyboardKey.tab);
    expect(picked, [3]);
    prefs.appLockEnabled = true;
    prefs.appUnlocked = false;
    await shortcut(LogicalKeyboardKey.tab);
    expect(picked, [3]);
    prefs.appUnlocked = true;
    await shortcut(LogicalKeyboardKey.keyK);
    expect(find.byType(Dialog), findsOneWidget);
    await tester.enterText(
        find.descendant(
            of: find.byType(Dialog), matching: find.byType(TextField)),
        '测试图源');
    await tester.pumpAndSettle();
    expect(find.text('图源'), findsOneWidget);
  });

  for (final size in const [Size(800, 600), Size(1280, 800)]) {
    testWidgets(
        'Tab 0/1/2 render without RenderFlex overflow at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
      await setViewport(tester, size);
      seedSampleLibrary();
      lib.createCategory('私密');
      lib.setCategoryMeta('私密', isHidden: true);
      lib.recordUpdateError('Alpha Manga', 'timeout');

      for (final tab in const [0, 1, 2]) {
        await tester.pumpWidget(wrapBookshelf(tab));
        await pumpRealIo(tester);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'tab=$tab size=$size');
      }
    });
  }

  testWidgets(
      'Tab 0 protects all books in locked categories including mixed membership',
      (tester) async {
    await setViewport(tester, const Size(1280, 800));
    lib.createCategory('普通');
    lib.createCategory('私密');
    lib.setCategoryMeta('私密', isHidden: true);

    final publicBook = insertBook(
      source: 'src1',
      url: 'https://example.com/public',
      title: '公开作品',
    );
    final secretBook = insertBook(
      source: 'src1',
      url: 'https://example.com/secret',
      title: '隐藏作品',
    );
    final mixedBook = insertBook(
      source: 'src1',
      url: 'https://example.com/mixed',
      title: '混合作品',
    );
    registerOnlineSource('src1', '测试图源');
    lib.assign(publicBook, '普通', true);
    lib.assign(secretBook, '私密', true);
    lib.assign(mixedBook, '私密', true);
    lib.assign(mixedBook, '普通', true);

    await tester.pumpWidget(wrapBookshelf(0));
    await tester.pumpAndSettle();

    expect(find.text('公开作品'), findsOneWidget);
    expect(find.text('混合作品'), findsNothing);
    expect(find.text('隐藏作品'), findsNothing);

    await tester.tap(find.byTooltip('解锁隐藏分类'));
    await tester.pumpAndSettle();

    expect(find.text('隐藏作品'), findsOneWidget);
    expect(find.text('混合作品'), findsOneWidget);

    await tester.tap(find.byTooltip('锁定隐藏分类'));
    await tester.pumpAndSettle();

    expect(find.text('隐藏作品'), findsNothing);
    expect(find.text('混合作品'), findsNothing);
  });

  testWidgets('Tab 1 groups updates by date and filters / batch marks read',
      (tester) async {
    await setViewport(tester, const Size(1280, 800));
    seedSampleLibrary();
    lib.recordUpdateError('Alpha Manga', 'network error');

    await tester.pumpWidget(wrapBookshelf(1));
    await pumpRealIo(tester);
    await tester.pumpAndSettle();

    expect(find.text('今天'), findsOneWidget);
    expect(find.text('昨天'), findsOneWidget);
    expect(find.byTooltip('更新日历'), findsOneWidget);
    expect(find.byTooltip('更新错误'), findsOneWidget);
    expect(find.text('1'), findsWidgets);

    await tester.tap(find.byTooltip('筛选更新'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '已下载'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 话'), findsOneWidget);
    expect(find.text('第 2 话 (A)'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, '未读'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 话'), findsOneWidget);

    await tester.tap(find.textContaining('全部标记已读'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 话'), findsNothing);
  });

  testWidgets('history supports selecting multiple books and adding to shelf',
      (tester) async {
    await setViewport(tester, const Size(1280, 800));
    seedSampleLibrary();
    await tester.pumpWidget(wrapBookshelf(2));
    await pumpRealIo(tester);
    await tester.pumpAndSettle();
    for (final label in ['历史多选', '全选', '批量加入书架']) {
      await tester
          .tap(label == '历史多选' ? find.byTooltip(label) : find.text(label));
      await tester.pumpAndSettle();
    }
    expect(lib.books.map((b) => b['title']), contains('Beta History Only'));
    expect(find.text('加入书架'), findsNothing);
  });

  testWidgets('Tab 2 supports search, filter chips, and quick add to bookshelf',
      (tester) async {
    await setViewport(tester, const Size(1280, 800));
    seedSampleLibrary();

    await tester.pumpWidget(wrapBookshelf(2));
    await pumpRealIo(tester);
    await tester.pumpAndSettle();

    expect(find.text('Alpha Manga'), findsOneWidget);
    expect(find.text('Beta History Only'), findsOneWidget);
    expect(find.text('加入书架'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '序章');
    await tester.pumpAndSettle();
    expect(find.text('Alpha Manga'), findsNothing);
    expect(find.text('Beta History Only'), findsOneWidget);

    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ChoiceChip, '未读完'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha Manga'), findsOneWidget);
    expect(find.text('Beta History Only'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, '不在书架'));
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的历史记录'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '未读完'));
    await tester.pumpAndSettle();
    expect(find.text('Beta History Only'), findsOneWidget);
    expect(find.text('Alpha Manga'), findsNothing);

    await tester.tap(find.text('加入书架'));
    await tester.pumpAndSettle();
    expect(find.text('Beta History Only'), findsNothing);
  });

  test('book browser links resolve relative paths and refuse non-web schemes',
      () {
    expect(
        classicBookUri('/m/2', base: 'https://example.org/source')?.toString(),
        'https://example.org/m/2');
    expect(classicBookUri('file:///C:/local'), isNull);
    expect(classicBookUri('javascript:alert(1)', base: 'https://example.org'),
        isNull);
    expect(classicBookUri('https://user:pass@example.org'), isNull);
  });

  testWidgets(
      'cross-source recommendations require opt in and never auto-add search hits',
      (tester) async {
    await setViewport(tester, const Size(1280, 800));
    seedSampleLibrary();
    fakeHost.searchResults = [
      {'url': 'https://example.com/manga/alpha', 'title': 'Duplicate seed'},
      {'url': '/next', 'title': 'Alpha Manga Next', 'id': 1, 'favorite': 1},
    ];
    await tester.pumpWidget(wrapBookshelf(0));
    await pumpRealIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ClassicMangaCard).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('相关推荐'));
    await tester.pumpAndSettle();
    expect(fakeHost.searches, 0);
    await tester.tap(find.byTooltip('推荐来源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跨源搜索'));
    await pumpRealIo(tester);
    await tester.pumpAndSettle();
    expect(fakeHost.searches, greaterThan(0));
    expect(find.text('Alpha Manga Next'), findsOneWidget);
    expect(find.text('Duplicate seed'), findsNothing);
    expect(lib.rows("SELECT id FROM books WHERE url='/next'"), isEmpty);
  });

  testWidgets(
      'Book detail shows duplicate badge, scanlator filter, PDF/refresh/copy actions, and chapter multi-select',
      (tester) async {
    await setViewport(tester, const Size(1280, 800));
    seedSampleLibrary();

    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map<dynamic, dynamic>;
          copiedText = args['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.pumpWidget(wrapBookshelf(0));
    await pumpRealIo(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.byType(ClassicMangaCard).first);
    await tester.pumpAndSettle();

    // Duplicate badge shown for chapter number 2 group.
    expect(find.text('重复'), findsNWidgets(2));
    expect(find.byTooltip('更多'), findsWidgets);
    expect(find.byTooltip('更多操作'), findsOneWidget);
    expect(find.text('相关推荐'), findsOneWidget);
    expect(find.byTooltip('网页验证 / 浏览器'), findsOneWidget);
    expect(find.byTooltip('复制标题'), findsOneWidget);

    // Copy title
    await tester.tap(find.byTooltip('复制标题'));
    await tester.pumpAndSettle();
    expect(copiedText, 'Alpha Manga');

    // Refresh cover hits host
    final beforeCovers = fakeHost.coverRequests;
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('刷新封面'));
    await pumpRealIo(tester, rounds: 10);
    await tester.pumpAndSettle();
    expect(fakeHost.coverRequests, greaterThan(beforeCovers));

    // Export PDF creates a file
    await tester.ensureVisible(find.text('第 1 话').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 1 话').last,
        buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出为 PDF'));
    await pumpRealIo(tester, rounds: 10);
    await tester.pumpAndSettle();
    final exportsDir = Directory(p.join(root.path, 'exports'));
    expect(exportsDir.existsSync(), isTrue);
    final pdfs = exportsDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.pdf'))
        .toList();
    expect(pdfs, isNotEmpty);

    // Scanlator filter hides 汉化组B
    await tester.tap(find.text('汉化组'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, '汉化组B'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 话 (B)'), findsNothing);
    expect(find.text('第 2 话 (A)'), findsOneWidget);

    // Chapter multi-select marks selected chapter read
    await tester.tap(find.byTooltip('章节多选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 话'), findsOneWidget);
    await tester.tap(find.text('第 1 话').last);
    await tester.pumpAndSettle();
    expect(find.text('已选 1 话'), findsOneWidget);
    await tester.tap(find.descendant(
        of: find.byType(AppBar), matching: find.byTooltip('标记已读')));
    await tester.pumpAndSettle();
    final ch1 = lib
        .chapters(lib.books.firstWhere((b) => b['title'] == 'Alpha Manga')['id']
            as int)
        .firstWhere((c) => c['name'] == '第 1 话');
    expect(ch1['finished'], 1);
  });

  testWidgets('Ctrl+K moves the selection and activates the highlighted page',
      (tester) async {
    final picked = <int>[];
    await tester.pumpWidget(wrapBookshelf(0, onSelectTab: picked.add));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('快捷切换 (Ctrl+K)'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(picked, [1]);
  });

  testWidgets(
      'source tabs, pinning and applying or cancelling filters issue one search at most',
      (tester) async {
    registerOnlineSource('s', '测试图源');
    await tester.pumpWidget(wrapBookshelf(3));
    await tester.pumpAndSettle();
    for (final title in ['图源', '已置顶', '插件', '迁移']) {
      expect(find.widgetWithText(Tab, title), findsOneWidget);
    }
    await tester.tap(find.byTooltip('置顶图源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已置顶'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试图源'));
    await pumpRealIo(tester);
    await tester.pumpAndSettle();
    expect(fakeHost.searches, 1);
    for (final action in ['关闭', '应用筛选']) {
      await tester.tap(find.byTooltip('筛选条件'));
      await pumpRealIo(tester);
      await tester.pumpAndSettle();
      await tester
          .tap(action == '关闭' ? find.byTooltip('关闭') : find.text(action));
      await pumpRealIo(tester);
      await tester.pumpAndSettle();
      expect(fakeHost.searches, action == '关闭' ? 1 : 2);
    }
  });

  testWidgets('bookshelf uses its pane width for header and fixed column grids', (tester) async {
    seedSampleLibrary();
    lib.setGridColumns(10);
    await setViewport(tester, const Size(1450, 840));
    for (final width in [420.0, 790.0, 1400.0]) {
      await tester.pumpWidget(MaterialApp(home: Center(child: SizedBox(
        width: width, child: Bookshelf(tab: 0, library: lib)))));
      await pumpRealIo(tester);
      await tester.pumpAndSettle();
      expect(find.text('内置引擎'), findsNothing);
      expect(tester.getSize(find.text('书架').first).width, greaterThan(30));
      final grid = tester.widget<GridView>(find.byType(GridView).first);
      final columns = (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount).crossAxisCount;
      expect(columns, width == 1400 ? 10 : lessThan(10));
      expect(lib.gridColumns, 10);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('updates and history open detail routes, without opening reader',
      (tester) async {
    seedSampleLibrary();
    for (final tab in [1, 2]) {
      await tester.pumpWidget(wrapBookshelf(tab));
      await pumpRealIo(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alpha Manga').first);
      await tester.pumpAndSettle();
      expect(find.byTooltip('章节多选'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byTooltip('章节多选'), findsNothing);
    }
  });

  testWidgets('classic shelf menu ignores a selection made after locking',
      (tester) async {
    final prefs = SuwayomiService.instance;
    final saved = (prefs.appLockEnabled, prefs.appUnlocked);
    addTearDown(() {
      prefs.appLockEnabled = saved.$1;
      prefs.appUnlocked = saved.$2;
    });
    seedSampleLibrary();
    await tester.pumpWidget(wrapBookshelf(0));
    await pumpRealIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ClassicMangaCard).first,
        buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.text('下载未读 (5 话)'), findsOneWidget);
    prefs.appLockEnabled = true;
    prefs.appUnlocked = false;
    await tester.tap(find.text('全部标为已读'));
    await tester.pumpAndSettle();
    expect(
        lib.chapters(lib.books.single['id']).every((ch) => ch['finished'] == 0),
        isTrue);
  });

  testWidgets(
      'stats, calendar, errors and download pages work with a populated library',
      (tester) async {
    seedSampleLibrary();
    lib.recordUpdateError('Alpha Manga', 'timeout',
        bookId: lib.books.single['id']);
    lib.pauseDownloads();
    lib.enqueueUnreadDownloads(lib.books.single['id']);
    await setViewport(tester, const Size(1000, 850));
    await tester.pumpWidget(wrapBookshelf(4));
    await tester.pumpAndSettle();
    for (final (link, title) in const [
      ('下载队列', '搜索漫画或章节'),
      ('已下载漫画', '漫画操作'),
      ('下载与更新设置', '自定义全局 User-Agent'),
      ('统计', '阅读活跃度与连续打卡'),
      ('库更新错误', '清除记录'),
      ('更新日历', '预计更新'),
    ]) {
      await tester.scrollUntilVisible(
        find.text(link).first,
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      if (link == '更新日历') {
        expect(find.text('相关推荐'), findsNothing);
      }
      await tester.tap(find.text(link).first);
      await pumpRealIo(tester);
      await tester.pumpAndSettle();
      if (link == '已下载漫画' || link == '库更新错误') {
        expect(find.byTooltip(title), findsOneWidget);
      } else {
        expect(find.text(title), findsWidgets);
      }
      if (link == '库更新错误') {
        await tester.tap(find.byTooltip(title));
        await tester.pumpAndSettle();
        expect(lib.updateErrors, isEmpty);
      }
      if (link == '更新日历') {
        await tester.tap(find.text('最近更新'));
        await tester.pumpAndSettle();
        await pumpRealIo(tester);
        expect(find.text('Alpha Manga'), findsWidgets);
      }
      if (link == '下载队列') {
        final first = lib.downloadQueue.first;
        await tester.tap(find.byTooltip('移到队尾').first);
        await tester.pumpAndSettle();
        expect(lib.downloadQueue.last.chapterId, first.chapterId);
      }
      expect(tester.takeException(), isNull, reason: link);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('four shelf filter tabs change display and grouping',
      (tester) async {
    seedSampleLibrary();
    await tester.pumpWidget(wrapBookshelf(0));
    await pumpRealIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('分类与筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, '显示'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '纯封面'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, '分组'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '按追踪状态'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看书架'));
    await tester.pumpAndSettle();
    expect(find.text('未追踪'), findsOneWidget);
    expect(
        tester
            .widget<ClassicMangaCard>(find.byType(ClassicMangaCard))
            .showTitleOverlay,
        isFalse);
  });

  test('chapter update policy, duplicate reuploads and queue cap', () async {
    seedSampleLibrary();
    final b = lib.books.single;
    final id = b['id'] as int;
    lib.setOption('updates.excludeUnread', '1');
    expect(lib.shouldUpdateBook(id), isFalse);
    lib.setOption('updates.excludeUnread', '0');
    expect(lib.shouldUpdateBook(id), isTrue);
    lib.pauseDownloads();
    lib.setOption('updates.autoDownload', '1');
    lib.setOption('updates.ignoreReuploads', '1');
    lib.setOption('updates.limit', '1');
    fakeHost.latestChapters = [
      ...lib.chapters(id),
      for (final n in [2, 3, 4]) {'url': 'new-$n', 'name': '新增 $n', 'number': n}
    ];
    expect(await lib.updateBook(b), 3);
    expect(lib.downloadQueue.single.chapterName, '新增 4');
    expect(await lib.updateBook(b), 0);
    expect(lib.downloadQueue, hasLength(1));
  });

  test('retention mode protects current chapter and bookmarks', () async {
    seedSampleLibrary();
    final chapters = lib.chapters(lib.books.single['id']);
    final first = chapters.first['id'] as int;
    final second = chapters[1]['id'] as int;
    lib.setRetentionMode(2);
    lib.progress(first, 10, 10, finished: true);
    expect(lib.offlineDirectory(first), isNotNull);
    lib.bookmark(first, true);
    lib.progress(second, 10, 10, finished: true);
    expect(lib.offlineDirectory(first), isNotNull);
    lib.bookmark(first, false);
    lib.progress(second, 10, 10, finished: true);
    for (var i = 0; i < 30 && lib.offlineDirectory(first) != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(lib.offlineDirectory(first), isNull);
  });
}
