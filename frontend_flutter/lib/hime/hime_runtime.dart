/// Restricted interpreter runtime for `.hime` v1 scripts and declarative pages.
///
/// NOTE: This is an interpreter-level sandbox (NOT an arbitrary Dart/JS VM or OS
/// process sandbox). It enforces step budgets, wall-clock timeouts, and per-call
/// host permission checks directly on every operation. Network, arbitrary
/// filesystem, SQLite database, auth tokens, OS processes, DLL/FFI loading, and
/// external downloader executable paths are strictly forbidden.
library;

import 'hime_hooks.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'hime_permissions.dart';
import 'hime_registry.dart';

/// Thrown when a `.hime` script or expression exceeds its wall-clock timeout.
class HimeScriptTimeoutException implements Exception {
  const HimeScriptTimeoutException(this.message);

  final String message;

  @override
  String toString() => 'HimeScriptTimeoutException: $message';
}

/// Thrown when a `.hime` script or expression exceeds its step budget.
class HimeStepLimitException implements Exception {
  const HimeStepLimitException(this.message);

  final String message;

  @override
  String toString() => 'HimeStepLimitException: $message';
}

/// Thrown when a `.hime` script or expression is syntactically or semantically invalid.
class HimeScriptException implements Exception {
  const HimeScriptException(this.message);

  final String message;

  @override
  String toString() => 'HimeScriptException: $message';
}

/// Diagnostic log entry emitted by a `.hime` plugin.
class HimeLogEntry {
  const HimeLogEntry({
    required this.timestamp,
    required this.level,
    required this.message,
  });

  final DateTime timestamp;
  final String level;
  final String message;

  @override
  String toString() =>
      '[${timestamp.toIso8601String()}] [${level.toUpperCase()}] $message';
}

/// Host-enforced navigation route allowlist for `nav.open`.
const Set<String> kHimeAllowedRoutes = <String>{
  'settings',
  'about',
  'downloads',
  'logs',
  'labs',
};

/// Formats a numeric duration in seconds as `MM:SS` or `HH:MM:SS`.
String formatHimeDuration(num rawSeconds) {
  final total = rawSeconds.isFinite ? math.max(0, rawSeconds.floor()) : 0;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    final hh = hours.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }
  return '$mm:$ss';
}

/// Restricted runtime executing `.hime` expressions, RPCs, and `hime-script/1`.
class HimeRestrictedRuntime {
  HimeRestrictedRuntime({
    this.maxSteps = 10000,
    this.timeout = const Duration(milliseconds: 500),
    this.maxLogEntries = 200,
  });

  static final HimeRestrictedRuntime instance = HimeRestrictedRuntime();

  final int maxSteps;
  final Duration timeout;
  final int maxLogEntries;

  final Map<String, Queue<HimeLogEntry>> _logs =
      <String, Queue<HimeLogEntry>>{};

  /// Appends a bounded diagnostic log entry for [pluginId].
  void log(String pluginId, String message, {String level = 'info'}) {
    final queue = _logs.putIfAbsent(pluginId, Queue<HimeLogEntry>.new);
    queue.addLast(
      HimeLogEntry(
        timestamp: DateTime.now().toUtc(),
        level: level,
        message: message,
      ),
    );
    while (queue.length > maxLogEntries) {
      queue.removeFirst();
    }
  }

  /// Returns an immutable snapshot of diagnostic logs for [pluginId].
  List<HimeLogEntry> logsFor(String pluginId) {
    final queue = _logs[pluginId];
    if (queue == null) return const <HimeLogEntry>[];
    return List<HimeLogEntry>.unmodifiable(queue);
  }

  /// Clears diagnostic logs for [pluginId].
  void clearLogs(String pluginId) {
    _logs.remove(pluginId);
  }

  /// Safely evaluates an expression against [state] within [maxSteps] and [timeout].
  dynamic evaluateExpression(
    String expr,
    Map<String, dynamic> state,
  ) =>
      _evaluateExpressionWithBudget(expr, state, _ExecutionBudget(maxSteps, timeout));

