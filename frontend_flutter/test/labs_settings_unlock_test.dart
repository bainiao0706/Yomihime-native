import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/pages/settings/labs_settings_page.dart';
import 'package:pica_comic/suwayomi/suwayomi_about_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('About and Windows package use the same release version', () {
    final version = File('pubspec.yaml')
        .readAsLinesSync()
        .singleWhere((line) => line.startsWith('version: '))
        .substring('version: '.length)
        .split('+')
        .first;
    expect(kYomihimeVersion, version);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LabsConfig.instance.resetForTesting(unlocked: false, loaded: true);
  });

  tearDown(() {
    LabsConfig.instance.resetForTesting(unlocked: false, loaded: true);
  });

  Widget wrapAboutPage({DateTime Function()? clock}) {
    return MaterialApp(
      home: SuwayomiAboutPage(clock: clock),
    );
  }

  Future<void> tapVersionRow(WidgetTester tester, {int times = 1}) async {
    final row = find.widgetWithText(ListTile, '版本');
    for (var i = 0; i < times; i++) {
      await tester.tap(row);
      await tester.pump();
    }
  }

  testWidgets('translation delegation is opt-in and resets when Labs closes',
      (tester) async {
    final labs = LabsConfig.instance;
    await labs.unlock();
    await tester.pumpWidget(
      const MaterialApp(home: LabsSettingsPage(embedded: false)),
    );
    final toggle = find.widgetWithText(SwitchListTile, '图片翻译委派（CLI / MCP）');
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(labs.translationDelegation, isTrue);
    await labs.lockAndResetDefaults();
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
  }, skip: !(Platform.isWindows || Platform.isLinux || Platform.isMacOS));

  group('LabsConfig', () {
    test('defaults to locked and loads persisted value idempotently', () async {
      final config = LabsConfig.instance;
      var notifyCount = 0;
      void listener() => notifyCount++;
      config.addListener(listener);
      addTearDown(() => config.removeListener(listener));

      config.resetForTesting(unlocked: false, loaded: false);
      await config.load();
      expect(config.loaded, isTrue);
      expect(config.unlocked, isFalse);
      expect(notifyCount, 0);

      SharedPreferences.setMockInitialValues(<String, Object>{
        LabsConfig.prefsKeyUnlocked: true,
      });
      await config.load();
      expect(config.unlocked, isTrue);
      expect(notifyCount, 1);

      await config.load();
      expect(config.unlocked, isTrue);
      expect(notifyCount, 1);
    });

    test('unlock persists true and skips duplicate side effects', () async {
      final config = LabsConfig.instance;
      var notifyCount = 0;
      void listener() => notifyCount++;
      config.addListener(listener);
      addTearDown(() => config.removeListener(listener));

      await config.unlock();
      expect(config.unlocked, isTrue);
      expect(config.loaded, isTrue);
      expect(notifyCount, 1);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(LabsConfig.prefsKeyUnlocked), isTrue);

      await config.unlock();
      expect(config.unlocked, isTrue);
      expect(notifyCount, 1);
    });

    test(
        'lockAndResetDefaults persists false, runs hooks despite errors, and preserves user files',
        () async {
      final config = LabsConfig.instance;
      final tempDir = await Directory.systemTemp.createTemp('labs_lock_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final userFile = File('${tempDir.path}/user_data.txt');
      await userFile.writeAsString('keep-me');

      await config.unlock();
      var notifyCount = 0;
      void listener() => notifyCount++;
      config.addListener(listener);
      addTearDown(() => config.removeListener(listener));

      final events = <String>[];
      final unregisterRemoved = config.registerResetHook(() async {
        events.add('removed');
      });
      unregisterRemoved();

      config.registerResetHook(() async {
        events.add('hook1');
        throw StateError('simulated reset failure');
      });
      config.registerResetHook(() async {
        events.add('hook2');
      });

      await config.lockAndResetDefaults(
        onResetExperimental: () async {
          events.add('callback');
        },
      );

      expect(config.unlocked, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(LabsConfig.prefsKeyUnlocked), isFalse);
      expect(events, <String>['hook1', 'hook2', 'callback']);
      expect(notifyCount, 1);
      expect(await userFile.exists(), isTrue);
      expect(await userFile.readAsString(), 'keep-me');
    });
  });

  group('SuwayomiAboutPage Labs 10-tap unlock', () {
    testWidgets('9 taps do not unlock and taps 7/8/9 show remaining hint',
        (tester) async {
      var now = DateTime(2026, 12, 28, 12, 0, 0);
      await tester.pumpWidget(wrapAboutPage(clock: () => now));
      await tester.pump();

      await tapVersionRow(tester, times: 6);
      expect(LabsConfig.instance.unlocked, isFalse);
      expect(find.byType(SnackBar), findsNothing);

      now = now.add(const Duration(milliseconds: 500));
      await tapVersionRow(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(LabsConfig.instance.unlocked, isFalse);
      expect(find.text('再点击 3 次即可开启实验性功能（测试）'), findsOneWidget);

      now = now.add(const Duration(milliseconds: 500));
      await tapVersionRow(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(LabsConfig.instance.unlocked, isFalse);
      expect(find.text('再点击 2 次即可开启实验性功能（测试）'), findsOneWidget);

      now = now.add(const Duration(milliseconds: 500));
      await tapVersionRow(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(LabsConfig.instance.unlocked, isFalse);
      expect(find.text('再点击 1 次即可开启实验性功能（测试）'), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(LabsConfig.prefsKeyUnlocked), isNull);
    });

    testWidgets('pause longer than 3 seconds resets consecutive tap count',
        (tester) async {
      var now = DateTime(2026, 12, 28, 12, 0, 0);
      await tester.pumpWidget(wrapAboutPage(clock: () => now));
      await tester.pump();

      await tapVersionRow(tester, times: 6);
      expect(LabsConfig.instance.unlocked, isFalse);

      // Pause > 3s resets counter so the next tap becomes count 1.
      now = now.add(const Duration(seconds: 3, milliseconds: 1));
      await tapVersionRow(tester, times: 4);
      expect(LabsConfig.instance.unlocked, isFalse);
      expect(find.byType(SnackBar), findsNothing);

      // Taps 5..6 still quiet, exact 3s boundary does NOT reset.
      now = now.add(const Duration(seconds: 3));
      await tapVersionRow(tester, times: 3);
      await tester.pump(const Duration(milliseconds: 300));
      expect(LabsConfig.instance.unlocked, isFalse);
      expect(find.text('再点击 3 次即可开启实验性功能（测试）'), findsOneWidget);

      await tapVersionRow(tester, times: 3);
      await tester.pump(const Duration(milliseconds: 300));
      expect(LabsConfig.instance.unlocked, isTrue);
      expect(find.text('已开启实验性功能（测试）'), findsOneWidget);
    });

    testWidgets(
        '10th tap unlocks, persists across reload, and subsequent taps are ignored',
        (tester) async {
      final now = DateTime(2026, 12, 28, 12, 0, 0);
      var notifyCount = 0;
      void listener() => notifyCount++;
      LabsConfig.instance.addListener(listener);
      addTearDown(() => LabsConfig.instance.removeListener(listener));

      await tester.pumpWidget(wrapAboutPage(clock: () => now));
      await tester.pump();

      await tapVersionRow(tester, times: 10);
      await tester.pump(const Duration(milliseconds: 300));

      expect(LabsConfig.instance.unlocked, isTrue);
      expect(notifyCount, 1);
      expect(find.text('已开启实验性功能（测试）'), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(LabsConfig.prefsKeyUnlocked), isTrue);

      // Wait for snackbar to clear, then tap again — should NOT re-trigger.
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tapVersionRow(tester, times: 12);
      await tester.pump(const Duration(milliseconds: 300));
      expect(notifyCount, 1);
      expect(find.text('已开启实验性功能（测试）'), findsNothing);

      // Simulate restart reload from SharedPreferences.
      LabsConfig.instance.resetForTesting(unlocked: false, loaded: false);
      await LabsConfig.instance.load();
      expect(LabsConfig.instance.unlocked, isTrue);
      expect(LabsConfig.instance.loaded, isTrue);
    });

    testWidgets(
        'copy version button copies text without incrementing tap counter',
        (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map<dynamic, dynamic>?;
          copiedText = args?['text'] as String?;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final now = DateTime(2026, 12, 28, 12, 0, 0);
      await tester.pumpWidget(wrapAboutPage(clock: () => now));
      await tester.pump();

      await tapVersionRow(tester, times: 6);
      final copyButton = find.byIcon(Icons.copy_outlined);
      expect(copyButton, findsOneWidget);
      expect(
        tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.copy_outlined)).tooltip,
        '复制版本信息',
      );

      await tester.tap(copyButton);
      await tester.pump(const Duration(milliseconds: 300));

      expect(copiedText, isNotNull);
      expect(copiedText, contains('Yomihime v$kYomihimeVersion'));
      expect(find.text('已复制版本信息'), findsOneWidget);
      expect(LabsConfig.instance.unlocked, isFalse);

      // Wait for copy snackbar to clear, then verify 3 more taps reach 9 (not 10).
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tapVersionRow(tester, times: 3);
      await tester.pump(const Duration(milliseconds: 300));
      expect(LabsConfig.instance.unlocked, isFalse);
      expect(find.text('再点击 1 次即可开启实验性功能（测试）'), findsOneWidget);
    });
  });
}
