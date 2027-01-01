import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/embedded/classic_more_pages.dart';
import 'package:pica_comic/embedded/extension_host.dart' show JsonMap;
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/suwayomi/gamepad_console.dart';
import 'package:pica_comic/suwayomi/gamepad_focus.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';

class _FakeMoreLibrary extends Library {
  _FakeMoreLibrary(super.home);

  final List<DownloadTask> fakeQueue = <DownloadTask>[];
  bool fakePaused = false;
  final List<JsonMap> fakeUpdateErrors = <JsonMap>[];
  final List<JsonMap> retriedErrors = <JsonMap>[];
  final List<int> cancelledChapters = <int>[];

  @override
  List<DownloadTask> get downloadQueue => fakeQueue;

  @override
  bool get downloadsPaused => fakePaused;

  @override
  void pauseDownloads() {
    fakePaused = true;
    notifyListeners();
  }

  @override
  void resumeDownloads() {
    fakePaused = false;
    notifyListeners();
  }

  @override
  void cancelDownload(int chapterId) {
    cancelledChapters.add(chapterId);
    fakeQueue.removeWhere((t) => t.chapterId == chapterId);
    notifyListeners();
  }

  @override
  void moveDownloadToTop(int chapterId) {
    final idx = fakeQueue.indexWhere((t) => t.chapterId == chapterId);
    if (idx <= 0) return;
    final task = fakeQueue.removeAt(idx);
    fakeQueue.insert(0, task);
    notifyListeners();
  }

  @override
  void moveDownloadToEnd(int chapterId) {
    final idx = fakeQueue.indexWhere((t) => t.chapterId == chapterId);
    if (idx < 0 || idx == fakeQueue.length - 1) return;
    final task = fakeQueue.removeAt(idx);
    fakeQueue.add(task);
    notifyListeners();
  }

  @override
  void reorderDownloadVisible(int chapterId, int delta) {
    final idx = fakeQueue.indexWhere((t) => t.chapterId == chapterId);
    if (idx < 0) return;
    final target = (idx + delta).clamp(0, fakeQueue.length - 1);
    if (target == idx) return;
    final task = fakeQueue.removeAt(idx);
    fakeQueue.insert(target, task);
    notifyListeners();
  }

  @override
  List<JsonMap> get updateErrors => fakeUpdateErrors;

  @override
  void clearUpdateError(JsonMap error) {
    fakeUpdateErrors.remove(error);
    notifyListeners();
  }

  @override
  void clearUpdateErrors() {
    fakeUpdateErrors.clear();
    notifyListeners();
  }

  @override
  Future<void> retryUpdateError(JsonMap error) async {
    retriedErrors.add(error);
  }

  void seedSampleData() {
    final now = DateTime.now();
    final d14 = now.subtract(const Duration(days: 14)).millisecondsSinceEpoch;
    final d7 = now.subtract(const Duration(days: 7)).millisecondsSinceEpoch;
    final d1 = now.subtract(const Duration(days: 1)).millisecondsSinceEpoch;

    db.execute(
      '''INSERT OR REPLACE INTO books(id, source, url, title, cover, favorite)
         VALUES (1, 'src_a', '/book/1', '星辰物语', '', 1)''',
    );
    db.execute(
      '''INSERT OR REPLACE INTO book_meta(book, author, artist, description, genres, status, note)
         VALUES (1, '白鸟', '白鸟', '奇幻冒险故事', '["奇幻","冒险"]', 1, '')''',
    );

    db.execute(
      '''INSERT OR REPLACE INTO books(id, source, url, title, cover, favorite)
         VALUES (2, 'src_a', '/book/2', '星辰外传', '', 1)''',
    );
    db.execute(
      '''INSERT OR REPLACE INTO book_meta(book, author, artist, description, genres, status, note)
         VALUES (2, '白鸟', '白鸟', '同世界观外传', '["奇幻","冒险"]', 1, '')''',
    );

    db.execute(
      '''INSERT OR REPLACE INTO chapters(id, book, url, name, ordinal, added, active, page, total, visited, finished, bookmark, offline)
         VALUES (101, 1, '/book/1/ch1', '第 1 话', 1, ?, 1, 20, 20, ?, 1, 0, ?)''',
      [d14, d1, '${home.path}/offline/101'],
    );
    db.execute(
      '''INSERT OR REPLACE INTO chapters(id, book, url, name, ordinal, added, active, page, total, visited, finished, bookmark, offline)
         VALUES (102, 1, '/book/1/ch2', '第 2 话', 2, ?, 1, 1, 18, 0, 0, 0, NULL)''',
      [d7],
    );
    db.execute(
      '''INSERT OR REPLACE INTO chapter_meta(chapter, number, marked, scanlator, uploaded, status_updated)
         VALUES (101, 1.0, 0, '', ?, 0)''',
      [d14],
    );
    db.execute(
      '''INSERT OR REPLACE INTO chapter_meta(chapter, number, marked, scanlator, uploaded, status_updated)
         VALUES (102, 2.0, 0, '', ?, 0)''',
      [d7],
    );

    fakeQueue.addAll([
      DownloadTask(
        chapterId: 201,
        bookId: 1,
        bookTitle: '星辰物语',
        chapterName: '第 3 话',
        status: 'queued',
        progress: 0.0,
      ),
      DownloadTask(
        chapterId: 202,
        bookId: 1,
        bookTitle: '星辰物语',
        chapterName: '第 4 话',
        status: 'failed',
        progress: 0.25,
        error: '网络超时',
      ),
    ]);

    fakeUpdateErrors.add(<String, dynamic>{
      'bookId': 1,
      'book': '星辰物语',
      'message': '图源响应超时',
      'time': '12:30',
    });
  }
}