  dynamic _evaluateExpressionWithBudget(
    String expr,
    Map<String, dynamic> state,
    _ExecutionBudget activeBudget,
  ) {
    final trimmed = expr.trim();
    if (trimmed.isEmpty) return '';
    final tokens = _tokenize(trimmed, activeBudget);
    final parser = _ExprParser(tokens, state, activeBudget);
    final result = parser.parseExpression();
    if (!parser.isAtEnd) {
      throw HimeScriptException('表达式存在无法解析的后缀: "${parser.current.text}"');
    }
    return result;
  }

  /// Replaces `{{expr}}` placeholders in [template] using [evaluateExpression].
  String interpolate(
    String template,
    Map<String, dynamic> state,
  ) =>
      _interpolateWithBudget(template, state, _ExecutionBudget(maxSteps, timeout));

  String _interpolateWithBudget(
    String template,
    Map<String, dynamic> state,
    _ExecutionBudget activeBudget,
  ) {
    if (!template.contains('{{')) return template;
    return template.replaceAllMapped(RegExp(r'\{\{(.*?)\}\}'), (match) {
      activeBudget.tick();
      final inner = match.group(1) ?? '';
      final value = _evaluateExpressionWithBudget(inner, state, activeBudget);
      return value == null ? '' : value.toString();
    });
  }

  /// Host-enforced RPC gateway checking permissions on every single call.
  Future<dynamic> invokeRpc(
    HimeRegistry registry,
    String pluginId,
    String method,
    Map<String, dynamic> params, {
    Future<void> Function(String route)? onNavigate,
    List<Map<String, dynamic>> Function()? recentEventsProvider,
  }) async {
    switch (method) {
      case 'storage.get':
        _requirePerm(registry, pluginId, HimePermissions.storageLocal, method);
        final data = registry.readStorage(pluginId);
        final key = params['key'];
        if (key is String && key.isNotEmpty) {
          return data.containsKey(key) ? data[key] : params['default'];
        }
        return data;

      case 'storage.set':
        _requirePerm(registry, pluginId, HimePermissions.storageLocal, method);
        final existing = Map<String, dynamic>.from(registry.readStorage(pluginId));
        final values = params['values'];
        if (values is Map) {
          for (final entry in values.entries) {
            existing[entry.key.toString()] = entry.value;
          }
        } else {
          final key = params['key'];
          if (key is! String || key.isEmpty) {
            throw const HimeScriptException('storage.set 缺少有效的 key 或 values');
          }
          existing[key] = params['value'];
        }
        await registry.writeStorage(pluginId, existing);
        return true;

      case 'storage.clear':
        _requirePerm(registry, pluginId, HimePermissions.storageLocal, method);
        await registry.clearPluginData(pluginId);
        return true;

      case 'nav.open':
        _requirePerm(registry, pluginId, HimePermissions.navOpen, method);
        final route = params['route']?.toString().trim() ?? '';
        if (!kHimeAllowedRoutes.contains(route)) {
          throw HimePermissionDeniedException(
            permission: HimePermissions.navOpen,
            pluginId: pluginId,
            message: '不允许跳转到白名单之外的路由: "$route"',
          );
        }
        if (onNavigate == null) throw StateError('导航服务不可用');
        await onNavigate(route);
        return true;

      case 'events.recent':
        _requirePerm(registry, pluginId, HimePermissions.eventsRead, method);
        final events = recentEventsProvider?.call() ??
            HimeEventBus.instance
                .recentEvents(limit: HimeEventBus.defaultMaxEvents)
                .map((event) => event.toJson())
                .toList(growable: false);
        final limit = (params['limit'] is num)
            ? (params['limit'] as num).toInt().clamp(1, 200)
            : 50;
        if (events.length <= limit) return events;
        return events.sublist(events.length - limit);

      case 'log.info':
        log(pluginId, params['message']?.toString() ?? '', level: 'info');
        return true;

      case 'log.warn':
        log(pluginId, params['message']?.toString() ?? '', level: 'warn');
        return true;

      default:
        throw HimePermissionDeniedException(
          permission: 'rpc:$method',
          pluginId: pluginId,
          message: '禁止或不支持的宿主 RPC 调用: "$method"',
        );
    }
  }

