/// Host-rendered declarative page runtime for `.hime` v1 extensions.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/foundation/labs_config.dart';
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
  final nodeCounter = _NodeCounter(kHimeMaxDefinitionNodes);
  for (final node in body) {
    _validateNode(node, counter: nodeCounter);
  }
}

class _NodeCounter {
  _NodeCounter(this.limit);

  final int limit;
  int count = 0;

  void increment() {
    count++;
    if (count > limit) {
      throw FormatException('页面节点总数超过上限 ($limit)');
    }
  }
}

class _RenderContext {
  _RenderContext(this.budget);

  final HimeExecutionBudget budget;
  int renderedNodes = 0;
  bool limitNoticeShown = false;
}

void _validateNode(
  dynamic raw, {
  int depth = 0,
  required _NodeCounter counter,
}) {
  counter.increment();
  if (depth > kHimeMaxRecursionDepth) {
    throw const FormatException(
      '页面节点嵌套层级超过上限 ($kHimeMaxRecursionDepth)',
    );
  }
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
        _validateNode(child, depth: depth + 1, counter: counter);
      }
    }
    if (node['else'] is List) {
      for (final child in node['else'] as List<dynamic>) {
        _validateNode(child, depth: depth + 1, counter: counter);
      }
    }
  }
  if (node['children'] is List) {
    for (final child in node['children'] as List<dynamic>) {
      _validateNode(child, depth: depth + 1, counter: counter);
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
  bool _pluginActive = true;

  HimeRegistry get _registry => widget.registry ?? HimeRegistry.instance;
  HimeRestrictedRuntime get _runtime =>
      widget.runtime ?? HimeRestrictedRuntime.instance;

  bool _checkPluginActive() {
    if (!LabsConfig.instance.unlocked) {
      return false;
    }
    final plugin = _registry.getPlugin(widget.pluginId);
    return plugin != null && plugin.isActive;
  }

  void _handleActivationChanged() {
    final active = _checkPluginActive();
    if (!active) {
      _timer?.cancel();
      _timer = null;
    }
    if (mounted && active != _pluginActive) {
      setState(() => _pluginActive = active);
    }
  }

  @override
  void initState() {
    super.initState();
    _pluginActive = _checkPluginActive();
    _registry.addListener(_handleActivationChanged);
    LabsConfig.instance.addListener(_handleActivationChanged);
    _loadPage();
  }

  @override
  void didUpdateWidget(covariant HimeDeclarativePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldRegistry = oldWidget.registry ?? HimeRegistry.instance;
    if (oldRegistry != _registry) {
      oldRegistry.removeListener(_handleActivationChanged);
      _registry.addListener(_handleActivationChanged);
    }
    if (oldWidget.pluginId != widget.pluginId ||
        oldWidget.pageFilePath != widget.pageFilePath) {
      _timer?.cancel();
      _timer = null;
      for (final c in _controllers.values) {
        c.dispose();
      }
      _controllers.clear();
      _loadPage();
    }
    _handleActivationChanged();
  }

  @override
  void dispose() {
    _registry.removeListener(_handleActivationChanged);
    LabsConfig.instance.removeListener(_handleActivationChanged);
    _timer?.cancel();
    if (_autoSaveOnDispose &&
        _persistKeys.isNotEmpty &&
        _checkPluginActive() &&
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
      enforceHimeStateLimits(_state);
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
    if (!mounted || !_checkPluginActive()) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timerKey = key;
    _timer?.cancel();
    _setStateValue(runningKey, true);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_checkPluginActive()) {
        _timer?.cancel();
        _timer = null;
        return;
      }
      final current = _state[_timerKey];
      final next =
          (current is num && current.isFinite ? current.toInt() : 0) + 1;
      try {
        _setStateValue(_timerKey, next);
      } catch (e) {
        _timer?.cancel();
        _timer = null;
        _runtime.log(widget.pluginId, '计时器更新失败: $e', level: 'error');
      }
    });
  }

  void _setStateValue(String key, dynamic value) {
    if (!mounted) return;
    final next = Map<String, dynamic>.from(_state)..[key] = value;
    enforceHimeStateLimits(next);
    setState(() => _state[key] = value);
  }

  String? _resolveDeclaredScriptPath(String scriptRef) {
    if (scriptRef.isEmpty) return null;
    final fromWidget = widget.scriptFiles[scriptRef];
    if (fromWidget != null && fromWidget.isNotEmpty) {
      return fromWidget;
    }
    final plugin = _registry.getPlugin(widget.pluginId);
    if (plugin == null) return null;
    for (final entry in plugin.manifest.scripts) {
      if (entry.id == scriptRef || entry.file == scriptRef) {
        return _registry.resolvePluginFile(plugin.id, entry.file);
      }
    }
    return null;
  }

  void _pauseTimer(String runningKey) {
    _timer?.cancel();
    _timer = null;
    _setStateValue(runningKey, false);
  }

  void _resetTimer(String key, String runningKey) {
    _timer?.cancel();
    _timer = null;
    if (!mounted) return;
    final next = Map<String, dynamic>.from(_state)
      ..[key] = 0
      ..[runningKey] = false;
    enforceHimeStateLimits(next);
    setState(() {
      _state[key] = 0;
      _state[runningKey] = false;
    });
  }

  Future<void> _executeActions(List<dynamic> actions) async {
    if (!mounted) return;
    if (!_checkPluginActive()) {
      _timer?.cancel();
      _timer = null;
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('扩展已禁用或实验功能已锁定，操作已阻止')),
        );
      }
      return;
    }
    final actionBudget = _runtime.createExecutionBudget();
    try {
      for (final raw in actions) {
        actionBudget.tick();
        if (!mounted) {
          _timer?.cancel();
          _timer = null;
          return;
        }
        if (!_checkPluginActive()) {
          _timer?.cancel();
          _timer = null;
          throw const HimeScriptException('扩展已禁用或实验功能已锁定');
        }
        if (raw is! Map) continue;
        final action = Map<String, dynamic>.from(raw);
        final type = action['type']?.toString() ?? '';
        switch (type) {
          case 'set':
            final key = action['key']?.toString() ?? '';
            if (key.isNotEmpty) {
              _setStateValue(key, action['value']);
              _syncControllers();
            }

          case 'compute':
            final key = action['key']?.toString() ?? '';
            final expr = action['expr']?.toString() ?? '';
            if (key.isNotEmpty) {
              final value = _runtime.evaluateExpression(
                expr,
                _state,
                budget: actionBudget,
              );
              _setStateValue(key, value);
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
              final next = Map<String, dynamic>.from(_state);
              for (final key in _persistKeys) {
                if (data.containsKey(key)) next[key] = data[key];
              }
              enforceHimeStateLimits(next);
              setState(() {
                _state
                  ..clear()
                  ..addAll(next);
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
                  budget: actionBudget,
                );
              } else if (action['value'] is String) {
                item = _runtime.interpolate(
                  action['value'] as String,
                  _state,
                  budget: actionBudget,
                );
              } else {
                item = action['value'];
              }
              list.add(item);
              final maxItems = action['maxItems'];
              final int cap =
                  (maxItems is num && maxItems.isFinite && maxItems > 0)
                      ? (maxItems > kHimeMaxListLength
                          ? kHimeMaxListLength
                          : maxItems.toInt())
                      : kHimeMaxListLength;
              if (list.length > cap) {
                list.removeRange(0, list.length - cap);
              }
              _setStateValue(key, list);
            }

          case 'list.clear':
            final key = action['key']?.toString() ?? '';
            if (key.isNotEmpty) {
              _setStateValue(key, <dynamic>[]);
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
            final msg = _runtime.interpolate(
              rawMsg,
              _state,
              budget: actionBudget,
            );
            if (mounted) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(content: Text(msg)),
              );
            }

          case 'script.call':
            final scriptRef =
                action['scriptFile']?.toString() ?? _defaultScriptRef ?? '';
            final scriptPath = _resolveDeclaredScriptPath(scriptRef);
            if (scriptPath == null || !File(scriptPath).existsSync()) {
              throw FormatException('脚本未在 manifest.scripts 中声明或文件不存在: "$scriptRef"');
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
            enforceHimeStateLimits(updated);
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

  String _safeInterpolate(
    String template, {
    required HimeExecutionBudget budget,
    Map<String, dynamic>? stateOverride,
    String fallback = '[表达式错误]',
  }) {
    try {
      return _runtime.interpolate(
        template,
        stateOverride ?? _state,
        budget: budget,
      );
    } catch (e) {
      _runtime.log(widget.pluginId, '模板渲染失败: $e', level: 'error');
      return fallback;
    }
  }

  bool _safeEvalBool(String expr, {required HimeExecutionBudget budget}) {
    try {
      return _truthy(
        _runtime.evaluateExpression(expr, _state, budget: budget),
      );
    } catch (e) {
      _runtime.log(widget.pluginId, '条件表达式求值失败: $e', level: 'error');
      return false;
    }
  }

  double _clampDimension(
    dynamic raw, {
    required double min,
    required double max,
    required double fallback,
  }) {
    if (raw is num && raw.isFinite) {
      return raw.toDouble().clamp(min, max).toDouble();
    }
    return fallback;
  }

  double? _clampOptionalDimension(
    dynamic raw, {
    required double min,
    required double max,
  }) {
    if (raw is num && raw.isFinite) {
      return raw.toDouble().clamp(min, max).toDouble();
    }
    return null;
  }

  Widget _buildNode(
    dynamic raw, {
    required _RenderContext renderCtx,
    int depth = 0,
  }) {
    final theme = Theme.of(context);
    if (renderCtx.renderedNodes >= kHimeMaxRenderedNodes) {
      if (!renderCtx.limitNoticeShown) {
        renderCtx.limitNoticeShown = true;
        return Text(
          '[页面节点数已达渲染上限 ($kHimeMaxRenderedNodes)]',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        );
      }
      return const SizedBox.shrink();
    }
    renderCtx.renderedNodes++;
    try {
      if (depth > kHimeMaxRecursionDepth) {
        throw const FormatException(
          '页面节点嵌套层级超过上限 ($kHimeMaxRecursionDepth)',
        );
      }
      if (raw is! Map) return const SizedBox.shrink();
      final node = Map<String, dynamic>.from(raw);
      final type = node['type']?.toString() ?? '';
      switch (type) {
        case 'text':
          final rawText = (node['text'] ?? node['label'] ?? '').toString();
          final resolved = _safeInterpolate(rawText, budget: renderCtx.budget);
          final styleName = node['style']?.toString() ?? 'body';
          TextStyle? style = switch (styleName) {
            'headline' => theme.textTheme.headlineMedium,
            'title' => theme.textTheme.titleMedium,
            'label' => theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            'caption' => theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            'mono' => theme.textTheme.bodyMedium?.copyWith(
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
          final clampedFontSize = _clampOptionalDimension(
            node['fontSize'],
            min: 8.0,
            max: 72.0,
          );
          if (clampedFontSize != null) {
            style = (style ?? const TextStyle()).copyWith(
              fontSize: clampedFontSize,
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
              hintText: (node['hint'] ?? node['placeholder'])?.toString(),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (value) {
              if (!_checkPluginActive()) return;
              try {
                _setStateValue(key, value);
              } catch (e) {
                _runtime.log(widget.pluginId, '输入更新失败: $e', level: 'error');
              }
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
          final remainingBudget =
              math.max(0, kHimeMaxRenderedNodes - renderCtx.renderedNodes);
          final itemLimit = math.min(
            rawItems.length,
            math.min(kHimeMaxListLength, remainingBudget),
          );
          final itemWidgets = <Widget>[];
          for (var i = 0; i < itemLimit; i++) {
            renderCtx.renderedNodes++;
            itemWidgets.add(
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  _safeInterpolate(
                    template,
                    budget: renderCtx.budget,
                    stateOverride: <String, dynamic>{
                      ..._state,
                      'item': rawItems[i],
                      'index': i + 1,
                    },
                  ),
                ),
              ),
            );
          }
          if (rawItems.length > itemLimit) {
            itemWidgets.add(
              Text(
                '… 已截断显示前 $itemLimit / ${rawItems.length} 项',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: itemWidgets,
          );

        case 'button':
          final label = _safeInterpolate(
            node['label']?.toString() ?? '按钮',
            budget: renderCtx.budget,
            fallback: '按钮',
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
          final matched = _safeEvalBool(expr, budget: renderCtx.budget);
          final branch = matched ? node['then'] : node['else'];
          if (branch is! List || branch.isEmpty) {
            return const SizedBox.shrink();
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final child in branch)
                _buildNode(child, renderCtx: renderCtx, depth: depth + 1),
            ],
          );

        case 'card':
          final cardTitle = node['title']?.toString();
          final children = node['children'] is List
              ? node['children'] as List<dynamic>
              : const <dynamic>[];
          final cardPadding = _clampDimension(
            node['padding'],
            min: 0.0,
            max: 64.0,
            fallback: 14.0,
          );
          return Card(
            child: Padding(
              padding: EdgeInsets.all(cardPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (cardTitle != null && cardTitle.isNotEmpty) ...[
                    Text(
                      _safeInterpolate(
                        cardTitle,
                        budget: renderCtx.budget,
                        fallback: cardTitle,
                      ),
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 10),
                  ],
                  for (final child in children) ...[
                    _buildNode(child, renderCtx: renderCtx, depth: depth + 1),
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
          final spacing = _clampDimension(
            node['spacing'],
            min: 0.0,
            max: 64.0,
            fallback: 8.0,
          );
          return Wrap(
            spacing: spacing,
            runSpacing: spacing,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final child in children)
                _buildNode(child, renderCtx: renderCtx, depth: depth + 1),
            ],
          );

        case 'column':
          final children = node['children'] is List
              ? node['children'] as List<dynamic>
              : const <dynamic>[];
          final spacing = _clampDimension(
            node['spacing'],
            min: 0.0,
            max: 64.0,
            fallback: 8.0,
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                _buildNode(children[i], renderCtx: renderCtx, depth: depth + 1),
                if (i + 1 < children.length) SizedBox(height: spacing),
              ],
            ],
          );

        case 'divider':
          return const Divider(height: 20);

        case 'spacer':
          final double? width = _clampOptionalDimension(
            node['width'],
            min: 0.0,
            max: 200.0,
          );
          final double? height = _clampOptionalDimension(
                node['height'],
                min: 0.0,
                max: 200.0,
              ) ??
              (width == null ? 12.0 : null);
          return SizedBox(width: width, height: height);

        default:
          return const SizedBox.shrink();
      }
    } catch (e) {
      _runtime.log(widget.pluginId, '页面节点渲染失败: $e', level: 'error');
      return Text(
        '[节点渲染失败]',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.error,
        ),
      );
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
    final renderCtx = _RenderContext(_runtime.createExecutionBudget());
    return Scaffold(
      appBar: AppBar(
        title: Text(_pageTitle?.isNotEmpty == true ? _pageTitle! : widget.title),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : !_pluginActive
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '扩展已禁用、卸载或实验功能已锁定，页面已停止运行。',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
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
                            _buildNode(node, renderCtx: renderCtx),
                            const SizedBox(height: 10),
                          ],
                        ],
                      ),
                    ),
    );
  }
}
