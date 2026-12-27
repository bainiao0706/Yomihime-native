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
      [bookId, url, name, ordinal, ts, page, total, visited, finished, bookmark, offline],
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

  Widget wrapBookshelf(int tab, {ValueChanged<int>? onSelectTab}) => MaterialApp(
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

  testWidgets('history context menu changes the selected chapter only', (tester) async {
    await setViewport(tester, const Size(1280, 800));
    seedSampleLibrary();
    await tester.pumpWidget(wrapBookshelf(2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beta History Only'), buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加书签'));
    await tester.pumpAndSettle();
    expect(lib.recent(history:true).singleWhere(
        (c) => c['title'] == 'Beta History Only')['bookmark'], 1);
    expect(lib.recent(history:true).singleWhere(
        (c) => c['title'] == 'Alpha Manga')['bookmark'], 0);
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
    await tester.enterText(find.descendant(of: find.byType(Dialog),
        matching: find.byType(TextField)), '测试图源');
    await tester.pumpAndSettle();
    expect(find.text('图源'), findsOneWidget);
  });

  for (final size in const [Size(800, 600), Size(1280, 800)]) {
    testWidgets('Tab 0/1/2 render without RenderFlex overflow at ${size.width.toInt()}x${size.height.toInt()}',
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
    await tester.pumpAndSettle();

    expect(find.text('今天'), findsOneWidget);
    expect(find.text('昨天'), findsOneWidget);
    expect(find.text('更新日历'), findsOneWidget);
    expect(find.text('更新错误'), findsOneWidget);
    expect(find.text('1'), findsWidgets);

    await tester.tap(find.widgetWithText(ChoiceChip, '已下载'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 话'), findsOneWidget);
    expect(find.text('第 2 话 (A)'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, '未读'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 话'), findsOneWidget);

    await tester.tap(find.text('批量标为已读'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 话'), findsNothing);
  });

  testWidgets('history supports selecting multiple books and adding to shelf',
      (tester) async {
    await setViewport(tester, const Size(1280, 800));
    seedSampleLibrary();
    await tester.pumpWidget(wrapBookshelf(2));
    await tester.pumpAndSettle();
    for (final label in ['历史多选', '全选', '批量加入书架']) {
      await tester.tap(find.text(label));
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
    expect(find.text('Beta History Only'), findsOneWidget);
    expect(find.text('Alpha Manga'), findsNothing);

    await tester.tap(find.text('加入书架'));
    await tester.pumpAndSettle();
    expect(find.text('Beta History Only'), findsNothing);
  });

  testWidgets('Book detail shows duplicate badge, scanlator filter, PDF/refresh/copy actions, and chapter multi-select',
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

    await tester.tap(find.text('Alpha Manga').last);
    await tester.pumpAndSettle();

    // Duplicate badge shown for chapter number 2 group.
    expect(find.text('重复'), findsNWidgets(2));
    expect(find.byTooltip('导出为 PDF'), findsOneWidget);
    expect(find.byTooltip('刷新封面'), findsOneWidget);
    expect(find.byTooltip('相关推荐'), findsOneWidget);
    expect(find.byTooltip('在浏览器打开原网页'), findsOneWidget);
    expect(find.byTooltip('复制标题'), findsOneWidget);

    // Copy title
    await tester.tap(find.byTooltip('复制标题'));
    await tester.pumpAndSettle();
    expect(copiedText, 'Alpha Manga');

    // Refresh cover hits host
    final beforeCovers = fakeHost.coverRequests;
    await tester.tap(find.byTooltip('刷新封面'));
    await pumpRealIo(tester, rounds: 10);
    await tester.pumpAndSettle();
    expect(fakeHost.coverRequests, greaterThan(beforeCovers));

    // Export PDF creates a file
    await tester.tap(find.byTooltip('导出为 PDF'));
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
    await tester.tap(find.text('标为已读'));
    await tester.pumpAndSettle();
    final ch1 = lib
        .chapters(lib.books.firstWhere((b) => b['title'] == 'Alpha Manga')['id']
            as int)
        .firstWhere((c) => c['name'] == '第 1 话');
    expect(ch1['finished'], 1);
  });
}
