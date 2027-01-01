import 'dart:async';
import 'dart:convert';
import 'package:pica_comic/utils/opencc.dart';
import 'package:pica_comic/foundation/rating_title.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_config.dart'
    show GamepadButton;
import 'package:pica_comic/suwayomi/gamepad_focus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/components/expandable_selector.dart';
import 'package:pica_comic/components/input_mode.dart';
import 'package:pica_comic/components/interactive.dart';
import 'package:pica_comic/foundation/bangumi.dart';
import 'package:pica_comic/embedded/bangumi_card.dart';
import 'package:pica_comic/suwayomi/gamepad_navigation.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';
import 'dart:io';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(OpenCC.init);
  setUp(() {
    inputMode.value = AppInputMode.pointer;
  });
  BgmJson book(int id) => {
        'name': 'ONE PIECE',
        'type': 1,
        'id': id,
        'tags': [
          {'name': id == 2 ? '小说' : '漫画'}
        ],
        'rating': {
          'score': 8.8,
          'rank': 33,
          'total': 12,
          'count': {'10': 12}
        }
      };
  test('clean, filter, deduplicate, cache and persist corrections past expiry',
      () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    var time = DateTime(2026);
    final calls = <String>[];
    final api = Bangumi(
        cacheDirectory: dir,
        now: () => time,
        request: (path, body) async {
          calls.add(path);
          if (path == 'anilist') {
            return {
              'data': {
                'Page': {'media': []}
              }
            };
          }
          if (body != null) {
            expect(body['keyword'], 'ONE PIECE');
            expect(body['filter'], {
              'type': [1],
              'nsfw': false
            });
            return {
              'data': [
                book(2),
                book(1),
                book(3)..['nsfw'] = true,
                book(4)..['type'] = 2
              ]
            };
          }
          return book(int.parse(path.split('/').last));
        });
    final key = Bangumi.cacheKey('a', '/1');
    expect(key, isNot(Bangumi.cacheKey('b', '/1')));
    final first = api.load(key, '【汉化】ONE PIECE 第2卷');
    expect(identical(first, api.load(key, 'ignored')), isTrue);
    expect((await first)?.id, 1);
    expect((await api.load(key, ''))?.count.last, 12);
    expect(calls.length, 2);
    await api.load(key, '', bind: 2);
    time = time.add(const Duration(hours: 49));
    expect((await api.load(key, ''))?.id, 2);
    expect(calls.skip(2), ['subjects/2', 'subjects/2']);
  });
  test('AniList fallback separates 18+ results and persisted binding by mode',
      () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    Future<BgmJson> request(String path, BgmJson? body) async {
      if (path != 'anilist') return {'data': []};
      return {
        'data': {
          'Page': {
            'media': [
              {
                'id': 10,
                'isAdult': true,
                'title': {'native': 'Title'},
                'averageScore': 76,
                'genres': ['Drama'],
                'stats': {
                  'scoreDistribution': [
                    {'score': 80, 'amount': 50}
                  ]
                }
              }
            ]
          }
        }
      };
    }

    final direct = Bangumi(
        adult: true,
        request: (p, b) {
          if (p == 'anilist') {
            expect(b!['query'], isNot(contains('isAdult:')));
          } else {
            expect(b!['filter'], {
              'type': [1]
            });
          }
          return request(p, b);
        });
    expect((await direct.load('key', 'Title'))?.adult, true);
    final adult = Bangumi(adult: true, cacheDirectory: dir, request: request);
    final rating = await adult.load('key', 'Title');
    expect(rating?.platform, 'AniList');
    expect(rating?.count[7], 50);
    await adult.load('key', 'Title', bind: 10, anilist: true);
    final safe = Bangumi(cacheDirectory: dir, request: request);
    expect(await safe.load('key', 'Title'), isNull);
    expect(await safe.ani.search('Title'), isEmpty);
    expect(
        (await Bangumi(
                    adult: true,
                    cacheDirectory: dir,
                    request: (p, b) => throw StateError('cache miss'))
                .load('key', 'Title'))
            ?.id,
        10);
  });
  test(
      'traditional novel alias resolves to the manga series via the original title',
      () async {
    const query = '拼死迴避全滅結局。隊伍的精神出了問題。';
    const jp = '全滅エンドを死に物狂いで回避した。パーティが病んだ。';
    final novel = {
      ...book(503757),
      'series': true,
      'platform': '小说',
      'name': jp,
      'infobox': [
        {
          'key': '别名',
          'value': [
            {'v': '拼死回避全灭结局。队伍的精神出了问题'}
          ]
        }
      ]
    };
    final manga = {
      ...book(610933),
      'series': true,
      'platform': '漫画',
      'name': jp,
      'tags': [
        {'name': '轻小说改'}
      ]
    };
    final api = Bangumi(request: (path, body) async {
      if (body == null) {
        expect(path, 'subjects/610933');
        return manga;
      }
      if (body['keyword'] == jp) {
        return {
          'data': [
            novel,
            manga,
            {...manga, 'id': 645829, 'series': false}
          ]
        };
      }
      expect(body['keyword'], '拼死回避全灭结局。队伍的精神出了问题。');
      return {
        'data': [novel]
      };
    });
    expect((await api.load('test', query))?.id, 610933);
    final result = await api.search(query);
    expect(result.keys.first, '610933');
    expect(result['503757'], contains('小说系列'));
  });

  test(
      'five scripts match fullwidth, case, punctuation, Korean and alternate names',
      () async {
    final manga = {
      ...book(1),
      'name': '進撃の巨人',
      'name_cn': '进击的巨人',
      'infobox': [
        {
          'key': '别名',
          'value': [
            {'v': 'Attack on Titan'},
            {'v': '진격의 거인'}
          ]
        }
      ]
    };
    final api = Bangumi(
        request: (path, body) async => body == null
            ? manga
            : {
                'data': [manga]
              });
    for (final q in ['ＡＴＴＡＣＫ on titan!', '進撃の巨人', '进击的巨人', '進擊的巨人', '진격의거인']) {
      expect((await api.load(q, q))?.id, 1, reason: q);
    }
    expect(RatingTitle('拼死迴避全滅結局。隊伍的精神出了問題。').keyword, '拼死回避全灭结局');
  });

  test('rank partial matches without auto binding and keep them after restart',
      () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final api = Bangumi(
        cacheDirectory: dir,
        request: (path, body) async {
          if (path == 'anilist') throw TimeoutException('offline');
          return {
            'data': [
              book(7),
              {...book(8), 'name': '拼死回避全灭结局。队伍的精神出了问题'}
            ]
          };
        });
    expect(await api.load('x', '拼死回避 全灭'), isNull);
    expect(api.suggestions('x').keys, ['8']);
    final again = Bangumi(
        cacheDirectory: dir, request: (_, __) => throw StateError('offline'));
    expect(await again.load('x', '拼死回避 全灭'), isNull);
    expect(again.suggestions('x').keys, ['8']);
  });

  test('mixed source returns public comics and three highest topic tags',
      () async {
    final manga = {
      ...book(42),
      'nsfw': false,
      'platform': '漫画',
      'tags': [
        {'name': '漫画', 'count': 15},
        {'name': '2026', 'count': 12},
        {'name': '战斗', 'count': 2},
        {'name': '恋爱', 'count': 9},
        {'name': '小说改', 'count': 8},
        {'name': '日常', 'count': 6},
        {'name': '奇幻', 'count': 4},
        {'name': '日本', 'count': 3}
      ]
    };
    final api = Bangumi(
        adult: true,
        request: (path, body) async {
          if (body == null) {
            expect(path, 'subjects/42');
            return manga;
          }
          expect(body['filter'], {
            'type': [1]
          });
          return {
            'data': [manga]
          };
        });
    expect((await api.load('mixed', 'ONE PIECE'))?.tags, ['恋爱', '日常', '奇幻']);
    expect((await api.search('ONE PIECE')).keys, ['42']);
    expect((await api.search('https://bgm.tv/subject/42')).keys, ['42']);
    expect((await api.search('#42')).keys, ['42']);
    final safe = Bangumi(request: (p, b) async => {...manga, 'nsfw': true});
    expect(await safe.search('#42'), isEmpty);
  });

  test(
      'combined library lookup keeps an earlier manual binding from a mixed source',
      () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final api = Bangumi(
        adult: true,
        cacheDirectory: dir,
        request: (p, b) async {
          expect(p, 'subjects/42');
          return book(42);
        });
    await api.load('x', '', bind: 42);
    final file = dir.listSync().whereType<File>().single;
    final data = jsonDecode(file.readAsStringSync())..['matcher'] = 2;
    file.writeAsStringSync(jsonEncode(data));
    file.renameSync(file.path.replaceFirst('all-', 'adult-'));
    final next =
        Bangumi(adult: true, cacheDirectory: dir, request: api.request);
    expect((await next.load('x', 'Changed'))?.id, 42);
    expect(file.existsSync(), isTrue);
    expect(jsonDecode(file.readAsStringSync())['manual'], isTrue);
  });

  test('ambiguous, restricted and offline results', () async {
    final api = Bangumi(request: (path, body) async {
      if (path == 'anilist') {
        return {
          'data': {
            'Page': {'media': []}
          }
        };
      }
      if (body != null) {
        return {
          'data': [book(1), book(3)]
        };
      }
      if (path.endsWith('4')) throw TimeoutException('offline');
      return book(1)..['nsfw'] = true;
    });
    expect(await api.load('x', 'ONE PIECE'), isNull);
    await expectLater(api.load('x', '', bind: 1), throwsFormatException);
    await expectLater(
        api.load('x', '', bind: 4), throwsA(isA<TimeoutException>()));
  });
  testWidgets('hot switching, keyboard trap, pad A/B and trigger restoration',
      (t) async {
    String? chosen;
    final pad = XboxGamepadService.instance;
    await t.pumpWidget(MaterialApp(
        builder: (c, w) => InputTracker(child: w!),
        home: Scaffold(
            body: Align(
                alignment: Alignment.bottomCenter,
                child: AppExpandableSelector(
                    title: 'Language',
                    value: 'b',
                    options: const {'a': 'Alpha', 'b': 'Beta', 'c': 'Gamma'},
                    onChanged: (v) => chosen = v)))));
    final trigger = t
        .widget<AppInteractiveButton>(find.byType(AppInteractiveButton))
        .focusNode!;
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    expect(inputMode.value, AppInputMode.keyboard);
    expect(trigger.hasFocus, true);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'b');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'c');
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'a');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(trigger.hasFocus, true);
    await t.tap(find.text('Beta'));
    await t.pumpAndSettle();
    expect(inputMode.value, AppInputMode.pointer);
    inputMode.value = AppInputMode.gamepad;
    pad.modalCommands.value!(PadCommand.back);
    await t.pumpAndSettle();
    expect(trigger.hasFocus, true);
    expect(chosen, isNull);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pumpAndSettle();
    pad.modalCommands.value!(PadCommand.down);
    await t.pumpAndSettle();
    pad.modalCommands.value!(PadCommand.confirm);
    await t.pumpAndSettle();
    expect(chosen, 'c');
    expect(trigger.hasFocus, true);
  });
  testWidgets('spatial trigger, stick deadzone and physical B stay on the page',
      (t) async {
    final pad = XboxGamepadService.instance;
    var time = 0;
    bool sample({double x = 0, Set<GamepadButton> buttons = const {}}) =>
        pad.handleOverlayInput(
            activeCount: 1,
            primary: 0,
            window: 1,
            analogPicked: x != 0,
            analogLeftX: x,
            analogLeftY: 0,
            currentPressed: buttons,
            nowMs: time += 50);
    sample();
    pad.chooseConsole(true);
    addTearDown(() => pad.chooseConsole(false));
    sample();
    sample(x: .02);
    expect(inputMode.value, AppInputMode.pointer);
    await t.pumpWidget(MaterialApp(
        builder: (c, w) => InputTracker(
            child: Stack(
                children: [w!, const Positioned.fill(child: GamepadFocus())])),
        home: Scaffold(
            body: Center(
                child: AppExpandableSelector(
                    title: 'Pick',
                    options: const {'1': 'One', '2': 'Two'},
                    value: '2',
                    onChanged: (_) {})))));
    await t.pumpAndSettle();
    final trigger = t
        .widget<AppInteractiveButton>(find.byType(AppInteractiveButton))
        .focusNode!;
    sample(x: .8);
    expect(inputMode.value, AppInputMode.gamepad);
    sample();
    pad.onNavigate!(PadCommand.confirm);
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, '2');
    expect(sample(buttons: {GamepadButton.b}), isTrue);
    sample();
    await t.pumpAndSettle();
    expect(trigger.hasFocus, true);
    expect(pad.modalCommands.value, isNull);
    pad.onNavigate!(PadCommand.confirm);
    await t.pumpAndSettle();
    expect(pad.modalCommands.value, isNotNull);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(trigger.hasFocus, true);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('long list filters, scrolls to selection and closes outside',
      (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AppExpandableSelector(
                title: 'Lang',
                value: '29',
                options: {for (int i = 0; i < 30; i++) '$i': 'Item $i'},
                onChanged: (_) {}))));
    await t.tap(find.text('Item 29'));
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, '29');
    expect(find.text('Item 29').hitTestable(), findsOneWidget);
    await t.drag(find.byType(SingleChildScrollView), const Offset(0, 1900));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '24');
    await t.pumpAndSettle();
    expect(find.text('Item 24'), findsOneWidget);
    expect(find.text('Item 23'), findsNothing);
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(XboxGamepadService.instance.modalCommands.value, isNull);
  });
  testWidgets('cached card expands, failed network leaves retry and binding',
      (t) async {
    final key = Bangumi.cacheKey('src', 'url');
    final api = Bangumi(request: (path, body) async {
      if (body?['keyword'] == 'Test') throw TimeoutException('offline');
      return body == null
          ? book(1)
          : {
              'data': [book(1)]
            };
    });
    await api.load(key, 'ONE PIECE', refresh: true);
    Widget app(String url) => MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: BangumiCard(
                    service: api,
                    book: {'source': 'src', 'url': url, 'title': 'Test'}))));
    await t.pumpWidget(app('url'));
    await t.pumpAndSettle();
    await t.tap(find.text('8.8'));
    await t.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNWidgets(10));
    await t.pumpWidget(app('other'));
    await t.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
    await t.tap(find.text('Bangumi'));
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
  });
}
