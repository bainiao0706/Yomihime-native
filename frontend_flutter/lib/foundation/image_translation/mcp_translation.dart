import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../labs_config.dart';
import 'local_vision_cli.dart';
import 'llm_translator.dart';
import 'translation_targets.dart';
import 'translation_types.dart';

/// Only the local application can select a CLI. Never restore that choice from
/// a shared comic, a synced provider or an imported script.
abstract final class McpTranslation {
  static const providers = {
    'chatgpt': 'ChatGPT',
    'codex': 'Codex',
    'gemini': 'Gemini CLI',
    'custom': '自定义视觉模型（OpenAI 协议 API）',
  };
  static const _pref = 'localMcpTranslation';
  static const _localOcrPref = 'localMcpUseLocalOcr';
  static const _modelPrefPrefix = 'localMcpModel_';
  static const _effortPrefPrefix = 'localMcpEffort_';
  static String _selected = '';
  static bool _useLocalOcr = false;
  static final Map<String, String> _models = {};
  static final Map<String, String> _efforts = {};
  static String get selected => _selected;
  static bool get enabled =>
      LabsConfig.instance.translationDelegation &&
      providers.containsKey(_selected);
  static bool get useLocalOcr => enabled && _useLocalOcr;
  static bool get useVisionDelegation => enabled && !_useLocalOcr;
  static bool get direct =>
      selected == 'chatgpt' ||
      selected == 'codex' ||
      selected == 'gemini';

  static String modelFor(String provider) => _models[provider] ?? '';
  static String effortFor(String provider) => _efforts[provider] ?? '';
  static String get activeModel {
    final stored = modelFor(_selected);
    if (_selected == 'chatgpt' && stored.isEmpty) {
      return LocalVisionCli.chatgptDefaultModel;
    }
    return stored;
  }

  static String get activeEffort {
    final stored = effortFor(_selected);
    if (_selected == 'chatgpt' && stored.isEmpty) {
      return LocalVisionCli.defaultChatgptEffortFor(activeModel);
    }
    return stored;
  }
  static String get activeDisplayLabel {
    final base = providers[_selected] ?? _selected;
    final (family, effort) =
        LocalVisionCli.splitFamilyAndEffort(activeModel, activeEffort);
    final friendlyModel =
        family.isEmpty ? '' : LocalVisionCli.modelDisplayName(family);
    final parts = <String>[
      base,
      if (friendlyModel.isNotEmpty) friendlyModel,
    ];
    var label = parts.join(' · ');
    if (effort.isNotEmpty) {
      label = '$label (${LocalVisionCli.thinkingLevelLabel(effort)})';
    }
    if (useLocalOcr) {
      label = '$label · 本地OCR+嵌字';
    }
    return label;
  }
  static bool installed = false;
  static bool get ready {
    if (!enabled) return false;
    if (direct) return true;
    if (!installed) return false;
    if (_selected != 'custom') return true;
    final p = LlmProviderStore.active;
    return p != null &&
        p.kind == LlmProviderKind.openai &&
        LlmTranslator.isValidBaseUrl(p.url) &&
        p.model.trim().isNotEmpty;
  }

