import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/suwayomi/suwayomi_privacy_advanced_pages.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:pica_comic/suwayomi/suwayomi_settings_sections.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBackupHost extends ExtensionHost {
  _FakeBackupHost(
    super.home, {
    required this.onReadBackup,
  });

  final Future<JsonMap> Function(String path) onReadBackup;

  @override
  Future<JsonMap> readBackup(String path) => onReadBackup(path);

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final prevOverrides = HttpOverrides.current;

  setUpAll(() => HttpOverrides.global = null);
  tearDownAll(() => HttpOverrides.global = prevOverrides);

  late Directory root;
  late Library lib;

  setUp(() {
    root = Directory.systemTemp.createTempSync('gap_backup_dav_cf_');
    lib = Library(root);
  });

  tearDown(() async {
    EmbeddedSettingsBridge.library = null;
    await lib.host.close();
    lib.dispose();
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  group('A02 .tachibk backup preview and detailed import', () {
    test('importBackup restores note and all 7 tracker services', () async {
      final startedMs = DateTime.utc(2024, 5, 10, 12).millisecondsSinceEpoch;
      final finishedMs = DateTime.utc(2024, 6, 20, 8).millisecondsSinceEpoch;
      final backupData = <String, dynamic>{
        'total': 1,
        'books': [
          {
            'source': '42',
            'url': '/manga/seven-trackers',
            'title': '七平台测试漫画',
            'cover': 'https://example.com/cover.jpg',
            'labels': ['收藏', '追更'],
            'note': '我的备注内容',
            'tracking': [
              {
                'syncId': 1,
                'mediaId': 101,
                'title': 'MAL Title',
                'lastChapterRead': 3.6,
                'status': 1,
                'score': 7.5,
                'startedReadingDate': startedMs,
                'finishedReadingDate': 0,
                'private': false,
              },
              {
                'syncId': 2,
                'service': 'anilist',
                'mediaId': 102,
                'title': 'AniList Title',
                'lastChapterRead': 12.2,
                'status': 2,
                'score': 9.0,
                'startedReadingDate': startedMs,
                'finishedReadingDate': finishedMs,
                'private': true,
              },
              {
                'syncId': 3,
                'mediaId': 103,
                'title': 'Kitsu Title',
                'lastChapterRead': 5.0,
                'status': 3,
                'score': 8.0,
                'startedReadingDate': 0,
                'finishedReadingDate': 0,
                'private': false,
              },
              {
                'syncId': 4,
                'mediaId': 104,
                'title': 'Shikimori Title',
                'lastChapterRead': 2.0,
                'status': 4,
                'score': 4.0,
                'startedReadingDate': 0,
                'finishedReadingDate': 0,
                'private': false,
              },
              {
                'syncId': 5,
                'mediaId': 105,
                'title': 'Bangumi Title',
                'lastChapterRead': 0.0,
                'status': 5,
                'score': 6.0,
                'startedReadingDate': 0,
                'finishedReadingDate': 0,
                'private': false,
              },
              {
                'syncId': 7,
                'service': 'mangaupdates',
                'mediaId': 106,
                'title': 'MangaUpdates Title',
                'lastChapterRead': 8.5,
                'status': 6,
                'score': 8.5,
                'startedReadingDate': startedMs,
                'finishedReadingDate': 0,
                'private': false,
              },
              {
                'syncId': 11,
                'service': 'mangabaka',
                'mediaId': 107,
                'title': 'MangaBaka Title',
                'lastChapterRead': -3.0,
                'status': 2,
                'score': 10.0,
                'startedReadingDate': 0,
                'finishedReadingDate': finishedMs,
                'private': true,
              },
            ],
            'chapters': [
              {
                'url': '/manga/seven-trackers/c1',
                'name': '第 1 话',
                'page': 5,
                'visited': 1000,
                'finished': 1,
                'bookmark': 1,
              },
            ],
          },
        ],
      };
      lib.dispose();
      final fakeHost =
          _FakeBackupHost(root, onReadBackup: (_) async => backupData);
      lib = Library(root, host: fakeHost);

      final result = await lib.importBackup('dummy.tachibk');
      expect(result.added, 1);
      expect(result.skipped, 0);

      final bookId = lib.books.single['id'] as int;
      expect(lib.bookMeta(bookId)['note'], '我的备注内容');
      expect(lib.labels(bookId), containsAll(['收藏', '追更']));

      final mal = lib.serviceTrack(bookId, 'mal')!;
      expect(mal['media'], 101);
      expect(mal['synced'], 3);
      expect(lib.serviceTrackProgress(bookId, 'mal'), closeTo(3.6, 1e-6));
      expect(mal['status'], 'reading');
      expect(mal['score'], 7.5);
      expect(mal['startDate'], '2024-05-10');
      expect(mal['finishDate'], '');
      expect(mal['private'], isFalse);

      final ani = lib.serviceTrack(bookId, 'anilist')!;
      expect(ani['media'], 102);
      expect(ani['synced'], 12);
      expect(lib.serviceTrackProgress(bookId, 'anilist'), closeTo(12.2, 1e-6));
      expect(ani['status'], 'completed');
      expect(ani['score'], 9.0);
      expect(ani['startDate'], '2024-05-10');
      expect(ani['finishDate'], '2024-06-20');
      expect(ani['private'], isTrue);

      expect(lib.serviceTrack(bookId, 'kitsu')!['status'], 'on_hold');
      expect(lib.serviceTrack(bookId, 'shikimori')!['status'], 'dropped');
      expect(lib.serviceTrack(bookId, 'bangumi')!['status'], 'plan_to_read');
      expect(lib.serviceTrack(bookId, 'mangaupdates')!['status'], 'reading');
      expect(lib.serviceTrack(bookId, 'mangaupdates')!['synced'], 8);
      expect(lib.serviceTrackProgress(bookId, 'mangaupdates'), closeTo(8.5, 1e-6));
      expect(lib.serviceTrack(bookId, 'mangabaka')!['status'], 'completed');
      expect(lib.serviceTrack(bookId, 'mangabaka')!['synced'], 0);
      expect(lib.serviceTrack(bookId, 'mangabaka')!['private'], isTrue);
    });

    test(
        'previewBackup counts fields and importBackupDetailed merges without overwriting or regressing',
        () async {
      // Seed local library with 2 existing books.
      lib.merge({
        'format': 'yomihime/1',
        'books': [
          {
            'source': '42',
            'url': '/manga/existing-filled',
            'title': '已有且有备注与追踪',
            'cover': '',
            'labels': ['原分类'],
            'chapters': [
              {
                'url': '/manga/existing-filled/c1',
                'name': '第 1 话',
                'ordinal': 0,
                'added': 0,
                'page': 8,
                'total': 0,
                'visited': 500,
                'finished': 1,
                'bookmark': 1,
              },
              {
                'url': '/manga/existing-filled/c2',
                'name': '第 2 话',
                'ordinal': 1,
                'added': 0,
                'page': 2,
                'total': 0,
                'visited': 100,
                'finished': 0,
                'bookmark': 0,
              },
            ],
          },
          {
            'source': '42',
            'url': '/manga/existing-blank',
            'title': '已有但备注为空',
            'cover': '',
            'labels': <String>[],
            'chapters': <JsonMap>[],
          },
        ],
      });
      final filledId = lib.rows(
        'SELECT id FROM books WHERE url=?',
        ['/manga/existing-filled'],
      ).single['id'] as int;
      lib.setBookNote(filledId, '本地原始备注');
      lib.bindServiceTrack(filledId, 'anilist', 999, title: 'Local Ani');

      final incoming = <String, dynamic>{
        'total': 4, // 1 non-online filtered out
        'books': [
          {
            'source': '42',
            'url': '/manga/existing-filled',
            'title': '已有且有备注与追踪',
            'cover': '',
            'labels': ['备份分类'],
            'note': '备份新备注（不应覆盖）',
            'tracking': [
              {
                'syncId': 2,
                'mediaId': 222,
                'title': 'Backup Ani (should not overwrite)',
                'lastChapterRead': 99,
                'status': 2,
                'score': 10,
              },
              {
                'syncId': 1,
                'mediaId': 111,
                'title': 'New MAL',
                'lastChapterRead': 4,
                'status': 1,
                'score': 8,
              },
            ],
            'chapters': [
              {
                // Older visited, finished=0, bookmark=0 -> must NOT regress.
                'url': '/manga/existing-filled/c1',
                'name': '第 1 话',
                'page': 1,
                'visited': 100,
                'finished': 0,
                'bookmark': 0,
              },
              {
                // Newer visited -> page updates, bookmark upgrades to 1.
                'url': '/manga/existing-filled/c2',
                'name': '第 2 话',
                'page': 7,
                'visited': 900,
                'finished': 0,
                'bookmark': 1,
              },
              {
                // Missing chapter -> inserted.
                'url': '/manga/existing-filled/c3',
                'name': '第 3 话',
                'page': 1,
                'visited': 0,
                'finished': 0,
                'bookmark': 0,
              },
            ],
          },
          {
            'source': '42',
            'url': '/manga/existing-blank',
            'title': '已有但备注为空',
            'cover': '',
            'labels': ['补全分类'],
            'note': '补全的备注',
            'tracking': [
              {
                'syncId': 5,
                'mediaId': 555,
                'title': 'BGM',
                'lastChapterRead': 2,
                'status': 5,
              },
            ],
            'chapters': <JsonMap>[],
          },
          {
            'source': '42',
            'url': '/manga/brand-new',
            'title': '全新作品',
            'cover': '',
            'labels': ['新分类'],
            'note': '新作品备注',
            'tracking': <JsonMap>[],
            'chapters': <JsonMap>[],
          },
        ],
      };

      lib.dispose();
      final fakeHost =
          _FakeBackupHost(root, onReadBackup: (_) async => incoming);
      lib = Library(root, host: fakeHost);

      final preview = await lib.previewBackup('dummy.tachibk');
      expect(preview['total'], 4);
      expect(preview['newBooks'], 1);
      expect(preview['existingBooks'], 2);
      expect(preview['notesCount'], 3);
      expect(preview['tracksCount'], 3);
      expect(preview['conflicts'], hasLength(2));

      final detailed = await lib.importBackupDetailed(
        'dummy.tachibk',
        mergeExisting: true,
        importNotes: true,
        importTracks: true,
      );
      expect(detailed['total'], 4);
      expect(detailed['added'], 1);
      expect(detailed['merged'], 2);
      expect(detailed['skipped'], 1); // 1 non-online
      expect(detailed['notesRestored'], 2); // blank + brand-new
      expect(detailed['tracksRestored'], 2); // missing MAL + BGM on blank
      expect(lib.books, hasLength(3)); // no duplicates

      // Filled book preserved local note & anilist, added label & MAL.
      expect(lib.bookMeta(filledId)['note'], '本地原始备注');
      expect(lib.labels(filledId), containsAll(['原分类', '备份分类']));
      expect(lib.serviceTrack(filledId, 'anilist')!['media'], 999);
      expect(lib.serviceTrack(filledId, 'mal')!['media'], 111);

      final chapters = {
        for (final ch in lib.chapters(filledId)) ch['url'] as String: ch,
      };
      expect(chapters, hasLength(3));
      expect(chapters['/manga/existing-filled/c1']!['page'], 8);
      expect(chapters['/manga/existing-filled/c1']!['visited'], 500);
      expect(chapters['/manga/existing-filled/c1']!['finished'], 1);
      expect(chapters['/manga/existing-filled/c1']!['bookmark'], 1);
      expect(chapters['/manga/existing-filled/c2']!['page'], 7);
      expect(chapters['/manga/existing-filled/c2']!['visited'], 900);
      expect(chapters['/manga/existing-filled/c2']!['bookmark'], 1);
      expect(chapters.containsKey('/manga/existing-filled/c3'), isTrue);

      final blankId = lib.rows(
        'SELECT id FROM books WHERE url=?',
        ['/manga/existing-blank'],
      ).single['id'] as int;
      expect(lib.bookMeta(blankId)['note'], '补全的备注');
      expect(lib.serviceTrack(blankId, 'bangumi')!['media'], 555);
    });
  });

  group('A03 legacy WebDAV migration', () {
    test(
        'preview omits notes/tracks from skippedFields and migrate merges safely without mutating remote',
        () async {
      final methods = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        methods.add('${req.method} ${req.uri.path}');
        if (req.uri.path == '/dav/yomihime_sync.tachibk') {
          req.response.statusCode = 200;
          req.response.headers.set('etag', '"dav-etag-1"');
          req.response.add([1, 2, 3, 4]);
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      lib.merge({
        'format': 'yomihime/1',
        'books': [
          {
            'source': '42',
            'url': '/legacy/existing',
            'title': 'Existing',
            'cover': '',
            'labels': <String>[],
            'chapters': <JsonMap>[],
          },
        ],
      });
      final existingId = lib.rows(
        'SELECT id FROM books WHERE url=?',
        ['/legacy/existing'],
      ).single['id'] as int;
      lib.setBookNote(existingId, '保留的本地备注');

      final davPayload = <String, dynamic>{
        'total': 3, // 1 non-online
        'books': [
          {
            'source': '42',
            'url': '/legacy/existing',
            'title': 'Existing',
            'cover': '',
            'labels': ['迁移标签'],
            'note': '不应覆盖',
            'tracking': [
              {
                'syncId': 2,
                'mediaId': 701,
                'title': 'Ani',
                'lastChapterRead': 5,
                'status': 1,
              },
            ],
            'chapters': <JsonMap>[],
          },
          {
            'source': '42',
            'url': '/legacy/new',
            'title': 'New Legacy',
            'cover': '',
            'labels': ['新标签'],
            'note': '迁移备注',
            'tracking': [
              {
                'syncId': 1,
                'mediaId': 702,
                'title': 'MAL',
                'lastChapterRead': 3,
                'status': 2,
                'score': 8.0,
              },
            ],
            'chapters': [
              {
                'url': '/legacy/new/c1',
                'name': 'Ch 1',
                'page': 4,
                'visited': 200,
                'finished': 1,
                'bookmark': 0,
              },
            ],
          },
        ],
      };

      lib.dispose();
      final fakeHost =
          _FakeBackupHost(root, onReadBackup: (_) async => davPayload);
      lib = Library(root, host: fakeHost);
      lib.setOption('dav', 'http://127.0.0.1:${server.port}/dav');

      final preview = await lib.previewLegacyDavMigration();
      expect(preview['total'], 3);
      expect(preview['newBooks'], 1);
      expect(preview['existingBooks'], 1);
      expect(preview['notesCount'], 2);
      expect(preview['tracksCount'], 2);
      expect(preview['skippedFields'], equals(['nonOnlineBooks']));
      expect(preview['skippedFields'], isNot(contains('notes')));
      expect(preview['skippedFields'], isNot(contains('tracks')));

      final result = await lib.migrateLegacyDavSync(
        confirmed: true,
        mergeExisting: true,
        importNotes: true,
        importTracks: true,
      );
      expect(File(result['backupPath'] as String).existsSync(), isTrue);
      expect(result['added'], 1);
      expect(result['merged'], 1);
      expect(result['skipped'], 1);
      expect(result['notesRestored'], 1);
      expect(result['tracksRestored'], 2);
      expect(result['etag'], '"dav-etag-1"');
      expect(result['backupFile'], 'yomihime_sync.tachibk');
      expect(
        methods.any((m) => m.startsWith('PUT ') || m.startsWith('DELETE ')),
        isFalse,
      );

      expect(lib.bookMeta(existingId)['note'], '保留的本地备注');
      expect(lib.serviceTrack(existingId, 'anilist')!['media'], 701);

      final newId = lib.rows(
        'SELECT id FROM books WHERE url=?',
        ['/legacy/new'],
      ).single['id'] as int;
      expect(lib.bookMeta(newId)['note'], '迁移备注');
      expect(lib.serviceTrack(newId, 'mal')!['status'], 'completed');
    });
  });

  group('A04 conservative interval and image throttle settings', () {
    test('Library persists and clamps interval and image throttle across reopen',
        () async {
      expect(lib.conservativeIntervalMs, 800);
      expect(lib.conservativeThrottleImages, isFalse);

      lib.setConservativeIntervalMs(50);
      expect(lib.conservativeIntervalMs, 100);
      lib.setConservativeIntervalMs(25000);
      expect(lib.conservativeIntervalMs, 10000);
      lib.setConservativeIntervalMs(1200);
      lib.setConservativeThrottleImages(true);

      await lib.host.close();
      lib.dispose();

      lib = Library(root);
      expect(lib.conservativeIntervalMs, 1200);
      expect(lib.conservativeThrottleImages, isTrue);
    });

    testWidgets(
        'SuwayomiAdvancedSettingsPage syncs interval and image throttle to EmbeddedSettingsBridge.library',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final service = SuwayomiService.instance;
      service.setEmbeddedModeForTesting(true);
      await service.setCloudflarePolicy(
        conservativeMode: true,
        minIntervalMs: 800,
        throttleImages: false,
      );
      EmbeddedSettingsBridge.library = lib;
      lib.setConservativeRequests(true);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SuwayomiAdvancedSettingsPage(embedded: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('UI 与 JVM 工作进程'), findsOneWidget);

      // Scroll to reveal controls if needed and tap interval dropdown.
      final dropdownFinder = find.byType(DropdownButton<int>);
      await tester.ensureVisible(dropdownFinder);
      await tester.tap(dropdownFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.text('1200 ms').last);
      await tester.pumpAndSettle();
      expect(lib.conservativeIntervalMs, 1200);

      final imageSwitch = find.widgetWithText(SwitchListTile, '同时限制图片请求间隔');
      await tester.ensureVisible(imageSwitch);
      await tester.tap(imageSwitch);
      await tester.pumpAndSettle();
      expect(lib.conservativeThrottleImages, isTrue);
    });
  });

  group('KOReader copy accuracy', () {
    test('koSync error for non-CBZ/ZIP mentions filename and content-hash modes',
        () async {
      lib.merge({
        'format': 'yomihime/1',
        'books': [
          {
            'source': '42',
            'url': '/online/book',
            'title': 'Online Book',
            'cover': '',
            'labels': <String>[],
            'chapters': [
              {
                'url': '/online/book/c1',
                'name': 'Ch 1',
                'ordinal': 0,
                'added': 0,
                'page': 1,
                'total': 0,
                'visited': 0,
                'finished': 0,
                'bookmark': 0,
              },
            ],
          },
        ],
      });
      final ch = lib.chapters(lib.books.single['id'] as int).single;
      await expectLater(
        lib.koSync(ch, push: false),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('文件名'), contains('内容哈希')),
          ),
        ),
      );
    });
  });
}
