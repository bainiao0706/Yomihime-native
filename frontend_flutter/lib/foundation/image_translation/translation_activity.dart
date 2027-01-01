import 'package:flutter/foundation.dart';
import 'package:pica_comic/foundation/image_translation/llm_translator.dart';
import 'package:pica_comic/foundation/image_translation/mcp_translation.dart';

enum TranslationJobStage {
  queued('排队中'),
  ocr('文字识别中'),
  translating('调用模型翻译中'),
  rendering('绘制嵌字中'),
  done('已完成'),
  failed('失败');

  const TranslationJobStage(this.label);
  final String label;

  bool get isActive =>
      this == queued ||
      this == ocr ||
      this == translating ||
      this == rendering;
}

class TranslationJobEntry {
  TranslationJobEntry({
    required this.cacheKey,
    required this.pageLabel,
    required this.comicTitle,
    required this.engineLabel,
    required this.stage,
    required this.startedAt,
    this.detail,
    this.progress,
    this.currentStep = 0,
    this.totalSteps = 0,
    this.providerLabel,
  });

  final String cacheKey;
  final String pageLabel;
  final String comicTitle;
  final String engineLabel;
  TranslationJobStage stage;
  final DateTime startedAt;
  String? detail;
  double? progress;
  int currentStep;
  int totalSteps;
  String? providerLabel;
}

enum TranslationLogLevel { info, success, warning, error }

class TranslationLogEntry {
  const TranslationLogEntry({
    required this.timestamp,
    required this.level,
    required this.pageLabel,
    required this.engineLabel,
    required this.message,
    this.durationMs,
  });

  final DateTime timestamp;
  final TranslationLogLevel level;
  final String pageLabel;
  final String engineLabel;
  final String message;
  final int? durationMs;
}

class TranslationActivityTracker with ChangeNotifier {
  TranslationActivityTracker._();

  static final instance = TranslationActivityTracker._();
  static const int maxLogs = 120;

  final Map<String, TranslationJobEntry> _jobs = {};
  final List<TranslationLogEntry> _logs = [];

  List<TranslationJobEntry> get jobs => _jobs.values.toList()
    ..sort((a, b) => a.startedAt.compareTo(b.startedAt));

  int get activeJobCount => _jobs.values
      .where((j) =>
          j.stage == TranslationJobStage.ocr ||
          j.stage == TranslationJobStage.translating ||
          j.stage == TranslationJobStage.rendering)
      .length;

  int get queuedJobCount => _jobs.values
      .where((j) => j.stage == TranslationJobStage.queued)
      .length;

  List<TranslationLogEntry> get logs => List.unmodifiable(_logs);

  static String pageLabelFromCacheKey(String cacheKey) {
    final match = RegExp(r'@p(\d+)@$').firstMatch(cacheKey);
    if (match != null) return '第 ${match.group(1)} 页';
    return '页面';
  }

  static String currentEngineLabel() {
    if (McpTranslation.enabled) {
      return McpTranslation.activeDisplayLabel;
    }
    final active = LlmProviderStore.active;
    if (active == null) return '未配置引擎';
    if (active.isPublicFree) {
      return active.name.isNotEmpty ? active.name : 'Google 翻译（免费）';
    }
    final name = active.name.isNotEmpty ? active.name : 'LLM';
    final model = active.model.trim();
    return model.isNotEmpty ? '$name · $model' : name;
  }

  void _appendLog(TranslationLogEntry entry) {
    _logs.insert(0, entry);
    if (_logs.length > maxLogs) {
      _logs.removeRange(maxLogs, _logs.length);
    }
  }

  void markQueued({
    required String cacheKey,
    String? pageLabel,
    String comicTitle = '',
    String? engineLabel,
  }) {
    final label = pageLabel ?? pageLabelFromCacheKey(cacheKey);
    final engine = engineLabel ?? currentEngineLabel();
    final now = DateTime.now();
    _jobs[cacheKey] = TranslationJobEntry(
      cacheKey: cacheKey,
      pageLabel: label,
      comicTitle: comicTitle,
      engineLabel: engine,
      stage: TranslationJobStage.queued,
      startedAt: now,
    );
    _appendLog(TranslationLogEntry(
      timestamp: now,
      level: TranslationLogLevel.info,
      pageLabel: label,
      engineLabel: engine,
      message: '已加入翻译队列',
    ));
    notifyListeners();
  }

