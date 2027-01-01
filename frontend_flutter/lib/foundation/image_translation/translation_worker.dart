import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/image_translation/hf_tokenizer.dart';
import 'package:pica_comic/foundation/image_translation/ort_ffi.dart';
import 'package:pica_comic/foundation/image_translation/translation_config.dart';
import 'package:pica_comic/foundation/image_translation/translation_types.dart';
import 'package:pica_comic/foundation/image_translation/translation_performance_config.dart';
import 'package:pica_comic/foundation/image_translation/worker_pool_selection.dart';
import 'package:pica_comic/utils/io.dart';

/// Model file paths handed to the worker with each request; the worker has no
/// access to appdata/settings singletons.
class WorkerModelPaths {
  WorkerModelPaths({
    required this.detector,
    this.jaEncoder,
    this.jaDecoder,
    this.jaVocab,
    this.recModels = const {},
    this.recDicts = const {},
    this.recHeights = const {},
    this.recLanguages = const {},
    this.engines = const [],
  });

  final String detector;
  final String? jaEncoder;
  final String? jaDecoder;
  final String? jaVocab;

  /// engine -> rec model path ('zh5', 'zh', 'en', 'ko', or `custom_` + hash).
  final Map<String, String> recModels;
  final Map<String, String> recDicts;
  final Map<String, int> recHeights;

  /// engine -> language its text is labeled with when the script alone does
  /// not decide.
  final Map<String, String> recLanguages;

  /// Engines to try, in order. For 'auto' only line engines; 'ja' is placed
  /// by text direction.
  final List<String> engines;
}

/// Why a user-supplied model was rejected after download.
enum ModelCheckFailure {
  cannotRun,
  notRecognizer,
  notDetector,
  dictionaryMismatch,
}

class ModelCheckException implements Exception {
  const ModelCheckException(this.failure,
      {this.classes = 0, this.entries = 0, this.detail});

  final ModelCheckFailure failure;
  final int classes;
  final int entries;
  final String? detail;

  @override
  String toString() => 'ModelCheckException($failure, $classes, $entries)';
}

/// Runs a PP-OCR recognition model once on a blank line and checks its output
/// against the dictionary. Off the main isolate: loading a model takes long.
Future<void> checkRecognitionModel(String model, String dict, int height) {
  return Isolate.run(() {
    var entries = File(dict).readAsLinesSync().length;
    OrtFfiSession session;
    OrtOutput output;
    try {
      session = OrtFfiSession.open(model, intraOpThreads: 1);
    } catch (e) {
      throw ModelCheckException(ModelCheckFailure.cannotRun, detail: '$e');
    }
    try {
      output = session
          .run({
            session.inputNames.first: OrtInput.float32(
              Float32List(3 * height * 160),
              [1, 3, height, 160],
            ),
          })
          .values
          .first;
    } catch (e) {
      throw ModelCheckException(ModelCheckFailure.cannotRun, detail: '$e');
    } finally {
      session.close();
    }
    if (output.shape.length != 3) {
      throw const ModelCheckException(ModelCheckFailure.notRecognizer);
    }
    // Classes are blank + dictionary, plus a space class on most models.
    var classes = output.shape.last;
    if (classes != entries + 1 && classes != entries + 2) {
      throw ModelCheckException(
        ModelCheckFailure.dictionaryMismatch,
        classes: classes,
        entries: entries,
      );
    }
  });
}

/// Runs a detection model once and checks it returns a DBNet probability map
/// the size of its input.
Future<void> checkDetectionModel(String model) {
  return Isolate.run(() {
    OrtFfiSession session;
    OrtOutput output;
    try {
      session = OrtFfiSession.open(model, intraOpThreads: 1);
    } catch (e) {
      throw ModelCheckException(ModelCheckFailure.cannotRun, detail: '$e');
    }
    try {
      output = session
          .run({
            session.inputNames.first: OrtInput.float32(
              Float32List(3 * 64 * 64),
              const [1, 3, 64, 64],
            ),
          })
          .values
          .first;
    } catch (e) {
      throw ModelCheckException(ModelCheckFailure.cannotRun, detail: '$e');
    } finally {
      session.close();
    }
    var s = output.shape;
    if (s.length != 4 || s[1] != 1 || s[2] != 64 || s[3] != 64) {
      throw const ModelCheckException(ModelCheckFailure.notDetector);
    }
  });
}

final _letter = RegExp(r'[\p{L}\p{M}]', unicode: true);

/// Whether [rune] is a letter of any script. Lets recognition and the
/// translatable-text filter accept Cyrillic, Thai, Arabic and the like, not
/// only CJK and ASCII.
bool isScriptLetter(int rune) => _letter.hasMatch(String.fromCharCode(rune));

/// Language of an OCR block from its script. Kana and Hangul decide on their
/// own; Han follows a Chinese or Japanese engine; Latin is English for the
/// built-in engines and the user's language for a custom one; any other
/// script takes the engine's language.
String detectBlockLanguage(String text, String engineLang) {
  var kana = 0, hangul = 0, han = 0, latin = 0;
  for (var r in text.runes) {
    if ((r >= 0x3040 && r <= 0x30FF) || (r >= 0x31F0 && r <= 0x31FF)) {
      kana++;
    } else if ((r >= 0xAC00 && r <= 0xD7AF) || (r >= 0x1100 && r <= 0x11FF)) {
      hangul++;
    } else if ((r >= 0x4E00 && r <= 0x9FFF) || (r >= 0x3400 && r <= 0x4DBF)) {
      han++;
    } else if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) {
      latin++;
    }
  }
  const builtIn = {'ja', 'zh', 'en', 'ko'};
  if (kana > 0) return 'ja';
  if (hangul > 0) return 'ko';
  if (han > 0) {
    if (engineLang == 'ja' || engineLang.startsWith('zh')) return engineLang;
    return 'zh';
  }
  if (latin > 0) return builtIn.contains(engineLang) ? 'en' : engineLang;
  return engineLang;
}

class _OcrPageRequest {
  _OcrPageRequest(
    this.id,
    this.pixels,
    this.width,
    this.height,
    this.sourceLang,
    this.paths,
    this.intraThreads, {
    this.useGpu = false,
    this.gpuDeviceId = 0,
    this.cancelFilePath,
  });

  final int id;
  final TransferableTypedData pixels;
  final int width;
  final int height;

  /// 'auto' enables the vertical heuristic + fallback OCR chain.
  final String sourceLang;
  final WorkerModelPaths paths;
  final int intraThreads;
  final bool useGpu;
  final int gpuDeviceId;
  final String? cancelFilePath;
}

/// Structured live progress emitted by the OCR worker isolate.
class OcrProgressEvent {
  const OcrProgressEvent({
    required this.detail,
    this.progress,
    this.currentStep = 0,
    this.totalSteps = 0,
    this.providerLabel,
  });

  final String detail;
  final double? progress;
  final int currentStep;
  final int totalSteps;
  final String? providerLabel;
}

class _WorkerProgress {
  _WorkerProgress(
    this.id,
    this.detail, {
    this.progress,
    this.currentStep = 0,
    this.totalSteps = 0,
    this.providerLabel,
  });

  final int id;
  final String detail;
  final double? progress;
  final int currentStep;
  final int totalSteps;
  final String? providerLabel;

  OcrProgressEvent toEvent() => OcrProgressEvent(
        detail: detail,
        progress: progress,
        currentStep: currentStep,
        totalSteps: totalSteps,
        providerLabel: providerLabel,
      );
}

class _ReleaseRequest {
  const _ReleaseRequest();
}

class _WorkerResponse {
  _WorkerResponse(this.id, this.result, this.error, {this.canceled = false});

  final int id;
  final Object? result;
  final String? error;
  final bool canceled;
}

class _CancelRequest {
  const _CancelRequest(this.id);

  final int id;
}

/// Resolves the OCR worker count without touching platform or settings state.
/// Kept public so the mobile memory policy can be covered by a pure unit test.
int resolveOcrPoolSize({
  required int requested,
  required int processorCount,
  required bool isMobile,
  required bool isDesktop,
  required String sourceLang,
  required bool hasJapaneseModel,
}) {
  if (isMobile &&
      (sourceLang == 'ja' || (sourceLang == 'auto' && hasJapaneseModel))) {
    return 1;
  }
  if (requested > 0) {
    return requested.clamp(1, isMobile ? 2 : 6);
  }
  var automatic = processorCount ~/ 2;
  return automatic.clamp(1, isDesktop ? 3 : 2);
}

/// Conservative page-local hint for auto OCR. Only the first two blocks with
/// unambiguous script evidence participate; a disagreement disables the hint.
/// Han-only text is deliberately not evidence, except vertical Japanese text.
class OcrPageEngineHint {
  String? _candidate;
  var _evidenceCount = 0;
  var _settled = false;

  String? get preferredEngine => _evidenceCount >= 2 ? _candidate : null;

  void observe({
    required String text,
    required String language,
    required String engine,
    required bool isVertical,
  }) {
    if (_settled) return;
    var signal = strongOcrEngineSignal(
      text: text,
      language: language,
      engine: engine,
      isVertical: isVertical,
    );
    if (signal == null) return;
    if (_candidate == null) {
      _candidate = signal;
      _evidenceCount = 1;
      return;
    }
    _settled = true;
    if (_candidate == signal) {
      _evidenceCount = 2;
    } else {
      _candidate = null;
      _evidenceCount = 0;
    }
  }
}

String? strongOcrEngineSignal({
  required String text,
  required String language,
  required String engine,
  required bool isVertical,
}) {
  if (language != engine) return null;
  var hasKana = false;
  var hasHangul = false;
  var hasHan = false;
  var hasLatin = false;
  for (var rune in text.runes) {
    if ((rune >= 0x3040 && rune <= 0x30FF) ||
        (rune >= 0x31F0 && rune <= 0x31FF)) {
      hasKana = true;
    } else if ((rune >= 0xAC00 && rune <= 0xD7AF) ||
        (rune >= 0x1100 && rune <= 0x11FF)) {
      hasHangul = true;
    } else if ((rune >= 0x4E00 && rune <= 0x9FFF) ||
        (rune >= 0x3400 && rune <= 0x4DBF)) {
      hasHan = true;
    } else if ((rune >= 0x41 && rune <= 0x5A) ||
        (rune >= 0x61 && rune <= 0x7A)) {
      hasLatin = true;
    }
  }
  if (language == 'ja' && (hasKana || (engine == 'ja' && isVertical))) {
    return engine;
  }
  if (language == 'ko' && hasHangul) return engine;
  if (language == 'en' && hasLatin && !hasHan) return engine;
  return null;
}