  static Future<void> load() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      installed = await File('${await _venv}/ready').exists() &&
          await File(await _python).exists();
      final prefs = await SharedPreferences.getInstance();
      _selected = LabsConfig.instance.translationDelegation
          ? prefs.getString(_pref) ?? ''
          : '';
      if (_selected.isNotEmpty && !providers.containsKey(_selected)) {
        _selected = '';
      }
      _useLocalOcr = prefs.getBool(_localOcrPref) ?? false;
      _models.clear();
      _efforts.clear();
      for (final p in providers.keys) {
        final m = LocalVisionCli.sanitizeModelName(
          prefs.getString('$_modelPrefPrefix$p') ?? '',
        );
        final e = LocalVisionCli.sanitizeEffort(
          prefs.getString('$_effortPrefPrefix$p') ?? '',
        );
        if (m.isNotEmpty) _models[p] = m;
        if (e.isNotEmpty) _efforts[p] = e;
      }
    }
  }

  static Future<void> setUseLocalOcr(bool value) async {
    _revision++;
    _useLocalOcr = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_localOcrPref, value);
  }

  static Future<void> setModel(String provider, String model) async {
    if (!providers.containsKey(provider)) throw ArgumentError.value(provider);
    final clean = LocalVisionCli.sanitizeModelName(model);
    _revision++;
    if (clean.isEmpty) {
      _models.remove(provider);
    } else {
      _models[provider] = clean;
    }
    final prefs = await SharedPreferences.getInstance();
    if (clean.isEmpty) {
      await prefs.remove('$_modelPrefPrefix$provider');
    } else {
      await prefs.setString('$_modelPrefPrefix$provider', clean);
    }
  }

  static Future<void> setEffort(String provider, String effort) async {
    if (!providers.containsKey(provider)) throw ArgumentError.value(provider);
    final clean = LocalVisionCli.sanitizeEffort(effort);
    _revision++;
    if (clean.isEmpty) {
      _efforts.remove(provider);
    } else {
      _efforts[provider] = clean;
    }
    final prefs = await SharedPreferences.getInstance();
    if (clean.isEmpty) {
      await prefs.remove('$_effortPrefPrefix$provider');
    } else {
      await prefs.setString('$_effortPrefPrefix$provider', clean);
    }
  }

  static int _revision = 0;

  /// A queued page must never silently switch its recipient while OCR,
  /// model loading or MCP initialization is running.
  static bool Function() captureRoute() {
    final revision = _revision;
    final delegated = enabled;
    final checkProvider = !delegated || selected == 'custom';
    final provider = checkProvider ? LlmProviderStore.active : null;
    return () {
      if (revision != _revision || delegated != enabled) return false;
      if (!checkProvider) return true;
      final current = LlmProviderStore.active;
      return current?.id == provider?.id &&
          current?.kind == provider?.kind &&
          current?.url == provider?.url &&
          current?.key == provider?.key &&
          current?.model == provider?.model &&
          current?.script == provider?.script;
    };
  }

  /// Aborts any active stdio MCP tool call and all direct CLI subprocesses.
  static void abortActive() {
    _client.close();
    LocalVisionCli.abortAll();
  }

  static Future<void> select(String value) async {
    if (value.isNotEmpty && !LabsConfig.instance.translationDelegation) {
      throw StateError('请先开启实验性图片翻译委派');
    }
    if (value.isNotEmpty && !providers.containsKey(value)) {
      throw ArgumentError();
    }
    _revision++;
    _selected = value;
    abortActive();
    await (await SharedPreferences.getInstance()).setString(_pref, value);
  }

  static Future<String> get _venv async =>
      '${(await getApplicationCacheDirectory()).path}/translation-mcp-v1';
  static Future<String> get _python async =>
      '${await _venv}/${Platform.isWindows ? "Scripts/python.exe" : "bin/python"}';

  static Future<void>? _installLock;

  static Future<void> install() {
    final active = _installLock;
    if (active != null) return active;
    final future = () async {
      final root = await _venv;
      Future<void> run(String executable, List<String> args) async {
        final result = await Process.run(executable, ['-I', ...args],
            stdoutEncoding: null, stderrEncoding: null);
        if (result.exitCode != 0) {
          throw StateError('安装失败，请检查 Python 3.10+、venv、pip 和网络');
        }
      }

      await run(
          Platform.isWindows ? 'python' : 'python3', ['-m', 'venv', root]);
      await run(await _python, [
        '-m',
        'pip',
        'install',
        '--disable-pip-version-check',
        'mcp==1.30.0'
      ]);
      await File('$root/ready').writeAsString('1.30.0');
      installed = true;
      _client.close();
    }();
    _installLock = future;
    return future.whenComplete(() {
      if (identical(_installLock, future)) _installLock = null;
    });
  }

  static final _client = McpClient();
  static Future<void> _tail = Future.value();

  // One in-flight page keeps CLI memory bounded across the reader and jobs.
  static Future<T> _serial<T>(Future<T> Function() work) {
    final revision = _revision;
    final next = _tail.then((_) async {
      if (!enabled || revision != _revision) throw StateError('翻译委派设置已更改');
      final value = await work();
      if (!enabled || revision != _revision) throw StateError('MCP 设置已更改');
      return value;
    });
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  static Future<String> _call(String tool, Map<String, dynamic> arguments,
      {bool Function()? canSend}) async {
    final revision = _revision;
    final python = await _python;
    if (!await File(python).exists()) throw StateError('请先安装 MCP 运行环境');
    final script = await rootBundle.loadString('assets/translation_mcp.py');
    if (!enabled || revision != _revision) throw StateError('翻译委派设置已更改');
    return _client.call(python, script, tool, {'provider': selected, ...arguments},
        canSend: () => enabled && revision == _revision && (canSend?.call() ?? true));
  }

  static Future<String> check() => _serial(() async {
        if (direct) return LocalVisionCli.check(selected, includeAccount: true);
        if (!installed) throw StateError('请先安装 MCP 运行环境');
        if (!ready) throw StateError('请在 LLM 服务商中选择支持图片的 OpenAI 兼容模型');
        await _call('check_provider', {});
        return 'MCP 连接正常，未调用模型。';
      });

  /// Text-only translation via the selected CLI or MCP provider (used with local OCR + lettering).
  static Future<LlmTranslationResult> translateTexts(
    List<String> texts,
    String targetLang, {
    Map<String, String> glossary = const {},
    String sourceLang = 'auto',
    List<List<int>> layout = const [],
    bool Function()? shouldCancel,
  }) {
    if (texts.isEmpty) {
      return Future.value(const LlmTranslationResult([], {}));
    }
    final current = captureRoute();
    bool canSend() => current() && !(shouldCancel?.call() ?? false);
    final provider = selected == 'custom' ? LlmProviderStore.active : null;
    return _serial(() async {
      if (!canSend()) throw const PipelineCanceled();
      if (!ready) {
        throw StateError('CLI / MCP 翻译服务未配置或已更改');
      }
      final chosenModel = activeModel;
      final chosenEffort = activeEffort;
      final raw = direct
          ? await LocalVisionCli.translateTexts(
              selected,
              texts,
              targetLang,
              canSend,
              model: chosenModel,
              effort: chosenEffort,
              glossary: glossary,
              layout: layout,
              sourceLang: sourceLang,
            )
          : await _call('translate_texts', {
              'texts': texts,
              if (layout.isNotEmpty) 'layout': layout,
              'source': sourceLang,
              'target': TranslationTargets.promptName(targetLang),
              'glossary': glossary,
              if (chosenModel.isNotEmpty && provider == null)
                'model': chosenModel,
              if (chosenEffort.isNotEmpty && provider == null)
                'effort': chosenEffort,
              if (provider != null) ...{
                'endpoint':
                    '${LlmTranslator.baseUrlOf(provider.url)}/chat/completions',
                'key': provider.key.trim(),
                'model': provider.model.trim(),
              },
            }, canSend: canSend);
      if (!canSend()) throw const PipelineCanceled();
      return LlmTranslator.parseResponse(raw, texts.length);
    });
  }

  static Future<List<TranslatedRegion>> translate(
      Future<({Uint8List png, int width, int height})> Function() decode,
      String source,
      String target,
      Map<String, String> glossary, {bool Function()? shouldCancel}) {
    final current = captureRoute();
    bool canSend() => current() && !(shouldCancel?.call() ?? false);
    final provider = selected == 'custom' ? LlmProviderStore.active : null;
    return _serial(() async {
      if (!canSend()) throw const PipelineCanceled();
      if (!ready) {
        throw StateError('MCP 视觉模型未配置或已更改');
      }
      final page = await decode();
      if (!canSend()) throw const PipelineCanceled();
      final dir = await Directory.systemTemp.createTemp('yomihime-page-');
      try {
        await File('${dir.path}/page.png').writeAsBytes(page.png);
        if (!canSend()) throw const PipelineCanceled();
        final metadata = {
          'source': source,
          'target': TranslationTargets.promptName(target),
          'glossary': glossary,
        };
        final chosenModel = activeModel;
        final chosenEffort = activeEffort;
        final raw = direct
            ? await LocalVisionCli.translate(
                selected,
                dir,
                metadata,
                canSend,
                model: chosenModel,
                effort: chosenEffort,
              )
            : await _call('translate_page', {
                'directory': dir.path,
                ...metadata,
                if (chosenModel.isNotEmpty && provider == null)
                  'model': chosenModel,
                if (chosenEffort.isNotEmpty && provider == null)
                  'effort': chosenEffort,
                if (provider != null) ...{
                  'endpoint':
                      '${LlmTranslator.baseUrlOf(provider.url)}/chat/completions',
                  'key': provider.key.trim(),
                  'model': provider.model.trim(),
                },
              }, canSend: canSend);
        if (!canSend()) throw const PipelineCanceled();
        return parseMcpRegions(raw, page.width, page.height);
      } finally {
        await dir.delete(recursive: true);
      }
    });
  }
}

