/// Host-rendered declarative page runtime for `.hime` v1 extensions.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/hime/hime_permissions.dart';
import 'package:pica_comic/hime/hime_registry.dart';
import 'package:pica_comic/hime/hime_runtime.dart';

const Set<String> _kAllowedNodeTypes = <String>{
  'text',
  'input',
  'list',
  'button',
  'condition',
  'card',
  'row',
  'column',
  'divider',
  'spacer',
};

const Set<String> _kAllowedActionTypes = <String>{
  'set',
  'compute',
  'storage.save',
  'storage.load',
  'storage.clear',
  'timer.start',
  'timer.pause',
  'timer.reset',
  'list.append',
  'list.clear',
  'nav.open',
  'toast',
  'script.call',
};

/// Validates a `.hime` v1 declarative page JSON definition.
void validatePageDefinition(Map<String, dynamic> json) {
  final schemaVersion = json['schemaVersion'];
  if (schemaVersion != 1) {
    throw FormatException('页面 schemaVersion 必须为 1，实际为: $schemaVersion');
  }
  final body = json['body'];
  if (body is! List) {
    throw const FormatException('页面定义缺少 body 节点列表');
  }
  for (final node in body) {
    _validateNode(node);
  }
}

void _validateNode(dynamic raw) {
  if (raw is! Map) {
    throw const FormatException('页面节点必须是 JSON 对象');
  }
  final node = Map<String, dynamic>.from(raw);
  final type = node['type']?.toString() ?? '';
  if (!_kAllowedNodeTypes.contains(type)) {
    throw FormatException('不支持的页面节点类型: "$type"');
  }
  if (type == 'button' && node['actions'] is List) {
    for (final action in node['actions'] as List<dynamic>) {
      if (action is! Map) {
        throw const FormatException('按钮动作必须是 JSON 对象');
      }
      final actionType = action['type']?.toString() ?? '';
      if (!_kAllowedActionTypes.contains(actionType)) {
        throw FormatException('不支持的按钮动作类型: "$actionType"');
      }
    }
  }
  if (type == 'condition') {
    if (node['then'] is List) {
      for (final child in node['then'] as List<dynamic>) {
        _validateNode(child);
      }
    }
    if (node['else'] is List) {
      for (final child in node['else'] as List<dynamic>) {
        _validateNode(child);
      }
    }
  }
  if (node['children'] is List) {
    for (final child in node['children'] as List<dynamic>) {
      _validateNode(child);
    }
  }
}

/// Renders a `.hime` declarative JSON page inside the host app.
class HimeDeclarativePage extends StatefulWidget {
  const HimeDeclarativePage({
    super.key,
    required this.pluginId,
    required this.title,
    required this.pageFilePath,
    this.registry,
    this.runtime,
    this.onNavigate,
    this.scriptFiles = const <String, String>{},
  });

  factory HimeDeclarativePage.fromRegistered(
    HimeRegisteredPage registered, {
    Key? key,
    HimeRegistry? registry,
    HimeRestrictedRuntime? runtime,
    Future<void> Function(String route)? onNavigate,
  }) {
    final reg = registry ?? HimeRegistry.instance;
    final plugin = reg.getPlugin(registered.pluginId);
    final scripts = <String, String>{};
    if (plugin != null) {
      for (final entry in plugin.manifest.scripts) {
        final resolved = reg.resolvePluginFile(plugin.id, entry.file);
        if (resolved != null) {
          scripts[entry.file] = resolved;
          scripts[entry.id] = resolved;
        }
      }
    }
    return HimeDeclarativePage(
      key: key,
      pluginId: registered.pluginId,
      title: registered.page.title,
      pageFilePath: registered.absolutePath,
      registry: reg,
      runtime: runtime,
      onNavigate: onNavigate,
      scriptFiles: scripts,
    );
  }

  final String pluginId;
  final String title;
  final String pageFilePath;
  final HimeRegistry? registry;
  final HimeRestrictedRuntime? runtime;
  final Future<void> Function(String route)? onNavigate;
  final Map<String, String> scriptFiles;

  @override
  State<HimeDeclarativePage> createState() => _HimeDeclarativePageState();
}

class _HimeDeclarativePageState extends State<HimeDeclarativePage> {
  final Map<String, dynamic> _initialState = <String, dynamic>{};
  final Map<String, dynamic> _state = <String, dynamic>{};
  final Map<String, TextEditingController> _controllers =
      <String, TextEditingController>{};
  List<String> _persistKeys = const <String>[];
  List<dynamic> _body = const <dynamic>[];
  String? _defaultScriptRef;
  String? _pageTitle;
  String? _error;
  bool _loading = true;
  bool _autoSaveOnDispose = true;

  Timer? _timer;
  String _timerKey = 'elapsedSeconds';