// ===========================================================================
// Main-isolate client
// ===========================================================================

/// Handle to the translation worker isolate. All heavy work — preprocessing,
/// ONNX inference (via the FFI binding), decoding loops — runs inside the
/// worker, so nothing here can jank the UI.
/// Pool of OCR worker isolates. All heavy work — preprocessing, ONNX inference,
/// decoding — runs inside a worker, so nothing here janks the UI. Concurrent
/// [ocrPage] calls fan out across workers instead of queuing on one, so the
/// reader's two in-flight pages and the pre-translation pipeline's overlapped
/// groups get real parallelism on multi-core devices.
class TranslationWorker {
  TranslationWorker._();

  static final instance = TranslationWorker._();

  final _workers = <_IsolateWorker>[];

  bool _isWarm = false;

  /// Whether a recognition request has already come back. Until it has, the
  /// next one also pays for loading the ONNX models into a fresh isolate —
  /// seconds on mobile — which the task list shows as its own stage rather
  /// than as a recognition step that appears to hang.
  bool get isWarm => _isWarm;

  int _poolSize(String sourceLang, WorkerModelPaths paths) {
    var n = TranslationPerformanceConfig.effective.ocrWorkers;
    // Keep only one copy of the optional manga decoder in automatic mode.
    if (n == 0 &&
        paths.jaEncoder != null &&
        paths.engines.contains('zh5') &&
        (sourceLang == 'ja' || sourceLang == 'auto')) {
      return 1;
    }
    return resolveOcrPoolSize(
      requested: n,
      processorCount: Platform.numberOfProcessors,
      isMobile: App.isMobile,
      isDesktop: App.isDesktop,
      sourceLang: sourceLang,
      hasJapaneseModel: paths.jaEncoder != null,
    );
  }

  Future<List<OcrBlock>> ocrPage(
    RgbaImage image, {
    required String sourceLang,
    required WorkerModelPaths paths,
    String? tag,
    void Function(OcrProgressEvent event)? onProgress,
    Duration timeout = const Duration(seconds: 90),
    bool? useGpu,
    int? gpuDeviceId,
  }) {
    var poolSize = _poolSize(sourceLang, paths);
    _trimIdleWorkers(poolSize);
    // Keep total ONNX intra-op threads ~= cores: dividing by the pool size
    // avoids oversubscribing the CPU (which would make more workers slower).
    var intraThreads = (Platform.numberOfProcessors ~/ poolSize).clamp(1, 4);
    var worker = _pickWorker(poolSize);
    final effectiveUseGpu = useGpu ?? TranslationConfig.useGpu;
    final effectiveGpuDeviceId = gpuDeviceId ?? TranslationConfig.gpuDeviceId;
    return worker
        .ocrPage(
      image,
      sourceLang: sourceLang,
      paths: paths,
      intraThreads: intraThreads,
      tag: tag,
      onProgress: onProgress,
      timeout: timeout,
      useGpu: effectiveUseGpu,
      gpuDeviceId: effectiveGpuDeviceId,
    )
        .then((blocks) {
      _isWarm = true;
      return blocks;
    });
  }

  /// Immediately kills any OCR worker isolate currently handling [tag].
  bool abortByTag(String tag) {
    var aborted = false;
    for (var w in _workers) {
      if (w.abortByTag(tag)) aborted = true;
    }
    if (aborted) _isWarm = false;
    return aborted;
  }

  /// Immediately kills all busy or starting OCR worker isolates.
  bool abortAll() {
    var aborted = false;
    for (var w in _workers) {
      if (w.abortAll()) aborted = true;
    }
    if (aborted) _isWarm = false;
    return aborted;
  }

  _IsolateWorker _pickWorker(int poolSize) {
    var eligibleCount = math.min(poolSize, _workers.length);
    // Prefer an idle existing worker — avoids spawning (and re-loading models
    // into) a new isolate when load is low.
    for (var w in _workers.take(eligibleCount)) {
      if (w.pendingCount == 0) return w;
    }
    // Under capacity and all busy: add a worker for more parallelism.
    if (eligibleCount < poolSize) {
      var worker = _IsolateWorker();
      _workers.insert(eligibleCount, worker);
      return worker;
    }
    // At capacity: dispatch to the least-busy worker.
    var idx = pickLeastBusyIndex([
      for (var w in _workers.take(poolSize)) w.pendingCount,
    ]);
    return _workers[idx];
  }

  void _trimIdleWorkers(int poolSize) {
    for (var i = _workers.length - 1; i >= poolSize; i--) {
      if (_workers[i].pendingCount != 0) continue;
      _workers.removeAt(i).dispose();
    }
  }

  /// Frees model memory in every worker (sessions re-create lazily).
  void release() {
    for (var w in _workers) {
      w.release();
    }
    // Sessions re-create lazily, so the next request pays the load again.
    _isWarm = false;
  }

  /// Kills all worker isolates; they restart lazily on the next request.
  void dispose() {
    for (var w in _workers) {
      w.dispose();
    }
    _workers.clear();
  }
}

/// A single OCR worker isolate. Owns its ONNX sessions (lazily loaded on first
/// request, so an unused worker costs no model memory).
class _IsolateWorker {
  Isolate? _isolate;
  SendPort? _sendPort;
  Completer<void>? _starting;
  ReceivePort? _receivePort;
  final _pending = <int, Completer<Object?>>{};
  final _requestTags = <int, String>{};
  final _cancelFiles = <int, String>{};
  final _touchedCancelIds = <int>{};
  final _progressCallbacks = <int, void Function(OcrProgressEvent)>{};
  int _nextId = 0;

  int _inFlight = 0;
  int get pendingCount => _inFlight;

  Future<void> _ensureStarted() {
    if (_sendPort != null) return Future.value();
    if (_starting != null) return _starting!.future;
    final ready = _starting = Completer<void>();
    final port = _receivePort = ReceivePort();
    port.listen((message) {
      if (_receivePort != port) return;
      if (message is SendPort) {
        _sendPort = message;
        _starting = null;
        ready.complete();
      } else if (message is _WorkerProgress) {
        _progressCallbacks[message.id]?.call(message.toEvent());
      } else if (message is _WorkerResponse) {
        final pending = _pending.remove(message.id);
        if (pending == null || pending.isCompleted) return;
        if (message.canceled) {
          pending.completeError(const PipelineCanceled());
        } else if (message.error != null) {
          pending.completeError(Exception(message.error));
        } else {
          pending.complete(message.result);
        }
      } else {
        _fail(StateError('OCR 工作进程退出：${message ?? "无响应"}'));
      }
    });
    unawaited(Isolate.spawn(
      _workerMain,
      port.sendPort,
      onExit: port.sendPort,
      onError: port.sendPort,
      debugName: 'imageTranslationWorker',
    ).then<void>((worker) {
      if (_receivePort == port) {
        _isolate = worker;
      } else {
        worker.kill();
      }
    }, onError: (Object e) {
      if (_receivePort == port) _fail(e);
    }));
    return ready.future;
  }

  String _createCancelFilePath(int id) {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    return '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'yomihime_ocr_cancel_${pid}_${hashCode}_${id}_$stamp.flag';
  }

  void _touchCancelFile(int id, String path) {
    _touchedCancelIds.add(id);
    try {
      File(path).writeAsBytesSync(const [1], flush: true);
    } catch (_) {}
  }

