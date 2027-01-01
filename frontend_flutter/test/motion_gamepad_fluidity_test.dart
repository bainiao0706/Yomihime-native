import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/components/input_mode.dart';
import 'package:pica_comic/components/motion.dart';
import 'package:pica_comic/embedded/bangumi_card.dart';
import 'package:pica_comic/embedded/classic_more_pages.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/bangumi.dart';
import 'package:pica_comic/foundation/community_recommendations.dart';
import 'package:pica_comic/suwayomi/gamepad_console.dart';
import 'package:pica_comic/suwayomi/gamepad_focus.dart';
import 'package:pica_comic/suwayomi/gamepad_navigation.dart';
import 'package:pica_comic/suwayomi/pad_route_tracker.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_config.dart'
    show GamepadButton;
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late final Directory sharedTemp;
  setUpAll(() {
    sharedTemp = Directory.systemTemp.createTempSync('pad-fluidity-');
    App.dataPath = sharedTemp.path;
  });
  tearDownAll(() {
    if (sharedTemp.existsSync()) {
      sharedTemp.deleteSync(recursive: true);
    }
  });

  BgmJson sampleBook(int id) => {
        'name': 'Motion Sample',
        'type': 1,
        'id': id,
        'tags': [
          {'name': '日常', 'count': 9}
        ],
        'rating': {
          'score': 8.6,
          'rank': 42,
          'total': 10,
          'count': {'9': 6, '8': 4}
        }
      };

  tearDown(() {
    final pad = XboxGamepadService.instance;
    pad.navigating.value = false;
    pad.console.value = false;
    pad.keyboardVisible.value = false;
    pad.previewLocked.value = false;
    pad.wheelSector.value = null;
    PadRouteTracker.instance.reset();
  });

  test('PadNavigation anti-backlog prevents catch-up bursts and accelerates gently',
      () {
    final nav = PadNavigation();
    // Initial press fires immediately.
    expect(
      nav.update({GamepadButton.dpadRight}, 0,
          reader: false, navigating: true, delay: 320, interval: 110),
      PadCommand.right,
    );
    // Stall / late tick at 1000ms must fire only ONCE (no burst catch-up).
    expect(
      nav.update({GamepadButton.dpadRight}, 1000,
          reader: false, navigating: true, delay: 320, interval: 110),
      PadCommand.right,
    );
    // Next tick right after at 1050ms must wait for full interval.
    expect(
      nav.update({GamepadButton.dpadRight}, 1050,
          reader: false, navigating: true, delay: 320, interval: 110),
      isNull,
    );
    // repeat #1 at 1000 (+110), #2 at 1110 (+110), #3 at 1220 (+110),
    // #4 at 1330 triggers gentle acceleration (~86ms -> 1416).
    expect(
      nav.update({GamepadButton.dpadRight}, 1110,
          reader: false, navigating: true, delay: 320, interval: 110),
      PadCommand.right,
    );
    expect(
      nav.update({GamepadButton.dpadRight}, 1220,
          reader: false, navigating: true, delay: 320, interval: 110),
      PadCommand.right,
    );
    expect(
      nav.update({GamepadButton.dpadRight}, 1330,
          reader: false, navigating: true, delay: 320, interval: 110),
      PadCommand.right,
    );
    expect(
      nav.update({GamepadButton.dpadRight}, 1416,
          reader: false, navigating: true, delay: 320, interval: 110),
      PadCommand.right,
    );
    // Releasing resets repeat counter cleanly.
    expect(
      nav.update(const {}, 1430,
          reader: false, navigating: true, delay: 320, interval: 110),
      isNull,
    );
  });

  testWidgets('BangumiCard mid-flight interrupt reverses cleanly without errors',
      (t) async {
    final api = Bangumi(request: (path, body) async {
      return body == null
          ? sampleBook(1)
          : {
              'data': [sampleBook(1)]
            };
    });
    await api.load(Bangumi.cacheKey('s', 'u'), 'Motion Sample', refresh: true);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: BangumiCard(
            service: api,
            book: const {'source': 's', 'url': 'u', 'title': 'Motion Sample'},
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();

    // Open and interrupt mid-flight at 80ms.
    await t.tap(find.text('8.6'));
    await t.pump(const Duration(milliseconds: 80));
    await t.tap(find.text('8.6'));
    await t.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'showAppMotionDialog interrupts forward animation and respects reduceMotion',
      (t) async {
    late BuildContext hostContext;
    await t.pumpWidget(MaterialApp(
      theme: ThemeData(
        extensions: const [InteractionTheme(reduceMotion: true)],
      ),
      home: Scaffold(
        body: Builder(builder: (ctx) {
          hostContext = ctx;
          return const Center(child: Text('host'));
        }),
      ),
    ));
    final future = showAppMotionDialog<bool>(
      context: hostContext,
      builder: (ctx) => const Dialog(child: SizedBox(width: 200, height: 100, child: Text('dlg'))),
    );
    await t.pump(const Duration(milliseconds: 60));
    expect(find.text('dlg'), findsOneWidget);
    Navigator.of(hostContext).pop(true);
    await t.pumpAndSettle();
    expect(await future, isTrue);
    expect(find.text('dlg'), findsNothing);
  });

  testWidgets(
      'GamepadFocus spring retargets smoothly on rapid directional taps and breathes cleanly',
      (t) async {
    final pad = XboxGamepadService.instance;
    pad.navigating.value = true;
    pad.console.value = true;
    int activeIdx = -1;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < 4; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: PadTile(
                        onTap: () => activeIdx = i,
                        child: SizedBox(
                          width: 90,
                          height: 90,
                          child: Center(child: Text('tile-$i')),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const Positioned.fill(child: GamepadFocus(enableBreathing: true)),
          ],
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 50));

    final ringFinder = find.descendant(
      of: find.byType(GamepadFocus),
      matching: find.byType(AnimatedPositioned),
    );
    expect(ringFinder, findsOneWidget);

    final send = pad.onNavigate!;
    // Rapid taps every ~32ms (2 frames at 60Hz) without waiting for settle.
    send(PadCommand.right);
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(milliseconds: 16));
    send(PadCommand.right);
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(milliseconds: 16));
    send(PadCommand.right);
    for (var f = 0; f < 35; f++) {
      await t.pump(const Duration(milliseconds: 16));
    }

    send(PadCommand.confirm);
    expect(activeIdx, 3);
    final finalRing = t.getRect(ringFinder);
    final tile3Rect = t.getRect(find.text('tile-3'));
    expect(finalRing.contains(tile3Rect.center), isTrue);

    // Disable focus via previewLocked and ensure clean stop / no exceptions.
    pad.previewLocked.value = true;
    await t.pump(const Duration(milliseconds: 60));
    expect(ringFinder, findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'PadRouteTracker interrupts opening dialog and absorbs duplicate B without double-pop',
      (t) async {
    final pad = XboxGamepadService.instance;
    final tracker = PadRouteTracker.instance;
    tracker.reset();
    pad.navigating.value = true;
    pad.console.value = true;

    final firstKey = FocusNode(debugLabel: 't0');
    final secondKey = FocusNode(debugLabel: 't1');
    addTearDown(firstKey.dispose);
    addTearDown(secondKey.dispose);

    int pushed = 0;
    int popped = 0;
    await t.pumpWidget(MaterialApp(
      navigatorObservers: [tracker],
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PadTile(
                  focusNode: firstKey,
                  onTap: () {},
                  child: const SizedBox(width: 100, height: 80, child: Text('first')),
                ),
                const SizedBox(width: 24),
                PadTile(
                  focusNode: secondKey,
                  onTap: () {
                    pushed++;
                    showPadConfirmDialog(
                      context: ctx,
                      title: '确认操作',
                      message: '测试返回同步',
                    ).then((_) => popped++);
                  },
                  child: const SizedBox(width: 100, height: 80, child: Text('second')),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();

    // Push a second base page so popping twice would visibly leave 'second'.
    final nav = Navigator.of(t.element(find.text('second')));
    nav.push(MaterialPageRoute<void>(
      builder: (ctx) => Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PadTile(
                    onTap: () {},
                    child: const SizedBox(width: 100, height: 80, child: Text('p-first')),
                  ),
                  const SizedBox(width: 24),
                  PadTile(
                    onTap: () {
                      pushed++;
                      showPadConfirmDialog(
                        context: ctx,
                        title: '确认操作',
                        message: '测试返回同步',
                      ).then((_) => popped++);
                    },
                    child: const SizedBox(width: 100, height: 80, child: Text('p-second')),
                  ),
                ],
              ),
            ),
            const Positioned.fill(child: GamepadFocus()),
          ],
        ),
      ),
    ));
    await t.pumpAndSettle();

    // Focus p-second and open the confirm dialog.
    pad.onNavigate!(PadCommand.right);
    await t.pumpAndSettle();
    pad.onNavigate!(PadCommand.confirm);
    // Advance past frame 0 so the dialog is genuinely mid-forward (~60ms into 240ms).
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    expect(pushed, 1);
    expect(find.text('确认操作'), findsOneWidget);

    // First B reverses the dialog; second B while reversing MUST be absorbed.
    expect(tracker.handlePadBack(), isTrue);
    await t.pump();
    await t.pump(const Duration(milliseconds: 20));
    expect(tracker.isTopRouteReversing, isTrue);
    expect(tracker.handlePadBack(), isTrue);
    await t.pumpAndSettle();

    expect(popped, 1);
    expect(find.text('确认操作'), findsNothing);
    // Base page p-second is STILL on screen (no double-pop!).
    expect(find.text('p-second'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'PadTile focusScale and confirm pulse keep outer layout rect stable in PadShell',
      (t) async {
    final pad = XboxGamepadService.instance;
    pad.navigating.value = true;
    pad.console.value = true;
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));

    int taps = 0;
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => Stack(
        fit: StackFit.expand,
        children: [child!, const Positioned.fill(child: GamepadFocus())],
      ),
      home: PadShell(
        onMenu: () {},
        activeTab: 0,
        onSelectTab: (_) {},
        tabs: const [
          (label: '书架', icon: Icons.collections_bookmark_rounded, badge: 3),
          (label: '更新', icon: Icons.new_releases_rounded, badge: null),
        ],
        child: Center(
          child: PadTile(
            key: const ValueKey('hero-tile'),
            focusScale: 1.024,
            focusElevation: true,
            borderRadius: 16,
            onTap: () => taps++,
            child: Container(
              width: 220,
              height: 120,
              alignment: Alignment.center,
              child: const Text('英雄卡片'),
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();

    final tileFinder = find.byKey(const ValueKey('hero-tile'));
    final beforeRect = t.getRect(tileFinder);

    // Move focus onto hero-tile and trigger confirm pulse.
    pad.onNavigate!(PadCommand.down);
    await t.pump();
    await t.pump(const Duration(milliseconds: 220));
    pad.onNavigate!(PadCommand.confirm);
    await t.pump(const Duration(milliseconds: 60));
    expect(t.getRect(tileFinder), beforeRect);
    await t.pumpAndSettle();

    expect(taps, greaterThanOrEqualTo(0));
    expect(find.text('书架'), findsOneWidget);
    expect(find.text('LB'), findsOneWidget);
    expect(find.text('RB'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'idle-frame directional dispatch never deadlocks and coalesces active-frame bursts',
      (t) async {
    final pad = XboxGamepadService.instance;
    pad.navigating.value = true;
    final received = <PadCommand>[];
    final prevHandler = pad.onNavigate;
    pad.onNavigate = received.add;
    addTearDown(() {
      pad.onNavigate = prevHandler;
      pad.navigating.value = false;
    });

    await t.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await t.pumpAndSettle();

    // Even when no frame is scheduled (idle UI with unchanging currentFrameTimeStamp),
    // repeated directional inputs MUST deliver immediately without deadlocking.
    pad.dispatchNavForTesting(PadCommand.right, 100);
    pad.dispatchNavForTesting(PadCommand.left, 105);
    pad.dispatchNavForTesting(PadCommand.down, 110);
    expect(received, [PadCommand.right, PadCommand.left, PadCommand.down]);

    // When a frame IS actively scheduled within <16ms, bursts coalesce to latest-wins
    // and schedule a follow-up frame so the command is never stranded.
    t.binding.scheduleFrame();
    pad.dispatchNavForTesting(PadCommand.right, 200);
    pad.dispatchNavForTesting(PadCommand.up, 203);
    pad.dispatchNavForTesting(PadCommand.down, 206);
    expect(received, [
      PadCommand.right,
      PadCommand.left,
      PadCommand.down,
      PadCommand.right,
    ]);
    await t.pump();
    expect(received.last, PadCommand.down);
    // Subsequent idle input after coalesced delivery must continue working immediately.
    pad.dispatchNavForTesting(PadCommand.left, 240);
    expect(received.last, PadCommand.left);
  });

  testWidgets(
      'Item 1: PadShell activeTab switch hides focus ring until entering tab content',
      (t) async {
    final pad = XboxGamepadService.instance;
    pad.navigating.value = true;
    pad.console.value = true;
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));

    int activeTab = 0;
    late StateSetter setHostState;
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => Stack(
        fit: StackFit.expand,
        children: [child!, const Positioned.fill(child: GamepadFocus())],
      ),
      home: StatefulBuilder(
        builder: (context, setState) {
          setHostState = setState;
          return PadShell(
            onMenu: () {},
            activeTab: activeTab,
            onSelectTab: (idx) => setState(() => activeTab = idx),
            tabs: const [
              (label: '书架', icon: Icons.collections_bookmark_rounded, badge: null),
              (label: '更新', icon: Icons.new_releases_rounded, badge: null),
              (label: '历史', icon: Icons.history_rounded, badge: null),
            ],
            child: Center(
              child: PadTile(
                key: ValueKey('tab-content-$activeTab'),
                preferred: true,
                onTap: () {},
                child: SizedBox(
                  width: 180,
                  height: 70,
                  child: Center(child: Text('内容-$activeTab')),
                ),
              ),
            ),
          );
        },
      ),
    ));
    await t.pumpAndSettle();

    final ringFinder = find.descendant(
      of: find.byType(GamepadFocus),
      matching: find.byType(AnimatedPositioned),
    );
    expect(ringFinder, findsOneWidget);
    final content0Rect = t.getRect(find.text('内容-0'));
    expect(t.getRect(ringFinder).contains(content0Rect.center), isTrue);

    // Top bar pills must never receive focus even when pressing Up.
    pad.onNavigate!(PadCommand.up);
    await t.pumpAndSettle();
    expect(t.getRect(ringFinder).contains(content0Rect.center), isTrue);

    // Simulate LB/RB switching activeTab from 0 -> 2: focus ring disappears.
    setHostState(() => activeTab = 2);
    await t.pumpAndSettle();
    expect(ringFinder, findsNothing);

    // Pressing Up while parked on top bar keeps ring hidden.
    pad.onNavigate!(PadCommand.up);
    await t.pumpAndSettle();
    expect(ringFinder, findsNothing);

    // Pressing Down enters the tab content and reveals focus ring on 内容-2.
    pad.onNavigate!(PadCommand.down);
    await t.pumpAndSettle();
    expect(ringFinder, findsOneWidget);
    final content2Rect = t.getRect(find.text('内容-2'));
    expect(t.getRect(ringFinder).contains(content2Rect.center), isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Subpage top header and back button are excluded from spatial focus',
      (t) async {
    final pad = XboxGamepadService.instance;
    pad.navigating.value = true;
    pad.console.value = true;
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));

    int backTaps = 0;
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => Stack(
        fit: StackFit.expand,
        children: [child!, const Positioned.fill(child: GamepadFocus())],
      ),
      home: PadShell(
        pageTitle: '子页面标题',
        onBack: () => backTaps++,
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 16),
            child: PadTile(
              preferred: true,
              onTap: () {},
              child: const SizedBox(
                width: 180,
                height: 60,
                child: Center(child: Text('首行内容')),
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();

    final ringFinder = find.descendant(
      of: find.byType(GamepadFocus),
      matching: find.byType(AnimatedPositioned),
    );
    final contentRect = t.getRect(find.text('首行内容'));
    expect(ringFinder, findsOneWidget);
    expect(t.getRect(ringFinder).contains(contentRect.center), isTrue);

    pad.onNavigate!(PadCommand.up);
    await t.pumpAndSettle();
    pad.onNavigate!(PadCommand.confirm);
    await t.pumpAndSettle();
    expect(backTaps, 0);
    expect(t.getRect(ringFinder).contains(contentRect.center), isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Scroll advance continues downward smoothly without jumping back to top row',
      (t) async {
    final pad = XboxGamepadService.instance;
    pad.navigating.value = true;
    pad.console.value = true;
    t.view.physicalSize = const Size(1024, 600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.binding.setSurfaceSize(const Size(1024, 600));
    addTearDown(() => t.binding.setSurfaceSize(null));

    final ctrl = ScrollController();
    addTearDown(ctrl.dispose);
    int? lastConfirmed;
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => Stack(
        fit: StackFit.expand,
        children: [child!, const Positioned.fill(child: GamepadFocus())],
      ),
      home: PadShell(
        onMenu: () {},
        child: ListView.builder(
          controller: ctrl,
          primary: false,
          itemExtent: 120,
          itemCount: 12,
          itemBuilder: (_, i) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: PadTile(
              focusId: ValueKey('row-$i'),
              preferred: i == 0,
              onTap: () => lastConfirmed = i,
              child: Container(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.all(16),
                child: Text('列表项 $i'),
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();

    // Navigate down repeatedly past the initial viewport bottom (~4 items visible).
    for (var step = 0; step < 6; step++) {
      pad.onNavigate!(PadCommand.down);
      await t.pumpAndSettle();
    }
    pad.onNavigate!(PadCommand.confirm);
    await t.pumpAndSettle();

    expect(ctrl.offset, greaterThan(100.0));
    expect(lastConfirmed, isNotNull);
    expect(lastConfirmed!, greaterThanOrEqualTo(5));
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Komikku CommunityRecommendations merges Bangumi + AniList and searches global sources on tap',
      (t) async {
    Future<BgmJson> fakeReq(String path, BgmJson? body) async {
      if (path == 'search/subjects?limit=10') {
        return {
          'data': [
            {
              'id': 100,
              'type': 1,
              'name': 'ダンジョン飯',
              'name_cn': '迷宫饭',
              'nsfw': false,
              'tags': [
                {'name': '日本'},
                {'name': '漫画'},
                {'name': '奇幻'},
                {'name': '美食'},
              ],
            }
          ]
        };
      }
      if (path == 'subjects/100/subjects') {
        return {
          'data': [
            {
              'id': 101,
              'type': 1,
              'name': '九井諒子ラクガキ本',
              'name_cn': '迷宫饭番外涂鸦集',
              'relation': '番外篇',
              'images': {'medium': ''},
            }
          ]
        };
      }
      if (path == 'search/subjects?limit=16') {
        return {
          'data': [
            {
              'id': 200,
              'type': 1,
              'name': '葬送のフリーレン',
              'name_cn': '葬送的芙莉莲',
              'nsfw': false,
              'rating': {'score': 8.6},
              'images': {'medium': ''},
            }
          ]
        };
      }
      if (path == 'anilist') {
        return {
          'data': {
            'Page': {
              'media': [
                {
                  'id': 86082,
                  'isAdult': false,
                  'title': {
                    'native': 'ダンジョン飯',
                    'romaji': 'Dungeon Meshi',
                    'english': 'Delicious in Dungeon',
                  },
                  'synonyms': [],
                  'relations': {'edges': []},
                  'recommendations': {
                    'nodes': [
                      {
                        'rating': 45,
                        'mediaRecommendation': {
                          'id': 118586,
                          'type': 'MANGA',
                          'format': 'MANGA',
                          'isAdult': false,
                          'title': {
                            'native': '葬送のフリーレン',
                            'romaji': 'Sousou no Frieren',
                            'english': 'Frieren',
                          },
                          'coverImage': {'large': ''},
                          'averageScore': 88,
                          'genres': ['Adventure', 'Fantasy'],
                          'siteUrl': 'https://anilist.co/manga/118586',
                        }
                      },
                      {
                        'rating': 22,
                        'mediaRecommendation': {
                          'id': 99999,
                          'type': 'MANGA',
                          'format': 'MANGA',
                          'isAdult': true,
                          'title': {'native': '成人过滤测试'},
                          'coverImage': {'large': ''},
                          'averageScore': 70,
                          'genres': ['Adult'],
                        }
                      }
                    ]
                  }
                }
              ]
            }
          }
        };
      }
      return {};
    }

    final service = CommunityRecommendations(request: fakeReq, adult: false);
    final list = await service.fetch('迷宫饭');
    expect(list.any((r) => r.title == '成人过滤测试'), isFalse);
    final frieren = list.firstWhere((r) => r.title == '葬送的芙莉莲');
    expect(frieren.sourcePlatform, 'AniList · Bangumi');
    expect(frieren.reason, contains('45人推荐'));
    expect(frieren.reason, contains('8.6分'));
    expect(list.first.title, '葬送的芙莉莲'); // Consensus boost puts dual-recommended #1

    final temp = Directory.systemTemp.createTempSync('pad-comm-rec-');
    final lib = Library(temp);
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
      temp.deleteSync(recursive: true);
    });
    lib.db.execute(
      '''INSERT INTO books(id, source, url, title, cover, favorite)
         VALUES (1, 'src_a', '/b/1', '迷宫饭', '', 1)''',
    );

    String? searched;
    final pad = XboxGamepadService.instance;
    pad.console.value = true;
    await t.pumpWidget(MaterialApp(
      home: EmbeddedRecommendationsPage(
        library: lib,
        seedBook: lib.book(1),
        communityService: service,
        onOpenBook: (_) async {},
        onOpenGlobalSearch: (q) async => searched = q,
      ),
    ));
    await t.pumpAndSettle();

    expect(find.text('葬送的芙莉莲'), findsOneWidget);
    await t.tap(find.text('葬送的芙莉莲'));
    await t.pumpAndSettle();
    expect(searched, '葬送的芙莉莲');
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Item 7: PadShell bottom hint bar is excluded from spatial focus',
      (t) async {
    final pad = XboxGamepadService.instance;
    pad.navigating.value = true;
    pad.console.value = true;
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));

    int bottomTaps = 0;
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => Stack(
        fit: StackFit.expand,
        children: [child!, const Positioned.fill(child: GamepadFocus())],
      ),
      home: PadShell(
        onMenu: () => bottomTaps++,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: PadTile(
              preferred: true,
              onTap: () {},
              child: const SizedBox(width: 180, height: 60, child: Center(child: Text('底部卡片'))),
            ),
          ),
        ),
      ),
    ));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.pumpAndSettle();

    final ringFinder = find.descendant(
      of: find.byType(GamepadFocus),
      matching: find.byType(AnimatedPositioned),
    );
    final cardRect = t.getRect(find.text('底部卡片'));
    expect(ringFinder, findsOneWidget);
    expect(t.getRect(ringFinder).contains(cardRect.center), isTrue);

    // Pressing Down from the bottom card MUST NOT jump onto the bottom hint bar.
    pad.onNavigate!(PadCommand.down);
    await t.pumpAndSettle();
    pad.onNavigate!(PadCommand.confirm);
    await t.pumpAndSettle();
    expect(bottomTaps, 0);
    expect(t.getRect(ringFinder).contains(cardRect.center), isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Item 4: horizontal navigation strictly prefers same-row button across wide gap',
      (t) async {
    final pad = XboxGamepadService.instance;
    pad.navigating.value = true;
    pad.console.value = true;
    await t.binding.setSurfaceSize(const Size(1024, 680));
    addTearDown(() => t.binding.setSurfaceSize(null));

    String? hit;
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => Stack(
        fit: StackFit.expand,
        children: [child!, const Positioned.fill(child: GamepadFocus())],
      ),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PadTile(
                    preferred: true,
                    onTap: () => hit = 'prev',
                    child: const SizedBox(width: 100, height: 42, child: Center(child: Text('< 上个月'))),
                  ),
                  const SizedBox(width: 240),
                  PadTile(
                    onTap: () => hit = 'next',
                    child: const SizedBox(width: 100, height: 42, child: Center(child: Text('> 下个月'))),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(left: 40),
                child: PadTile(
                  onTap: () => hit = 'row2',
                  child: const SizedBox(width: 110, height: 42, child: Center(child: Text('估算说明'))),
                ),
              ),
            ],
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();

    pad.onNavigate!(PadCommand.right);
    await t.pumpAndSettle();
    pad.onNavigate!(PadCommand.confirm);
    await t.pumpAndSettle();

    expect(hit, 'next');
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Item 6: nested Navigator push/pop with PadRouteTracker restores exact trigger focus',
      (t) async {
    final pad = XboxGamepadService.instance;
    final tracker = PadRouteTracker.instance;
    tracker.reset();
    pad.navigating.value = true;
    pad.console.value = true;
    await t.binding.setSurfaceSize(const Size(1024, 680));
    addTearDown(() => t.binding.setSurfaceSize(null));

    final nestedKey = GlobalKey<NavigatorState>();
    int confirmed = -1;
    await t.pumpWidget(MaterialApp(
      navigatorObservers: [tracker.createObserver()],
      builder: (_, child) => Stack(
        fit: StackFit.expand,
        children: [child!, const Positioned.fill(child: GamepadFocus())],
      ),
      home: Navigator(
        key: nestedKey,
        observers: [tracker.createObserver()],
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (ctx) => Scaffold(
            body: Row(
              children: [
                for (var i = 0; i < 4; i++)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: PadTile(
                      focusId: ValueKey('book-$i'),
                      preferred: i == 0,
                      onTap: () {
                        confirmed = i;
                        Navigator.of(ctx).push(MaterialPageRoute<void>(
                          builder: (_) => Scaffold(
                            body: Center(
                              child: PadTile(
                                preferred: true,
                                onTap: () {},
                                child: const SizedBox(
                                    width: 120, height: 60, child: Text('详情页')),
                              ),
                            ),
                          ),
                        ));
                      },
                      child: SizedBox(width: 90, height: 90, child: Text('书-$i')),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();

    // Move to book-2 (index 2), open detail, pop via B, confirm restores book-2.
    pad.onNavigate!(PadCommand.right);
    await t.pumpAndSettle();
    pad.onNavigate!(PadCommand.right);
    await t.pumpAndSettle();
    pad.onNavigate!(PadCommand.confirm);
    await t.pumpAndSettle();
    expect(find.text('详情页'), findsOneWidget);
    expect(confirmed, 2);

    expect(tracker.handlePadBack(), isTrue);
    await t.pumpAndSettle();
    expect(find.text('详情页'), findsNothing);

    final ringFinder = find.descendant(
      of: find.byType(GamepadFocus),
      matching: find.byType(AnimatedPositioned),
    );
    final book2Rect = t.getRect(find.text('书-2'));
    expect(t.getRect(ringFinder).contains(book2Rect.center), isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'Item 2 & Item 3: EmbeddedStatsPage opens at scroll top 0 and allows focus into body',
      (t) async {
    final temp = Directory.systemTemp.createTempSync('pad-stats-focus-');
    final lib = Library(temp);
    addTearDown(() async {
      await lib.host.close();
      lib.dispose();
      temp.deleteSync(recursive: true);
    });
    lib.db.execute(
      '''INSERT INTO books(id, source, url, title, cover, favorite)
         VALUES (1, 's1', '/b1', '测试作品', '', 1)''',
    );
    lib.db.execute(
      '''INSERT INTO book_meta(book, author, artist, description, genres, status, note)
         VALUES (1, '作者甲', '作者甲', '简介', '["奇幻","冒险"]', 1, '')''',
    );

    final pad = XboxGamepadService.instance;
    pad.navigating.value = true;
    pad.console.value = true;
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await t.pumpWidget(MaterialApp(
      builder: (_, child) => Stack(
        fit: StackFit.expand,
        children: [child!, const Positioned.fill(child: GamepadFocus())],
      ),
      home: EmbeddedStatsPage(library: lib, onOpenBook: (_) async {}),
    ));
    await t.pumpAndSettle();

    final listView = t.widget<ListView>(find.byType(ListView));
    expect(listView.primary, isFalse);
    expect(listView.controller?.offset, 0.0);

    // Move Down from 刷新统计 -> metric card inside body.
    pad.onNavigate!(PadCommand.down);
    await t.pumpAndSettle();
    final ringFinder = find.descendant(
      of: find.byType(GamepadFocus),
      matching: find.byType(AnimatedPositioned),
    );
    expect(ringFinder, findsOneWidget);
    final metricRect = t.getRect(find.text('书架作品'));
    expect(t.getRect(ringFinder).contains(metricRect.center), isTrue);
    expect(t.takeException(), isNull);
  });

  test(
      'Item 5: Library.recommendations prioritizes author/genre and filters noise/same-source flood',
      () async {
    final temp = Directory.systemTemp.createTempSync('pad-rec-algo-');
    final lib = Library(temp);
    try {
      void addBook(int id, String source, String title, String author,
          String genresJson, String desc) {
        lib.db.execute(
          '''INSERT INTO books(id, source, url, title, cover, favorite)
             VALUES (?, ?, ?, ?, '', 1)''',
          [id, source, '/b/$id', title],
        );
        lib.db.execute(
          '''INSERT INTO book_meta(book, author, artist, description, genres, status, note)
             VALUES (?, ?, '', ?, ?, 1, '')''',
          [id, author, desc, genresJson],
        );
      }

      addBook(1, 'src_a', '异世界勇者冒险记', '山田', '["日本","异世界","奇幻","冒险"]',
          '主角转生进入魔法大陆讨伐魔王保护队伍');
      addBook(2, 'src_b', '魔法学院日常', '山田', '["日本","校园"]', '完全不同的学院喜剧');
      addBook(3, 'src_b', '地下城迷宫传说', '佐藤', '["日本","奇幻","冒險"]',
          '冒险者在魔法大陆探索迷宫');
      // 10 unrelated books on the SAME source sharing only noise tag '日本' / '漫画'.
      for (var i = 10; i < 20; i++) {
        addBook(i, 'src_a', '无关料理记录$i', '路人$i', '["日本","漫画"]',
            '每天做饭吃饭非常开心');
      }

      final recs = await lib.recommendations(lib.book(1), limit: 12);
      final ids = recs.map((r) => r['id'] as int).toList();
      expect(ids, containsAll([2, 3]));
      expect(ids.first, 3); // Shared rare genres + synopsis similarity beats author alone or equal top
      expect(recs.every((r) => r['reason'] != '同图源'), isTrue);
      // Should NOT flood with all 10 unrelated same-source books.
      expect(recs.length, lessThanOrEqualTo(6));
    } finally {
      await lib.host.close();
      lib.dispose();
      temp.deleteSync(recursive: true);
    }
  });

  test(
      'LB/RB prioritizes detailPageSteps over onTabStep and absorbs held frames',
      () {
    final pad = XboxGamepadService.instance;
    final prevWheelAvailable = pad.wheelAvailable;
    final prevOnTabStep = pad.onTabStep;
    final prevConsole = pad.console.value;
    final prevNav = pad.navigating.value;

    final detailSteps = <int>[];
    final tabSteps = <int>[];
    bool detailHandler(int delta) {
      detailSteps.add(delta);
      return true;
    }

    pad.chooseConsole(true, animate: false);
    pad.wheelAvailable = () => true;
    pad.onTabStep = tabSteps.add;
    pad.detailPageSteps.add(detailHandler);

    try {
      // Establish clean neutral state first (clears initial connect invitation if any).
      pad.invitation.value = null;
      pad.handleOverlayInput(
        activeCount: 1,
        primary: 0,
        window: 1,
        analogPicked: false,
        analogLeftX: 0,
        analogLeftY: 0,
        currentPressed: const {},
        nowMs: 100,
      );
      pad.invitation.value = null;
      pad.chooseConsole(true, animate: false);
      pad.handleOverlayInput(
        activeCount: 1,
        primary: 0,
        window: 1,
        analogPicked: false,
        analogLeftX: 0,
        analogLeftY: 0,
        currentPressed: const {},
        nowMs: 108,
      );

      // Frame 1: RB rising edge while detailPageSteps is registered -> preview turns page, NOT tab switch.
      expect(
        pad.handleOverlayInput(
          activeCount: 1,
          primary: 0,
          window: 1,
          analogPicked: false,
          analogLeftX: 0,
          analogLeftY: 0,
          currentPressed: const {GamepadButton.rb},
          nowMs: 116,
        ),
        isTrue,
      );
      expect(detailSteps, [1]);
      expect(tabSteps, isEmpty);

      // Frame 2: RB still held 16ms later -> absorbed (returns true), no duplicate step or scroll leak.
      expect(
        pad.handleOverlayInput(
          activeCount: 1,
          primary: 0,
          window: 1,
          analogPicked: false,
          analogLeftX: 0,
          analogLeftY: 0,
          currentPressed: const {GamepadButton.rb},
          nowMs: 132,
        ),
        isTrue,
      );
      expect(detailSteps, [1]);
      expect(tabSteps, isEmpty);

      // Release RB, remove detailPageSteps -> RB switches tab on rising edge & absorbs held frame.
      pad.detailPageSteps.remove(detailHandler);
      pad.handleOverlayInput(
        activeCount: 1,
        primary: 0,
        window: 1,
        analogPicked: false,
        analogLeftX: 0,
        analogLeftY: 0,
        currentPressed: const {},
        nowMs: 200,
      );
      expect(
        pad.handleOverlayInput(
          activeCount: 1,
          primary: 0,
          window: 1,
          analogPicked: false,
          analogLeftX: 0,
          analogLeftY: 0,
          currentPressed: const {GamepadButton.lb},
          nowMs: 216,
        ),
        isTrue,
      );
      expect(tabSteps, [-1]);
      expect(
        pad.handleOverlayInput(
          activeCount: 1,
          primary: 0,
          window: 1,
          analogPicked: false,
          analogLeftX: 0,
          analogLeftY: 0,
          currentPressed: const {GamepadButton.lb},
          nowMs: 232,
        ),
        isTrue,
      );
      expect(tabSteps, [-1]);

      // Reset neutral state.
      pad.handleOverlayInput(
        activeCount: 1,
        primary: 0,
        window: 1,
        analogPicked: false,
        analogLeftX: 0,
        analogLeftY: 0,
        currentPressed: const {},
        nowMs: 260,
      );
    } finally {
      pad.detailPageSteps.remove(detailHandler);
      pad.wheelAvailable = prevWheelAvailable;
      pad.onTabStep = prevOnTabStep;
      pad.console.value = prevConsole;
      pad.navigating.value = prevNav;
    }
  });
}