  /// Executes a restricted `hime-script/1` JSON statement definition against [state].
  Future<Map<String, dynamic>> runScript(
    HimeRegistry registry,
    String pluginId,
    Map<String, dynamic> scriptDef, {
    required Map<String, dynamic> state,
    String? handler,
    Map<String, dynamic>? args,
    Future<void> Function(String route)? onNavigate,
    List<Map<String, dynamic>> Function()? recentEventsProvider,
  }) async {
    _requirePerm(registry, pluginId, HimePermissions.scriptRun, 'script.run');
    final schema =
        scriptDef['schema']?.toString() ?? scriptDef['entry']?.toString();
    if (schema != null && schema.isNotEmpty && schema != 'hime-script/1') {
      throw HimeScriptException('不支持的脚本协议版本: "$schema"');
    }

    List<dynamic>? statements;
    if (handler != null && handler.isNotEmpty) {
      final handlers = scriptDef['handlers'];
      if (handlers is Map && handlers[handler] is List) {
        statements = handlers[handler] as List<dynamic>;
      } else if (handlers is Map &&
          handlers[handler] is Map &&
          (handlers[handler] as Map)['statements'] is List) {
        statements = (handlers[handler] as Map)['statements'] as List<dynamic>;
      } else if (handlers is Map &&
          handlers[handler] is Map &&
          (handlers[handler] as Map)['body'] is List) {
        statements = (handlers[handler] as Map)['body'] as List<dynamic>;
      } else {
        throw HimeScriptException('未找到脚本处理函数: "$handler"');
      }
    } else if (scriptDef['statements'] is List) {
      statements = scriptDef['statements'] as List<dynamic>;
    } else if (scriptDef['body'] is List) {
      statements = scriptDef['body'] as List<dynamic>;
    } else {
      throw const HimeScriptException('脚本缺少 statements 或 body 列表');
    }

    final budget = _ExecutionBudget(maxSteps, timeout);
    final working = Map<String, dynamic>.from(state);
    if (args != null && args.isNotEmpty) {
      working['args'] = Map<String, dynamic>.from(args);
    }

    await _execStatements(
      registry,
      pluginId,
      statements,
      working,
      budget,
      onNavigate: onNavigate,
      recentEventsProvider: recentEventsProvider,
    );

    if (args != null && args.isNotEmpty) {
      working.remove('args');
    }
    return working;
  }