  void _cleanupCancelFile(String? path, {bool delayed = false}) {
    if (path == null) return;
    void remove() {
      try {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }

    if (delayed) {
      // Leave the flag file on disk long enough for the worker isolate to
      // observe it; the worker deletes it in its own finally block, and this
      // timer guarantees cleanup if the isolate is forcefully killed.
      Timer(const Duration(seconds: 10), remove);
    } else {
      remove();
    }
  }

  Future<T> _request<T>(
    Object Function(int id, String cancelFilePath) build, {
    String? tag,
    void Function(OcrProgressEvent event)? onProgress,
    Duration? timeout,
  }) async {
    _inFlight++;
    final id = _nextId++;
    final cancelPath = _createCancelFilePath(id);
    if (tag != null) _requestTags[id] = tag;
    _cancelFiles[id] = cancelPath;
    if (onProgress != null) _progressCallbacks[id] = onProgress;
    try {
      await _ensureStarted();
      final sendPort = _sendPort;
      if (sendPort == null) {
        throw const PipelineCanceled();
      }
      final completer = Completer<Object?>();
      _pending[id] = completer;
      sendPort.send(build(id, cancelPath));
      final future = timeout == null
          ? completer.future
          : completer.future.timeout(
              timeout,
              onTimeout: () {
                final err = TimeoutException(
                  '文字识别超时（${timeout.inSeconds} 秒），已重置识别进程',
                );
                _touchCancelFile(id, cancelPath);
                _sendPort?.send(_CancelRequest(id));
                _gracefulReset(
                  canceledIds: const {},
                  otherError: err,
                  grace: const Duration(milliseconds: 1500),
                );
                throw err;
              },
            );
      return await future as T;
    } finally {
      _pending.remove(id);
      _requestTags.remove(id);
      _progressCallbacks.remove(id);
      final wasTouched = _touchedCancelIds.remove(id);
      _cleanupCancelFile(_cancelFiles.remove(id), delayed: wasTouched);
      _inFlight--;
    }
  }

  Future<List<OcrBlock>> ocrPage(
    RgbaImage image, {
    required String sourceLang,
    required WorkerModelPaths paths,
    required int intraThreads,
    String? tag,
    void Function(OcrProgressEvent event)? onProgress,
    Duration? timeout,
    bool useGpu = false,
    int gpuDeviceId = 0,
  }) {
    return _request<List<OcrBlock>>(
      (id, cancelFilePath) => _OcrPageRequest(
        id,
        TransferableTypedData.fromList([image.pixels]),
        image.width,
        image.height,
        sourceLang,
        paths,
        intraThreads,
        useGpu: useGpu,
        gpuDeviceId: gpuDeviceId,
        cancelFilePath: cancelFilePath,
      ),
      tag: tag,
      onProgress: onProgress,
      timeout: timeout,
    );
  }

  bool abortByTag(String tag) {
    final matchingIds = <int>[
      for (final entry in _requestTags.entries)
        if (entry.value == tag) entry.key,
    ];
    if (matchingIds.isEmpty) return false;
    for (final id in matchingIds) {
      final path = _cancelFiles[id];
      if (path != null) _touchCancelFile(id, path);
      _sendPort?.send(_CancelRequest(id));
      final completer = _pending.remove(id);
      if (completer != null && !completer.isCompleted) {
        completer.completeError(const PipelineCanceled());
      }
      _requestTags.remove(id);
      _progressCallbacks.remove(id);
    }
    return true;
  }

  bool abortAll() {
    if (_inFlight <= 0 && _pending.isEmpty && _starting == null) {
      return false;
    }
    final allIds = _pending.keys.toSet();
    for (final id in allIds) {
      final path = _cancelFiles[id];
      if (path != null) _touchCancelFile(id, path);
      _sendPort?.send(_CancelRequest(id));
    }
    _gracefulReset(
      canceledIds: allIds,
      otherError: const PipelineCanceled(),
      grace: const Duration(milliseconds: 1200),
    );
    return true;
  }

  void release() {
    _sendPort?.send(const _ReleaseRequest());
  }

  void dispose() {
    // Let the isolate close native sessions after the current inference.
    for (final entry in _cancelFiles.entries) {
      _touchCancelFile(entry.key, entry.value);
    }
    _gracefulReset(
      canceledIds: const {},
      otherError: StateError('OCR 工作进程已关闭'),
      grace: const Duration(milliseconds: 1200),
    );
  }

  /// Sends a graceful shutdown message so `_WorkerState.release()` can free
  /// ONNX/DirectML resources cleanly, falling back to `Isolate.kill` after
  /// [grace] if the isolate is stuck inside a blocking native call.
  void _gracefulReset({
    required Set<int> canceledIds,
    required Object otherError,
    required Duration grace,
  }) {
    final isolate = _isolate;
    final sendPort = _sendPort;
    final receivePort = _receivePort;
    final starting = _starting;

    _isolate = null;
    _sendPort = null;
    _receivePort = null;
    _starting = null;

    if (starting != null && !starting.isCompleted) {
      starting.completeError(otherError);
    }

    final entries = _pending.entries.toList();
    _pending.clear();
    _requestTags.clear();
    _progressCallbacks.clear();
    for (final entry in entries) {
      if (!entry.value.isCompleted) {
        entry.value.completeError(
          canceledIds.contains(entry.key)
              ? const PipelineCanceled()
              : otherError,
        );
      }
    }

    receivePort?.close();
    if (sendPort != null) {
      try {
        sendPort.send(null);
      } catch (_) {}
      if (isolate != null) {
        Timer(grace, () {
          try {
            isolate.kill(priority: Isolate.immediate);
          } catch (_) {}
        });
      }
    } else if (isolate != null) {
      try {
        isolate.kill(priority: Isolate.immediate);
      } catch (_) {}
    }
  }

  void _fail(Object error, {bool kill = true}) {
    if (kill) _isolate?.kill(priority: Isolate.immediate);
    final starting = _starting;
    _starting = null;
    if (starting != null && !starting.isCompleted) {
      starting.completeError(error);
    }
    _isolate = null;
    _sendPort = null;
    _receivePort?.close();
    _receivePort = null;
    final pendingList = _pending.values.toList();
    _pending.clear();
    _requestTags.clear();
    _progressCallbacks.clear();
    for (var pending in pendingList) {
      if (!pending.isCompleted) {
        pending.completeError(error);
      }
    }
  }
}

// ===========================================================================
// Worker isolate
// ===========================================================================

void _workerMain(SendPort mainPort) {
  var port = ReceivePort();
  mainPort.send(port.sendPort);
  var state = _WorkerState();
  final canceledIds = <int>{};
  port.listen((message) {
    if (message is _CancelRequest) {
      canceledIds.add(message.id);
    } else if (message is _OcrPageRequest) {
      if (canceledIds.remove(message.id)) {
        mainPort.send(_WorkerResponse(message.id, null, null, canceled: true));
        return;
      }
      try {
        var blocks = state.ocrPage(
          message,
          isCanceled: () {
            if (canceledIds.contains(message.id)) return true;
            final path = message.cancelFilePath;
            return path != null && File(path).existsSync();
          },
          report: (event) => mainPort.send(
            _WorkerProgress(
              message.id,
              event.detail,
              progress: event.progress,
              currentStep: event.currentStep,
              totalSteps: event.totalSteps,
              providerLabel: event.providerLabel,
            ),
          ),
        );
        mainPort.send(_WorkerResponse(message.id, blocks, null));
      } on PipelineCanceled {
        mainPort.send(_WorkerResponse(message.id, null, null, canceled: true));
      } catch (e, s) {
        mainPort.send(_WorkerResponse(message.id, null, '$e\n$s'));
      } finally {
        canceledIds.remove(message.id);
        final cancelPath = message.cancelFilePath;
        if (cancelPath != null) {
          try {
            final f = File(cancelPath);
            if (f.existsSync()) f.deleteSync();
          } catch (_) {}
        }
        state.scheduleReviewRelease(message.paths);
      }
    } else if (message == null) {
      state.release();
      port.close();
    } else if (message is _ReleaseRequest) {
      state.release();
    }
  });
}

class _WorkerState {
  final _sessions = <String, OrtFfiSession>{};
  final _charsets = <String, List<String>>{};
  WordPieceVocab? _jaVocab;
  int _intraThreads = 2;
  bool _useGpu = false;
  int _gpuDeviceId = 0;

  String get _activeProviderLabel =>
      _sessions.values.any((s) => s.isGpu) ? 'DirectML GPU' : 'CPU';

  OrtFfiSession _session(String path) {
    return _sessions.putIfAbsent(
      path,
      () => OrtFfiSession.open(
        path,
        intraOpThreads: _intraThreads,
        useGpu: _useGpu,
        gpuDeviceId: _gpuDeviceId,
      ),
    );
  }

  Timer? _reviewIdle;
  bool _usedManga = false;

  // Keep the small detector and line reader warm between chapters.
  void scheduleReviewRelease(WorkerModelPaths paths) {
    if (!_usedManga || !paths.engines.contains('zh5')) return;
    _reviewIdle?.cancel();
    _reviewIdle = Timer(const Duration(seconds: 45), () {
      _sessions.remove(paths.jaDecoder)?.close();
      _sessions.remove(paths.jaEncoder)?.close();
      _jaVocab = null;
    });
  }

  void release() {
    _reviewIdle?.cancel();
    for (var session in _sessions.values) {
      session.close();
    }
    _sessions.clear();
    _charsets.clear();
    _jaVocab = null;
  }

  // -------------------------------------------------------------------------
  // OCR page
  // -------------------------------------------------------------------------

