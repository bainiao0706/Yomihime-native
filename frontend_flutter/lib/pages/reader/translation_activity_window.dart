import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/foundation/image_translation/ort_ffi.dart';
import 'package:pica_comic/foundation/image_translation/translation_activity.dart';
import 'package:pica_comic/foundation/image_translation/translation_config.dart';
import 'package:pica_comic/foundation/image_translation/translation_service.dart';

Future<void> showTranslationActivityWindow(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (dialogCtx) => const _TranslationActivityDialog(),
  );
}

class _TranslationActivityDialog extends StatefulWidget {
  const _TranslationActivityDialog();

  @override
  State<_TranslationActivityDialog> createState() =>
      _TranslationActivityDialogState();
}

class _TranslationActivityDialogState
    extends State<_TranslationActivityDialog> {
  Timer? _tickTimer;

  @override
  void initState() {
    super.initState();
    TranslationActivityTracker.instance.addListener(_refresh);
    ImageTranslationService.instance.addListener(_refresh);
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted &&
          (TranslationActivityTracker.instance.jobs.isNotEmpty ||
              ImageTranslationService.instance.activeCount > 0)) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    TranslationActivityTracker.instance.removeListener(_refresh);
    ImageTranslationService.instance.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  String _formatTime(DateTime t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    final ss = t.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  String _formatElapsed(DateTime startedAt) {
    final s = DateTime.now().difference(startedAt).inSeconds;
    if (s < 60) return '${s}s';
    final m = s ~/ 60;
    final rem = s % 60;
    return '${m}m${rem.toString().padLeft(2, '0')}s';
  }

  String _formatDuration(int ms) {
    if (ms < 1000) return '${ms}ms';
    return '${(ms / 1000).toStringAsFixed(1)}s';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tracker = TranslationActivityTracker.instance;
    final service = ImageTranslationService.instance;
    final jobs = tracker.jobs;
    final logs = tracker.logs;
    final activeCount = tracker.activeJobCount > service.activeCount
        ? tracker.activeJobCount
        : service.activeCount;
    final queuedCount = tracker.queuedJobCount > service.queuedCount
        ? tracker.queuedJobCount
        : service.queuedCount;
    final isRunning = activeCount > 0 || queuedCount > 0;
    final engineLabel = TranslationActivityTracker.currentEngineLabel();
    final gpuEnabled = OrtRuntime.isDirectMlAvailable && TranslationConfig.useGpu;
    final hwLabel = gpuEnabled ? 'DirectML GPU' : 'CPU';
    final hwColor = gpuEnabled ? Colors.green : cs.onSurfaceVariant;

    final statusColor = activeCount > 0
        ? Colors.green
        : queuedCount > 0
            ? cs.tertiary
            : cs.outline;
    final statusText = isRunning
        ? '正在翻译（$activeCount 进行中 · $queuedCount 排队）'
        : '当前空闲';

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      title: Row(
        children: [
          const Icon(Icons.monitor_heart_outlined, size: 22),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('翻译处理窗口', style: TextStyle(fontSize: 17)),
          ),
          IconButton(
            tooltip: '关闭',
            icon: const Icon(Icons.close, size: 20),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isRunning
                      ? statusColor.withValues(alpha: 0.5)
                      : cs.outlineVariant,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: statusColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          statusText,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                '当前引擎：$engineLabel',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            _HwBadge(
                              label: hwLabel,
                              color: hwColor,
                              background: gpuEnabled
                                  ? Colors.green.withValues(alpha: 0.14)
                                  : cs.surfaceContainerHighest,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (isRunning)
                    TextButton(
                      onPressed: service.cancelAll,
                      child: const Text('全部取消'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '活跃任务 (${jobs.length})',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Container(
              constraints: const BoxConstraints(maxHeight: 196),
              decoration: BoxDecoration(
                border: Border.all(color: cs.outlineVariant),
                borderRadius: BorderRadius.circular(10),
              ),
              child: jobs.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          '暂无进行中或排队中的翻译任务',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: jobs.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, idx) {
                        final job = jobs[idx];
                        final pct = job.progress == null
                            ? null
                            : '${(job.progress! * 100).round()}%';
                        final provider = job.providerLabel;
                        final isProviderGpu =
                            provider != null && provider.contains('GPU');
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  job.stage == TranslationJobStage.queued
                                      ? Icon(
                                          Icons.schedule_outlined,
                                          size: 16,
                                          color: cs.tertiary,
                                        )
                                      : SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: cs.primary,
                                          ),
                                        ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '${job.pageLabel} · ${job.stage.label}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  if (provider != null && provider.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    _HwBadge(
                                      label: provider,
                                      color: isProviderGpu
                                          ? Colors.green
                                          : cs.onSurfaceVariant,
                                      background: isProviderGpu
                                          ? Colors.green.withValues(alpha: 0.14)
                                          : cs.surfaceContainerHighest,
                                    ),
                                  ],
                                  if (pct != null) ...[
                                    const SizedBox(width: 6),
                                    Text(
                                      pct,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: cs.primary,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: 6),
                                  Text(
                                    _formatElapsed(job.startedAt),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: cs.onSurfaceVariant,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.cancel_outlined,
                                      size: 18,
                                    ),
                                    tooltip: '取消翻译',
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                      minWidth: 28,
                                      minHeight: 28,
                                    ),
                                    onPressed: () =>
                                        service.cancelTask(job.cacheKey),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: LinearProgressIndicator(
                                  value: job.stage == TranslationJobStage.queued
                                      ? 0.0
                                      : job.progress,
                                  minHeight: 4,
                                  backgroundColor: cs.surfaceContainerHighest,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  _StageStepper(stage: job.stage),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      [
                                        if (job.detail != null &&
                                            job.detail!.isNotEmpty)
                                          job.detail!,
                                        if (job.comicTitle.isNotEmpty)
                                          job.comicTitle,
                                        job.engineLabel,
                                      ].join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.right,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '处理日志 (${logs.length})',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: logs.isEmpty ? null : tracker.clearLogs,
                  icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                  label: const Text('清空日志'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLowest,
                  border: Border.all(color: cs.outlineVariant),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: logs.isEmpty
                    ? Center(
                        child: Text(
                          '暂无日志记录',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: logs.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final entry = logs[idx];
                          final (icon, color) = switch (entry.level) {
                            TranslationLogLevel.success => (
                                Icons.check_circle_outline,
                                Colors.green,
                              ),
                            TranslationLogLevel.warning => (
                                Icons.warning_amber_rounded,
                                cs.tertiary,
                              ),
                            TranslationLogLevel.error => (
                                Icons.error_outline,
                                cs.error,
                              ),
                            TranslationLogLevel.info => (
                                Icons.info_outline,
                                cs.primary,
                              ),
                          };
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(icon, size: 15, color: color),
                                const SizedBox(width: 6),
                                Text(
                                  _formatTime(entry.timestamp),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: cs.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '[${entry.pageLabel}] ${entry.message}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                if (entry.durationMs != null) ...[
                                  const SizedBox(width: 6),
                                  Text(
                                    _formatDuration(entry.durationMs!),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('确定'),
        ),
      ],
    );
  }
}

class _HwBadge extends StatelessWidget {
  const _HwBadge({
    required this.label,
    required this.color,
    required this.background,
  });

  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _StageStepper extends StatelessWidget {
  const _StageStepper({required this.stage});

  final TranslationJobStage stage;

  int get _activeStep => switch (stage) {
        TranslationJobStage.queued => -1,
        TranslationJobStage.ocr => 0,
        TranslationJobStage.translating => 1,
        TranslationJobStage.rendering => 2,
        TranslationJobStage.done => 3,
        TranslationJobStage.failed => -1,
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = _activeStep;
    const labels = ['1. 识别', '2. 翻译', '3. 嵌字'];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < labels.length; i++) ...[
          if (i > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Text(
                '→',
                style: TextStyle(
                  fontSize: 10,
                  color: i <= active ? cs.primary : cs.outline,
                ),
              ),
            ),
          Text(
            labels[i],
            style: TextStyle(
              fontSize: 10,
              fontWeight: i == active ? FontWeight.w700 : FontWeight.w500,
              color: i < active
                  ? Colors.green
                  : i == active
                      ? cs.primary
                      : cs.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          ),
        ],
      ],
    );
  }
}