/// A single stdio connection with one outstanding request. Close on a broken
/// transport instead of retrying a possibly already billed tool call.
class McpClient {
  Process? _process;
  StreamIterator<String>? _lines;
  Timer? _idle;
  int _id = 0;

  void close() {
    _idle?.cancel();
    _lines?.cancel();
    _process?.stdin.close().ignore();
    _process?.kill();
    _lines = null;
    _process = null;
  }

  Future<Map> _request(String method, Map params) async {
    final id = ++_id;
    final lines = _lines!;
    _process!.stdin.writeln(jsonEncode(
        {'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params}));
    while (await lines.moveNext()) {
      final line = lines.current.trim();
      if (line.isEmpty) continue;
      dynamic reply;
      try {
        reply = jsonDecode(line);
      } on FormatException {
        continue;
      }
      if (reply is! Map || reply['jsonrpc'] != '2.0') continue;
      if (!reply.containsKey('id')) continue;
      if (reply['id'] != id) continue;
      if (reply['error'] is Map) {
        final err = reply['error'] as Map;
        throw StateError('MCP 工具错误：${err['message'] ?? err}');
      }
      if (reply['result'] is! Map) break;
      return reply['result'] as Map;
    }
    throw StateError('MCP 通信失败，请检查运行环境');
  }

  Future<String> call(
      String python, String script, String tool, Map arguments,
      {bool Function()? canSend}) async {
    _idle?.cancel();
    try {
      if (canSend != null && !canSend()) throw const PipelineCanceled();
      if (_process == null) {
        final process = _process =
            await Process.start(python, ['-I', '-X', 'utf8', '-c', script]);
        process.stderr.drain<void>().ignore();
        process.stdin.encoding = utf8;
        process.stdin.done.ignore();
        _lines = StreamIterator(process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter()));
        const version = '2025-06-18';
        final init = await _request('initialize', {
          'protocolVersion': version,
          'capabilities': {},
          'clientInfo': {'name': 'Yomihime', 'version': '1'},
        }).timeout(const Duration(seconds: 25));
        if (init['protocolVersion'] != version ||
            init['capabilities']?['tools'] == null) {
          throw StateError('MCP 版本或工具不兼容');
        }
        process.stdin.writeln(jsonEncode(
            {'jsonrpc': '2.0', 'method': 'notifications/initialized'}));
      }
      if (canSend != null && !canSend()) throw const PipelineCanceled();
      final result =
          await _request('tools/call', {'name': tool, 'arguments': arguments})
              .timeout(const Duration(seconds: 165));
      final content = result['content'];
      if (content is! List || content.isEmpty) {
        throw StateError('MCP 返回了空响应');
      }
      final first = content.first;
      final value = first is Map ? first['text'] : null;
      if (value is! String) {
        throw StateError('MCP 响应缺少文本内容');
      }
      if (result['isError'] == true) throw StateError(value);
      _idle = Timer(const Duration(seconds: 90), close);
      return value;
    } catch (_) {
      close();
      rethrow;
    }
  }
}

String _extractMcpJsonObject(String raw) {
  var cleaned = raw
      .replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '')
      .trim();
  final fenceMatch =
      RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false)
          .firstMatch(cleaned);
  if (fenceMatch != null) {
    final inner = fenceMatch.group(1)!.trim();
    if (inner.contains('{')) cleaned = inner;
  }
  final start = cleaned.indexOf('{');
  final end = cleaned.lastIndexOf('}');
  if (start >= 0 && end > start) {
    return cleaned.substring(start, end + 1);
  }
  return cleaned;
}