  List<OcrBlock> ocrPage(
    _OcrPageRequest req, {
    bool Function()? isCanceled,
    void Function(OcrProgressEvent event)? report,
  }) {
    if (isCanceled?.call() ?? false) throw const PipelineCanceled();
    _usedManga = false;
    if (req.paths.engines.isEmpty &&
        !(req.sourceLang == 'auto' && req.paths.jaEncoder != null)) {
      throw StateError('缺少 OCR 模型：${req.sourceLang}');
    }
    if (req.useGpu != _useGpu || req.gpuDeviceId != _gpuDeviceId) {
      release();
      _useGpu = req.useGpu;
      _gpuDeviceId = req.gpuDeviceId;
    }
    final pageWatch = Stopwatch()..start();
    const pageBudget = Duration(seconds: 50);
    _intraThreads = req.intraThreads;
    var image = RgbaImage(
      req.width,
      req.height,
      req.pixels.materialize().asUint8List(),
    );
    if (!_sessions.containsKey(req.paths.detector)) {
      report?.call(
        const OcrProgressEvent(detail: '加载检测模型…', progress: 0.05),
      );
    }
    report?.call(
      OcrProgressEvent(
        detail: '检测文本框…',
        progress: 0.12,
        providerLabel: _sessions.isEmpty ? null : _activeProviderLabel,
      ),
    );
    var boxes = _detectBoxes(image, req.paths, isCanceled: isCanceled);
    if (isCanceled?.call() ?? false) throw const PipelineCanceled();
    if (boxes.isEmpty) return const [];
    var clusters = clusterOcrBoxes(boxes, image.width, image.height);
    clusters.sort((a, b) => _boundsOf(a).top.compareTo(_boundsOf(b).top));
    // Long strips can contain several pages of speech.
    final maxBlocks = (32 * (image.height / 1600).ceil()).clamp(48, 160);
    _lineRetries = 0;
    if (clusters.length > maxBlocks) {
      clusters = clusters.sublist(0, maxBlocks);
    }

    final willUseJa = !req.paths.engines.contains("zh5") &&
        req.paths.jaEncoder != null &&
        (req.sourceLang == 'ja' || req.sourceLang == 'auto');
    if (willUseJa && !_sessions.containsKey(req.paths.jaEncoder)) {
      report?.call(
        OcrProgressEvent(
          detail: '加载日文 OCR 模型…',
          progress: 0.18,
          providerLabel: _activeProviderLabel,
        ),
      );
    }

    var blocks = <OcrBlock>[];
    var pageHint = OcrPageEngineHint();
    for (var i = 0; i < clusters.length; i++) {
      if (isCanceled?.call() ?? false) throw const PipelineCanceled();
      if (i > 0 && pageWatch.elapsed >= pageBudget) {
        break;
      }
      report?.call(
        OcrProgressEvent(
          detail: '识别文本框 ${i + 1}/${clusters.length}',
          progress: 0.20 + 0.40 * (i / clusters.length),
          currentStep: i + 1,
          totalSteps: clusters.length,
          providerLabel: _activeProviderLabel,
        ),
      );
      var cluster = clusters[i];
      var detectedBounds = _boundsOf(cluster);
      if ((req.sourceLang == 'ja' || req.sourceLang == 'auto') &&
          isTinyRuledBlock(image, detectedBounds, cluster)) {
        continue;
      }
      var eraseBounds = detectedBounds.inflated(
        2,
        2,
        image.width,
        image.height,
      );
      // DBNet already expands each component in post-processing. Keep the
      // individual line boxes tight; the inpainter adds its own tiny glyph
      // guard and must not reach into artwork between lines.
      var eraseLines = [
        for (var line in cluster)
          line.inflated(0, 0, image.width, image.height),
      ];
      var bounds = detectedBounds.inflated(4, 4, image.width, image.height);
      if (bounds.width < 8 || bounds.height < 8) continue;
      var colors = _sampleColors(image, bounds);
      var recognized = _recognizeBlock(
        image,
        cluster,
        bounds,
        req,
        preferredEngine: pageHint.preferredEngine,
      );
      var text = recognized.text;
      var lang = recognized.language;
      text = text.trim();
      if (text.isEmpty) continue;
      if (req.sourceLang == 'auto') {
        pageHint.observe(
          text: text,
          language: lang,
          engine: recognized.engine,
          isVertical: bounds.height > bounds.width * 1.3,
        );
      }
      // Median line height across the cluster's line boxes ≈ the original
      // glyph height, so the renderer can size the translation to match the
      // source text instead of stretching it to fill the (often much taller)
      // detected block box — a short line in a tall box otherwise ballooned.
      var lineHeight = _medianLineHeight(cluster);
      blocks.add(
        OcrBlock(
          rect: bounds,
          eraseRect: eraseBounds,
          eraseRects: eraseLines,
          text: text,
          language: lang,
          backgroundColor: colors.$1,
          textColor: colors.$2,
          lineHeight: lineHeight,
        ),
      );
    }
    if (_usedManga &&
        _sessions.containsKey(req.paths.jaDecoder) &&
        req.paths.engines.contains('zh5')) {
      final encoder = _sessions[req.paths.jaEncoder];
      final decoder = _sessions[req.paths.jaDecoder];
      report?.call(OcrProgressEvent(
          detail: '日文复核完成',
          progress: 0.60,
          providerLabel:
              '${encoder?.executionProvider} / ${decoder?.executionProvider}'));
    }
    return orderDialogue(blocks, req.sourceLang, page: image);
  }

  /// Median thickness of a cluster's line boxes — an estimate of the original
  /// glyph size (line height for horizontal text, column width for vertical),
  /// used to size the translation to the source text.
  int _medianLineHeight(List<IntRect> lines) {
    if (lines.isEmpty) return 0;
    var heights = [for (var l in lines) math.min(l.width, l.height)]..sort();
    return heights[heights.length ~/ 2];
  }

  /// OCR one block. In 'auto' mode a vertical block prefers the Japanese
  /// engine and horizontal blocks try the installed engines in order until
  /// one produces plausible text; the language is then derived from the
  /// recognized script.
  ({String text, String language, String engine}) _recognizeBlock(
    RgbaImage image,
    List<IntRect> lines,
    IntRect bounds,
    _OcrPageRequest req, {
    String? preferredEngine,
  }) {
    var paths = req.paths;
    var hasJa = paths.jaEncoder != null;
    final mobile = paths.engines.contains("zh5");

    List<String> engineOrder;
    if (req.sourceLang != 'auto') {
      engineOrder = paths.engines;
    } else {
      var vertical = bounds.height > bounds.width * 1.3;
      engineOrder = <String>{
        if (!mobile &&
            vertical &&
            hasJa &&
            preferredEngine != 'ko' &&
            preferredEngine != 'zh')
          'ja',
        if (preferredEngine != null && !(mobile && preferredEngine == 'ja'))
          preferredEngine,
        if (!mobile && vertical && hasJa) 'ja',
        ...paths.engines,
        if ((!vertical || mobile) && hasJa) 'ja',
      }.toList();
    }

    for (var engine in engineOrder) {
      String text;
      if (engine == 'ja') {
        if (!hasJa) continue;
        text = _mangaOcrBlock(image, lines, bounds, paths);
      } else {
        if (!paths.recModels.containsKey(engine)) continue;
        final review = engine == "zh5" &&
            hasJa &&
            (req.sourceLang == "ja" || req.sourceLang == "auto");
        ({String text, bool weak}) result;
        try {
          result = _recognizeLines(image, lines, engine, paths);
        } on Exception {
          // Older ONNX runtimes may reject the mobile model's IR version.
          if (!review) rethrow;
          continue;
        }
        text = result.text;
        if (review &&
            result.weak &&
            (req.sourceLang == "ja" || RegExp(r'[ぁ-ヿ]').hasMatch(text))) {
          try {
            final checked = _mangaOcrBlock(image, lines, bounds, paths);
            if (_isPlausible(checked)) {
              return (text: checked, language: 'ja', engine: 'ja');
            }
          } on Exception {
            if (!_isPlausible(text)) rethrow;
          }
        }
      }
      text = text.trim();
      if (_isPlausible(text)) {
        var engineLang = engine == 'ja' || req.sourceLang == 'ja'
            ? 'ja'
            : paths.recLanguages[engine] ?? engine;
        return (
          text: text,
          language: detectBlockLanguage(text, engineLang),
          engine: engine,
        );
      }
    }
    // No engine produced plausible text: return empty so the block is dropped
    // rather than emitting garbled OCR — that region then shows the original
    // art untouched (no erase, no lettering) instead of a mistranslation.
    return (text: '', language: 'unknown', engine: 'unknown');
  }

  bool _isPlausible(String text) => isDialogueText(text);

  int _lineRetries = 0;

  // ----- detection -----

  List<IntRect> _detectBoxes(
    RgbaImage image,
    WorkerModelPaths paths, {
    bool Function()? isCanceled,
  }) {
    var session = _session(paths.detector);
    var boxes = <IntRect>[];
    for (final window in detectionWindows(image.width, image.height)) {
      if (isCanceled?.call() ?? false) throw const PipelineCanceled();
      var input = _detPreprocess(image, window);
      var output = session
          .run({
            session.inputNames.first: OrtInput.float32(input.tensor, [
              1,
              3,
              input.height,
              input.width,
            ]),
          })
          .values
          .first;
      if (output.data.length != input.width * input.height) {
        throw FormatException('文字检测模型输出尺寸不匹配：${output.shape}');
      }
      var tileBoxes = _detPostprocess(
        output.data,
        input.width,
        input.height,
        window.width,
        window.height,
      );
      for (var box in tileBoxes) {
        box.left += window.left;
        box.right += window.left;
        box.top += window.top;
        box.bottom += window.top;
        final duplicate = boxes.indexWhere((b) =>
            _iou(b, box) > 0.5 ||
            (_axisOverlap(b.left, b.right, box.left, box.right) *
                    _axisOverlap(b.top, b.bottom, box.top, box.bottom) >
                math.min(b.area, box.area) * 0.88));
        if (duplicate < 0) {
          boxes.add(box);
        } else if (boxes[duplicate].area < box.area) {
          boxes[duplicate] = box;
        }
      }
    }
    return boxes;
  }

  // ----- Japanese OCR (manga-ocr) -----

  String _mangaOcrBlock(
    RgbaImage image,
    List<IntRect> lines,
    IntRect bounds,
    WorkerModelPaths paths,
  ) {
    final isMultiLineHorizontal = lines.length >= 2 &&
        !lines.any(_isVerticalLine) &&
        bounds.width >= bounds.height * 1.15 &&
        (lines.length >= 3 || bounds.width > 240);
    if (isMultiLineHorizontal) {
      final sorted = [...lines]..sort((a, b) => a.top.compareTo(b.top));
      final parts = <String>[];
      for (final line in sorted) {
        final rect = line.height <= 22
            ? line
            : line.inflated(3, 3, image.width, image.height);
        if (rect.width < 8 || rect.height < 8) continue;
        var text = _mangaOcr(image, rect, paths).trim();
        // Cross-check a possible name against the title, but require a
        // second reading of the actual glyphs before correcting anything.
        if (parts.isNotEmpty &&
            line.height <= 22 &&
            _lineRetries < 12 &&
            RegExp(r'^[ぁ-ヿ一-鿿]{6,}$').hasMatch(text)) {
          final name = RegExp(r'[（(]([一-鿿]{2,4})[）)]$')
              .firstMatch(parts.first)
              ?.group(1);
          if (name != null && !text.contains(name)) {
            final pitch = line.width / text.length;
            for (var i = 0; i <= text.length - name.length; i++) {
              final word = text.substring(i, i + name.length);
              if (!RegExp(r'^[一-鿿]+$').hasMatch(word) ||
                  !word.endsWith(name.substring(1))) {
                continue;
              }
              final crop = IntRect(line.left + (i * pitch).round(), line.top,
                  line.left + ((i + name.length) * pitch).round(), line.bottom);
              _lineRetries++;
              final check = _mangaOcr(image, crop, paths).trim();
              if (check == name) {
                text = text.replaceRange(i, i + name.length, name);
              }
              break;
            }
          }
        }
        if (text.isNotEmpty) parts.add(text);
      }
      if (parts.isNotEmpty) return parts.join('\n');
    }
    final first = _mangaOcr(image, bounds, paths);
    // A long vertical balloon reduced to one glyph often means the crop
    // included a neighbouring column. Re-read tight, individual columns.
    final vertical = lines.any(_isVerticalLine);
    final ratio = math.max(bounds.width, bounds.height) /
        math.max(1, math.min(bounds.width, bounds.height));
    if (_lineRetries < 12 &&
        (!isDialogueText(first) ||
            (first.runes.length <= 2 && ratio >= 4) ||
            (lines.length > 1 && first.runes.length < lines.length))) {
      final sorted = [...lines]..sort((a, b) =>
          vertical ? b.right.compareTo(a.right) : a.top.compareTo(b.top));
      if (sorted.length + _lineRetries <= 12) {
        final parts = <String>[];
        for (final line in sorted) {
          _lineRetries++;
          final retry = _mangaOcr(image, line, paths).trim();
          if (retry.isNotEmpty) parts.add(retry);
        }
        final candidate = parts.join(vertical ? '' : '\n');
        if (isDialogueText(candidate) &&
            (!isDialogueText(first) ||
                candidate.runes.length > first.runes.length)) {
          return candidate;
        }
      }
    }
    return first;
  }