  Future<bool> _execStatements(
    HimeRegistry registry,
    String pluginId,
    List<dynamic> statements,
    Map<String, dynamic> state,
    _ExecutionBudget budget, {
    Future<void> Function(String route)? onNavigate,
    List<Map<String, dynamic>> Function()? recentEventsProvider,
  }) async {
    for (final raw in statements) {
      budget.tick();
      if (raw is! Map) {
        throw const HimeScriptException('脚本语句必须是 JSON 对象');
      }
      final stmt = Map<String, dynamic>.from(raw);
      final type = (stmt['type'] ?? stmt['action'] ?? '').toString().trim();
      switch (type) {
        case 'set':
          final key = stmt['key']?.toString() ?? '';
          if (key.isEmpty) {
            throw const HimeScriptException('set 语句缺少 key');
          }
          if (stmt.containsKey('expr')) {
            state[key] = _evaluateExpressionWithBudget(
              stmt['expr'].toString(),
              state,
              budget,
            );
          } else {
            state[key] = stmt['value'];
          }
          break;

        case 'compute':
          final key = stmt['key']?.toString() ?? '';
          final expr = stmt['expr']?.toString() ?? '';
          if (key.isEmpty) {
            throw const HimeScriptException('compute 语句缺少 key');
          }
          state[key] = _evaluateExpressionWithBudget(expr, state, budget);
          break;

        case 'if':
          final cond = stmt['when'] ?? stmt['expr'] ?? 'false';
          final truthy = _toBool(
            _evaluateExpressionWithBudget(cond.toString(), state, budget),
          );
          final branch = truthy ? stmt['then'] : stmt['else'];
          if (branch is List) {
            final shouldReturn = await _execStatements(
              registry,
              pluginId,
              branch,
              state,
              budget,
              onNavigate: onNavigate,
              recentEventsProvider: recentEventsProvider,
            );
            if (shouldReturn) return true;
          }
          break;

        case 'while':
          final cond = stmt['when'] ?? stmt['expr'] ?? 'false';
          final body = stmt['body'];
          if (body is! List) {
            throw const HimeScriptException('while 语句缺少 body 列表');
          }
          while (_toBool(
            _evaluateExpressionWithBudget(cond.toString(), state, budget),
          )) {
            budget.tick();
            final shouldReturn = await _execStatements(
              registry,
              pluginId,
              body,
              state,
              budget,
              onNavigate: onNavigate,
              recentEventsProvider: recentEventsProvider,
            );
            if (shouldReturn) return true;
          }
          break;

        case 'list.append':
          final key = stmt['key']?.toString() ?? '';
          if (key.isEmpty) {
            throw const HimeScriptException('list.append 缺少 key');
          }
          final current = state[key];
          final list = current is List ? List<dynamic>.from(current) : <dynamic>[];
          dynamic item;
          if (stmt.containsKey('expr')) {
            item = _evaluateExpressionWithBudget(
              stmt['expr'].toString(),
              state,
              budget,
            );
          } else if (stmt['value'] is String) {
            item = _interpolateWithBudget(stmt['value'] as String, state, budget);
          } else {
            item = stmt['value'];
          }
          list.add(item);
          final maxItems = stmt['maxItems'];
          if (maxItems is num && maxItems > 0 && list.length > maxItems.toInt()) {
            list.removeRange(0, list.length - maxItems.toInt());
          }
          state[key] = list;
          break;

        case 'list.clear':
          final key = stmt['key']?.toString() ?? '';
          if (key.isNotEmpty) {
            state[key] = <dynamic>[];
          }
          break;

        case 'storage.save':
          final keys = stmt['keys'];
          final payload = <String, dynamic>{};
          if (keys is List) {
            for (final k in keys) {
              final ks = k.toString();
              if (state.containsKey(ks)) payload[ks] = state[ks];
            }
          } else {
            payload.addAll(state);
            payload.remove('args');
          }
          await invokeRpc(
            registry,
            pluginId,
            'storage.set',
            <String, dynamic>{'values': payload},
            onNavigate: onNavigate,
            recentEventsProvider: recentEventsProvider,
          );
          break;

        case 'storage.load':
          final data = await invokeRpc(
            registry,
            pluginId,
            'storage.get',
            const <String, dynamic>{},
            onNavigate: onNavigate,
            recentEventsProvider: recentEventsProvider,
          );
          if (data is Map) {
            final keys = stmt['keys'];
            if (keys is List) {
              for (final k in keys) {
                final ks = k.toString();
                if (data.containsKey(ks)) state[ks] = data[ks];
              }
            } else {
              for (final entry in data.entries) {
                state[entry.key.toString()] = entry.value;
              }
            }
          }
          break;

        case 'storage.clear':
          await invokeRpc(
            registry,
            pluginId,
            'storage.clear',
            const <String, dynamic>{},
            onNavigate: onNavigate,
            recentEventsProvider: recentEventsProvider,
          );
          break;

        case 'rpc':
          final method = stmt['method']?.toString() ?? '';
          final rawParams = stmt['params'];
          final params = <String, dynamic>{};
          if (rawParams is Map) {
            for (final entry in rawParams.entries) {
              final v = entry.value;
              params[entry.key.toString()] =
                  v is String ? _interpolateWithBudget(v, state, budget) : v;
            }
          }
          final result = await invokeRpc(
            registry,
            pluginId,
            method,
            params,
            onNavigate: onNavigate,
            recentEventsProvider: recentEventsProvider,
          );
          final targetKey = stmt['resultKey']?.toString();
          if (targetKey != null && targetKey.isNotEmpty) {
            state[targetKey] = result;
          }
          break;

        case 'log':
          final rawMsg = stmt['message']?.toString() ?? '';
          final msg = _interpolateWithBudget(rawMsg, state, budget);
          final level = stmt['level']?.toString() ?? 'info';
          log(pluginId, msg, level: level);
          break;

        case 'return':
          if (stmt.containsKey('expr')) {
            state['__return'] = _evaluateExpressionWithBudget(
              stmt['expr'].toString(),
              state,
              budget,
            );
          } else if (stmt.containsKey('value')) {
            state['__return'] = stmt['value'];
          }
          return true;

        default:
          throw HimeScriptException('不支持的脚本语句类型: "$type"');
      }
    }
    return false;
  }