  void markStage({
    required String cacheKey,
    required TranslationJobStage stage,
    String? pageLabel,
    String comicTitle = '',
    String? engineLabel,
    String? detail,
    double? progress,
    int? currentStep,
    int? totalSteps,
    String? providerLabel,
    bool log = true,
  }) {
    final now = DateTime.now();
    final existing = _jobs[cacheKey];
    final label =
        pageLabel ?? existing?.pageLabel ?? pageLabelFromCacheKey(cacheKey);
    final engine = engineLabel ?? existing?.engineLabel ?? currentEngineLabel();
    final title =
        comicTitle.isNotEmpty ? comicTitle : (existing?.comicTitle ?? '');
    if (existing != null) {
      existing.stage = stage;
      existing.detail = detail;
      if (progress != null) existing.progress = progress.clamp(0.0, 1.0);
      if (currentStep != null) existing.currentStep = currentStep;
      if (totalSteps != null) existing.totalSteps = totalSteps;
      if (providerLabel != null) existing.providerLabel = providerLabel;
    } else {
      _jobs[cacheKey] = TranslationJobEntry(
        cacheKey: cacheKey,
        pageLabel: label,
        comicTitle: title,
        engineLabel: engine,
        stage: stage,
        startedAt: now,
        detail: detail,
        progress: progress?.clamp(0.0, 1.0),
        currentStep: currentStep ?? 0,
        totalSteps: totalSteps ?? 0,
        providerLabel: providerLabel,
      );
    }
    if (log) {
      _appendLog(TranslationLogEntry(
        timestamp: now,
        level: TranslationLogLevel.info,
        pageLabel: label,
        engineLabel: engine,
        message: detail == null || detail.isEmpty
            ? stage.label
            : '${stage.label} · $detail',
      ));
    }
    notifyListeners();
  }

  void markDone({
    required String cacheKey,
    String? pageLabel,
    String? engineLabel,
    String message = '翻译完成',
  }) {
    final now = DateTime.now();
    final existing = _jobs.remove(cacheKey);
    final label =
        pageLabel ?? existing?.pageLabel ?? pageLabelFromCacheKey(cacheKey);
    final engine = engineLabel ?? existing?.engineLabel ?? currentEngineLabel();
    final durationMs =
        existing == null ? null : now.difference(existing.startedAt).inMilliseconds;
    _appendLog(TranslationLogEntry(
      timestamp: now,
      level: TranslationLogLevel.success,
      pageLabel: label,
      engineLabel: engine,
      message: message,
      durationMs: durationMs,
    ));
    notifyListeners();
  }

  void markFailed({
    required String cacheKey,
    required String error,
    String? pageLabel,
    String? engineLabel,
  }) {
    final now = DateTime.now();
    final existing = _jobs.remove(cacheKey);
    final label =
        pageLabel ?? existing?.pageLabel ?? pageLabelFromCacheKey(cacheKey);
    final engine = engineLabel ?? existing?.engineLabel ?? currentEngineLabel();
    final durationMs =
        existing == null ? null : now.difference(existing.startedAt).inMilliseconds;
    _appendLog(TranslationLogEntry(
      timestamp: now,
      level: TranslationLogLevel.error,
      pageLabel: label,
      engineLabel: engine,
      message: error,
      durationMs: durationMs,
    ));
    notifyListeners();
  }

  void markCanceled({
    required String cacheKey,
    String? pageLabel,
    String? engineLabel,
    String message = '已取消翻译',
  }) {
    final now = DateTime.now();
    final existing = _jobs.remove(cacheKey);
    final label =
        pageLabel ?? existing?.pageLabel ?? pageLabelFromCacheKey(cacheKey);
    final engine = engineLabel ?? existing?.engineLabel ?? currentEngineLabel();
    final durationMs =
        existing == null ? null : now.difference(existing.startedAt).inMilliseconds;
    _appendLog(TranslationLogEntry(
      timestamp: now,
      level: TranslationLogLevel.warning,
      pageLabel: label,
      engineLabel: engine,
      message: message,
      durationMs: durationMs,
    ));
    notifyListeners();
  }

  void removeJob(String cacheKey) {
    if (_jobs.remove(cacheKey) != null) {
      notifyListeners();
    }
  }

  void clearQueuedJobs() {
    final before = _jobs.length;
    _jobs.removeWhere((_, j) => j.stage == TranslationJobStage.queued);
    if (_jobs.length != before) {
      notifyListeners();
    }
  }

  void clearLogs() {
    if (_logs.isEmpty) return;
    _logs.clear();
    notifyListeners();
  }
}