  String _mangaOcr(RgbaImage image, IntRect bounds, WorkerModelPaths paths) {
    _usedManga = true;
    _reviewIdle?.cancel();
    _jaVocab ??= WordPieceVocab.fromFileSync(paths.jaVocab!);
    var encoder = _session(paths.jaEncoder!);
    var decoder = _session(paths.jaDecoder!);
    var pixels = cropMangaOcrNormalized(image, bounds);
    var hidden = encoder
        .run({
          encoder.inputNames.first: OrtInput.float32(pixels, const [
            1,
            3,
            224,
            224,
          ]),
        })
        .values
        .first;

    const startToken = 2;
    const eosToken = 3;
    const maxTokens = 64;
    final blockWatch = Stopwatch()..start();
    const blockBudget = Duration(seconds: 8);
    var ids = <int>[startToken];
    while (ids.length < maxTokens) {
      if (blockWatch.elapsed >= blockBudget) break;
      var next = decoder.runArgmaxLastRow({
        'input_ids': OrtInput.int64(Int64List.fromList(ids), [1, ids.length]),
        'encoder_hidden_states': OrtInput.float32(hidden.data, hidden.shape),
      }, decoder.outputNames.first);
      if (next == eosToken) break;
      ids.add(next);
      // Greedy decoding can fall into repetition loops on hard crops
      // (stylized fonts, screentone backgrounds), which came out as garbage
      // strings. Cut the sequence when the tail starts repeating.
      if (_hasRepetitionLoop(ids)) {
        ids.removeRange(ids.length - 3, ids.length);
        break;
      }
    }
    return _jaVocab!.decode(ids.sublist(1));
  }

  /// True when the tail of [ids] repeats: the same trigram twice in a row,
  /// or four identical tokens.
  bool _hasRepetitionLoop(List<int> ids) {
    var n = ids.length;
    if (n >= 4 &&
        ids[n - 1] == ids[n - 2] &&
        ids[n - 2] == ids[n - 3] &&
        ids[n - 3] == ids[n - 4]) {
      return true;
    }
    if (n >= 6) {
      var repeated = true;
      for (var i = 0; i < 3; i++) {
        if (ids[n - 1 - i] != ids[n - 4 - i]) {
          repeated = false;
          break;
        }
      }
      if (repeated) return true;
    }
    return false;
  }

  // ----- Line OCR (PP-OCR CTC) -----

  ({String text, bool weak}) _recognizeLines(
    RgbaImage image,
    List<IntRect> lines,
    String lang,
    WorkerModelPaths paths,
  ) {
    var weak = false;
    var modelPath = paths.recModels[lang]!;
    var session = _session(modelPath);
    var charset = _charsets.putIfAbsent(lang, () {
      var dict = File(paths.recDicts[lang]!).readAsLinesSync();
      return ['', ...dict.map((line) => line.isEmpty ? ' ' : line), ' '];
    });
    var height = paths.recHeights[lang] ?? 48;
    // Vertical columns read right to left; horizontal lines top to bottom.
    var vertical = lines.any(_isVerticalLine);
    var sorted = [...lines]..sort(
        (a, b) =>
            vertical ? b.right.compareTo(a.right) : a.top.compareTo(b.top),
      );
    var parts = <String>[];
    for (var line in sorted) {
      var rect = line.inflated(2, 2, image.width, image.height);
      if (rect.width < 8 || rect.height < 8) continue;
      // The line models read left to right only: a column squeezed to one
      // line height came out empty. Turned 90° counter-clockwise, its top
      // glyph lands on the left, the way PP-OCR itself feeds vertical text.
      var rotate = _isVerticalLine(rect);
      var runLength = rotate ? rect.height : rect.width;
      var thickness = rotate ? rect.width : rect.height;
      var outW = (runLength * height / math.max(1, thickness)).round().clamp(
            16,
            960,
          );
      outW = (outW / 8).ceil() * 8;
      var tensor = _normalize(
        resizeTextLine(image, rect, outW, height, rotate: rotate),
        outW,
        height,
      );
      ({String text, double score}) readLine(Float32List values) {
        final output = session
            .run({
              session.inputNames.first:
                  OrtInput.float32(values, [1, 3, height, outW]),
            })
            .values
            .first;
        return decodeLine(output.data, output.shape.last, charset);
      }

      var result = readLine(tensor);
      // Limit the extra inference work even on pages full of effects.
      if ((result.score < 0.78 || result.text.isEmpty) && _lineRetries < 12) {
        _lineRetries++;
        final retry = readLine(enhanceLine(tensor));
        if (isDialogueText(retry.text) &&
            (result.text.isEmpty ||
                (retry.score > result.score + 0.04 &&
                    retry.text.runes.length * 2 >= result.text.runes.length))) {
          result = retry;
        }
      }
      if (result.score < 0.95 || result.text.trim().isEmpty) weak = true;
      final text = result.text;
      if (text.trim().isNotEmpty) {
        parts.add(text.trim());
      }
    }
    return (text: parts.join(lang == 'zh5' ? '\n' : ' '), weak: weak);
  }
}

({String text, double score}) decodeLine(
    Float32List probs, int classes, List<String> charset) {
  if (classes < 2 || probs.length % classes != 0) {
    throw const FormatException('OCR 输出尺寸无效');
  }
  final out = StringBuffer();
  var prev = 0, count = 0;
  var total = 0.0;
  for (var start = 0; start < probs.length; start += classes) {
    var best = 0;
    for (var c = 1; c < classes; c++) {
      if (probs[start + c] > probs[start + best]) best = c;
    }
    if (best != 0 && best != prev && best < charset.length) {
      out.write(charset[best]);
      final peak = probs[start + best];
      if (peak >= 0 && peak <= 1) {
        total += peak;
      } else {
        var sum = 0.0;
        for (var c = 0; c < classes; c++) {
          sum += math.exp(probs[start + c] - peak);
        }
        total += 1 / sum;
      }
      count++;
    }
    prev = best;
  }
  return (text: out.toString().trim(), score: count == 0 ? 0.0 : total / count);
}

Float32List enhanceLine(Float32List input) {
  final n = input.length ~/ 3;
  final out = Float32List(input.length);
  var mean = 0.0;
  for (var i = 0; i < n; i++) {
    out[i] = 0.299 * input[i] + 0.587 * input[i + n] + 0.114 * input[i + 2 * n];
    mean += out[i] / n;
  }
  for (var i = 0; i < n; i++) {
    final v =
        ((out[i] - mean * 0.7) * (mean < 0 ? -2.4 : 2.4)).clamp(-1.0, 1.0);
    out[i] = out[i + n] = out[i + 2 * n] = v;
  }
  return out;
}

bool isDialogueText(String text) {
  final letters = text.runes.where(isScriptLetter).toList();
  if (letters.isEmpty) return false;
  if (letters.length == 1) {
    final r = letters.first;
    return (r >= 0x3041 && r <= 0x30fa) ||
        (r >= 0x3400 && r <= 0x9fff) ||
        (r >= 0xac00 && r <= 0xd7a3);
  }
  return letters.length * 3 >= text.trim().runes.length;
}

// End-align the last window so a seam never becomes a tiny isolated strip.
Iterable<IntRect> detectionWindows(int width, int height) sync* {
  Iterable<int> offsets(int length) sync* {
    final last = length <= 1440 ? 0 : length - 1280;
    final steps = (last / 1088).ceil();
    yield 0;
    for (var i = 1; i <= steps; i++) {
      yield (i * last / steps).round();
    }
  }

  for (final y in offsets(height)) {
    for (final x in offsets(width)) {
      yield IntRect(x, y, width <= 1440 ? width : x + 1280,
          height <= 1440 ? height : y + 1280);
    }
  }
}

// Split a panel only at a long ink border next to a clean gutter.
// In borderless art, fall back to the spatial order of the speech balloons.
List<OcrBlock> _panelOrder(
    RgbaImage page, List<OcrBlock> blocks, bool rtl, int depth) {
  if (blocks.length < 2) return blocks;
  if (depth < 6) {
    final bounds = _boundsOf(blocks.map((b) => b.rect).toList());
    for (final horizontal in [true, false]) {
      final start = horizontal ? bounds.top : bounds.left;
      final end = horizontal ? bounds.bottom : bounds.right;
      final cross = horizontal ? bounds.left : bounds.top;
      final span = horizontal ? bounds.width : bounds.height;
      if (span < 96) continue;
      bool solid(int axis, bool dark) {
        var misses = 0;
        for (var i = 0; i < 40; i++) {
          final pos = cross + (i * span ~/ 40);
          final offset = 4 *
              (horizontal ? axis * page.width + pos : pos * page.width + axis);
          final rgb = page.pixels[offset] +
              page.pixels[offset + 1] +
              page.pixels[offset + 2];
          if (dark ? rgb > 300 : rgb < 675) misses++;
          if (misses > 3) return false;
        }
        return true;
      }

      for (var axis = start + 8; axis < end - 8; axis++) {
        if (!solid(axis, true) ||
            !(solid(axis - 5, false) || solid(axis + 5, false))) {
          continue;
        }
        final before = <OcrBlock>[], after = <OcrBlock>[];
        for (final block in blocks) {
          final r = block.rect;
          if ((horizontal ? r.bottom : r.right) <= axis) {
            before.add(block);
          } else if ((horizontal ? r.top : r.left) >= axis) {
            after.add(block);
          } else {
            break;
          }
        }
        if (before.isEmpty ||
            after.isEmpty ||
            before.length + after.length != blocks.length) {
          continue;
        }
        final a = _panelOrder(page, before, rtl, depth + 1);
        final b = _panelOrder(page, after, rtl, depth + 1);
        return !horizontal && rtl ? [...b, ...a] : [...a, ...b];
      }
    }
  }
  return orderDialogue(blocks, rtl ? 'ja' : 'en');
}

List<OcrBlock> orderDialogue(List<OcrBlock> blocks, String language,
    {RgbaImage? page}) {
  final rtl = language == 'ja' ||
      language == 'ar' ||
      (language == 'auto' &&
          blocks.any((b) => b.language == 'ja') &&
          !blocks.any((b) => b.language == 'ko'));
  if (page != null && blocks.length >= 2) {
    return _panelOrder(page, blocks, rtl, 0);
  }
  final remaining = [...blocks]
    ..sort((a, b) => a.rect.top.compareTo(b.rect.top));
  final ordered = <OcrBlock>[];
  while (remaining.isNotEmpty) {
    final first = remaining.removeAt(0);
    final a = first.rect;
    final row = [first];
    remaining.removeWhere((block) {
      final b = block.rect;
      final shared = math.min(a.bottom, b.bottom) - b.top;
      if (shared < math.min(a.height, b.height) * 0.45 ||
          b.top - a.top > math.max(16, math.min(a.height, b.height) * 0.65)) {
        return false;
      }
      row.add(block);
      return true;
    });
    row.sort((a, b) {
      final dx = rtl
          ? b.rect.right.compareTo(a.rect.right)
          : a.rect.left.compareTo(b.rect.left);
      return dx != 0 ? dx : a.rect.top.compareTo(b.rect.top);
    });
    ordered.addAll(row);
  }
  return ordered;
}

// ===========================================================================
// Pure image math (worker side)
// ===========================================================================

class _DetInput {
  _DetInput(this.tensor, this.width, this.height);