  void _requirePerm(
    HimeRegistry registry,
    String pluginId,
    String permission,
    String operation,
  ) {
    if (!registry.hasPermission(pluginId, permission)) {
      throw HimePermissionDeniedException(
        permission: permission,
        pluginId: pluginId,
        message: '操作 "$operation" 需要权限 "$permission"',
      );
    }
  }
}

class _ExecutionBudget {
  _ExecutionBudget(this.maxSteps, Duration timeout)
      : _deadline = DateTime.now().add(timeout);

  final int maxSteps;
  final DateTime _deadline;
  int _steps = 0;

  void tick() {
    _steps++;
    if (_steps > maxSteps) {
      throw HimeStepLimitException('超过最大执行步数上限 ($maxSteps)');
    }
    if (DateTime.now().isAfter(_deadline)) {
      throw const HimeScriptTimeoutException('脚本执行超时');
    }
  }
}

enum _TokType {
  number,
  string,
  ident,
  boolLit,
  nullLit,
  op,
  lparen,
  rparen,
  comma,
  question,
  colon,
  eof,
}

class _Token {
  const _Token(this.type, this.text, [this.value]);

  final _TokType type;
  final String text;
  final dynamic value;
}

List<_Token> _tokenize(String input, _ExecutionBudget budget) {
  final tokens = <_Token>[];
  var i = 0;
  while (i < input.length) {
    budget.tick();
    final ch = input[i];
    if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') {
      i++;
      continue;
    }
    if (ch == '(') {
      tokens.add(const _Token(_TokType.lparen, '('));
      i++;
      continue;
    }
    if (ch == ')') {
      tokens.add(const _Token(_TokType.rparen, ')'));
      i++;
      continue;
    }
    if (ch == ',') {
      tokens.add(const _Token(_TokType.comma, ','));
      i++;
      continue;
    }
    if (ch == '?') {
      tokens.add(const _Token(_TokType.question, '?'));
      i++;
      continue;
    }
    if (ch == ':') {
      tokens.add(const _Token(_TokType.colon, ':'));
      i++;
      continue;
    }
    if (i + 1 < input.length) {
      final two = input.substring(i, i + 2);
      if (const {'==', '!=', '<=', '>=', '&&', '||'}.contains(two)) {
        tokens.add(_Token(_TokType.op, two));
        i += 2;
        continue;
      }
    }
    if ('+-*/%<>!'.contains(ch)) {
      tokens.add(_Token(_TokType.op, ch));
      i++;
      continue;
    }
    if (ch == '"' || ch == "'") {
      final quote = ch;
      i++;
      final sb = StringBuffer();
      var closed = false;
      while (i < input.length) {
        final c = input[i++];
        if (c == r'\' && i < input.length) {
          final esc = input[i++];
          switch (esc) {
            case 'n':
              sb.write('\n');
            case 'r':
              sb.write('\r');
            case 't':
              sb.write('\t');
            default:
              sb.write(esc);
          }
        } else if (c == quote) {
          closed = true;
          break;
        } else {
          sb.write(c);
        }
      }
      if (!closed) {
        throw const HimeScriptException('字符串字面量未闭合');
      }
      final str = sb.toString();
      tokens.add(_Token(_TokType.string, str, str));
      continue;
    }
    final code = ch.codeUnitAt(0);
    if (code >= 48 && code <= 57) {
      final start = i;
      var hasDot = false;
      while (i < input.length) {
        final cc = input.codeUnitAt(i);
        if (cc >= 48 && cc <= 57) {
          i++;
        } else if (cc == 46 && !hasDot) {
          hasDot = true;
          i++;
        } else {
          break;
        }
      }
      final text = input.substring(start, i);
      final parsed = hasDot ? double.parse(text) : int.parse(text);
      tokens.add(_Token(_TokType.number, text, parsed));
      continue;
    }
    if (_isIdentStart(code)) {
      final start = i;
      while (i < input.length && _isIdentPart(input.codeUnitAt(i))) {
        i++;
      }
      final text = input.substring(start, i);
      if (text == 'true') {
        tokens.add(const _Token(_TokType.boolLit, 'true', true));
      } else if (text == 'false') {
        tokens.add(const _Token(_TokType.boolLit, 'false', false));
      } else if (text == 'null') {
        tokens.add(const _Token(_TokType.nullLit, 'null', null));
      } else {
        tokens.add(_Token(_TokType.ident, text));
      }
      continue;
    }
    throw HimeScriptException('表达式包含非法字符: "$ch"');
  }
  tokens.add(const _Token(_TokType.eof, ''));
  return tokens;
}

