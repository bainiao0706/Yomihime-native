import 'dart:async';
import 'dart:isolate';
import 'package:flutter/services.dart';
import 'package:pica_comic/foundation/js_engine.dart';
import 'package:pica_comic/foundation/log.dart';

class JSPool {
  static const int _maxInstances = 4;
  final List<IsolateJsEngine> _instances = [];
  Future<void>? _initTask;

  static final JSPool _singleton = JSPool._internal();
  factory JSPool() {
    return _singleton;
  }
  JSPool._internal();

  Future<void> init() async {
    if (_instances.isNotEmpty) return;
    final task = _initTask ??= _createInstances();
    try {
      await task;
    } finally {
      if (identical(_initTask, task)) {
        _initTask = null;
      }
    }
  }

  Future<void> _createInstances() async {
    var jsInitBuffer = await rootBundle.load("assets/init.js");
    var jsInit = jsInitBuffer.buffer.asUint8List();
    for (int i = 0; i < _maxInstances; i++) {
      _instances.add(IsolateJsEngine(jsInit));
    }
  }

  Future<dynamic> execute(String jsFunction, List<dynamic> args) async {
    await init();
    _instances.removeWhere((instance) => instance.isClosed);
    if (_instances.isEmpty) {
      await _createInstances();
    }
    if (_instances.isEmpty) {
      throw Exception("JSPool has no available instances.");
    }
    var selectedInstance = _instances[0];
    for (var instance in _instances) {
      if (instance.pendingTasks < selectedInstance.pendingTasks) {
        selectedInstance = instance;
      }
    }
    return selectedInstance.execute(jsFunction, args);
  }
}

class _IsolateJsEngineInitParam {
  final SendPort sendPort;

  final Uint8List jsInit;

  _IsolateJsEngineInitParam(this.sendPort, this.jsInit);
}

class IsolateJsEngine {
  Isolate? _isolate;

  SendPort? _sendPort;
  final Completer<SendPort> _sendPortCompleter = Completer<SendPort>();
  ReceivePort? _receivePort;
  ReceivePort? _exitPort;

  int _counter = 0;
  final Map<int, Completer<dynamic>> _tasks = {};

  bool _isClosed = false;
  Object? _initError;

  static const Duration _defaultTimeout = Duration(seconds: 30);

  int get pendingTasks => _tasks.length;

  bool get isClosed => _isClosed || _initError != null;

  IsolateJsEngine(Uint8List jsInit) {
    _receivePort = ReceivePort();
    _receivePort!.listen(_onMessage);
    _exitPort = ReceivePort();
    _exitPort!.listen((_) {
      if (!_isClosed) {
        _failInit(Exception("JS isolate exited unexpectedly."));
      }
    });
    unawaited(_spawn(jsInit));
  }

  Future<void> _spawn(Uint8List jsInit) async {
    try {
      final isolate = await Isolate.spawn(
        _run,
        _IsolateJsEngineInitParam(_receivePort!.sendPort, jsInit),
        onExit: _exitPort?.sendPort,
      );
      if (_isClosed) {
        isolate.kill(priority: Isolate.immediate);
        return;
      }
      _isolate = isolate;
    } catch (e, s) {
      _failInit(Exception("Failed to spawn JS isolate: $e\n$s"));
    }
  }

  void _failInit(Object error) {
    _initError ??= error;
    _isClosed = true;
    if (!_sendPortCompleter.isCompleted) {
      _sendPortCompleter.completeError(error);
    }
    for (var completer in _tasks.values) {
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }
    _tasks.clear();
    _receivePort?.close();
    _receivePort = null;
    _exitPort?.close();
    _exitPort = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
  }

  void _onMessage(dynamic message) {
    if (message is SendPort) {
      _sendPort = message;
      if (!_sendPortCompleter.isCompleted) {
        _sendPortCompleter.complete(message);
      }
    } else if (message is TaskResult) {
      final completer = _tasks.remove(message.id);
      if (completer != null && !completer.isCompleted) {
        if (message.error != null) {
          completer.completeError(message.error!);
        } else {
          completer.complete(message.result);
        }
      }
    } else if (message is Exception) {
      Log.error("IsolateJsEngine", message.toString());
      _failInit(message);
    }
  }

  static void _run(_IsolateJsEngineInitParam params) async {
    var sendPort = params.sendPort;
    final port = ReceivePort();
    sendPort.send(port.sendPort);
    final engine = JsEngine();
    try {
      JsEngine.cacheJsInit(params.jsInit);
      await engine.init();
    } catch (e, s) {
      sendPort.send(Exception("Failed to initialize JS engine: $e\n$s"));
      port.close();
      return;
    }
    try {
      await for (final message in port) {
        if (message is Task) {
          JSInvokable? jsFunc;
          try {
            final evaluated = engine.runCode(message.jsFunction);
            if (evaluated is! JSInvokable) {
              throw Exception(
                "The provided code does not evaluate to a function.",
              );
            }
            jsFunc = evaluated;
            final rawResult = jsFunc.invoke(message.args);
            final result = rawResult is Future ? await rawResult : rawResult;
            sendPort.send(TaskResult(message.id, result, null));
          } catch (e) {
            sendPort.send(TaskResult(message.id, null, e.toString()));
          } finally {
            jsFunc?.free();
          }
        }
      }
    } finally {
      engine.dispose();
    }
  }

  Future<dynamic> execute(String jsFunction, List<dynamic> args,
      {Duration timeout = _defaultTimeout}) async {
    if (_initError != null) {
      throw _initError!;
    }
    if (_isClosed) {
      throw Exception("IsolateJsEngine is closed.");
    }
    final sendPort = _sendPort ??
        await _sendPortCompleter.future.timeout(timeout, onTimeout: () {
          throw TimeoutException("Timed out waiting for JS isolate init.");
        });
    if (_initError != null) {
      throw _initError!;
    }
    if (_isClosed) {
      throw Exception("IsolateJsEngine is closed.");
    }
    final completer = Completer<dynamic>();
    final taskId = _counter++;
    _tasks[taskId] = completer;
    final task = Task(taskId, jsFunction, args);
    sendPort.send(task);
    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      _tasks.remove(taskId);
      rethrow;
    }
  }

  void close() async {
    if (!_isClosed) {
      _isClosed = true;
      if (!_sendPortCompleter.isCompleted) {
        _sendPortCompleter.completeError(
          Exception("IsolateJsEngine is closed."),
        );
      }
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (_tasks.isNotEmpty && DateTime.now().isBefore(deadline)) {
        await Future.delayed(const Duration(milliseconds: 100));
      }
      for (final c in _tasks.values) {
        if (!c.isCompleted) {
          c.completeError(Exception("IsolateJsEngine is closed."));
        }
      }
      _tasks.clear();
      _receivePort?.close();
      _receivePort = null;
      _exitPort?.close();
      _exitPort = null;
      _isolate?.kill(priority: Isolate.immediate);
      _isolate = null;
    }
  }
}

class Task {
  final int id;
  final String jsFunction;
  final List<dynamic> args;

  const Task(this.id, this.jsFunction, this.args);
}

class TaskResult {
  final int id;
  final Object? result;
  final String? error;

  const TaskResult(this.id, this.result, this.error);
}
