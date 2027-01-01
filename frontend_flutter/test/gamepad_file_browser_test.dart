import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/suwayomi/gamepad_console.dart';
import 'package:pica_comic/suwayomi/gamepad_file_browser.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';

void main() {
  late Directory rootDir;
  late Directory subDirAlpha;
  late Directory subDirBeta;
  late File fileCbz;
  late File fileZip;
  late File fileTxt;
  late File hiddenFile;

  setUp(() {
    rootDir = Directory.systemTemp.createTempSync('yomihime_pad_fb_');
    subDirBeta = Directory(p.join(rootDir.path, 'beta_folder'))..createSync();
    subDirAlpha = Directory(p.join(rootDir.path, 'Alpha_folder'))
      ..createSync();
    File(p.join(subDirAlpha.path, 'inner.cbz')).writeAsStringSync('inner');

    fileZip = File(p.join(rootDir.path, 'zebra.zip'))
      ..writeAsStringSync('zipdata');
    fileCbz = File(p.join(rootDir.path, 'Apple.cbz'))
      ..writeAsStringSync('cbzdata');
    fileTxt = File(p.join(rootDir.path, 'notes.txt'))
      ..writeAsStringSync('ignored');
    hiddenFile = File(p.join(rootDir.path, '.secret.cbz'))
      ..writeAsStringSync('hidden');

    // Keep references used to avoid unused-variable warnings.
    expect(subDirBeta.existsSync(), isTrue);
    expect(fileZip.existsSync(), isTrue);
    expect(fileCbz.existsSync(), isTrue);
    expect(fileTxt.existsSync(), isTrue);
    expect(hiddenFile.existsSync(), isTrue);
  });

  tearDown(() {
    XboxGamepadService.instance.console.value = false;
    if (rootDir.existsSync()) {
      rootDir.deleteSync(recursive: true);
    }
  });

  Future<void> pumpHost(
    WidgetTester tester, {
    required Size size,
    required Future<void> Function(BuildContext context) onOpen,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.indigo,
            brightness: Brightness.dark,
          ),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => onOpen(context),
                child: const Text('OPEN'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists folders before files sorted case-insensitively',
      (tester) async {
    await pumpHost(
      tester,
      size: const Size(1280, 720),
      onOpen: (ctx) => showPadFileBrowser(
        context: ctx,
        mode: PadFileMode.pickFile,
        initialDirectory: rootDir.path,
      ),
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    final alphaDy = tester.getTopLeft(find.text('Alpha_folder')).dy;
    final betaDy = tester.getTopLeft(find.text('beta_folder')).dy;
    final appleDy = tester.getTopLeft(find.text('Apple.cbz')).dy;
    final notesDy = tester.getTopLeft(find.text('notes.txt')).dy;
    final zebraDy = tester.getTopLeft(find.text('zebra.zip')).dy;

    expect(alphaDy, lessThan(betaDy));
    expect(betaDy, lessThan(appleDy));
    expect(appleDy, lessThan(notesDy));
    expect(notesDy, lessThan(zebraDy));
    // Hidden file is not shown until toggled.
    expect(find.text('.secret.cbz'), findsNothing);

    await tester.tap(find.text('显示隐藏文件'));
    await tester.pumpAndSettle();
    expect(find.text('.secret.cbz'), findsOneWidget);
  });

  testWidgets('navigates into subfolder and returns via 上一级', (tester) async {
    await pumpHost(
      tester,
      size: const Size(1280, 720),
      onOpen: (ctx) => showPadFileBrowser(
        context: ctx,
        mode: PadFileMode.pickFile,
        initialDirectory: rootDir.path,
      ),
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Alpha_folder'));
    await tester.pumpAndSettle();
    expect(find.text('inner.cbz'), findsOneWidget);
    expect(find.text('beta_folder'), findsNothing);

    await tester.tap(find.text('上一级'));
    await tester.pumpAndSettle();
    expect(find.text('beta_folder'), findsOneWidget);
    expect(find.text('inner.cbz'), findsNothing);
  });

  testWidgets('filters files by allowedExtensions ignoring leading dots/case',
      (tester) async {
    await pumpHost(
      tester,
      size: const Size(1280, 720),
      onOpen: (ctx) => showPadFileBrowser(
        context: ctx,
        mode: PadFileMode.pickFile,
        initialDirectory: rootDir.path,
        allowedExtensions: ['cbz', '.ZIP'],
      ),
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    expect(find.text('Alpha_folder'), findsOneWidget);
    expect(find.text('Apple.cbz'), findsOneWidget);
    expect(find.text('zebra.zip'), findsOneWidget);
    expect(find.text('notes.txt'), findsNothing);
  });

  testWidgets('pickFile returns exact selected file path', (tester) async {
    String? picked;
    await pumpHost(
      tester,
      size: const Size(1280, 720),
      onOpen: (ctx) async {
        picked = await showPadFileBrowser(
          context: ctx,
          mode: PadFileMode.pickFile,
          initialDirectory: rootDir.path,
        );
      },
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Apple.cbz'));
    await tester.pumpAndSettle();

    expect(picked, equals(p.normalize(fileCbz.path)));
  });

  testWidgets('pickDirectory returns current directory path', (tester) async {
    String? picked;
    await pumpHost(
      tester,
      size: const Size(1280, 720),
      onOpen: (ctx) async {
        picked = await showPadFileBrowser(
          context: ctx,
          mode: PadFileMode.pickDirectory,
          initialDirectory: rootDir.path,
        );
      },
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Alpha_folder'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('选择当前目录'));
    await tester.pumpAndSettle();

    expect(picked, equals(p.normalize(subDirAlpha.path)));
  });

  testWidgets('creates a new folder via 新建文件夹 dialog', (tester) async {
    await pumpHost(
      tester,
      size: const Size(1280, 720),
      onOpen: (ctx) => showPadFileBrowser(
        context: ctx,
        mode: PadFileMode.pickDirectory,
        initialDirectory: rootDir.path,
      ),
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('新建文件夹'));
    await tester.pumpAndSettle();

    final folderInput = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '输入文件夹名称',
    );
    await tester.enterText(folderInput, 'new_comics');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();

    expect(Directory(p.join(rootDir.path, 'new_comics')).existsSync(), isTrue);
    expect(find.text('new_comics'), findsOneWidget);
  });

  testWidgets('saveFile returns joined full path and appends single extension',
      (tester) async {
    String? saved;
    await pumpHost(
      tester,
      size: const Size(1280, 720),
      onOpen: (ctx) async {
        saved = await showPadFileBrowser(
          context: ctx,
          mode: PadFileMode.saveFile,
          initialDirectory: rootDir.path,
          suggestedFileName: 'initial_name',
          allowedExtensions: ['.cbz'],
        );
      },
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    // No redundant Y 键盘 pill button inside the file browser.
    expect(find.text('Y 键盘'), findsNothing);

    final fileNameInput = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '输入文件名',
    );
    await tester.enterText(fileNameInput, 'custom_backup');
    await tester.tap(find.text('保存到此处'));
    await tester.pumpAndSettle();

    expect(saved, equals(p.join(p.normalize(rootDir.path), 'custom_backup.cbz')));
  });

  testWidgets('no overflow at 1280x720 and 720x600', (tester) async {
    for (final size in [const Size(1280, 720), const Size(720, 600)]) {
      await pumpHost(
        tester,
        size: size,
        onOpen: (ctx) => showPadFileBrowser(
          context: ctx,
          mode: PadFileMode.saveFile,
          title: '导出备份文件',
          initialDirectory: rootDir.path,
          suggestedFileName: 'backup.tachibk',
          allowedExtensions: ['tachibk', '.gz'],
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: 'overflow at $size');
      expect(find.text('Y 键盘'), findsNothing);
      expect(find.byType(PadSearchField), findsOneWidget);
      expect(find.text('排序 · 名称 ↑'), findsOneWidget);

      final searchInput = find.descendant(
        of: find.byType(PadSearchField),
        matching: find.byType(TextField),
      );
      await tester.enterText(searchInput, 'alpha');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull,
          reason: 'overflow while searching at $size');

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('live search filters folders and files, clears, and resets on nav',
      (tester) async {
    await pumpHost(
      tester,
      size: const Size(1280, 720),
      onOpen: (ctx) => showPadFileBrowser(
        context: ctx,
        mode: PadFileMode.pickFile,
        initialDirectory: rootDir.path,
      ),
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    final searchInput = find.descendant(
      of: find.byType(PadSearchField),
      matching: find.byType(TextField),
    );
    expect(find.text('Y 键盘'), findsNothing);

    // Filter matching a file (case-insensitive).
    await tester.enterText(searchInput, 'APPLE');
    await tester.pumpAndSettle();
    expect(find.text('Apple.cbz'), findsOneWidget);
    expect(find.text('Alpha_folder'), findsNothing);
    expect(find.text('beta_folder'), findsNothing);
    expect(find.text('notes.txt'), findsNothing);
    expect(find.text('zebra.zip'), findsNothing);

    // Clear button restores all items.
    final clearBtn = find.descendant(
      of: find.byType(PadSearchField),
      matching: find.byIcon(Icons.close_rounded),
    );
    await tester.tap(clearBtn);
    await tester.pumpAndSettle();
    expect(find.text('Alpha_folder'), findsOneWidget);
    expect(find.text('beta_folder'), findsOneWidget);
    expect(find.text('zebra.zip'), findsOneWidget);

    // Filter with no matches shows empty search state & 清除搜索 button.
    await tester.enterText(searchInput, 'no_such_item_xyz');
    await tester.pumpAndSettle();
    expect(find.text('未找到匹配“no_such_item_xyz”的项目'), findsOneWidget);
    await tester.tap(find.text('清除搜索'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha_folder'), findsOneWidget);

    // Filter matching a folder, then navigate into it -> search resets.
    await tester.enterText(searchInput, 'alpha');
    await tester.pumpAndSettle();
    expect(find.text('Alpha_folder'), findsOneWidget);
    expect(find.text('beta_folder'), findsNothing);

    await tester.tap(find.text('Alpha_folder'));
    await tester.pumpAndSettle();
    expect(find.text('inner.cbz'), findsOneWidget);
    final controller = tester.widget<TextField>(searchInput).controller!;
    expect(controller.text, isEmpty);
  });

  testWidgets('sorts by name, modified time, size, and type with folders first',
      (tester) async {
    final extraZip = File(p.join(rootDir.path, '01_first.zip'))
      ..writeAsStringSync('z' * 20);
    final extraCbz = File(p.join(rootDir.path, 'zzz_last.cbz'))
      ..writeAsStringSync('c' * 120);
    fileCbz.writeAsStringSync('a' * 50);
    fileTxt.writeAsStringSync('t' * 300);
    fileZip.writeAsStringSync('b' * 10);

    // Assign distinct timestamps (set directory mtimes after creating children).
    fileTxt.setLastModifiedSync(DateTime(2025, 1, 5, 10));
    extraZip.setLastModifiedSync(DateTime(2025, 1, 20, 10));
    fileCbz.setLastModifiedSync(DateTime(2025, 2, 5, 10));
    extraCbz.setLastModifiedSync(DateTime(2025, 2, 20, 10));
    fileZip.setLastModifiedSync(DateTime(2025, 3, 5, 10));
    // Ensure subDirBeta has a strictly newer modified timestamp than subDirAlpha.
    sleep(const Duration(milliseconds: 50));
    final touchBeta = File(p.join(subDirBeta.path, '.touch'))
      ..writeAsStringSync('x');
    touchBeta.deleteSync();
    expect(
      subDirBeta
          .statSync()
          .modified
          .isAfter(subDirAlpha.statSync().modified),
      isTrue,
    );

    List<String> actualOrder(List<String> names) {
      final indexed = [
        for (final name in names)
          (name: name, dy: tester.getTopLeft(find.text(name)).dy),
      ]..sort((a, b) => a.dy.compareTo(b.dy));
      return [for (final item in indexed) item.name];
    }

    const allNames = [
      'Alpha_folder',
      'beta_folder',
      '01_first.zip',
      'Apple.cbz',
      'notes.txt',
      'zebra.zip',
      'zzz_last.cbz',
    ];

    Future<void> selectSort(String optionLabel, String expectedShort) async {
      await tester.tap(find.textContaining('排序 · '));
      await tester.pumpAndSettle();
      final optionFinder = find.text(optionLabel);
      await tester.ensureVisible(optionFinder);
      await tester.pumpAndSettle();
      await tester.tap(optionFinder);
      await tester.pumpAndSettle();
      expect(find.text('排序 · $expectedShort'), findsOneWidget);
    }

    await pumpHost(
      tester,
      size: const Size(1280, 720),
      onOpen: (ctx) => showPadFileBrowser(
        context: ctx,
        mode: PadFileMode.pickFile,
        initialDirectory: rootDir.path,
      ),
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    // Default: name ascending.
    expect(find.text('排序 · 名称 ↑'), findsOneWidget);
    expect(
      actualOrder(allNames),
      equals([
        'Alpha_folder',
        'beta_folder',
        '01_first.zip',
        'Apple.cbz',
        'notes.txt',
        'zebra.zip',
        'zzz_last.cbz',
      ]),
    );

    await selectSort('名称 降序', '名称 ↓');
    expect(
      actualOrder(allNames),
      equals([
        'beta_folder',
        'Alpha_folder',
        'zzz_last.cbz',
        'zebra.zip',
        'notes.txt',
        'Apple.cbz',
        '01_first.zip',
      ]),
    );

    await selectSort('修改时间 降序', '修改时间 ↓');
    expect(
      actualOrder(allNames),
      equals([
        'beta_folder',
        'Alpha_folder',
        'zebra.zip',
        'zzz_last.cbz',
        'Apple.cbz',
        '01_first.zip',
        'notes.txt',
      ]),
    );

    await selectSort('修改时间 升序', '修改时间 ↑');
    expect(
      actualOrder(allNames),
      equals([
        'Alpha_folder',
        'beta_folder',
        'notes.txt',
        '01_first.zip',
        'Apple.cbz',
        'zzz_last.cbz',
        'zebra.zip',
      ]),
    );

    await selectSort('大小 降序', '大小 ↓');
    expect(
      actualOrder(allNames),
      equals([
        'Alpha_folder',
        'beta_folder',
        'notes.txt',
        'zzz_last.cbz',
        'Apple.cbz',
        '01_first.zip',
        'zebra.zip',
      ]),
    );

    await selectSort('大小 升序', '大小 ↑');
    expect(
      actualOrder(allNames),
      equals([
        'Alpha_folder',
        'beta_folder',
        'zebra.zip',
        '01_first.zip',
        'Apple.cbz',
        'zzz_last.cbz',
        'notes.txt',
      ]),
    );

    await selectSort('类型 升序', '类型 ↑');
    expect(
      actualOrder(allNames),
      equals([
        'Alpha_folder',
        'beta_folder',
        'Apple.cbz',
        'zzz_last.cbz',
        'notes.txt',
        '01_first.zip',
        'zebra.zip',
      ]),
    );

    await selectSort('类型 降序', '类型 ↓');
    expect(
      actualOrder(allNames),
      equals([
        'Alpha_folder',
        'beta_folder',
        '01_first.zip',
        'zebra.zip',
        'notes.txt',
        'Apple.cbz',
        'zzz_last.cbz',
      ]),
    );
  });

  testWidgets('adaptive helpers use built-in browser in console mode',
      (tester) async {
    XboxGamepadService.instance.console.value = true;
    List<String> files = const [];

    await pumpHost(
      tester,
      size: const Size(1280, 720),
      onOpen: (ctx) async {
        files = await pickFilesAdaptive(
          ctx,
          title: '选择漫画',
          allowedExtensions: ['.cbz'],
        );
      },
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    expect(find.text('选择漫画'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(files, isEmpty);
  });
}