bool _isIdentStart(int c) =>
    (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95;

bool _isIdentPart(int c) =>
    _isIdentStart(c) || (c >= 48 && c <= 57) || c == 46;

bool _toBool(dynamic value) {
  if (value == null) return false;
  if (value is bool) return value;
  if (value is num) return value != 0 && !value.isNaN;
  if (value is String) return value.isNotEmpty;
  if (value is Iterable) return value.isNotEmpty;
  if (value is Map) return value.isNotEmpty;
  return true;
}

num _toNum(dynamic value) {
  if (value is num) return value;
  if (value is bool) return value ? 1 : 0;
  if (value is String) return num.tryParse(value.trim()) ?? 0;
  return 0;
}

class _ExprParser {
  _ExprParser(this.tokens, this.state, this.budget);

  final List<_Token> tokens;
  final Map<String, dynamic> state;
  final _ExecutionBudget budget;
  int _pos = 0;

  _Token get current => tokens[_pos];
  bool get isAtEnd => current.type == _TokType.eof;

  _Token _advance() => tokens[_pos++];

  bool _matchOp(String op) {
    if (current.type == _TokType.op && current.text == op) {
      _advance();
      return true;
    }
    return false;
  }

  dynamic parseExpression() {
    budget.tick();
    final cond = _parseOr();
    if (current.type == _TokType.question) {
      _advance();
      final whenTrue = parseExpression();
      if (current.type != _TokType.colon) {
        throw const HimeScriptException('三元表达式缺少 ":"');
      }
      _advance();
      final whenFalse = parseExpression();
      return _toBool(cond) ? whenTrue : whenFalse;
    }
    return cond;
  }

  dynamic _parseOr() {
    var left = _parseAnd();
    while (_matchOp('||')) {
      budget.tick();
      final right = _parseAnd();
      left = _toBool(left) || _toBool(right);
    }
    return left;
  }

  dynamic _parseAnd() {
    var left = _parseEquality();
    while (_matchOp('&&')) {
      budget.tick();
      final right = _parseEquality();
      left = _toBool(left) && _toBool(right);
    }
    return left;
  }

  dynamic _parseEquality() {
    var left = _parseComparison();
    while (true) {
      if (_matchOp('==')) {
        budget.tick();
        left = left == _parseComparison();
      } else if (_matchOp('!=')) {
        budget.tick();
        left = left != _parseComparison();
      } else {
        break;
      }
    }
    return left;
  }

  dynamic _parseComparison() {
    var left = _parseAdditive();
    while (true) {
      if (_matchOp('<')) {
        budget.tick();
        left = _toNum(left) < _toNum(_parseAdditive());
      } else if (_matchOp('<=')) {
        budget.tick();
        left = _toNum(left) <= _toNum(_parseAdditive());
      } else if (_matchOp('>')) {
        budget.tick();
        left = _toNum(left) > _toNum(_parseAdditive());
      } else if (_matchOp('>=')) {
        budget.tick();
        left = _toNum(left) >= _toNum(_parseAdditive());
      } else {
        break;
      }
    }
    return left;
  }

  dynamic _parseAdditive() {
    var left = _parseMultiplicative();
    while (true) {
      if (_matchOp('+')) {
        budget.tick();
        final right = _parseMultiplicative();
        if (left is String || right is String) {
          left = '${left ?? ''}${right ?? ''}';
        } else {
          left = _toNum(left) + _toNum(right);
        }
      } else if (_matchOp('-')) {
        budget.tick();
        left = _toNum(left) - _toNum(_parseMultiplicative());
      } else {
        break;
      }
    }
    return left;
  }

  dynamic _parseMultiplicative() {
    var left = _parseUnary();
    while (true) {
      if (_matchOp('*')) {
        budget.tick();
        left = _toNum(left) * _toNum(_parseUnary());
      } else if (_matchOp('/')) {
        budget.tick();
        final denom = _toNum(_parseUnary());
        left = denom == 0 ? 0 : _toNum(left) / denom;
      } else if (_matchOp('%')) {
        budget.tick();
        final denom = _toNum(_parseUnary());
        left = denom == 0 ? 0 : _toNum(left) % denom;
      } else {
        break;
      }
    }
    return left;
  }

  dynamic _parseUnary() {
    budget.tick();
    if (_matchOp('!')) return !_toBool(_parseUnary());
    if (_matchOp('-')) return -_toNum(_parseUnary());
    if (_matchOp('+')) return _toNum(_parseUnary());
    return _parsePrimary();
  }

  dynamic _parsePrimary() {
    budget.tick();
    final tok = current;
    switch (tok.type) {
      case _TokType.number:
      case _TokType.string:
      case _TokType.boolLit:
      case _TokType.nullLit:
        _advance();
        return tok.value;

      case _TokType.lparen:
        _advance();
        final value = parseExpression();
        if (current.type != _TokType.rparen) {
          throw const HimeScriptException('表达式缺少 ")"');
        }
        _advance();
        return value;

      case _TokType.ident:
        _advance();
        if (current.type == _TokType.lparen) {
          _advance();
          final args = <dynamic>[];
          if (current.type != _TokType.rparen) {
            args.add(parseExpression());
            while (current.type == _TokType.comma) {
              _advance();
              args.add(parseExpression());
            }
          }
          if (current.type != _TokType.rparen) {
            throw HimeScriptException('函数调用 "${tok.text}" 缺少 ")"');
          }
          _advance();
          return _callBuiltin(tok.text, args);
        }
        return _resolveDotted(state, tok.text);

      default:
        throw HimeScriptException('意外的表达式标记: "${tok.text}"');
    }
  }

  dynamic _resolveDotted(Map<String, dynamic> root, String path) {
    final parts = path.split('.');
    dynamic value = root;
    for (final part in parts) {
      if (part == '__proto__' || part == 'prototype' || part == 'constructor') {
        return null;
      }
      if (value is Map) {
        value = value[part];
      } else {
        return null;
      }
    }
    return value;
  }

  dynamic _callBuiltin(String name, List<dynamic> args) {
    switch (name) {
      case 'formatDuration':
        return formatHimeDuration(args.isEmpty ? 0 : _toNum(args[0]));
      case 'floor':
        return (args.isEmpty ? 0 : _toNum(args[0])).floor();
      case 'ceil':
        return (args.isEmpty ? 0 : _toNum(args[0])).ceil();
      case 'round':
        return (args.isEmpty ? 0 : _toNum(args[0])).round();
      case 'abs':
        return (args.isEmpty ? 0 : _toNum(args[0])).abs();
      case 'min':
        if (args.isEmpty) return 0;
        var m = _toNum(args[0]);
        for (var i = 1; i < args.length; i++) {
          final v = _toNum(args[i]);
          if (v < m) m = v;
        }
        return m;
      case 'max':
        if (args.isEmpty) return 0;
        var m = _toNum(args[0]);
        for (var i = 1; i < args.length; i++) {
          final v = _toNum(args[i]);
          if (v > m) m = v;
        }
        return m;
      case 'len':
        if (args.isEmpty || args[0] == null) return 0;
        final v = args[0];
        if (v is String) return v.length;
        if (v is Iterable) return v.length;
        if (v is Map) return v.length;
        return 0;
      case 'coalesce':
        for (final arg in args) {
          if (arg != null && arg.toString().isNotEmpty) return arg;
        }
        return '';
      case 'toString':
        return args.isEmpty || args[0] == null ? '' : args[0].toString();
      case 'toNumber':
        return args.isEmpty ? 0 : _toNum(args[0]);
      default:
        throw HimeScriptException('不支持的内置函数: "$name"');
    }
  }
}
