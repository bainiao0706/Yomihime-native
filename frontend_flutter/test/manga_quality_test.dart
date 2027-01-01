import 'package:pica_comic/foundation/image_translation/ort_ffi.dart';
import 'package:pica_comic/foundation/image_translation/translation_models.dart';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/foundation/image_translation/translation_worker.dart';
import 'package:pica_comic/foundation/image_translation/translation_types.dart';

import 'package:pica_comic/foundation/image_translation/page_renderer.dart';
import 'package:pica_comic/foundation/image_translation/translation_pipeline.dart';
import 'package:pica_comic/foundation/image_translation/llm_translator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('single Japanese replies survive, numbers and punctuation do not', () {
    expect(isDialogueText('え？'), isTrue);
    expect(isDialogueText('走！'), isTrue);
    expect(isDialogueText('９２'), isFalse);
    expect(isDialogueText('……？！'), isFalse);
    expect(isDialogueText('ー'), isFalse);
  });
  test('wide spreads and tall strips have complete overlapping coverage', () {
    final windows = detectionWindows(2300, 3200).toList();
    expect(windows.last.right, 2300);
    expect(windows.last.bottom, 3200);
    expect(windows.first.right - windows[1].left, greaterThanOrEqualTo(192));
    expect(windows.every((w) => w.width == 1280 && w.height == 1280), isTrue);
  });
  test('CTC confidence excludes blank steps and duplicate tokens', () {
    final r = decodeLine(
        Float32List.fromList([.1, .9, .2, .8, .99, .01, .3, .7]), 2, ['', '好']);
    expect(r.text, '好好');
    expect(r.score, closeTo(.8, .001));
  });
  test(
      'five bubbles distinguish unavailable, blank, refused and skipped replies',
      () {
    final result = LlmTranslator.parseForTesting(
        '{"lines":[{"id":0,"text":"你好"},{"id":2,"text":" "},{"id":3,"refusal":"private"},{"id":4,"skip":true}]}',
        5);
    expect(result.issues, {1: '未返回', 2: '译文为空', 3: '模型明确拒答'});
    expect(result.texts.last, kSkippedTranslationSentinel);
    expect(LlmTranslator.parseForTesting('[{"skip":true}]', 1).texts.single,
        kSkippedTranslationSentinel);
    expect(() => LlmTranslator.parseForTesting('{"refusal":true}', 5),
        throwsFormatException);
  });
  test('ambiguous translation IDs cannot overwrite a different bubble', () {
    for (final reply in [
      '[{"id":0,"text":"a"},{"id":0,"text":"b"}]',
      '[{"id":0.5,"text":"a"}]'
    ]) {
      expect(
          () => LlmTranslator.parseForTesting(reply, 2), throwsFormatException);
    }
  });
  test(
      'balanced dialogue preserves punctuation and avoids a lone last character',
      () {
    const text = '今天下雨，所以我不去了。';
    final lines = balanceDialogue(text, 3).split('\n');
    expect(lines.join(), text);
    expect(
        lines.every(
            (s) => s.length >= 2 && !s.startsWith('，') && !s.startsWith('。')),
        isTrue);
  });
  test('lettering stops at line art and other balloons', () {
    final pixels = Uint8List(140 * 100 * 4)..fillRange(0, 140 * 100 * 4, 255);
    for (var i = 0; i < 100; i++) {
      pixels[(i * 140 + 33) * 4] = 0;
    }
    const first = ui.Rect.fromLTRB(40, 35, 78, 65);
    const second = ui.Rect.fromLTRB(90, 35, 125, 65);
    final box =
        fitBubbleInterior(RgbaImage(140, 100, pixels), [first, second], 0);
    expect(box.left, greaterThan(33));
    expect(box.width, greaterThan(first.width));
    expect(box.right, lessThanOrEqualTo(87));
  });
  test('finish both exchanges in the right panel before crossing a border', () {
    final pixels = Uint8List(400 * 300 * 4)..fillRange(0, 400 * 300 * 4, 255);
    for (var y = 0; y < 300; y++) {
      pixels.fillRange((y * 400 + 200) * 4, (y * 400 + 201) * 4, 0);
    }
    OcrBlock bubble(int x, int y, String text) => OcrBlock(
        rect: IntRect(x, y, x + 55, y + 40),
        text: text,
        language: 'ja',
        backgroundColor: 0xffffffff,
        textColor: 0xff000000);
    final blocks = [
      bubble(20, 20, 'C'),
      bubble(310, 22, 'A'),
      bubble(20, 210, 'D'),
      bubble(310, 190, 'B')
    ];
    final page = RgbaImage(400, 300, pixels);
    expect(orderDialogue(blocks, 'ja', page: page).map((b) => b.text).join(),
        'ABCD');
    expect(orderDialogue(blocks, 'en', page: page).map((b) => b.text).join(),
        'CDAB');
  });
  test('thin form rules block guessed paragraphs only on tiny rows', () {
    final pixels = Uint8List(100 * 80 * 4)..fillRange(0, 100 * 80 * 4, 255);
    final page = RgbaImage(100, 80, pixels);
    final bounds = IntRect(0, 0, 100, 80);
    final lines = [
      for (final y in [5, 35, 60]) IntRect(0, y, 95, y + 12)
    ];
    expect(isTinyRuledBlock(page, bounds, lines), isFalse);
    for (final y in [22, 52]) {
      pixels.fillRange(y * 400, y * 400 + 400, 165);
    }
    expect(isTinyRuledBlock(page, bounds, lines), isTrue);
    expect(isTinyRuledBlock(page, bounds, [lines.first]), isFalse);
  });
  test('white ink on pale grey is normalized as dark ink', () {
    final pixels = Uint8List(40 * 40 * 4)..fillRange(0, 40 * 40 * 4, 185);
    for (var y = 5; y < 35; y++) {
      pixels.fillRange((y * 40 + 16) * 4, (y * 40 + 24) * 4, 248);
    }
    final crop = cropMangaOcrNormalized(
        RgbaImage(40, 40, pixels), IntRect(0, 0, 40, 40));
    expect(crop[112 * 224 + 112], lessThan(-0.8));
    expect(crop[112 * 224 + 40], greaterThan(0.8));
  });
  // flutter_tester can pick System32's older ONNX runtime before the app DLL.
  final dll = File('build/windows/x64/runner/Debug/onnxruntime.dll');
  if (Platform.isWindows &&
      Platform.environment['YH_OCR_TEST'] != null &&
      dll.existsSync()) {
    DynamicLibrary.open(dll.absolute.path);
  }
  final mobile = Platform.environment['YH_OCR_MOBILE'];
  final root = Platform.environment['YH_OCR_TEST'];
  WorkerModelPaths modelPaths() => WorkerModelPaths(
      detector: '$root/text_detector/det.onnx',
      jaEncoder: '$root/ocr_ja/encoder.onnx',
      jaDecoder: '$root/ocr_ja/decoder.onnx',
      jaVocab: '$root/ocr_ja/vocab.txt',
      recModels: {if (mobile != null) 'zh5': '$mobile/rec.onnx'},
      recDicts: {if (mobile != null) 'zh5': '$mobile/dict.txt'},
      recLanguages: const {'zh5': 'zh'},
      engines: resolveOcrEngines('ja',
          installed: {if (mobile != null) 'zh5', 'ja'}));
  test('Japanese prefers mobile with optional manga review', () {
    expect(resolveOcrEngines('ja', installed: {'ja', 'zh5'}), ['zh5', 'ja']);
    expect(resolveOcrEngines('ja', installed: {'zh5'}), ['zh5']);
    expect(resolveOcrEngines('ja', installed: {'ja'}), ['ja']);
    expect(resolveOcrEngines('zh', installed: {'zh5', 'ja'}), ['zh5']);
  });
  test('local Japanese models read synthetic dialogue', () async {
    final loader = FontLoader('YHTest');
    loader.addFont(File('C:/Windows/Fonts/YuGothB.ttc')
        .readAsBytes()
        .then((b) => ByteData.sublistView(b)));
    await loader.load();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    void write(String value, double x, double y) {
      final builder = ui.ParagraphBuilder(
          ui.ParagraphStyle(fontFamily: 'YHTest', fontSize: 36))
        ..pushStyle(ui.TextStyle(color: const ui.Color(0xff171717)))
        ..addText(value);
      final para = builder.build()
        ..layout(const ui.ParagraphConstraints(width: 440));
      canvas.drawParagraph(para, ui.Offset(x, y));
      para.dispose();
    }

    write('どうして？', 610, 120);
    write('雨が降るから', 130, 110);
    for (final (i, c) in 'ありがとう'.split('').indexed) {
      write(c, 540, 390 + i * 39);
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(900, 800);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    final worker = TranslationWorker.instance;
    addTearDown(worker.dispose);
    final blocks = await worker.ocrPage(
        RgbaImage(900, 800, bytes!.buffer.asUint8List()),
        sourceLang: 'ja',
        useGpu: Platform.environment['YH_OCR_GPU'] == '1',
        gpuDeviceId: 0,
        paths: modelPaths());
    for (final b in blocks) {
      debugPrint(
          '${b.text} ${b.rect.left},${b.rect.top} ${b.rect.width}x${b.rect.height}');
    }
    expect(blocks, hasLength(3));
    expect(blocks.first.rect.left, closeTo(610, 15));
    expect(blocks[1].rect.left, closeTo(130, 15));
    expect(blocks.last.rect.height, greaterThan(160));
    expect(blocks.map((b) => b.text.replaceAll('?', '？')),
        ['どうして？', '雨が降るから', 'ありがとう']);
    // Fixed translations isolate the local erasing and lettering pass from any paid model.
    final pipeline = PageTranslationPipeline();
    final regions =
        pipeline.regionsFromTranslation(blocks, ['为什么？', '因为要下雨了。', '谢谢你。']);
    final rendered =
        await pipeline.renderPage(png!.buffer.asUint8List(), regions);
    final codec = await ui.instantiateImageCodec(rendered);
    final frame = (await codec.getNextFrame()).image;
    final output = (await frame.toByteData())!.buffer.asUint8List();
    expect(frame.width, 900);
    expect(frame.height, 800);
    for (final block in blocks) {
      var ink = 0, changed = 0;
      final box = block.rect;
      for (var y = box.top; y < box.bottom; y++) {
        for (var x = box.left; x < box.right; x++) {
          final offset = 4 * (y * 900 + x);
          if (output[offset] < 110) ink++;
          if (output[offset] != bytes.getUint8(offset)) changed++;
        }
      }
      expect(ink, greaterThan(60));
      expect(changed, greaterThan(60));
    }
    frame.dispose();
    codec.dispose();
  }, skip: root == null);
  final samples = Platform.environment['YH_OCR_SAMPLES'];
  test('inspect local Japanese samples', () async {
    final worker = TranslationWorker.instance;
    addTearDown(worker.dispose);
    debugPrint(
        'DirectML available: ${OrtRuntime.isDirectMlAvailable}, RSS start: ${ProcessInfo.currentRss}');
    for (final path in samples!.split('|')) {
      final codec =
          await ui.instantiateImageCodec(await File(path).readAsBytes());
      final frame = (await codec.getNextFrame()).image;
      final bytes = await frame.toByteData();
      final blocks = await worker.ocrPage(
          RgbaImage(frame.width, frame.height, bytes!.buffer.asUint8List()),
          sourceLang: 'ja',
          useGpu: Platform.environment['YH_OCR_GPU'] == '1',
          gpuDeviceId: 0,
          onProgress: (e) => debugPrint('${e.detail} ${e.providerLabel}'),
          paths: modelPaths());
      debugPrint(
          '${frame.width} -> ${blocks.length}, PID $pid RSS ${ProcessInfo.currentRss}');
      for (final b in blocks) {
        debugPrint(
            '${b.text} ${b.rect.left},${b.rect.top} ${b.rect.width}x${b.rect.height}');
      }
      frame.dispose();
      codec.dispose();
    }
  }, skip: root == null || samples == null);
}