  HimeRegistry get _registry => widget.registry ?? HimeRegistry.instance;
  HimeRestrictedRuntime get _runtime =>
      widget.runtime ?? HimeRestrictedRuntime.instance;

  @override
  void initState() {
    super.initState();
    _loadPage();
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_autoSaveOnDispose &&
        _persistKeys.isNotEmpty &&
        _registry.hasPermission(widget.pluginId, HimePermissions.storageLocal)) {
      final payload = _collectPersisted();
      final existing = Map<String, dynamic>.from(
        _registry.readStorage(widget.pluginId),
      )..addAll(payload);
      unawaited(
        _registry.writeStorage(widget.pluginId, existing).catchError((_) {}),
      );
    }
    for (final c in _controllers.values) {
      c.dispose();
    }
    _controllers.clear();
    super.dispose();
  }

  void _loadPage() {
    try {
      final file = File(widget.pageFilePath);
      if (!file.existsSync()) {
        throw const FormatException('页面定义文件不存在');
      }
      final raw = jsonDecode(file.readAsStringSync());
      if (raw is! Map) {
        throw const FormatException('页面定义必须是 JSON 对象');
      }
      final def = Map<String, dynamic>.from(raw);
      validatePageDefinition(def);

      _pageTitle = def['title']?.toString();
      _defaultScriptRef = def['script']?.toString();
      _body = List<dynamic>.from(def['body'] as List<dynamic>);

      _initialState.clear();
      if (def['initialState'] is Map) {
        _initialState.addAll(
          Map<String, dynamic>.from(def['initialState'] as Map),
        );
      }
      _state
        ..clear()
        ..addAll(_initialState);

      final rawPersist = def['persistKeys'];
      _persistKeys = rawPersist is List
          ? rawPersist.map((e) => e.toString()).toList(growable: false)
          : const <String>[];
      _autoSaveOnDispose = def['autoRestoreStorage'] != false;

      if (def['autoRestoreStorage'] != false &&
          _registry.hasPermission(
            widget.pluginId,
            HimePermissions.storageLocal,
          )) {
        final stored = _registry.readStorage(widget.pluginId);
        for (final key in _persistKeys) {
          if (stored.containsKey(key)) {
            _state[key] = stored[key];
          }
        }
      }
      _syncControllers();
      _loading = false;
      _error = null;
    } catch (e) {
      _loading = false;
      _error = e.toString();
      _runtime.log(widget.pluginId, '页面加载失败: $e', level: 'error');
    }
  }

  Map<String, dynamic> _collectPersisted() {
    final result = <String, dynamic>{};
    if (_persistKeys.isEmpty) {
      result.addAll(_state);
      return result;
    }
    for (final key in _persistKeys) {
      if (_state.containsKey(key)) {
        result[key] = _state[key];
      }
    }
    return result;
  }

  void _syncControllers() {
    for (final entry in _controllers.entries) {
      final target = _state[entry.key]?.toString() ?? '';
      if (entry.value.text != target) {
        entry.value.value = TextEditingValue(
          text: target,
          selection: TextSelection.collapsed(offset: target.length),
        );
      }
    }
  }

  TextEditingController _controllerFor(String key) {
    return _controllers.putIfAbsent(
      key,
      () => TextEditingController(text: _state[key]?.toString() ?? ''),
    );
  }

  void _startTimer(String key, String runningKey) {
    _timerKey = key;
    _timer?.cancel();
    setState(() => _state[runningKey] = true);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        _timer?.cancel();
        return;
      }
      setState(() {
        final current = _state[_timerKey];
        final next = (current is num ? current.toInt() : 0) + 1;
        _state[_timerKey] = next;
      });
    });
  }

  void _pauseTimer(String runningKey) {
    _timer?.cancel();
    _timer = null;
    if (mounted) {
      setState(() => _state[runningKey] = false);
    }
  }

  void _resetTimer(String key, String runningKey) {
    _timer?.cancel();
    _timer = null;
    if (mounted) {
      setState(() {
        _state[key] = 0;
        _state[runningKey] = false;
      });
    }
  }

  Future<void> _executeActions(List<dynamic> actions) async {
    try {
      for (final raw in actions) {
        if (raw is! Map) continue;
        final action = Map<String, dynamic>.from(raw);
        final type = action['type']?.toString() ?? '';
        switch (type) {
          case 'set':
            final key = action['key']?.toString() ?? '';
            if (key.isNotEmpty) {
              setState(() => _state[key] = action['value']);
              _syncControllers();
            }

          case 'compute':
            final key = action['key']?.toString() ?? '';
            final expr = action['expr']?.toString() ?? '';
            if (key.isNotEmpty) {
              final value = _runtime.evaluateExpression(expr, _state);
              setState(() => _state[key] = value);
              _syncControllers();
            }

          case 'storage.save':
            await _runtime.invokeRpc(
              _registry,
              widget.pluginId,
              'storage.set',
              <String, dynamic>{'values': _collectPersisted()},
              onNavigate: widget.onNavigate,
            );

          case 'storage.load':
            final data = await _runtime.invokeRpc(
              _registry,
              widget.pluginId,
              'storage.get',
              const <String, dynamic>{},
              onNavigate: widget.onNavigate,
            );
            if (data is Map && mounted) {
              setState(() {
                for (final key in _persistKeys) {
                  if (data.containsKey(key)) _state[key] = data[key];
                }
              });
              _syncControllers();
            }

          case 'storage.clear':
            await _runtime.invokeRpc(
              _registry,
              widget.pluginId,
              'storage.clear',
              const <String, dynamic>{},
              onNavigate: widget.onNavigate,
            );
            if (mounted) {
              setState(() {
                for (final key in _persistKeys) {
                  _state[key] = _initialState[key];
                }
              });
              _syncControllers();
            }

          case 'timer.start':
            _startTimer(
              action['key']?.toString() ?? 'elapsedSeconds',
              action['runningKey']?.toString() ?? 'running',
            );

          case 'timer.pause':
            _pauseTimer(action['runningKey']?.toString() ?? 'running');

          case 'timer.reset':
            _resetTimer(
              action['key']?.toString() ?? 'elapsedSeconds',
              action['runningKey']?.toString() ?? 'running',
            );

          case 'list.append':
            final key = action['key']?.toString() ?? '';
            if (key.isNotEmpty) {
              final cur = _state[key];
              final list = cur is List ? List<dynamic>.from(cur) : <dynamic>[];
              dynamic item;
              if (action.containsKey('expr')) {
                item = _runtime.evaluateExpression(
                  action['expr'].toString(),
                  _state,
                );
              } else if (action['value'] is String) {
                item = _runtime.interpolate(action['value'] as String, _state);
              } else {
                item = action['value'];
              }
              list.add(item);
              final maxItems = action['maxItems'];
              if (maxItems is num &&
                  maxItems > 0 &&
                  list.length > maxItems.toInt()) {
                list.removeRange(0, list.length - maxItems.toInt());
              }
              setState(() => _state[key] = list);
            }

          case 'list.clear':
            final key = action['key']?.toString() ?? '';
            if (key.isNotEmpty) {
              setState(() => _state[key] = <dynamic>[]);
            }

          case 'nav.open':
            final route = action['route']?.toString() ?? '';
            await _runtime.invokeRpc(
              _registry,
              widget.pluginId,
              'nav.open',
              <String, dynamic>{'route': route},
              onNavigate: widget.onNavigate,
            );

          case 'toast':
            final rawMsg = action['message']?.toString() ?? '';
            final msg = _runtime.interpolate(rawMsg, _state);
            if (mounted) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(content: Text(msg)),
              );
            }

          case 'script.call':
            final scriptRef =
                action['scriptFile']?.toString() ?? _defaultScriptRef ?? '';
            final scriptPath = widget.scriptFiles[scriptRef] ??
                _registry.resolvePluginFile(widget.pluginId, scriptRef);
            if (scriptPath == null || !File(scriptPath).existsSync()) {
              throw FormatException('找不到脚本文件: "$scriptRef"');
            }
            final scriptJson = jsonDecode(File(scriptPath).readAsStringSync());
            if (scriptJson is! Map) {
              throw const FormatException('脚本文件必须是 JSON 对象');
            }
            final updated = await _runtime.runScript(
              _registry,
              widget.pluginId,
              Map<String, dynamic>.from(scriptJson),
              state: _state,
              handler: action['handler']?.toString(),
              args: action['args'] is Map
                  ? Map<String, dynamic>.from(action['args'] as Map)
                  : null,
              onNavigate: widget.onNavigate,
            );
            if (mounted) {
              setState(() {
                _state
                  ..clear()
                  ..addAll(updated);
              });
              _syncControllers();
            }
        }
      }
    } catch (e) {
      _runtime.log(widget.pluginId, '动作执行失败: $e', level: 'error');
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('操作失败：$e')),
        );
      }
    }
  }

  Widget _buildNode(dynamic raw) {
    if (raw is! Map) return const SizedBox.shrink();
    final node = Map<String, dynamic>.from(raw);
    final type = node['type']?.toString() ?? '';
    final theme = Theme.of(context);
    switch (type) {
      case 'text':
        final rawText = (node['text'] ?? node['label'] ?? '').toString();
        final resolved = _runtime.interpolate(rawText, _state);
        final styleName = node['style']?.toString() ?? 'body';
        TextStyle? style = switch (styleName) {
          'headline' => theme.textTheme.headlineMedium,
          'title' => theme.textTheme.titleMedium,
          'caption' => theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          'mono' => theme.textTheme.headlineMedium?.copyWith(
              fontFamily: 'monospace',
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          _ => theme.textTheme.bodyMedium,
        };
        if (node['mono'] == true) {
          style = (style ?? const TextStyle()).copyWith(
            fontFamily: 'monospace',
            fontFeatures: const [FontFeature.tabularFigures()],
          );
        }
        return Text(resolved, style: style);

      case 'input':
        final key = (node['key'] ?? node['bind'] ?? '').toString();
        if (key.isEmpty) return const SizedBox.shrink();
        final controller = _controllerFor(key);
        final isNumber = node['keyboardType']?.toString() == 'number';
        return TextField(
          controller: controller,
          keyboardType:
              isNumber ? TextInputType.number : TextInputType.text,
          decoration: InputDecoration(
            labelText: node['label']?.toString(),
            hintText: node['hint']?.toString(),
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: (value) {
            setState(() => _state[key] = value);
          },
        );

      case 'list':
        final itemsKey =
            (node['itemsKey'] ?? node['key'] ?? node['bind'])?.toString();
        final rawItems = itemsKey != null && itemsKey.isNotEmpty
            ? (_state[itemsKey] is List
                ? _state[itemsKey] as List<dynamic>
                : const <dynamic>[])
            : (node['items'] is List
                ? node['items'] as List<dynamic>
                : const <dynamic>[]);
        if (rawItems.isEmpty) {
          final emptyText = node['emptyText']?.toString() ?? '暂无记录';
          return Text(
            emptyText,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          );
        }
        final template = node['itemTemplate']?.toString() ?? '{{item}}';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < rawItems.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  _runtime.interpolate(template, <String, dynamic>{
                    ..._state,
                    'item': rawItems[i],
                    'index': i + 1,
                  }),
                ),
              ),
          ],
        );

      case 'button':
        final label = _runtime.interpolate(
          node['label']?.toString() ?? '按钮',
          _state,
        );
        final variant = node['variant']?.toString() ?? 'tonal';
        final actions = node['actions'] is List
            ? node['actions'] as List<dynamic>
            : const <dynamic>[];
        void onPressed() => unawaited(_executeActions(actions));
        return switch (variant) {
          'filled' => FilledButton(onPressed: onPressed, child: Text(label)),
          'outlined' =>
            OutlinedButton(onPressed: onPressed, child: Text(label)),
          'text' => TextButton(onPressed: onPressed, child: Text(label)),
          _ => FilledButton.tonal(onPressed: onPressed, child: Text(label)),
        };

      case 'condition':
        final expr = (node['when'] ?? node['expr'] ?? 'false').toString();
        final matched = _truthy(_runtime.evaluateExpression(expr, _state));
        final branch = matched ? node['then'] : node['else'];
        if (branch is! List || branch.isEmpty) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final child in branch) _buildNode(child)],
        );

      case 'card':
        final cardTitle = node['title']?.toString();
        final children = node['children'] is List
            ? node['children'] as List<dynamic>
            : const <dynamic>[];
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (cardTitle != null && cardTitle.isNotEmpty) ...[
                  Text(
                    _runtime.interpolate(cardTitle, _state),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 10),
                ],
                for (final child in children) ...[
                  _buildNode(child),
                  const SizedBox(height: 6),
                ],
              ],
            ),
          ),
        );

      case 'row':
        final children = node['children'] is List
            ? node['children'] as List<dynamic>
            : const <dynamic>[];
        final spacing = (node['spacing'] is num)
            ? (node['spacing'] as num).toDouble()
            : 8.0;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [for (final child in children) _buildNode(child)],
        );

      case 'column':
        final children = node['children'] is List
            ? node['children'] as List<dynamic>
            : const <dynamic>[];
        final spacing = (node['spacing'] is num)
            ? (node['spacing'] as num).toDouble()
            : 8.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              _buildNode(children[i]),
              if (i + 1 < children.length) SizedBox(height: spacing),
            ],
          ],
        );

      case 'divider':
        return const Divider(height: 20);

      case 'spacer':
        final height = (node['height'] is num)
            ? (node['height'] as num).toDouble()
            : 12.0;
        return SizedBox(height: height);

      default:
        return const SizedBox.shrink();
    }
  }

  bool _truthy(dynamic v) {
    if (v == null) return false;
    if (v is bool) return v;
    if (v is num) return v != 0 && !v.isNaN;
    if (v is String) return v.isNotEmpty;
    if (v is Iterable) return v.isNotEmpty;
    if (v is Map) return v.isNotEmpty;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_pageTitle?.isNotEmpty == true ? _pageTitle! : widget.title),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '扩展页面加载失败：\n$_error',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final node in _body) ...[
                        _buildNode(node),
                        const SizedBox(height: 10),
                      ],
                    ],
                  ),
                ),
    );
  }
}
