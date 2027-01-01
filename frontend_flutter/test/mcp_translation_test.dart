import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:shared_preferences/shared_preferences.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/image_translation/translation_types.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/foundation/image_translation/local_vision_cli.dart';
import 'package:pica_comic/foundation/image_translation/llm_translator.dart';

import 'package:pica_comic/foundation/image_translation/translation_pipeline.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/foundation/image_translation/mcp_translation.dart';

void main() {
  test('text delegation preserves register, layout and individual IDs', () {
    const lines = ['やめて。', 'はぁ…', '「本当？」'];
    final prompt = LocalVisionCli.buildTextPrompt(
      instructions: '保留人物称呼',
      target: '简体中文',
      texts: lines,
      sourceLang: 'ja',
      layout: const [
        [0, 1, 2, 3, 4]
      ],
      glossary: const {'花子': '花子'},
    );
    expect(prompt, contains('成人用语'));
    expect(prompt, contains('保留人物称呼'));
    expect(prompt, contains('编号 0 至 2'));
    final payload = jsonDecode(prompt.split('\nInput: ').last);
    expect(payload['lines'], [
      for (final (i, line) in lines.indexed) {'id': i, 'text': line},
    ]);
    expect(payload['layout'].first, [0, 1, 2, 3, 4]);
    final reply = LlmTranslator.parseForTesting(
        '[{"id":2,"unreadable":true},{"id":1,"text":"呼…"},{"id":0,"text":"住手。"}]',
        3);
    expect(reply.texts, ['住手。', '呼…', '']);
    expect(reply.issues, {2: '原文无法辨认'});
  });

  test('queued translation rejects an edited endpoint with the same id', () {
    const key = 'imageTranslationProviders';
    final saved = appdata.translationSettings;
    addTearDown(() => appdata.translationSettings = saved);
    final provider = {'id': 'local', 'url': 'http://localhost:1234'};
    appdata.translationSettings = {
      key: [provider]
    };
    final current = McpTranslation.captureRoute();
    expect(current(), isTrue);
    provider['url'] = 'http://localhost:1235';
    expect(current(), isFalse);
  });

  test('CLI response is bounded while reading and accepts split UTF-8',
      () async {
    final bytes = utf8.encode('猫');
    expect(
        await LocalVisionCli.readResponse(Stream.fromIterable([
          bytes.take(1).toList(),
          bytes.skip(1).toList(),
        ])),
        '猫');
    Stream<List<int>> oversized() async* {
      yield List.filled(262144, 97);
      yield [98];
      fail('should stop reading as soon as the limit is exceeded');
    }

    await expectLater(
        LocalVisionCli.readResponse(oversized()), throwsFormatException);
  });

  test('cancelled delegation does not decode or send the page', () async {
    SharedPreferences.setMockInitialValues({});
    final labs = LabsConfig.instance..resetForTesting();
    await labs.unlock();
    await labs.setTranslationDelegation(true);
    await McpTranslation.select('codex');
    addTearDown(() async {
      await McpTranslation.select('');
      labs.resetForTesting();
    });
    await expectLater(
      McpTranslation.translate(
          () async => fail('unexpected decode'), 'ja', 'zh', {},
          shouldCancel: () => true),
      throwsA(isA<PipelineCanceled>()),
    );
  });

  test('local translation requires both Labs and a separate opt-in', () async {
    SharedPreferences.setMockInitialValues({});
    final labs = LabsConfig.instance..resetForTesting();
    await labs.unlock();
    expect(labs.translationDelegation, isFalse);
    await expectLater(McpTranslation.select('codex'), throwsStateError);
    await labs.setTranslationDelegation(true);
    expect(McpTranslation.enabled, isFalse);
    await McpTranslation.select('chatgpt');
    expect(McpTranslation.ready, isTrue);
    expect(McpTranslation.activeModel, 'gpt-6-luna');
    expect(McpTranslation.activeEffort, 'low');
    await labs.load();
    expect(labs.translationDelegation, isTrue);
    await labs.setTranslationDelegation(false);
    expect(McpTranslation.ready, isFalse);
    await labs.setTranslationDelegation(true);
    await labs.lockAndResetDefaults();
    await labs.unlock();
    await labs.load();
    expect(labs.translationDelegation, isFalse);
    expect(McpTranslation.enabled, isFalse);
    await McpTranslation.select('');
    labs.resetForTesting();
  });

  test('detect both local vision CLI versions without sending data', () async {
    for (final name in ['codex', 'chatgpt']) {
      final info = await LocalVisionCli.check(name);
      expect(info, contains(RegExp(r'\d+\.\d+')));
      expect(File(info.split('\n').last).existsSync(), isTrue);
    }
  }, skip: Platform.environment['YOMIHIME_TEST_CLI'] != '1');
  const sample =
      '{"regions":[{"source":"猫","text":"cat","box":[100,200,500,600],"erase":[150,220,450,580],"fg":"000000","bg":"FFFFFF"}]}';
  test('lettering and erase boxes scale independently to decoded pixels', () {
    final r = parseMcpRegions(sample, 800, 1200).single;
    expect([r.rect.left, r.rect.top, r.rect.right, r.rect.bottom],
        [80, 240, 400, 720]);
    expect(r.eraseRect.left, 120);
    expect(r.textColor, 0xff000000);
    expect(r.backgroundColor, 0xffffffff);
    expect(parseMcpRegions('{"regions":[]}', 800, 1200), isEmpty);
  });
  test('reject broken responses before caching any regions', () {
    for (final raw in [
      '{}',
      '{"error":"no","regions":[]}',
      sample.replaceFirst('150', '-1'),
      sample.replaceFirst('500', '1001'),
      sample.replaceFirst('150', '80'),
      sample.replaceFirst('cat', ' '),
      sample.replaceFirst('FFFFFF', 'white')
    ]) {
      expect(() => parseMcpRegions(raw, 800, 1200), throwsFormatException);
    }
  });

  final python = Platform.environment['YOMIHIME_MCP_PYTHON'];
  test('official SDK stdio and local vision endpoint round trip', () async {
    final client = McpClient();
    addTearDown(client.close);
    final script = await File('assets/translation_mcp.py').readAsString();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final dir = await Directory.systemTemp.createTemp('mcp-test');
    addTearDown(() => dir.delete(recursive: true));
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    canvas.drawRect(const ui.Rect.fromLTWH(40, 80, 10, 30), ui.Paint());
    final picture = recorder.endRecording();
    final image = await picture.toImage(200, 300);
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
    image.dispose();
    picture.dispose();
    await File('${dir.path}/page.png').writeAsBytes(png);
    server.listen((request) async {
      expect(request.headers.value('Authorization'), 'Bearer fake');
      final body = jsonDecode(await utf8.decoder.bind(request).join());
      final content = body['messages'][0]['content'];
      expect(content[0]['text'], contains('简体中文'));
      expect(content[1]['image_url']['url'],
          'data:image/png;base64,${base64Encode(png)}');
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'choices': [
          {
            'message': {'content': sample}
          }
        ]
      }));
      await request.response.close();
    });
    expect(
        await client
            .call(python!, script, 'check_provider', {'provider': 'custom'}),
        'OK');
    var checks = 0;
    await expectLater(
        client.call(python, script, 'check_provider', {'provider': 'custom'},
            canSend: () => ++checks == 1),
        throwsA(isA<PipelineCanceled>()));
    final raw = await client.call(python, script, 'translate_page', {
      'provider': 'custom',
      'source': 'auto',
      'target': '简体中文',
      'glossary': {},
      'directory': dir.path,
      'endpoint': 'http://127.0.0.1:${server.port}/chat/completions',
      'key': 'fake',
      'model': 'test'
    });
    final regions = parseMcpRegions(raw, 200, 300);
    expect(regions.single.text, 'cat');
    final rendered = await PageTranslationPipeline().renderPage(png, regions);
    final codec = await ui.instantiateImageCodec(rendered);
    final result = (await codec.getNextFrame()).image;
    expect([result.width, result.height], [200, 300]);
    final pixels = (await result.toByteData())!.buffer.asUint8List();
    expect(pixels.take(4), [255, 255, 255, 255]);
    expect(rendered, isNot(orderedEquals(png)));
    result.dispose();
    codec.dispose();
  }, skip: python == null);

  test('Codex and ChatGPT catalogs split accurately with exact thinking levels',
      () {
    final raw = jsonEncode({
      'models': [
        {
          'slug': 'gpt-6.3-astra',
          'display_name': 'GPT-6.3-Astra',
          'visibility': 'list',
          'default_reasoning_level': 'low',
          'supported_reasoning_levels': [
            {'effort': 'low'},
            {'effort': 'medium'},
            {'effort': 'high'},
            {'effort': 'xhigh'},
            {'effort': 'max'},
            {'effort': 'ultra'},
            {'effort': 'persistent'},
          ],
        },
        {
          'slug': 'gpt-6.2-astra',
          'display_name': 'GPT-6.2-Astra',
          'visibility': 'list',
          'default_reasoning_level': 'low',
          'supported_reasoning_levels': [
            {'effort': 'low'},
            {'effort': 'medium'},
            {'effort': 'high'},
            {'effort': 'xhigh'},
            {'effort': 'max'},
            {'effort': 'ultra'},
          ],
        },
        {
          'slug': 'gpt-6.2-sol',
          'display_name': 'GPT-6.2-Sol',
          'visibility': 'list',
          'default_reasoning_level': 'low',
          'supported_reasoning_levels': [
            {'effort': 'low'},
            {'effort': 'medium'},
            {'effort': 'high'},
            {'effort': 'xhigh'},
            {'effort': 'max'},
            {'effort': 'ultra'},
          ],
        },
        {
          'slug': 'gpt-6.1-sol',
          'display_name': 'GPT-6.1-Sol',
          'visibility': 'list',
          'default_reasoning_level': 'low',
          'supported_reasoning_levels': [
            {'effort': 'low'},
            {'effort': 'medium'},
            {'effort': 'high'},
            {'effort': 'xhigh'},
            {'effort': 'max'},
            {'effort': 'ultra'},
          ],
        },
        {
          'slug': 'gpt-6-luna',
          'display_name': 'GPT-6-Luna',
          'visibility': 'list',
          'default_reasoning_level': 'medium',
          'supported_reasoning_levels': [
            {'effort': 'low'},
            {'effort': 'medium'},
            {'effort': 'high'},
            {'effort': 'xhigh'},
            {'effort': 'max'},
          ],
        },
        {
          'slug': 'gpt-5.6-luna',
          'display_name': 'GPT-5.6-Luna',
          'visibility': 'list',
          'default_reasoning_level': 'medium',
          'supported_reasoning_levels': [
            {'effort': 'low'},
            {'effort': 'medium'},
            {'effort': 'high'},
            {'effort': 'xhigh'},
            {'effort': 'max'},
          ],
        },
        {
          'slug': 'gpt-reserve',
          'display_name': 'GPT-Reserve',
          'visibility': 'hide',
          'default_reasoning_level': 'medium',
          'supported_reasoning_levels': [
            {'effort': 'low'},
            {'effort': 'medium'},
          ],
        },
      ],
    });
    final catalog = LocalVisionCli.parseCodexModelsJson(raw);
    expect(catalog.map((m) => m.id), isNot(contains('gpt-reserve')));

    final chatgpt = LocalVisionCli.filterCatalogForProvider(catalog, 'chatgpt');
    expect(chatgpt.first.id, 'gpt-6-luna');
    final luna = chatgpt.firstWhere((m) => m.id == 'gpt-6-luna');
    expect(luna.defaultEffort, 'medium');
    expect(
      luna.supportedEfforts,
      isNot(anyOf(contains('none'), contains('ultra'), contains('persistent'))),
    );
    final sol62 = chatgpt.firstWhere((m) => m.id == 'gpt-6.2-sol');
    expect(sol62.defaultEffort, 'none');
    expect(sol62.supportedEfforts, contains('none'));
    expect(
      sol62.supportedEfforts,
      isNot(anyOf(contains('ultra'), contains('persistent'))),
    );
    final sol61 = chatgpt.firstWhere((m) => m.id == 'gpt-6.1-sol');
    expect(
      sol61.supportedEfforts,
      isNot(anyOf(contains('none'), contains('ultra'), contains('persistent'))),
    );

    final codex = LocalVisionCli.filterCatalogForProvider(catalog, 'codex');
    expect(codex.map((m) => m.id), isNot(contains('gpt-6-luna')));
    expect(codex.map((m) => m.id), isNot(contains('gpt-5.6-luna')));
    final astra63 = codex.firstWhere((m) => m.id == 'gpt-6.3-astra');
    expect(astra63.supportedEfforts, contains('persistent'));
    expect(astra63.supportedEfforts, isNot(contains('none')));
    final astra62 = codex.firstWhere((m) => m.id == 'gpt-6.2-astra');
    expect(astra62.supportedEfforts, contains('ultra'));
    expect(astra62.supportedEfforts, isNot(contains('persistent')));
    expect(astra62.supportedEfforts, isNot(contains('none')));
  });
}
