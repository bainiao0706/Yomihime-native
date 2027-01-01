import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/appdata.dart';
import 'package:pica_comic/foundation/image_translation/inpaint.dart';
import 'package:pica_comic/foundation/image_translation/translation_pipeline.dart';
import 'package:pica_comic/foundation/image_translation/translation_types.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/foundation/image_translation/llm_translator.dart';
import 'package:pica_comic/foundation/image_translation/local_vision_cli.dart';
import 'package:pica_comic/foundation/image_translation/mcp_translation.dart';
import 'package:pica_comic/foundation/image_translation/ort_ffi.dart';
import 'package:pica_comic/foundation/image_translation/public_translator.dart';
import 'package:pica_comic/foundation/image_translation/translation_activity.dart';
import 'package:pica_comic/foundation/image_translation/translation_config.dart';
import 'package:pica_comic/foundation/image_translation/translation_models.dart';
import 'package:pica_comic/foundation/image_translation/translation_service.dart';
import 'package:pica_comic/foundation/image_translation/translation_worker.dart';
import 'package:pica_comic/pages/reader/comic_reading_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory testDataDir;

  setUpAll(() {
    testDataDir = Directory.systemTemp.createTempSync('yomihime_ai_ux_test_');
    App.dataPath = testDataDir.path;
  });

  tearDownAll(() {
    if (testDataDir.existsSync()) testDataDir.deleteSync(recursive: true);
  });

  group('LlmTranslator.extractMessageContent', () {
    test('returns plain String content', () {
      expect(
        LlmTranslator.extractMessageContent({'content': '你好世界'}),
        '你好世界',
      );
    });

    test('joins OpenAI content-part list text entries', () {
      expect(
        LlmTranslator.extractMessageContent({
          'content': [
            {'type': 'text', 'text': '{"lines":['},
            {'type': 'image_url', 'image_url': {'url': 'ignored'}},
            {'type': 'text', 'text': '{"id":0,"text":"你好"}]}'},
            {'type': 'text', 'text': '   '},
          ],
        }),
        '{"lines":[\n{"id":0,"text":"你好"}]}',
      );
    });

    test('returns null for missing or non-map message', () {
      expect(LlmTranslator.extractMessageContent(null), isNull);
      expect(LlmTranslator.extractMessageContent({}), isNull);
      expect(LlmTranslator.extractMessageContent({'content': []}), isNull);
    });
  });

  group('LlmTranslator.parseForTesting', () {
    test('strips <think> block and unwraps markdown json fence', () {
      const reply = '''
<think>
Let me think about {"not": "the answer"} carefully.
</think>
```json
{"lines":[{"id":0,"text":"你好"},{"id":1,"text":"谢谢"}],"names":{"太郎":"太郎"}}
```
''';
      final result = LlmTranslator.parseForTesting(reply, 2);
      expect(result.texts, ['你好', '谢谢']);
      expect(result.glossary, {'太郎': '太郎'});
    });

    test('handles unclosed leading <think> tag before JSON', () {
      const reply = '<think>reasoning text {"lines":[{"id":0,"text":"早安"}]}';
      final result = LlmTranslator.parseForTesting(reply, 1);
      expect(result.texts, ['早安']);
    });

    test('accepts string and double line IDs', () {
      const reply =
          '{"lines":[{"id":"0","text":"第一句"},{"id":1.0,"text":"第二句"}]}';
      final result = LlmTranslator.parseForTesting(reply, 2);
      expect(result.texts, ['第一句', '第二句']);
    });

    test('falls back to positional mapping when IDs are omitted', () {
      const reply = '[{"text":"甲"},{"text":"乙"}]';
      expect(LlmTranslator.parseForTesting(reply, 2).texts, ['甲', '乙']);

      const stringArray = '["一","二"]';
      expect(LlmTranslator.parseForTesting(stringArray, 2).texts, ['一', '二']);
    });
  });

  group('ImageTranslationService status counters & clearQueue', () {
    test('exposes activeCount/queuedCount and clearQueue stays safe when idle',
        () {
      final service = ImageTranslationService.instance;
      expect(service.activeCount, greaterThanOrEqualTo(0));
      expect(service.queuedCount, greaterThanOrEqualTo(0));
      var notified = 0;
      void listener() => notified++;
      service.addListener(listener);
      addTearDown(() => service.removeListener(listener));

      service.clearQueue();
      expect(notified, 0);
    });
  });

  group('TranslationConfig.afterSaveAction', () {
    final prev = appdata.translationSettings[TranslationConfig.afterSaveActionKey];

    tearDown(() {
      if (prev == null) {
        appdata.translationSettings.remove(TranslationConfig.afterSaveActionKey);
      } else {
        appdata.translationSettings[TranslationConfig.afterSaveActionKey] = prev;
      }
    });

    test('defaults to ask when unset or unrecognized', () {
      appdata.translationSettings.remove(TranslationConfig.afterSaveActionKey);
      expect(TranslationConfig.afterSaveAction, 'ask');

      appdata.translationSettings[TranslationConfig.afterSaveActionKey] = 'invalid';
      expect(TranslationConfig.afterSaveAction, 'ask');
    });

    test('reads auto and off values', () {
      appdata.translationSettings[TranslationConfig.afterSaveActionKey] = 'auto';
      expect(TranslationConfig.afterSaveAction, 'auto');

      appdata.translationSettings[TranslationConfig.afterSaveActionKey] = 'off';
      expect(TranslationConfig.afterSaveAction, 'off');
    });
  });

  group('TranslationConfig.autoTranslateOnRead', () {
    final prev =
        appdata.translationSettings[TranslationConfig.autoTranslateOnReadKey];

    tearDown(() {
      if (prev == null) {
        appdata.translationSettings
            .remove(TranslationConfig.autoTranslateOnReadKey);
      } else {
        appdata.translationSettings[TranslationConfig.autoTranslateOnReadKey] =
            prev;
      }
    });

    test('defaults to false and reads true/false values', () {
      appdata.translationSettings
          .remove(TranslationConfig.autoTranslateOnReadKey);
      expect(TranslationConfig.autoTranslateOnRead, isFalse);

      appdata.translationSettings[TranslationConfig.autoTranslateOnReadKey] =
          true;
      expect(TranslationConfig.autoTranslateOnRead, isTrue);

      appdata.translationSettings[TranslationConfig.autoTranslateOnReadKey] =
          false;
      expect(TranslationConfig.autoTranslateOnRead, isFalse);
    });
  });

  group('TranslationConfig.useGpu & OrtRuntime.isDirectMlAvailable', () {
    final prevUseGpu = appdata.translationSettings[TranslationConfig.useGpuKey];

    tearDown(() {
      if (prevUseGpu == null) {
        appdata.translationSettings.remove(TranslationConfig.useGpuKey);
      } else {
        appdata.translationSettings[TranslationConfig.useGpuKey] = prevUseGpu;
      }
    });

    test('defaults useGpu to true and reads false/true values', () {
      appdata.translationSettings.remove(TranslationConfig.useGpuKey);
      expect(TranslationConfig.useGpu, isTrue);

      appdata.translationSettings[TranslationConfig.useGpuKey] = false;
      expect(TranslationConfig.useGpu, isFalse);

      appdata.translationSettings[TranslationConfig.useGpuKey] = true;
      expect(TranslationConfig.useGpu, isTrue);
    });

    test('OrtRuntime.isDirectMlAvailable returns a bool without throwing', () {
      expect(OrtRuntime.isDirectMlAvailable, isA<bool>());
    });

    test('OrtRuntime.parseGpuNames filters virtual adapters and deduplicates', () {
      const sample = '''
AMD Radeon(TM) 610M
GameViewer Virtual Display Adapter
MuMuPlayer Virtual Display Adapter
SudoMaker Virtual Display Adapter
NVIDIA GeForce RTX 5070 Ti Laptop GPU
NVIDIA GeForce RTX 5070 Ti Laptop GPU
Microsoft Basic Display Driver
''';
      expect(
        OrtRuntime.parseGpuNames(sample),
        [
          'AMD Radeon(TM) 610M',
          'NVIDIA GeForce RTX 5070 Ti Laptop GPU',
        ],
      );
    });
  });

  group('TranslationModelStore mirror failover & missingFor', () {
    final prevEndpoint =
        appdata.translationSettings[TranslationModelStore.hfEndpointSettingKey];

    tearDown(() {
      if (prevEndpoint == null) {
        appdata.translationSettings
            .remove(TranslationModelStore.hfEndpointSettingKey);
      } else {
        appdata.translationSettings[TranslationModelStore.hfEndpointSettingKey] =
            prevEndpoint;
      }
    });

    test('appends alternate HF mirror and ModelScope fallback automatically', () {
      appdata.translationSettings[TranslationModelStore.hfEndpointSettingKey] =
          'https://huggingface.co';
      final urls = TranslationModelStore.resolvedUrlsFor(
        TranslationModels.detector,
        TranslationModels.detector.files.first,
      );
      expect(urls.any((u) => u.startsWith('https://huggingface.co/')), isTrue);
      expect(urls.any((u) => u.startsWith('https://hf-mirror.com/')), isTrue);
      expect(urls.any((u) => u.contains('modelscope.cn')), isTrue);
    });

    test('missingFor reports detector and OCR models for ja/auto when absent', () {
      TranslationModels.invalidateReadyCache();
      final missingJa = TranslationModels.missingFor('ja');
      expect(missingJa.map((c) => c.id), contains('text_detector'));
      expect(missingJa.map((c) => c.id), contains('ocr_zh_v5'));
      final missingAuto = TranslationModels.missingFor('auto');
      expect(missingAuto.map((c) => c.id), contains('text_detector'));
    });
  });

  group('LocalVisionCli & McpTranslation Gemini + model/effort selection', () {
    test('sanitizes model names and thinking levels strictly', () {
      expect(LocalVisionCli.sanitizeModelName('gpt-6.1-sol'), 'gpt-6.1-sol');
      expect(
        LocalVisionCli.sanitizeModelName('gemini-4-neon-medium'),
        'gemini-4-neon-medium',
      );
      expect(LocalVisionCli.sanitizeModelName('bad; rm -rf /'), '');
      expect(LocalVisionCli.sanitizeEffort('medium'), 'medium');
      expect(LocalVisionCli.sanitizeEffort('none'), 'none');
      expect(LocalVisionCli.sanitizeEffort('XHIGH'), 'xhigh');
      expect(LocalVisionCli.sanitizeEffort('bogus'), '');
    });

    test('removes antigravity/claude and splits chatgpt (instant/luna) from codex',
        () {
      expect(McpTranslation.providers.containsKey('antigravity'), isFalse);
      expect(McpTranslation.providers.containsKey('claude'), isFalse);
      expect(McpTranslation.providers['chatgpt'], 'ChatGPT');
      expect(McpTranslation.providers.containsKey('codex'), isTrue);
      expect(McpTranslation.providers.containsKey('gemini'), isTrue);
      expect(McpTranslation.providers.containsKey('custom'), isTrue);

      final chatgptArgs = LocalVisionCli.buildCodexExecArgs(
        provider: 'chatgpt',
        model: '',
        effort: '',
        withImage: false,
      );
      expect(chatgptArgs, containsAllInOrder(['--service-tier', 'fast']));
      expect(chatgptArgs, containsAllInOrder(['-m', 'gpt-6-luna']));
      expect(chatgptArgs, containsAllInOrder(['--effort', 'low']));
      expect(chatgptArgs, containsAllInOrder(['--web-search', 'disabled']));
      expect(chatgptArgs, contains('--no-read-memories'));
      expect(chatgptArgs, contains('--no-subagents'));
      expect(chatgptArgs.last, '-');

      // gpt-6-luna clamps unsupported 'none' back to minimum 'low'.
      final lunaClampedArgs = LocalVisionCli.buildCodexExecArgs(
        provider: 'chatgpt',
        model: 'gpt-6-luna',
        effort: 'none',
        withImage: false,
      );
      expect(lunaClampedArgs, containsAllInOrder(['-m', 'gpt-6-luna']));
      expect(lunaClampedArgs, containsAllInOrder(['--effort', 'low']));

      // gpt-6.2-sol supports and defaults to Instant mode ('none').
      final solInstantArgs = LocalVisionCli.buildCodexExecArgs(
        provider: 'chatgpt',
        model: 'gpt-6.2-sol',
        effort: '',
        withImage: false,
      );
      expect(solInstantArgs, containsAllInOrder(['-m', 'gpt-6.2-sol']));
      expect(solInstantArgs, containsAllInOrder(['--effort', 'none']));

      final codexArgs = LocalVisionCli.buildCodexExecArgs(
        provider: 'codex',
        model: 'gpt-6.1-sol',
        effort: 'medium',
        withImage: true,
      );
      expect(codexArgs, isNot(contains('--service-tier')));
      expect(codexArgs, containsAllInOrder(['-m', 'gpt-6.1-sol']));
      expect(codexArgs, containsAllInOrder(['--effort', 'medium']));
      expect(codexArgs, containsAllInOrder(['-i', 'page.png', '-']));
      LocalVisionCli.abortAll();
    });

    test('parseCodexModelsJson and filterCatalogForProvider split chatgpt vs codex',
        () {
      const sampleJson = '''
{
  "models": [
    {
      "slug": "hidden-model",
      "display_name": "Hidden",
      "visibility": "hide",
      "supported_reasoning_levels": [{"effort": "low"}]
    },
    {
      "slug": "gpt-6.3-astra",
      "display_name": "GPT-6.3-Astra",
      "visibility": "list",
      "default_reasoning_level": "low",
      "additional_speed_tiers": ["fast"],
      "supported_reasoning_levels": [
        {"effort": "low"}, {"effort": "medium"}, {"effort": "high"}, {"effort": "persistent"}
      ]
    },
    {
      "slug": "gpt-6.2-sol",
      "display_name": "GPT-6.2-Sol",
      "visibility": "list",
      "default_reasoning_level": "low",
      "supported_reasoning_levels": [{"effort": "low"}, {"effort": "medium"}]
    },
    {
      "slug": "gpt-6.1-sol",
      "display_name": "GPT-6.1-Sol",
      "visibility": "list",
      "default_reasoning_level": "low",
      "supported_reasoning_levels": [{"effort": "low"}, {"effort": "medium"}]
    },
    {
      "slug": "gpt-5.6-luna",
      "display_name": "GPT-5.6-Luna",
      "visibility": "list",
      "default_reasoning_level": "medium",
      "supported_reasoning_levels": [{"effort": "low"}, {"effort": "medium"}]
    },
    {
      "slug": "gpt-6-luna",
      "display_name": "GPT-6-Luna",
      "visibility": "list",
      "default_reasoning_level": "medium",
      "supported_reasoning_levels": [{"effort": "low"}, {"effort": "medium"}, {"effort": "max"}]
    }
  ]
}
''';
      final catalog = LocalVisionCli.parseCodexModelsJson(sampleJson);
      expect(catalog.any((o) => o.id == 'hidden-model'), isFalse);
      final astra = catalog.singleWhere((o) => o.id == 'gpt-6.3-astra');
      expect(astra.defaultEffort, 'low');
      expect(astra.supportsFastTier, isTrue);
      expect(astra.supportedEfforts, contains('persistent'));

      final chatgptList =
          LocalVisionCli.filterCatalogForProvider(catalog, 'chatgpt');
      expect(chatgptList.first.id, 'gpt-6-luna');
      expect(chatgptList.first.label, contains('轻度'));
      expect(chatgptList.first.supportedEfforts, isNot(contains('none')));
      expect(chatgptList.map((o) => o.id), contains('gpt-5.6-luna'));
      expect(chatgptList.map((o) => o.id), isNot(contains('gpt-6.3-astra')));
      final sol62 = chatgptList.singleWhere((o) => o.id == 'gpt-6.2-sol');
      expect(sol62.label, contains('即时'));
      expect(sol62.defaultEffort, 'none');
      expect(sol62.supportedEfforts, contains('none'));

      final codexList =
          LocalVisionCli.filterCatalogForProvider(catalog, 'codex');
      expect(codexList.map((o) => o.id), containsAll(['gpt-6.3-astra', 'gpt-6.1-sol']));
      expect(codexList.map((o) => o.id), isNot(contains('gpt-6-luna')));
      expect(codexList.map((o) => o.id), isNot(contains('gpt-5.6-luna')));
    });

    test('registers gemini CLI and persists per-provider model & effort', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      expect(McpTranslation.providers.containsKey('gemini'), isTrue);
      await McpTranslation.setModel('codex', 'gpt-6.1-sol');
      await McpTranslation.setEffort('codex', 'medium');
      await McpTranslation.setModel('gemini', 'gemini-helium-high');
      expect(McpTranslation.modelFor('codex'), 'gpt-6.1-sol');
      expect(McpTranslation.effortFor('codex'), 'medium');
      expect(McpTranslation.modelFor('gemini'), 'gemini-helium-high');

      await McpTranslation.setModel('codex', '');
      await McpTranslation.setEffort('codex', '');
      expect(McpTranslation.modelFor('codex'), '');
      expect(McpTranslation.effortFor('codex'), '');
    });

    test('local OCR + lettering toggle enforces OCR models while Google/LLM do not',
        () async {
      TranslationModels.invalidateReadyCache();
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final labs = LabsConfig.instance..resetForTesting(unlocked: true);
      await labs.setTranslationDelegation(true);
      await McpTranslation.select('chatgpt');
      await McpTranslation.setUseLocalOcr(true);
      expect(McpTranslation.useLocalOcr, isTrue);
      expect(McpTranslation.useVisionDelegation, isFalse);
      expect(McpTranslation.activeDisplayLabel, contains('本地OCR+嵌字'));
      expect(McpTranslation.activeModel, 'gpt-6-luna');
      expect(McpTranslation.activeEffort, 'low');
      // Strictly requires downloaded local OCR model when useLocalOcr is ON.
      expect(ImageTranslationService.isReadyForLang('ja'), isFalse);

      // Turning off local OCR switches back to vision delegation (ready without local models).
      await McpTranslation.setUseLocalOcr(false);
      expect(McpTranslation.useVisionDelegation, isTrue);
      expect(ImageTranslationService.isReadyForLang('ja'), isTrue);

      // Disabling delegation and enabling Google Translate does NOT force pre-downloading local models.
      await McpTranslation.select('');
      final prevProviders = appdata.translationSettings['imageTranslationProviders'];
      final prevActive = appdata.translationSettings['imageTranslationActiveProviderId'];
      addTearDown(() {
        if (prevProviders == null) {
          appdata.translationSettings.remove('imageTranslationProviders');
        } else {
          appdata.translationSettings['imageTranslationProviders'] = prevProviders;
        }
        if (prevActive == null) {
          appdata.translationSettings.remove('imageTranslationActiveProviderId');
        } else {
          appdata.translationSettings['imageTranslationActiveProviderId'] = prevActive;
        }
        labs.resetForTesting(unlocked: false);
      });
      appdata.translationSettings['imageTranslationProviders'] = [
        {
          'id': 'google-free',
          'name': 'Google',
          'url': '',
          'key': '',
          'model': '',
          'kind': 'public',
        },
      ];
      appdata.translationSettings['imageTranslationActiveProviderId'] = 'google-free';
      expect(ImageTranslationService.isReadyForLang('ja'), isTrue);
    });
  });

  group('TranslationActivityTracker lifecycle', () {
    test('tracks queued -> stage -> done/failed and clears logs', () {
      final tracker = TranslationActivityTracker.instance;
      tracker.clearLogs();
      tracker.markQueued(cacheKey: 'pageTranslation@2@ja>zh@s@c@e@p3@');
      expect(tracker.queuedJobCount, greaterThanOrEqualTo(1));
      tracker.markStage(
        cacheKey: 'pageTranslation@2@ja>zh@s@c@e@p3@',
        stage: TranslationJobStage.translating,
      );
      expect(tracker.activeJobCount, greaterThanOrEqualTo(1));
      tracker.markDone(cacheKey: 'pageTranslation@2@ja>zh@s@c@e@p3@');
      expect(
        tracker.logs.any((l) => l.pageLabel == '第 3 页' && l.message == '翻译完成'),
        isTrue,
      );
      tracker.markFailed(
        cacheKey: 'pageTranslation@2@ja>zh@s@c@e@p4@',
        error: '网络超时',
      );
      expect(
        tracker.logs.any((l) => l.pageLabel == '第 4 页' && l.message == '网络超时'),
        isTrue,
      );
      tracker.clearLogs();
      expect(tracker.logs, isEmpty);
    });

    test('markCanceled removes job and logs warning', () {
      final tracker = TranslationActivityTracker.instance;
      tracker.clearLogs();
      const key = 'pageTranslation@2@ja>zh@s@c@e@p7@';
      tracker.markQueued(cacheKey: key);
      expect(tracker.jobs.any((j) => j.cacheKey == key), isTrue);

      tracker.markCanceled(cacheKey: key);
      expect(tracker.jobs.any((j) => j.cacheKey == key), isFalse);
      expect(
        tracker.logs.any((l) =>
            l.pageLabel == '第 7 页' &&
            l.level == TranslationLogLevel.warning &&
            l.message == '已取消翻译'),
        isTrue,
      );
      tracker.clearLogs();
    });

    test('markStage with log: false updates live job detail without logging', () {
      final tracker = TranslationActivityTracker.instance;
      tracker.clearLogs();
      const key = 'pageTranslation@2@ja>zh@s@c@e@p8@';
      tracker.markStage(
        cacheKey: key,
        stage: TranslationJobStage.ocr,
        detail: '识别文本框 1/5',
        log: false,
      );
      final job = tracker.jobs.singleWhere((j) => j.cacheKey == key);
      expect(job.detail, '识别文本框 1/5');
      expect(tracker.logs, isEmpty);

      tracker.markStage(
        cacheKey: key,
        stage: TranslationJobStage.ocr,
        detail: '识别文本框 2/5',
        log: false,
      );
      expect(
        tracker.jobs.singleWhere((j) => j.cacheKey == key).detail,
        '识别文本框 2/5',
      );
      expect(tracker.logs, isEmpty);
      tracker.removeJob(key);
    });

    test('markStage stores and preserves progress, steps, and providerLabel', () {
      final tracker = TranslationActivityTracker.instance;
      tracker.clearLogs();
      const key = 'pageTranslation@2@ja>zh@s@c@e@p9@';
      tracker.markStage(
        cacheKey: key,
        stage: TranslationJobStage.ocr,
        detail: '识别文本框 3/10',
        progress: 0.32,
        currentStep: 3,
        totalSteps: 10,
        providerLabel: 'DirectML GPU',
        log: false,
      );
      var job = tracker.jobs.singleWhere((j) => j.cacheKey == key);
      expect(job.progress, closeTo(0.32, 0.0001));
      expect(job.currentStep, 3);
      expect(job.totalSteps, 10);
      expect(job.providerLabel, 'DirectML GPU');

      // Updating stage without providerLabel preserves the earlier hardware badge.
      tracker.markStage(
        cacheKey: key,
        stage: TranslationJobStage.translating,
        detail: '调用模型翻译（共 10 处文本）',
        progress: 0.68,
      );
      job = tracker.jobs.singleWhere((j) => j.cacheKey == key);
      expect(job.progress, closeTo(0.68, 0.0001));
      expect(job.providerLabel, 'DirectML GPU');
      tracker.removeJob(key);
      tracker.clearLogs();
    });
  });

  group('ImageTranslationService cancellation', () {
    test('cancelTask returns false when missing and cancelAll is idempotent when idle',
        () {
      final service = ImageTranslationService.instance;
      final tracker = TranslationActivityTracker.instance;
      tracker.clearLogs();
      expect(service.cancelTask('pageTranslation@2@ja>zh@s@c@e@p999@'), isFalse);
      service.cancelAll();
      service.cancelAll();
      expect(service.activeCount, 0);
      expect(service.queuedCount, 0);
      expect(
        tracker.logs.where((l) => l.message == '已取消翻译'),
        isEmpty,
      );
    });

    test('cancelAll disables autoTranslateOnRead automatically', () {
      final prev =
          appdata.translationSettings[TranslationConfig.autoTranslateOnReadKey];
      addTearDown(() {
        if (prev == null) {
          appdata.translationSettings
              .remove(TranslationConfig.autoTranslateOnReadKey);
        } else {
          appdata.translationSettings[TranslationConfig.autoTranslateOnReadKey] =
              prev;
        }
      });
      appdata.translationSettings[TranslationConfig.autoTranslateOnReadKey] =
          true;
      expect(TranslationConfig.autoTranslateOnRead, isTrue);

      ImageTranslationService.instance.cancelAll();
      expect(TranslationConfig.autoTranslateOnRead, isFalse);
    });

    test('TranslationWorker abortByTag and abortAll return false safely when idle',
        () {
      expect(
        TranslationWorker.instance.abortByTag('pageTranslation@2@ja>zh@s@c@e@p123@'),
        isFalse,
      );
      expect(TranslationWorker.instance.abortAll(), isFalse);
    });
  });

  group('resolveDoublePageSpread', () {
    test('handles empty page count', () {
      expect(
        resolveDoublePageSpread(
          currentIndex: 1,
          totalPages: 0,
          singlePageForFirstScreen: false,
          reversed: false,
        ),
        (null, null),
      );
    });

    test('resolves LTR spreads without and with cover single page', () {
      expect(
        resolveDoublePageSpread(
          currentIndex: 1,
          totalPages: 5,
          singlePageForFirstScreen: false,
          reversed: false,
        ),
        (0, 1),
      );
      expect(
        resolveDoublePageSpread(
          currentIndex: 2,
          totalPages: 5,
          singlePageForFirstScreen: false,
          reversed: false,
        ),
        (0, 1),
      );
      // Odd last page
      expect(
        resolveDoublePageSpread(
          currentIndex: 5,
          totalPages: 5,
          singlePageForFirstScreen: false,
          reversed: false,
        ),
        (4, null),
      );
      // Cover single page
      expect(
        resolveDoublePageSpread(
          currentIndex: 1,
          totalPages: 4,
          singlePageForFirstScreen: true,
          reversed: false,
        ),
        (null, 0),
      );
      expect(
        resolveDoublePageSpread(
          currentIndex: 2,
          totalPages: 4,
          singlePageForFirstScreen: true,
          reversed: false,
        ),
        (1, 2),
      );
      expect(
        resolveDoublePageSpread(
          currentIndex: 4,
          totalPages: 4,
          singlePageForFirstScreen: true,
          reversed: false,
        ),
        (3, null),
      );
    });

    test('resolves RTL spreads without and with cover single page', () {
      expect(
        resolveDoublePageSpread(
          currentIndex: 1,
          totalPages: 5,
          singlePageForFirstScreen: false,
          reversed: true,
        ),
        (1, 0),
      );
      expect(
        resolveDoublePageSpread(
          currentIndex: 5,
          totalPages: 5,
          singlePageForFirstScreen: false,
          reversed: true,
        ),
        (null, 4),
      );
      expect(
        resolveDoublePageSpread(
          currentIndex: 1,
          totalPages: 4,
          singlePageForFirstScreen: true,
          reversed: true,
        ),
        (0, null),
      );
      expect(
        resolveDoublePageSpread(
          currentIndex: 2,
          totalPages: 4,
          singlePageForFirstScreen: true,
          reversed: true,
        ),
        (2, 1),
      );
      expect(
        resolveDoublePageSpread(
          currentIndex: 4,
          totalPages: 4,
          singlePageForFirstScreen: true,
          reversed: true,
        ),
        (null, 3),
      );
    });
  });

  group('PublicTranslator enhancements', () {
    test('maps sourceLang and normalizes manga line breaks', () {
      expect(PublicTranslator.sourceCodeForTest('zh'), 'zh-CN');
      expect(PublicTranslator.sourceCodeForTest('zh-TW'), 'zh-TW');
      expect(PublicTranslator.sourceCodeForTest('ja'), 'ja');
      expect(PublicTranslator.sourceCodeForTest(''), 'auto');
      expect(
        PublicTranslator.normalizeLine('  第一行\r\n第二行\n  第三行  '),
        '第一行 第二行 第三行',
      );
    });
  });

  group('Anti-freeze, skip-sentinel & solid-bubble inpaint fast path', () {
    test('parseForTesting and regionsFromTranslation honor skip:true', () {
      const reply =
          '{"lines":[{"id":0,"skip":true,"text":""},{"id":1,"text":"你好"}]}';
      final parsed = LlmTranslator.parseForTesting(reply, 2);
      expect(parsed.texts[0], kSkippedTranslationSentinel);
      expect(parsed.texts[1], '你好');

      final blocks = [
        OcrBlock(
          rect: IntRect(0, 0, 20, 20),
          eraseRect: IntRect(0, 0, 20, 20),
          text: '12',
          backgroundColor: 0xFFFFFFFF,
          textColor: 0xFF000000,
          language: 'ja',
        ),
        OcrBlock(
          rect: IntRect(30, 0, 80, 30),
          eraseRect: IntRect(30, 0, 80, 30),
          text: 'こんにちは',
          backgroundColor: 0xFFFFFFFF,
          textColor: 0xFF000000,
          language: 'ja',
        ),
      ];
      final regions =
          PageTranslationPipeline().regionsFromTranslation(blocks, parsed.texts);
      expect(regions.length, 1);
      expect(regions.single.text, '你好');
    });

    test('TextInpainter.erase clears dark strokes cleanly on uniform white bubble',
        () {
      const w = 64, h = 64;
      final pixels = Uint8List(w * h * 4);
      for (var i = 0; i < w * h; i++) {
        pixels[i * 4] = 255;
        pixels[i * 4 + 1] = 255;
        pixels[i * 4 + 2] = 255;
        pixels[i * 4 + 3] = 255;
      }
      // Draw a dark synthetic stroke bar inside the bubble.
      for (var y = 24; y < 38; y++) {
        for (var x = 22; x < 30; x++) {
          final i = (y * w + x) * 4;
          pixels[i] = 20;
          pixels[i + 1] = 20;
          pixels[i + 2] = 20;
        }
      }
      final img = RgbaImage(w, h, pixels);
      TextInpainter.erase(img, [IntRect(14, 14, 50, 50)]);
      const centerIdx = (30 * w + 26) * 4;
      expect(img.pixels[centerIdx], greaterThan(235));
      expect(img.pixels[centerIdx + 1], greaterThan(235));
      expect(img.pixels[centerIdx + 2], greaterThan(235));
    });

    test('cropMangaOcrNormalized letterboxes wide crop and inverts white-on-gray text',
        () {
      const w = 120, h = 40;
      final pixels = Uint8List(w * h * 4);
      // Translucent gray bubble background (~110).
      for (var i = 0; i < w * h; i++) {
        pixels[i * 4] = 110;
        pixels[i * 4 + 1] = 110;
        pixels[i * 4 + 2] = 110;
        pixels[i * 4 + 3] = 255;
      }
      // White glyph strokes inside the center of the crop.
      for (var y = 12; y < 28; y++) {
        for (var x = 40; x < 80; x++) {
          final i = (y * w + x) * 4;
          pixels[i] = 245;
          pixels[i + 1] = 245;
          pixels[i + 2] = 245;
        }
      }
      final img = RgbaImage(w, h, pixels);
      final tensor = cropMangaOcrNormalized(img, IntRect(0, 0, w, h));
      // Top letterbox margin should be white (+1.0).
      expect(tensor[10 * 224 + 112], closeTo(1.0, 0.01));
      // Center stroke pixel should be inverted to dark (< 0.0).
      expect(tensor[112 * 224 + 112], lessThan(0.0));
    });

    test('TextInpainter.computeMask isolates white text on gray oval surrounded by dark border',
        () {
      const w = 80, h = 60;
      final pixels = Uint8List(w * h * 4);
      // Dark outer background (hair/artwork).
      for (var i = 0; i < w * h; i++) {
        pixels[i * 4] = 45;
        pixels[i * 4 + 1] = 35;
        pixels[i * 4 + 2] = 40;
        pixels[i * 4 + 3] = 255;
      }
      // Gray translucent oval bubble fill.
      for (var y = 8; y < 52; y++) {
        for (var x = 10; x < 70; x++) {
          final i = (y * w + x) * 4;
          pixels[i] = 135;
          pixels[i + 1] = 135;
          pixels[i + 2] = 135;
        }
      }
      // White text strokes inside bubble.
      for (var y = 22; y < 38; y++) {
        for (var x = 28; x < 34; x++) {
          final i = (y * w + x) * 4;
          pixels[i] = 245;
          pixels[i + 1] = 245;
          pixels[i + 2] = 245;
        }
      }
      final mask = TextInpainter.computeMask(
        RgbaImage(w, h, pixels),
        IntRect(16, 14, 64, 46),
      );
      expect(mask, isNotNull);
      final cx = 30 - mask!.left;
      final cy = 30 - mask.top;
      expect(mask.mask[cy * mask.rw + cx], 1);
    });

    test('visualRevision stays unchanged when clearing an idle queue', () {
      final service = ImageTranslationService.instance;
      final before = service.visualRevision;
      service.clearQueue();
      expect(service.visualRevision, before);
    });
  });

  group('computeAutoTwoPageMethod', () {
    test('switches webtoon/single modes to double-page on wide viewport and restores',
        () {
      expect(
        computeAutoTwoPageMethod(
          current: ReadingMethod.topToBottomContinuously,
          savedSingleMethod: null,
          width: 1200,
          height: 800,
          enabled: true,
        ),
        ReadingMethod.twoPage,
      );
      expect(
        computeAutoTwoPageMethod(
          current: ReadingMethod.topToBottom,
          savedSingleMethod: null,
          width: 1100,
          height: 800,
          enabled: true,
        ),
        ReadingMethod.twoPage,
      );
      expect(
        computeAutoTwoPageMethod(
          current: ReadingMethod.rightToLeft,
          savedSingleMethod: null,
          width: 1100,
          height: 800,
          enabled: true,
        ),
        ReadingMethod.twoPageReversed,
      );
      // Narrowing restores the saved original mode.
      expect(
        computeAutoTwoPageMethod(
          current: ReadingMethod.twoPage,
          savedSingleMethod: ReadingMethod.topToBottomContinuously,
          width: 720,
          height: 900,
          enabled: true,
        ),
        ReadingMethod.topToBottomContinuously,
      );
      // Hysteresis band keeps current mode unchanged.
      expect(
        computeAutoTwoPageMethod(
          current: ReadingMethod.twoPage,
          savedSingleMethod: ReadingMethod.leftToRight,
          width: 920,
          height: 820,
          enabled: true,
        ),
        isNull,
      );
      // Disabled returns null.
      expect(
        computeAutoTwoPageMethod(
          current: ReadingMethod.leftToRight,
          savedSingleMethod: null,
          width: 1400,
          height: 800,
          enabled: false,
        ),
        isNull,
      );
    });
  });
}