void main() {
  final temp = Directory.systemTemp.createTempSync('pad-more-pages-');
  App.dataPath = temp.path;
  tearDownAll(() => temp.delete(recursive: true));

  final pad = XboxGamepadService.instance;

  setUp(() {
    pad.console.value = true;
    pad.detailMenus.clear();
    pad.detailPageSteps.clear();
  });

  tearDown(() {
    pad.console.value = false;
    pad.detailMenus.clear();
    pad.detailPageSteps.clear();
  });

  testWidgets(
      'EmbeddedDownloadQueuePage renders PadShell with zero overflow and opens long-press menu',
      (tester) async {
    final lib = _FakeMoreLibrary(temp)..seedSampleData();
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
    });

    for (final size in const [Size(1024, 680), Size(640, 680)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        MaterialApp(
          home: EmbeddedDownloadQueuePage(library: lib),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PadShell), findsOneWidget);
      expect(find.text('下载队列'), findsOneWidget);
      expect(find.text('星辰物语 · 第 3 话'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // Long press on queue item opens PadMenu.
    await tester.longPress(find.text('星辰物语 · 第 3 话'));
    await tester.pumpAndSettle();

    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('置顶'), findsOneWidget);
    expect(find.text('上移'), findsOneWidget);
    expect(find.text('下移'), findsOneWidget);
    expect(find.text('队尾'), findsOneWidget);
    expect(find.text('复制标题'), findsOneWidget);
    expect(find.text('移出队列'), findsOneWidget);

    await tester.tap(find.text('移出队列'));
    await tester.pumpAndSettle();
    expect(lib.cancelledChapters, contains(201));
    expect(find.text('星辰物语 · 第 3 话'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'EmbeddedDownloadedMangasPage renders PadShell with zero overflow and opens long-press menu',
      (tester) async {
    final lib = _FakeMoreLibrary(temp)..seedSampleData();
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
    });

    int? openedBookId;
    await tester.binding.setSurfaceSize(const Size(1024, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: EmbeddedDownloadedMangasPage(
          library: lib,
          onOpenBook: (id) async => openedBookId = id,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PadShell), findsOneWidget);
    expect(find.text('已下载漫画'), findsOneWidget);
    expect(find.text('星辰物语'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Long press opens PadMenu.
    await tester.longPress(find.text('星辰物语'));
    await tester.pumpAndSettle();

    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('打开详情'), findsOneWidget);
    expect(find.text('打开目录'), findsOneWidget);
    expect(find.text('复制标题'), findsOneWidget);
    expect(find.text('删除离线'), findsOneWidget);

    await tester.tap(find.text('打开详情'));
    await tester.pumpAndSettle();
    expect(openedBookId, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'EmbeddedStatsPage renders PadShell with zero overflow in console mode',
      (tester) async {
    final lib = _FakeMoreLibrary(temp)..seedSampleData();
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
    });

    for (final size in const [Size(1024, 680), Size(640, 680)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        MaterialApp(
          home: EmbeddedStatsPage(
            library: lib,
            onOpenBook: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PadShell), findsOneWidget);
      expect(find.text('阅读统计'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    addTearDown(() => tester.binding.setSurfaceSize(null));
  });

  testWidgets(
      'EmbeddedUpdateErrorsPage renders PadShell with zero overflow and opens long-press menu',
      (tester) async {
    final lib = _FakeMoreLibrary(temp)..seedSampleData();
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
    });

    int? openedBookId;
    await tester.binding.setSurfaceSize(const Size(1024, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: EmbeddedUpdateErrorsPage(
          library: lib,
          onOpenBook: (id) async => openedBookId = id,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PadShell), findsOneWidget);
    expect(find.text('库更新错误'), findsOneWidget);
    expect(find.text('星辰物语'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.longPress(find.text('星辰物语'));
    await tester.pumpAndSettle();

    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('重试'), findsWidgets);
    expect(find.text('打开详情'), findsOneWidget);
    expect(find.text('清除此条'), findsOneWidget);

    await tester.tap(find.text('打开详情'));
    await tester.pumpAndSettle();
    expect(openedBookId, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'EmbeddedUpdateCalendarPage renders PadShell, supports LB/RB tab switching, long-press menu, and clean disposal',
      (tester) async {
    final lib = _FakeMoreLibrary(temp)..seedSampleData();
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
    });

    int? openedBookId;
    await tester.binding.setSurfaceSize(const Size(1024, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: EmbeddedUpdateCalendarPage(
          library: lib,
          onOpenBook: (id) async => openedBookId = id,
          onUpdate: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PadShell), findsOneWidget);
    expect(find.text('更新日历'), findsOneWidget);
    expect(find.text('预计更新'), findsOneWidget);
    expect(find.text('最近更新'), findsOneWidget);
    expect(find.text('星辰物语'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Long press on forecast calendar item opens PadMenu.
    await tester.longPress(find.text('星辰物语'));
    await tester.pumpAndSettle();

    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('打开详情'), findsOneWidget);
    expect(find.text('立即检查更新'), findsOneWidget);

    await tester.tap(find.text('打开详情'));
    await tester.pumpAndSettle();
    expect(openedBookId, 1);

    // LB / RB via detailPageSteps switches between 预计更新 (0) and 最近更新 (1).
    expect(pad.detailPageSteps, hasLength(1));
    expect(tester.widget<PadShell>(find.byType(PadShell)).activeTab, 0);

    expect(pad.detailPageSteps.single(1), isTrue);
    await tester.pumpAndSettle();
    expect(tester.widget<PadShell>(find.byType(PadShell)).activeTab, 1);
    expect(tester.takeException(), isNull);

    expect(pad.detailPageSteps.single(-1), isTrue);
    await tester.pumpAndSettle();
    expect(tester.widget<PadShell>(find.byType(PadShell)).activeTab, 0);
    expect(tester.takeException(), isNull);

    // Clean disposal unregisters detailPageSteps handler.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(pad.detailPageSteps, isEmpty);
  });

  testWidgets(
      'EmbeddedRecommendationsPage renders PadShell with zero overflow and opens long-press menu',
      (tester) async {
    final lib = _FakeMoreLibrary(temp)..seedSampleData();
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
    });

    int? openedBookId;
    await tester.binding.setSurfaceSize(const Size(1024, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: EmbeddedRecommendationsPage(
          library: lib,
          seedBook: lib.book(1),
          onOpenBook: (id) async => openedBookId = id,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PadShell), findsOneWidget);
    expect(find.text('星辰外传'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Long press on recommended manga card PadTile opens PadMenu.
    await tester.longPress(
      find.ancestor(
        of: find.text('星辰外传'),
        matching: find.byType(PadTile),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('打开详情'), findsOneWidget);
    expect(find.text('移出书架'), findsOneWidget);
    expect(find.text('复制标题'), findsOneWidget);

    await tester.tap(find.text('打开详情'));
    await tester.pumpAndSettle();
    expect(openedBookId, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'EmbeddedSyncBackupPage renders PadShell with zero overflow in console mode',
      (tester) async {
    final lib = _FakeMoreLibrary(temp)..seedSampleData();
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
    });

    for (final size in const [Size(1024, 680), Size(640, 680)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        MaterialApp(
          home: EmbeddedSyncBackupPage(
            library: lib,
            onOpenServicesDialog: () async {},
            onOpenDav: () async {},
            onOpenBackupRestore: () async {},
            onOpenKoSync: () async {},
            onOpenTrackers: () async {},
            onOpenScheduledTasks: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PadShell), findsOneWidget);
      expect(find.text('备份、同步与追踪'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    addTearDown(() => tester.binding.setSurfaceSize(null));
  });
}
