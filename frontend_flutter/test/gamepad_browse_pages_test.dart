import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/embedded/classic_browse_pages.dart';
import 'package:pica_comic/embedded/extension_host.dart' show JsonMap;
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/suwayomi/gamepad_console.dart';
import 'package:pica_comic/suwayomi/gamepad_focus.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';

class _FakeBrowseLibrary extends Library {
  _FakeBrowseLibrary(super.home) {
    if (!pinnedSources.contains('src_b')) {
      togglePinSource('src_b');
    }
  }

  final List<JsonMap> fakeSources = <JsonMap>[
    <String, dynamic>{'id': 'src_a', 'name': '星辰漫画', 'lang': 'zh'},
    <String, dynamic>{'id': 'src_b', 'name': '月光漫画', 'lang': 'zh'},
    <String, dynamic>{'id': 'src_c', 'name': '空图源', 'lang': 'zh'},
  ];

  final List<({String source, String query, int page, bool latest})>
      searchCalls = <({String source, String query, int page, bool latest})>[];

  int _nextBookId = 100;

  @override
  List<JsonMap> get sources => fakeSources;

  @override
  Future<int> add(JsonMap info, {bool favorite = true}) async => ++_nextBookId;

  @override
  Future<JsonMap> fetchDetails(JsonMap book) async => book;

  @override
  Future<JsonMap> search(
    String source,
    String text,
    int page, {
    JsonMap? filters,
    bool latest = false,
    Duration? timeout,
  }) async {
    searchCalls.add((source: source, query: text, page: page, latest: latest));
    if (source == 'src_c') {
      return <String, dynamic>{'items': const <JsonMap>[], 'more': false};
    }
    if (source == 'src_b') {
      return <String, dynamic>{
        'items': <JsonMap>[
          <String, dynamic>{
            'source': 'src_b',
            'title': '月下幻想',
            'url': '/b/1',
            'cover': '',
          },
        ],
        'more': false,
      };
    }
    final tag = latest ? '最新' : '热门';
    return <String, dynamic>{
      'items': <JsonMap>[
        <String, dynamic>{
          'source': 'src_a',
          'title': '$tag作品一',
          'url': '/a/${latest ? "latest" : "pop"}/1',
          'cover': '',
        },
        <String, dynamic>{
          'source': 'src_a',
          'title': '$tag作品二',
          'url': '/a/${latest ? "latest" : "pop"}/2',
          'cover': '',
        },
      ],
      'more': page == 1,
    };
  }
}