  final Float32List tensor;
  final int width;
  final int height;
}

Uint8List _resizeRegion(RgbaImage src, IntRect region, int outW, int outH) {
  var out = Uint8List(outW * outH * 4);
  var srcW = region.width;
  var srcH = region.height;
  for (var y = 0; y < outH; y++) {
    var fy = ((y + 0.5) * srcH / outH - 0.5).clamp(0.0, (srcH - 1).toDouble());
    var y0 = fy.floor();
    var y1 = math.min(y0 + 1, srcH - 1);
    var wy = fy - y0;
    for (var x = 0; x < outW; x++) {
      var fx =
          ((x + 0.5) * srcW / outW - 0.5).clamp(0.0, (srcW - 1).toDouble());
      var x0 = fx.floor();
      var x1 = math.min(x0 + 1, srcW - 1);
      var wx = fx - x0;
      var outIndex = (y * outW + x) * 4;
      for (var c = 0; c < 4; c++) {
        var p00 = src
            .pixels[((region.top + y0) * src.width + region.left + x0) * 4 + c];
        var p01 = src
            .pixels[((region.top + y0) * src.width + region.left + x1) * 4 + c];
        var p10 = src
            .pixels[((region.top + y1) * src.width + region.left + x0) * 4 + c];
        var p11 = src
            .pixels[((region.top + y1) * src.width + region.left + x1) * 4 + c];
        var top = p00 + (p01 - p00) * wx;
        var bottom = p10 + (p11 - p10) * wx;
        out[outIndex + c] = (top + (bottom - top) * wy).round().clamp(0, 255);
      }
    }
  }
  return out;
}

/// PP-OCR DBNet preprocessing: long side <= 1280 (small/stylized lettering
/// survives better than at the stock 960), multiple of 32, ImageNet
/// normalization.
_DetInput _detPreprocess(RgbaImage page, IntRect tile) {
  const maxSide = 1280.0;
  final longest = math.max(tile.width, tile.height);
  final scale = (960 / longest).clamp(1.5, 3.0);
  final resizeScale = math.min(scale, maxSide / longest);
  int round32(double v) => math.max(32, (v / 32).round() * 32);
  var inW = round32(tile.width * resizeScale);
  var inH = round32(tile.height * resizeScale);
  var resized = _resizeRegion(
    page,
    tile,
    inW,
    inH,
  );
  const mean = [0.485, 0.456, 0.406];
  const std = [0.229, 0.224, 0.225];
  var tensor = Float32List(3 * inH * inW);
  var plane = inH * inW;
  for (var i = 0; i < plane; i++) {
    for (var c = 0; c < 3; c++) {
      tensor[c * plane + i] = (resized[i * 4 + c] / 255.0 - mean[c]) / std[c];
    }
  }
  return _DetInput(tensor, inW, inH);
}

/// DBNet postprocessing: binarize, connected components, filter, dilate.
List<IntRect> _detPostprocess(
  Float32List probs,
  int w,
  int h,
  int tileWidth,
  int tileHeight,
) {
  const binaryThreshold = 0.3;
  const scoreThreshold = 0.5;
  const unclipRatio = 1.8;
  var labels = Int32List(w * h);
  var boxes = <IntRect>[];
  var stack = <int>[];
  var nextLabel = 0;
  for (var start = 0; start < w * h; start++) {
    if (labels[start] != 0 || probs[start] < binaryThreshold) {
      continue;
    }
    nextLabel++;
    var minX = w, minY = h, maxX = 0, maxY = 0;
    var count = 0;
    var scoreSum = 0.0;
    stack.add(start);
    labels[start] = nextLabel;
    while (stack.isNotEmpty) {
      var index = stack.removeLast();
      var x = index % w;
      var y = index ~/ w;
      count++;
      scoreSum += probs[index];
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      for (var d = 0; d < 4; d++) {
        var nx = x + const [1, -1, 0, 0][d];
        var ny = y + const [0, 0, 1, -1][d];
        if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
        var ni = ny * w + nx;
        if (labels[ni] == 0 && probs[ni] >= binaryThreshold) {
          labels[ni] = nextLabel;
          stack.add(ni);
        }
      }
    }
    if (count < 12 || scoreSum / count < scoreThreshold) {
      continue;
    }
    var boxW = maxX - minX + 1;
    var boxH = maxY - minY + 1;
    if (boxW < 3 || boxH < 3) continue;
    var offset = boxW * boxH * unclipRatio / (2 * (boxW + boxH));
    var scaleX = tileWidth / w;
    var scaleY = tileHeight / h;
    final left = ((minX - offset) * scaleX).round().clamp(0, tileWidth);
    final top = ((minY - offset) * scaleY).round().clamp(0, tileHeight);
    final right = ((maxX + 1 + offset) * scaleX).round().clamp(0, tileWidth);
    final bottom = ((maxY + 1 + offset) * scaleY).round().clamp(0, tileHeight);
    if (right > left && bottom > top) {
      boxes.add(IntRect(left, top, right, bottom));
    }
  }
  return boxes;
}

/// The manga decoder guesses fluent sentences from unrelated form cells.
/// Leave dense, ruled thumbnails intact when individual rows are too small.
@visibleForTesting
bool isTinyRuledBlock(RgbaImage image, IntRect box, List<IntRect> lines) {
  if (lines.length < 3 ||
      box.width < 40 ||
      box.height < 30 ||
      lines.where((l) => l.height <= 16).length < 2) {
    return false;
  }
  final stride = image.width * 4;
  final pixels = image.pixels;
  int? first;
  for (var y = math.max(1, box.top);
      y < math.min(image.height - 1, box.bottom);
      y++) {
    var hits = 0;
    for (var x = box.left; x < box.right; x++) {
      final i = y * stride + x * 4 + 1;
      if (pixels[i - stride] > 235 &&
          pixels[i + stride] > 235 &&
          pixels[i] + 14 < math.min(pixels[i - stride], pixels[i + stride])) {
        hits++;
      }
    }
    if (hits < box.width * 0.75) continue;
    first ??= y;
    if (y - first >= 6) return true;
  }
  return false;
}

/// Groups detector line boxes into OCR blocks without joining incompatible
/// neighbouring captions or speech bubbles.
List<List<IntRect>> clusterOcrBoxes(
  List<IntRect> boxes,
  int width,
  int height,
) {
  var parents = List<int>.generate(boxes.length, (i) => i);
  var minThickness = [for (var box in boxes) math.min(box.width, box.height)];
  var maxThickness = [...minThickness];
  var hasHorizontal = [for (var box in boxes) _lineDirection(box) > 0];
  var hasVertical = [for (var box in boxes) _lineDirection(box) < 0];
  var members = [
    for (var i = 0; i < boxes.length; i++) <int>[i],
  ];
  int find(int i) {
    while (parents[i] != i) {
      parents[i] = parents[parents[i]];
      i = parents[i];
    }
    return i;
  }

  var inflated = [
    for (var box in boxes)
      // Inflation controls when neighbouring lines merge into one block.
      // Too generous and two adjacent speech bubbles fuse — the combined
      // crop then squashes both into one OCR input and recognition degrades
      // badly. 0.55 of the short side still bridges the gaps between lines
      // and vertical columns inside one bubble.
      box.inflated(
        (math.min(box.width, box.height) * 0.55).round().clamp(3, 32),
        (math.min(box.width, box.height) * 0.55).round().clamp(3, 32),
        width,
        height,
      ),
  ];
  for (var i = 0; i < boxes.length; i++) {
    for (var j = i + 1; j < boxes.length; j++) {
      if (inflated[i].intersects(inflated[j]) &&
          _compatibleTextLines(boxes[i], boxes[j])) {
        var rootI = find(i);
        var rootJ = find(j);
        if (rootI == rootJ) continue;
        var mergedHorizontal = hasHorizontal[rootI] || hasHorizontal[rootJ];
        var mergedVertical = hasVertical[rootI] || hasVertical[rootJ];
        var mergedMin = math.min(minThickness[rootI], minThickness[rootJ]);
        var mergedMax = math.max(maxThickness[rootI], maxThickness[rootJ]);
        if ((mergedHorizontal && mergedVertical) ||
            mergedMax > math.max(1, mergedMin) * 2.2) {
          continue;
        }
        var direction = mergedHorizontal
            ? 1
            : mergedVertical
                ? -1
                : 0;
        if (!_compatibleTextGroups(
          members[rootI],
          members[rootJ],
          boxes,
          direction,
        )) {
          continue;
        }
        parents[rootJ] = rootI;
        members[rootI].addAll(members[rootJ]);
        minThickness[rootI] = mergedMin;
        maxThickness[rootI] = mergedMax;
        hasHorizontal[rootI] = mergedHorizontal;
        hasVertical[rootI] = mergedVertical;
      }
    }
  }
  var groups = <int, List<IntRect>>{};
  for (var i = 0; i < boxes.length; i++) {
    groups.putIfAbsent(find(i), () => []).add(boxes[i]);
  }
  return groups.values.toList();
}

int _lineDirection(IntRect box) {
  if (box.width >= box.height * 1.25) return 1;
  if (box.height >= box.width * 1.25) return -1;
  return 0;
}

bool _compatibleTextLines(IntRect a, IntRect b) {
  var directionA = _lineDirection(a);
  var directionB = _lineDirection(b);
  if (directionA != 0 && directionB != 0 && directionA != directionB) {
    return false;
  }

  var thicknessA = math.min(a.width, a.height);
  var thicknessB = math.min(b.width, b.height);
  if (math.max(thicknessA, thicknessB) >
      math.max(1, math.min(thicknessA, thicknessB)) * 2.2) {
    return false;
  }

  var direction = directionA != 0 ? directionA : directionB;
  if (direction > 0) {
    var stacked = _axisOverlap(a.left, a.right, b.left, b.right) >=
        math.min(a.width, b.width) * 0.25;
    var shortFragments =
        a.width <= thicknessA * 12 && b.width <= thicknessB * 12;
    var sameLine = shortFragments &&
        _axisOverlap(a.top, a.bottom, b.top, b.bottom) >=
            math.min(a.height, b.height) * 0.6 &&
        _axisGap(a.left, a.right, b.left, b.right) <=
            _sameLineGap(thicknessA, thicknessB);
    return stacked || sameLine;
  }
  if (direction < 0) {
    var adjacentColumns = _axisOverlap(a.top, a.bottom, b.top, b.bottom) >=
        math.min(a.height, b.height) * 0.25;
    var shortFragments =
        a.height <= thicknessA * 12 && b.height <= thicknessB * 12;
    var sameColumn = shortFragments &&
        _axisOverlap(a.left, a.right, b.left, b.right) >=
            math.min(a.width, b.width) * 0.6 &&
        _axisGap(a.top, a.bottom, b.top, b.bottom) <=
            _sameLineGap(thicknessA, thicknessB);
    return adjacentColumns || sameColumn;
  }
  return true;
}

bool _compatibleTextGroups(
  List<int> groupA,
  List<int> groupB,
  List<IntRect> boxes,
  int direction,
) {
  for (var indexA in groupA) {
    for (var indexB in groupB) {
      var a = boxes[indexA];
      var b = boxes[indexB];
      if (direction > 0) {
        var sameLine = _axisOverlap(a.top, a.bottom, b.top, b.bottom) >=
            math.min(a.height, b.height) * 0.6;
        if (!sameLine &&
            _axisOverlap(a.left, a.right, b.left, b.right) <
                math.min(a.width, b.width) * 0.25) {
          return false;
        }
      } else if (direction < 0) {
        var sameColumn = _axisOverlap(a.left, a.right, b.left, b.right) >=
            math.min(a.width, b.width) * 0.6;
        if (!sameColumn &&
            _axisOverlap(a.top, a.bottom, b.top, b.bottom) <
                math.min(a.height, b.height) * 0.25) {
          return false;
        }
      } else if (!_compatibleTextLines(a, b)) {
        return false;
      }
    }
  }
  return true;
}

int _axisOverlap(int startA, int endA, int startB, int endB) =>
    math.max(0, math.min(endA, endB) - math.max(startA, startB));

int _axisGap(int startA, int endA, int startB, int endB) =>
    math.max(0, math.max(startA, startB) - math.min(endA, endB));

/// Largest run-direction gap two fragments of one line may have. Word spacing
/// and detector splits routinely leave most of a glyph height between pieces,
/// so this sits close to the line thickness rather than well below it.
double _sameLineGap(int thicknessA, int thicknessB) =>
    math.max(thicknessA, thicknessB) * 0.8;

IntRect _boundsOf(List<IntRect> boxes) {
  var result = IntRect(
    boxes[0].left,
    boxes[0].top,
    boxes[0].right,
    boxes[0].bottom,
  );
  for (var box in boxes.skip(1)) {
    result.left = math.min(result.left, box.left);
    result.top = math.min(result.top, box.top);
    result.right = math.max(result.right, box.right);
    result.bottom = math.max(result.bottom, box.bottom);
  }
  return result;
}

/// A detected line taller than wide by PP-OCR's own margin: a vertical column.
bool _isVerticalLine(IntRect r) => r.height >= r.width * 1.5;

/// Resamples [region] to [outW]x[outH] RGBA. With [rotate] the region is
/// turned 90° counter-clockwise first, so a vertical column reads left to
/// right with its top glyph first.
@visibleForTesting
Uint8List resizeTextLine(
  RgbaImage src,
  IntRect region,
  int outW,
  int outH, {
  bool rotate = false,
}) {
  if (!rotate) return _resizeRegion(src, region, outW, outH);
  var out = Uint8List(outW * outH * 4);
  var srcW = region.width;
  var srcH = region.height;
  for (var y = 0; y < outH; y++) {
    // Output rows walk the source columns from right to left.
    var fx = (srcW - 0.5 - (y + 0.5) * srcW / outH)
        .clamp(0.0, (srcW - 1).toDouble());
    var x0 = fx.floor();
    var x1 = math.min(x0 + 1, srcW - 1);
    var wx = fx - x0;
    for (var x = 0; x < outW; x++) {
      // Output columns walk the source rows from top to bottom.
      var fy =
          ((x + 0.5) * srcH / outW - 0.5).clamp(0.0, (srcH - 1).toDouble());
      var y0 = fy.floor();
      var y1 = math.min(y0 + 1, srcH - 1);
      var wy = fy - y0;
      var outIndex = (y * outW + x) * 4;
      for (var c = 0; c < 4; c++) {
        int px(int sy, int sx) => src
            .pixels[((region.top + sy) * src.width + region.left + sx) * 4 + c];
        var top = px(y0, x0) + (px(y0, x1) - px(y0, x0)) * wx;
        var bottom = px(y1, x0) + (px(y1, x1) - px(y1, x0)) * wx;
        out[outIndex + c] = (top + (bottom - top) * wy).round().clamp(0, 255);
      }
    }
  }
  return out;
}

/// Preprocesses a manga-ocr crop: grayscale conversion, automatic polarity
/// inversion for white text on dark/gray translucent bubbles, gentle contrast
/// stretch, white letterbox resize with extra height for tiny captions (8px border inside
/// [size]x[size]), and normalization to `(x/255 - 0.5) / 0.5` CHW.
@visibleForTesting
Float32List cropMangaOcrNormalized(
  RgbaImage image,
  IntRect rect, {
  int size = 224,
}) {
  final left = rect.left.clamp(0, math.max(0, image.width - 1)).toInt();
  final top = rect.top.clamp(0, math.max(0, image.height - 1)).toInt();
  final right = rect.right.clamp(left + 1, image.width).toInt();
  final bottom = rect.bottom.clamp(top + 1, image.height).toInt();
  final srcW = right - left;
  final srcH = bottom - top;
  final n = srcW * srcH;

  final lum = Uint8List(n);
  final hist = Int32List(256);
  final pixels = image.pixels;
  for (var y = 0; y < srcH; y++) {
    final rowOffset = (top + y) * image.width + left;
    final dstRow = y * srcW;
    for (var x = 0; x < srcW; x++) {
      final i = (rowOffset + x) * 4;
      final v =
          (0.299 * pixels[i] + 0.587 * pixels[i + 1] + 0.114 * pixels[i + 2])
              .round()
              .clamp(0, 255);
      lum[dstRow + x] = v;
      hist[v]++;
    }
  }

  // Detect light text on dark/midtone translucent background using the crop's
  // outer border ring luminance so bold black-on-white text is never inverted.
  if (n >= 16) {
    final threshold = _otsuOf(lum);
    var loSum = 0, loN = 0, hiSum = 0, hiN = 0;
    for (var i = 0; i < n; i++) {
      final v = lum[i];
      if (v <= threshold) {
        loSum += v;
        loN++;
      } else {
        hiSum += v;
        hiN++;
      }
    }
    var ringSum = 0;
    var ringN = 0;
    for (var x = 0; x < srcW; x++) {
      ringSum += lum[x];
      ringN++;
      if (srcH > 1) {
        ringSum += lum[(srcH - 1) * srcW + x];
        ringN++;
      }
    }
    for (var y = 1; y < srcH - 1; y++) {
      ringSum += lum[y * srcW];
      ringN++;
      if (srcW > 1) {
        ringSum += lum[y * srcW + (srcW - 1)];
        ringN++;
      }
    }
    if (loN > 0 && hiN > 0 && ringN > 0) {
      final loMean = loSum / loN;
      final hiMean = hiSum / hiN;
      final ringLum = ringSum / ringN;
      if ((ringLum <= math.min(threshold, 128) ||
              (hiMean > 225 && hiN < n * 0.35 && ringLum < hiMean - 25)) &&
          hiMean - loMean >= 28 &&
          hiMean >= 165) {
        hist.fillRange(0, 256, 0);
        for (var i = 0; i < n; i++) {
          final inv = 255 - lum[i];
          lum[i] = inv;
          hist[inv]++;
        }
      }
    }
  }

  // Gentle 2nd–98th percentile contrast stretch so translucent bubbles become crisp.
  var lo = 0;
  var hi = 255;
  final loTarget = (n * 0.02).floor();
  final hiTarget = (n * 0.98).ceil();
  var acc = 0;
  for (var v = 0; v < 256; v++) {
    acc += hist[v];
    if (acc >= loTarget) {
      lo = v;
      break;
    }
  }
  acc = 0;
  for (var v = 0; v < 256; v++) {
    acc += hist[v];
    if (acc >= hiTarget) {
      hi = v;
      break;
    }
  }
  // Suppress translucent artwork and retain stroke height on tiny captions.
  final tinyCaption = srcH <= 24 && srcW >= srcH * 3;
  if (tinyCaption && hi > 165 && lo < 90) hi = (hi * 0.65).round();
  if (hi - lo >= 24) {
    final span = (hi - lo).toDouble();
    for (var i = 0; i < n; i++) {
      lum[i] = ((lum[i] - lo) * 255.0 / span).round().clamp(0, 255);
    }
  }

  // Letterbox resize preserving aspect ratio inside a white-padded square.
  final canvas = Uint8List(size * size)..fillRange(0, size * size, 255);
  final pad = math.min(8, size ~/ 8);
  final inner = math.max(1, size - pad * 2);
  final scale = math.min(inner / srcW, inner / srcH);
  final dstW = math.max(1, (srcW * scale).round()).clamp(1, inner).toInt();
  final dstH = math
      .max(tinyCaption ? (dstW / 2).round() : 1, (srcH * scale).round())
      .clamp(1, inner)
      .toInt();
  final offX = (size - dstW) ~/ 2;
  final offY = (size - dstH) ~/ 2;

  for (var y = 0; y < dstH; y++) {
    final fy =
        ((y + 0.5) * srcH / dstH - 0.5).clamp(0.0, (srcH - 1).toDouble());
    final y0 = fy.floor();
    final y1 = math.min(y0 + 1, srcH - 1);
    final wy = fy - y0;
    final dstRow = (offY + y) * size + offX;
    for (var x = 0; x < dstW; x++) {
      final fx =
          ((x + 0.5) * srcW / dstW - 0.5).clamp(0.0, (srcW - 1).toDouble());
      final x0 = fx.floor();
      final x1 = math.min(x0 + 1, srcW - 1);
      final wx = fx - x0;
      final p00 = lum[y0 * srcW + x0];
      final p01 = lum[y0 * srcW + x1];
      final p10 = lum[y1 * srcW + x0];
      final p11 = lum[y1 * srcW + x1];
      final t = p00 + (p01 - p00) * wx;
      final b = p10 + (p11 - p10) * wx;
      canvas[dstRow + x] = (t + (b - t) * wy).round().clamp(0, 255);
    }
  }

  final plane = size * size;
  final tensor = Float32List(3 * plane);
  for (var i = 0; i < plane; i++) {
    final v = (canvas[i] / 255.0 - 0.5) / 0.5;
    tensor[i] = v;
    tensor[plane + i] = v;
    tensor[2 * plane + i] = v;
  }
  return tensor;
}

Float32List _normalize(Uint8List resized, int outW, int outH) {
  var tensor = Float32List(3 * outH * outW);
  var plane = outH * outW;
  for (var i = 0; i < plane; i++) {
    for (var c = 0; c < 3; c++) {
      tensor[c * plane + i] = (resized[i * 4 + c] / 255.0 - 0.5) / 0.5;
    }
  }
  return tensor;
}

/// Estimates (backgroundColor, textColor) for a region by separating the two
/// dominant colour classes inside it.
///
/// The block's pixels split into a background class (bubble fill, the larger
/// share) and a text class (the strokes). An Otsu luminance threshold labels
/// each pixel, then the mean colour of each class is taken — so the text colour
/// is the *actual* ink (a coloured SFX, a grey caption) rather than a flat
/// dark/light guess, and the background is the *actual* fill sampled from the
/// non-stroke pixels rather than a ring outside the box that may fall on
/// artwork. A ring sample still seeds the background when the split is
/// degenerate (near-uniform crop), and the returned text colour is nudged to
/// keep a minimum contrast against the background so it stays legible.
(int, int) _sampleColors(RgbaImage image, IntRect rect) {
  var w = image.width;
  var left = rect.left.clamp(0, w - 1);
  var top = rect.top.clamp(0, image.height - 1);
  var right = rect.right.clamp(1, w);
  var bottom = rect.bottom.clamp(1, image.height);
  var pixels = image.pixels;

  // Stride so a big block stays cheap; small blocks read every pixel.
  var stepX = math.max(1, (right - left) ~/ 48);
  var stepY = math.max(1, (bottom - top) ~/ 48);

  var lum = <int>[];
  var pr = <int>[], pg = <int>[], pb = <int>[];
  for (var y = top; y < bottom; y += stepY) {
    for (var x = left; x < right; x += stepX) {
      var i = (y * w + x) * 4;
      var r = pixels[i], g = pixels[i + 1], b = pixels[i + 2];
      pr.add(r);
      pg.add(g);
      pb.add(b);
      lum.add((0.299 * r + 0.587 * g + 0.114 * b).round().clamp(0, 255));
    }
  }

  int ringMedianColor() {
    var ring = rect.inflated(6, 6, w, image.height);
    var rs = <int>[], gs = <int>[], bs = <int>[];
    void s(int x, int y) {
      var i = (y * w + x) * 4;
      rs.add(pixels[i]);
      gs.add(pixels[i + 1]);
      bs.add(pixels[i + 2]);
    }

    for (var x = ring.left; x < ring.right; x += 3) {
      s(x, ring.top);
      s(x, ring.bottom - 1);
    }
    for (var y = ring.top; y < ring.bottom; y += 3) {
      s(ring.left, y);
      s(ring.right - 1, y);
    }
    int med(List<int> v) {
      if (v.isEmpty) return 255;
      v.sort();
      return v[v.length ~/ 2];
    }

    return 0xFF000000 | (med(rs) << 16) | (med(gs) << 8) | med(bs);
  }

  if (lum.length < 8) {
    var bg = ringMedianColor();
    var bgLum = 0.299 * ((bg >> 16) & 0xFF) +
        0.587 * ((bg >> 8) & 0xFF) +
        0.114 * (bg & 0xFF);
    return (bg, bgLum < 128 ? 0xFFF5F5F5 : 0xFF202020);
  }

  var threshold = _otsuOf(lum);
  var loSumR = 0, loSumG = 0, loSumB = 0, loN = 0;
  var hiSumR = 0, hiSumG = 0, hiSumB = 0, hiN = 0;
  for (var i = 0; i < lum.length; i++) {
    if (lum[i] <= threshold) {
      loSumR += pr[i];
      loSumG += pg[i];
      loSumB += pb[i];
      loN++;
    } else {
      hiSumR += pr[i];
      hiSumG += pg[i];
      hiSumB += pb[i];
      hiN++;
    }
  }

  // The background is the larger class; text is the smaller. A block that is
  // almost entirely one class (no real strokes visible) falls back to the ring.
  if (loN == 0 || hiN == 0) {
    var bg = ringMedianColor();
    var bgLum = 0.299 * ((bg >> 16) & 0xFF) +
        0.587 * ((bg >> 8) & 0xFF) +
        0.114 * (bg & 0xFF);
    return (bg, bgLum < 128 ? 0xFFF5F5F5 : 0xFF202020);
  }

  int packMean(int sr, int sg, int sb, int n) =>
      0xFF000000 | ((sr ~/ n) << 16) | ((sg ~/ n) << 8) | (sb ~/ n);
  var loColor = packMean(loSumR, loSumG, loSumB, loN);
  var hiColor = packMean(hiSumR, hiSumG, hiSumB, hiN);

  // Background = majority class, text = minority class.
  int bgColor, textColor;
  if (loN >= hiN) {
    bgColor = loColor;
    textColor = hiColor;
  } else {
    bgColor = hiColor;
    textColor = loColor;
  }

  if (!(loN > hiN && ((hiColor >> 8) & 255) > 225)) {
    textColor = _ensureContrast(textColor, bgColor);
  }
  return (bgColor, textColor);
}

/// Otsu threshold over a luminance sample list (worker-side twin of the one in
/// inpaint.dart, which takes a Uint8List).
int _otsuOf(List<int> lum) {
  var hist = Int32List(256);
  for (var l in lum) {
    hist[l]++;
  }
  var total = lum.length;
  var sum = 0.0;
  for (var t = 0; t < 256; t++) {
    sum += t * hist[t];
  }
  var sumB = 0.0;
  var wB = 0;
  var maxVar = -1.0;
  var threshold = 127;
  for (var t = 0; t < 256; t++) {
    wB += hist[t];
    if (wB == 0) continue;
    var wF = total - wB;
    if (wF == 0) break;
    sumB += t * hist[t];
    var mB = sumB / wB;
    var mF = (sum - sumB) / wF;
    var between = wB * wF * (mB - mF) * (mB - mF);
    if (between > maxVar) {
      maxVar = between;
      threshold = t;
    }
  }
  return threshold;
}

/// Nudges [text] away from [bg] when their luminance is too close, so the drawn
/// text stays readable. Keeps [text]'s hue, only pushing it darker or lighter.
int _ensureContrast(int text, int bg) {
  double lumOf(int c) =>
      0.299 * ((c >> 16) & 0xFF) +
      0.587 * ((c >> 8) & 0xFF) +
      0.114 * (c & 0xFF);
  var tl = lumOf(text);
  var bl = lumOf(bg);
  if ((tl - bl).abs() >= 60) return text;
  // Too close: fall back to a high-contrast neutral against the background.
  return bl < 128 ? 0xFFF5F5F5 : 0xFF202020;
}

double _iou(IntRect a, IntRect b) {
  var left = math.max(a.left, b.left);
  var top = math.max(a.top, b.top);
  var right = math.min(a.right, b.right);
  var bottom = math.min(a.bottom, b.bottom);
  if (left >= right || top >= bottom) return 0;
  var inter = (right - left) * (bottom - top);
  return inter / (a.area + b.area - inter);
}