List<TranslatedRegion> parseMcpRegions(String raw, int width, int height) {
  const invalid = FormatException('MCP 嵌字数据无效');
  final data = jsonDecode(_extractMcpJsonObject(raw));
  if (data is! Map || data['error'] != null) {
    throw invalid;
  }
  final items = data['regions'];
  if (items is! List || items.length > 256) {
    throw invalid;
  }
  IntRect rect(dynamic a) {
    if (a is! List ||
        a.length != 4 ||
        !a.every((v) => v is num && v >= 0 && v <= 1000)) {
      throw invalid;
    }
    final box = IntRect(
        (a[0] * width / 1000).round(),
        (a[1] * height / 1000).round(),
        (a[2] * width / 1000).round(),
        (a[3] * height / 1000).round());
    if (box.width < 2 || box.height < 2 || box.area > width * height * 0.85) {
      throw invalid;
    }
    return box;
  }

  int color(dynamic value, int fallback) {
    if (value == null) return fallback;
    if (value is! String) throw invalid;
    var cleaned = value.trim();
    if (cleaned.isEmpty) return fallback;
    if (cleaned.startsWith('#')) cleaned = cleaned.substring(1);
    if (!RegExp(r'^[a-fA-F0-9]{6}$').hasMatch(cleaned)) {
      throw invalid;
    }
    return 0xff000000 | int.parse(cleaned, radix: 16);
  }

  return items.map<TranslatedRegion>((item) {
    if (item is! Map) throw invalid;
    final text = item['text'];
    if (text is! String || text.trim().isEmpty || text.length > 2048) {
      throw invalid;
    }
    final box = rect(item['box']);
    final erase = item['erase'] == null ? box : rect(item['erase']);
    if (erase.left < box.left ||
        erase.top < box.top ||
        erase.right > box.right ||
        erase.bottom > box.bottom) {
      throw invalid;
    }
    return TranslatedRegion(
        rect: box,
        eraseRect: erase,
        text: text.trim(),
        backgroundColor: color(item['bg'], 0xffffffff),
        textColor: color(item['fg'], 0xff000000));
  }).toList();
}
