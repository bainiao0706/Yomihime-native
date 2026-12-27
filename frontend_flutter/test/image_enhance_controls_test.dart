import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/foundation/appdata.dart';
import 'package:pica_comic/foundation/image_enhance_shader.dart';
import 'package:pica_comic/pages/settings/image_enhance_controls.dart';

void main() {
  testWidgets('compare modes and zoom do not alter enhancement values',
      (tester) async {
    final previous = List<String>.of(appdata.settings);
    addTearDown(() => appdata.settings = previous);
    appdata.settings[107] = '1';
    var saves = 0;
    await tester.runAsync(() async {
      await ImageEnhanceShader.instance.preload();
    });
    expect(ImageEnhanceShader.instance.isAvailable, isTrue);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
      child: SizedBox(
          width: 368, child: ImageEnhanceControls(onSave: () => saves++)),
    ))));
    for (var i = 0;
        i < 50 && find.byIcon(Icons.zoom_in).evaluate().isEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.tap(find.byIcon(Icons.zoom_in));
    await tester.pump();
    expect(find.byIcon(Icons.zoom_out), findsOneWidget);
    for (final label in ['原图', '增强后', '拖动对比']) {
      final chip = find.widgetWithText(ChoiceChip, label);
      await tester.tap(chip);
      await tester.pump();
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
    }
    expect(saves, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('presets, fine tuning, undo, reset and toggle preserve settings',
      (tester) async {
    final previous = List<String>.of(appdata.settings);
    addTearDown(() => appdata.settings = previous);
    appdata.settings[107] = '0';
    var saves = 0;
    final shader = ImageEnhanceShader.instance;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
      child: SizedBox(
          width: 320, child: ImageEnhanceControls(onSave: () => saves++)),
    ))));
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pump();
    }

    await tap(find.byType(SwitchListTile));
    await tap(find.text('彩漫'));
    expect(shader.vibrance, 0.25);
    await tap(find.byIcon(Icons.add).last);
    expect(shader.vibrance, 0.30);
    await tap(find.text('撤销'));
    expect(shader.vibrance, 0.25);
    final slider = find.byType(Slider).first;
    await tester.ensureVisible(slider);
    final before = saves;
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await gesture.moveBy(const Offset(16, 0));
    await tester.pump();
    expect(saves, before);
    await gesture.up();
    await tester.pump();
    expect(saves, before + 1);
    expect(shader.strength, greaterThan(0.4));
    await tap(find.text('撤销'));
    expect(shader.strength, 0.4);
    await tap(find.text('恢复默认'));
    expect(shader.strength, 0.5);
    expect(shader.vibrance, 0);
    await tap(find.text('黑白线稿'));
    await tap(find.byType(SwitchListTile));
    expect(find.byType(Slider), findsNothing);
    await tap(find.byType(SwitchListTile));
    expect(shader.contrast, 0.25);
    expect(tester.takeException(), isNull);
  });

  testWidgets('denoise, gamma, redo, single-param reset, and custom presets work',
      (tester) async {
    final previous = List<String>.of(appdata.settings);
    addTearDown(() => appdata.settings = previous);
    ImageEnhanceShader.writeSetting(ImageEnhanceShader.enabledSettingIndex, '1');
    var saves = 0;
    final shader = ImageEnhanceShader.instance;
    await tester.runAsync(() async {
      await shader.preload();
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
      child: SizedBox(
          width: 420, child: ImageEnhanceControls(onSave: () => saves++)),
    ))));
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pump();
    }

    await tap(find.text('去噪清晰'));
    expect(shader.denoise, 0.45);
    expect(shader.strength, 0.90);
    await tap(find.text('夜间护眼'));
    expect(shader.gamma, -0.25);
    expect(shader.denoise, 0.20);

    // Undo and redo round-trip.
    await tap(find.text('撤销'));
    expect(shader.denoise, 0.45);
    expect(shader.gamma, 0.0);
    await tap(find.text('重做'));
    expect(shader.denoise, 0.20);
    expect(shader.gamma, -0.25);

    // Click value label to reset single parameter (gamma -> 0%).
    await tap(find.text('-25%'));
    expect(shader.gamma, 0.0);
    expect(shader.denoise, 0.20);

    // Save, apply, and delete a custom preset.
    await tap(find.text('保存预设'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '我的配置');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(shader.customPresets.map((p) => p.name), contains('我的配置'));
    expect(find.widgetWithText(InputChip, '我的配置'), findsOneWidget);

    await tap(find.text('自然'));
    expect(shader.denoise, 0.0);
    await tap(find.widgetWithText(InputChip, '我的配置'));
    expect(shader.denoise, 0.20);
    expect(shader.strength, 0.40);

    final savedChip = find.widgetWithText(InputChip, '我的配置');
    final chipWidget = tester.widget<InputChip>(savedChip);
    chipWidget.onDeleted?.call();
    await tester.pump();
    expect(shader.customPresets, isEmpty);
    expect(saves, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  test('updated shader compiles and activates for denoise-only or gamma-only',
      () async {
    final previous = List<String>.of(appdata.settings);
    addTearDown(() => appdata.settings = previous);
    final shader = ImageEnhanceShader.instance;
    await shader.preload();
    expect(shader.isAvailable, isTrue);

    ImageEnhanceShader.writeSetting(ImageEnhanceShader.enabledSettingIndex, '1');
    ImageEnhanceShader.writeSetting(ImageEnhanceShader.strengthSettingIndex, '0');
    ImageEnhanceShader.writeSetting(ImageEnhanceShader.claritySettingIndex, '0');
    ImageEnhanceShader.writeSetting(ImageEnhanceShader.contrastSettingIndex, '0');
    ImageEnhanceShader.writeSetting(ImageEnhanceShader.vibranceSettingIndex, '0');
    ImageEnhanceShader.writeSetting(ImageEnhanceShader.denoiseSettingIndex, '0.4');
    ImageEnhanceShader.writeSetting(ImageEnhanceShader.gammaSettingIndex, '0');

    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 4, 4),
      Paint()..color = const Color(0xFF808080),
    );
    final pic = recorder.endRecording();
    final image = await pic.toImage(4, 4);
    pic.dispose();
    addTearDown(image.dispose);

    final denoiseShader = shader.shaderFor(image);
    expect(denoiseShader, isNotNull);
    denoiseShader?.dispose();

    ImageEnhanceShader.writeSetting(ImageEnhanceShader.denoiseSettingIndex, '0');
    ImageEnhanceShader.writeSetting(ImageEnhanceShader.gammaSettingIndex, '-0.2');
    final gammaShader = shader.shaderFor(image);
    expect(gammaShader, isNotNull);
    gammaShader?.dispose();

    ImageEnhanceShader.writeSetting(ImageEnhanceShader.gammaSettingIndex, '0');
    expect(shader.shaderFor(image), isNull);
  });
}