void main() {
  Finder padMenuItem(String label) => find.descendant(
        of: find.ancestor(
          of: find.text('快捷菜单'),
          matching: find.byType(ListView),
        ),
        matching: find.text(label),
      );

  final temp = Directory.systemTemp.createTempSync('pad-browse-pages-');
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
      'EmbeddedSourceBrowsePage console mode renders PadShell, steps LB/RB, opens menus and hot-switches',
      (tester) async {
    final lib = _FakeBrowseLibrary(temp);
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
    });

    await tester.binding.setSurfaceSize(const Size(1024, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var filterOpened = false;
    var prefsOpened = false;
    int? openedBookId;

    await tester.pumpWidget(
      MaterialApp(
        home: EmbeddedSourceBrowsePage(
          library: lib,
          sourceId: 'src_a',
          sourceName: '星辰漫画',
          onOpenBook: (id) async => openedBookId = id,
          onOpenFilters: (_, __, ___) async => filterOpened = true,
          onOpenSourcePrefs: (_) async => prefsOpened = true,
          onOpenWebViewLogin: (_) async {},
          onImportCookies: (_) async {},
          onManageCookies: (_) async {},
          onClearSession: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PadShell), findsOneWidget);
    expect(find.byType(PadSearchField), findsOneWidget);
    expect(find.byType(PadFilterChip), findsNWidgets(3));
    expect(find.text('星辰漫画'), findsOneWidget);
    expect(find.text('热门作品一'), findsOneWidget);
    expect(find.text('加载更多'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // LB / RB toggles 热门 <-> 最新 via detailPageSteps.
    expect(pad.detailPageSteps, hasLength(1));
    expect(pad.detailPageSteps.single(1), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('最新作品一'), findsOneWidget);
    expect(lib.searchCalls.last.latest, isTrue);

    // X / onHold on card PadTile opens showPadMenu.
    final cardTile = find.byKey(
      const ValueKey('console-browse-src_a|/a/latest/1-0'),
    );
    expect(cardTile, findsOneWidget);
    final tileWidget = tester.widget<PadTile>(cardTile);
    expect(tileWidget.preferred, isTrue);
    expect(tileWidget.onHold, isNotNull);
    tileWidget.onHold!.call();
    await tester.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    expect(padMenuItem('打开详情'), findsOneWidget);
    expect(padMenuItem('加入书架'), findsOneWidget);
    expect(padMenuItem('在浏览器打开'), findsOneWidget);
    expect(padMenuItem('复制标题'), findsOneWidget);

    await tester.tap(padMenuItem('打开详情'));
    await tester.pumpAndSettle();
    expect(openedBookId, isNotNull);

    // View / Guide opens source detail menu.
    expect(pad.detailMenus, hasLength(1));
    expect(pad.detailMenus.single(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('筛选条件'), findsOneWidget);
    expect(find.text('图源设置'), findsOneWidget);
    expect(find.text('WebView 登录'), findsOneWidget);
    expect(find.text('导入 Cookie'), findsOneWidget);
    expect(find.text('管理 Cookie'), findsOneWidget);
    expect(find.text('清除会话'), findsOneWidget);
    expect(find.text('鼠标模式'), findsOneWidget);

    await tester.tap(find.text('图源设置'));
    await tester.pumpAndSettle();
    expect(prefsOpened, isTrue);

    // Tap filter chip directly.
    await tester.tap(find.text('筛选'));
    await tester.pumpAndSettle();
    expect(filterOpened, isTrue);

    // Hot-switch to PC/classic mode and back.
    pad.console.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(PadShell), findsNothing);
    expect(find.byType(AppBar), findsOneWidget);
    expect(tester.takeException(), isNull);

    pad.console.value = true;
    await tester.pumpAndSettle();
    expect(find.byType(PadShell), findsOneWidget);

    // Verify clean dispose unregisters handlers.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(pad.detailMenus, isEmpty);
    expect(pad.detailPageSteps, isEmpty);
  });

  testWidgets(
      'EmbeddedGlobalSearchPage console mode cycles filters via LB/RB, supports X menu and multi-select with zero overflow',
      (tester) async {
    final lib = _FakeBrowseLibrary(temp);
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
    });

    for (final size in const [Size(1024, 680), Size(640, 680)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        MaterialApp(
          home: EmbeddedGlobalSearchPage(
            library: lib,
            initialQuery: '幻想',
            onOpenBook: (_) async {},
            onOpenSourceBrowse: (_, __) async {},
            onConfigureSources: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PadShell), findsOneWidget);
      expect(find.byType(PadSearchField), findsOneWidget);
      expect(find.text('全局搜索'), findsOneWidget);
      expect(find.text('星辰漫画'), findsOneWidget);
      expect(find.text('月光漫画'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // LB/RB cycles 全部可见 -> 已置顶 -> 仅有结果 -> 全部可见.
    expect(pad.detailPageSteps, hasLength(1));
    expect(pad.detailPageSteps.single(1), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('月光漫画'), findsOneWidget);
    expect(find.text('星辰漫画'), findsNothing);

    expect(pad.detailPageSteps.single(1), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('星辰漫画'), findsOneWidget);
    expect(find.text('月光漫画'), findsOneWidget);
    expect(find.text('空图源'), findsNothing);

    expect(pad.detailPageSteps.single(1), isTrue);
    await tester.pumpAndSettle();
    final verticalScrollable = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    await tester.scrollUntilVisible(
      find.text('空图源'),
      200,
      scrollable: verticalScrollable,
    );
    expect(find.text('空图源'), findsOneWidget);

    // Scroll back up to bring the first carousel card into view.
    final firstCard = find.byKey(
      const ValueKey('console-carousel-src_a-src_a|/a/pop/1-0'),
    );
    await tester.scrollUntilVisible(
      firstCard,
      -200,
      scrollable: verticalScrollable,
    );
    expect(firstCard, findsOneWidget);
    final cardTile = tester.widget<PadTile>(firstCard);
    expect(cardTile.preferred, isTrue);
    expect(cardTile.onHold, isNotNull);
    cardTile.onHold!.call();
    await tester.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('多选'), findsOneWidget);
    await tester.tap(find.text('多选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 项'), findsOneWidget);
    expect(find.text('退出多选'), findsOneWidget);

    // View / Guide opens global search menu with multi-select batch actions.
    expect(pad.detailMenus.single(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('来源顺序 / 筛选'), findsOneWidget);
    expect(find.text('退出多选'), findsWidgets);
    expect(find.text('批量加入书架（1）'), findsOneWidget);
    await tester.tap(padMenuItem('返回'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(pad.detailMenus, isEmpty);
    expect(pad.detailPageSteps, isEmpty);
  });

  testWidgets(
      'EmbeddedMigrateMangaPage console mode shows PadShell, X card menu and detail menu with zero overflow',
      (tester) async {
    final lib = _FakeBrowseLibrary(temp);
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
    });

    await tester.binding.setSurfaceSize(const Size(1024, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    JsonMap? selectedCandidate;

    await tester.pumpWidget(
      MaterialApp(
        home: EmbeddedMigrateMangaPage(
          library: lib,
          sourceBook: const <String, dynamic>{
            'id': 1,
            'source': 'src_a',
            'title': '月下幻想',
            'url': '/a/1',
          },
          onSelectCandidate: (_, candidate) async {
            selectedCandidate = candidate;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PadShell), findsOneWidget);
    expect(find.byType(PadSearchField), findsOneWidget);
    expect(find.text('迁移作品'), findsOneWidget);
    // Source src_a is excluded; src_b is shown.
    expect(find.text('月光漫画'), findsOneWidget);
    expect(find.text('星辰漫画'), findsNothing);
    expect(tester.takeException(), isNull);

    // X / onHold opens candidate menu and triggers migration callback.
    final candidateTile = find.byKey(
      const ValueKey('console-carousel-src_b-src_b|/b/1-0'),
    );
    expect(candidateTile, findsOneWidget);
    final tileWidget = tester.widget<PadTile>(candidateTile);
    expect(tileWidget.preferred, isTrue);
    expect(tileWidget.onHold, isNotNull);
    tileWidget.onHold!.call();
    await tester.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('迁移到此作品'), findsOneWidget);
    expect(find.text('复制标题'), findsOneWidget);

    await tester.tap(find.text('迁移到此作品'));
    await tester.pumpAndSettle();
    expect(selectedCandidate?['title'], '月下幻想');

    // View / Guide opens migrate menu.
    expect(pad.detailMenus, hasLength(1));
    expect(pad.detailMenus.single(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('快捷菜单'), findsOneWidget);
    expect(find.text('重新搜索'), findsOneWidget);
    expect(find.text('鼠标模式'), findsOneWidget);
    await tester.tap(padMenuItem('返回'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(pad.detailMenus, isEmpty);
  });
}
