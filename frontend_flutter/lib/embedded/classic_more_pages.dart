import 'dart:async' show unawaited;
import 'dart:io' show Platform;
import 'package:url_launcher/url_launcher.dart';
import 'package:pica_comic/foundation/bangumi.dart' show Bangumi;
import 'package:pica_comic/foundation/community_recommendations.dart';
import 'package:pica_comic/foundation/rating_title.dart';
import 'classic_browse_pages.dart' show classicSourceEnabled;
import 'package:pica_comic/suwayomi/suwayomi_calendar_page.dart'
    show MangaUpdateEstimate;
import 'package:pica_comic/suwayomi/suwayomi_models.dart'
    show SuwayomiChapter, SuwayomiManga;
import 'package:pica_comic/suwayomi/suwayomi_recommendations_page.dart'
    show RecommendationRanker;
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:pica_comic/suwayomi/suwayomi_stats_page.dart'
    show readingActivityCard;
import '../suwayomi/gamepad_file_browser.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/embedded/classic_ui.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';
import '../suwayomi/gamepad_console.dart';
import '../suwayomi/gamepad_focus.dart';
import '../suwayomi/xbox_gamepad_service.dart';

Offset _centerOf(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return Offset.zero;
  return box.localToGlobal(box.size.center(Offset.zero));
}

Widget _wrapConsolePage(
  BuildContext context, {
  required String title,
  required Widget body,
  Widget? pcChild,
  List<Widget>? headerStatus,
  List<({String label, IconData icon, int? badge})>? tabs,
  int? activeTab,
  ValueChanged<int>? onSelectTab,
  String confirmHint = '确认',
  String? secondaryHint,
  List<(String, String)>? extraHints,
}) {
  return ValueListenableBuilder<bool>(
    valueListenable: XboxGamepadService.instance.console,
    builder: (context, isConsole, _) {
      if (!isConsole) return pcChild ?? body;
      return PadShell(
        pageTitle: title,
        onBack: () => Navigator.of(context).maybePop(),
        headerStatus: headerStatus,
        tabs: tabs,
        activeTab: activeTab,
        onSelectTab: onSelectTab,
        confirmHint: confirmHint,
        secondaryHint: secondaryHint,
        extraHints: extraHints
            ?.map((e) => (key: e.$1, label: e.$2, color: null as Color?))
            .toList(),
        child: body,
      );
    },
  );
}

Widget _consolePillButton(
  BuildContext context, {
  required IconData icon,
  required String label,
  required VoidCallback? onTap,
  bool active = false,
  bool destructive = false,
  bool preferred = false,
}) {
  final c = Theme.of(context).colorScheme;
  final enabled = onTap != null;
  final bg = destructive
      ? c.errorContainer.withValues(alpha: 0.72)
      : active
          ? c.primary
          : c.surfaceContainerHigh;
  final fg = destructive
      ? c.onErrorContainer
      : active
          ? c.onPrimary
          : c.onSurface;
  return PadTile(
    preferred: preferred,
    onTap: onTap ?? () {},
    child: Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active
                ? c.primary
                : destructive
                    ? c.error.withValues(alpha: 0.35)
                    : c.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: fg),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Full-page download queue styled in old Yomihime's grouped-card aesthetic.
class EmbeddedDownloadQueuePage extends StatefulWidget {
  const EmbeddedDownloadQueuePage({
    super.key,
    required this.library,
    this.onNotice,
  });

  final Library library;
  final void Function(String message)? onNotice;

  @override
  State<EmbeddedDownloadQueuePage> createState() =>
      _EmbeddedDownloadQueuePageState();
}

class _EmbeddedDownloadQueuePageState extends State<EmbeddedDownloadQueuePage> {
  String _queueFilter = 'all';
  String _term = '';
  Future<void> _openConsoleTaskMenu(DownloadTask t) async {
    final lib = widget.library;
    final movable = t.status != 'downloading';
    final items = <PadMenuItem>[
      if (movable) ...[
        (
          label: '置顶',
          icon: Icons.vertical_align_top_rounded,
          run: () {
            if (lib.downloadQueue.contains(t)) {
              lib.moveDownloadToTop(t.chapterId);
            }
          },
        ),
        (
          label: '上移',
          icon: Icons.arrow_upward_rounded,
          run: () {
            if (lib.downloadQueue.contains(t)) {
              lib.reorderDownloadVisible(t.chapterId, -1);
            }
          },
        ),
        (
          label: '下移',
          icon: Icons.arrow_downward_rounded,
          run: () {
            if (lib.downloadQueue.contains(t)) {
              lib.reorderDownloadVisible(t.chapterId, 1);
            }
          },
        ),
        (
          label: '队尾',
          icon: Icons.vertical_align_bottom_rounded,
          run: () {
            if (lib.downloadQueue.contains(t)) {
              lib.moveDownloadToEnd(t.chapterId);
            }
          },
        ),
      ],
      if (t.status == 'failed')
        (
          label: '重试',
          icon: Icons.refresh_rounded,
          run: () {
            if (lib.downloadQueue.contains(t)) {
              _retryTask(t);
            }
          },
        ),
      (
        label: '复制标题',
        icon: Icons.copy_rounded,
        run: () {
          copyMangaTitle(context, t.bookTitle);
        },
      ),
      (
        label: '移出队列',
        icon: Icons.close_rounded,
        run: () {
          if (lib.downloadQueue.contains(t)) {
            lib.cancelDownload(t.chapterId);
          }
        },
      ),
    ];
    final picked = await showPadMenu(
      context,
      items,
      active: items.first.label,
    );
    if (!mounted || picked == null) return;
    picked.run();
  }

  Future<void> _taskMenu(Offset point, DownloadTask t) async {
    if (XboxGamepadService.instance.console.value) {
      await _openConsoleTaskMenu(t);
      return;
    }
    final movable = t.status != 'downloading';
    final choice = await showClassicContextMenu(context, point, [
      if (movable) ...[
        const SuwayomiMenuItem(
            value: 'top', label: '移至队首', icon: Icons.vertical_align_top),
        const SuwayomiMenuItem(
            value: 'up', label: '上移', icon: Icons.arrow_upward),
        const SuwayomiMenuItem(
            value: 'down', label: '下移', icon: Icons.arrow_downward),
        const SuwayomiMenuItem(
            value: 'bottom', label: '移到队尾', icon: Icons.vertical_align_bottom),
      ],
      if (t.status == 'failed')
        const SuwayomiMenuItem(
            value: 'retry', label: '重试', icon: Icons.refresh),
      const SuwayomiMenuItem(value: 'copy', label: '复制标题', icon: Icons.copy),
      const SuwayomiMenuItem(
          value: 'remove',
          label: '移出队列',
          icon: Icons.close,
          destructive: true,
          dividerBefore: true),
    ]);
    if (!mounted || choice == null) return;
    final lib = widget.library;
    if (!lib.downloadQueue.contains(t)) return;
    switch (choice) {
      case 'top':
        lib.moveDownloadToTop(t.chapterId);
      case 'up':
        lib.reorderDownloadVisible(t.chapterId, -1);
      case 'down':
        lib.reorderDownloadVisible(t.chapterId, 1);
      case 'bottom':
        lib.moveDownloadToEnd(t.chapterId);
      case 'retry':
        await _retryTask(t);
      case 'copy':
        await copyMangaTitle(context, t.bookTitle);
      case 'remove':
        lib.cancelDownload(t.chapterId);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.library.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant EmbeddedDownloadQueuePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      oldWidget.library.removeListener(_onChanged);
      widget.library.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    widget.library.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _notice(String msg) {
    if (widget.onNotice != null) {
      widget.onNotice!(msg);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _retryTask(DownloadTask task) async {
    try {
      final book = widget.library.book(task.bookId);
      final chapters = widget.library.chapters(task.bookId);
      final ch = chapters.firstWhere((c) => c['id'] == task.chapterId);
      widget.library.cancelDownload(task.chapterId);
      widget.library.enqueueDownload(book, ch);
      _notice('已重新加入下载队列');
    } catch (e) {
      _notice('重试失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    final cs = Theme.of(context).colorScheme;
    final queue = lib.downloadQueue;
    final visible = queue.indexed
        .where((e) =>
            (_queueFilter == 'all' || e.$2.status == _queueFilter) &&
            ('${e.$2.bookTitle} ${e.$2.chapterName}')
                .toLowerCase()
                .contains(_term))
        .toList();
    final failed = queue.where((t) => t.status == 'failed').toList();
    final paused = lib.downloadsPaused;
    final minMovable =
        queue.lastIndexWhere((t) => t.status == 'downloading') + 1;

    final pcScaffold = Scaffold(
      appBar: AppBar(
        title: const Text('下载队列'),
        actions: [
          IconButton(
            tooltip: paused ? '恢复全部下载' : '暂停全部下载',
            icon: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
            onPressed: queue.isEmpty
                ? null
                : () {
                    if (paused) {
                      lib.resumeDownloads();
                    } else {
                      lib.pauseDownloads();
                    }
                  },
          ),
          if (failed.isNotEmpty) ...[
            IconButton(
                tooltip: '重试全部失败项',
                icon: const Icon(Icons.refresh),
                onPressed: () async {
                  for (final t in failed) {
                    if (!mounted) break;
                    await _retryTask(t);
                  }
                }),
            IconButton(
                tooltip: '清除失败项',
                icon: const Icon(Icons.clear_all),
                onPressed: () {
                  for (final t in failed) {
                    lib.cancelDownload(t.chapterId);
                  }
                }),
          ],
          IconButton(
            tooltip: '清空排队与失败项',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: queue.isEmpty
                ? null
                : () {
                    for (final t in queue) {
                      if (t.status != 'downloading') {
                        lib.cancelDownload(t.chapterId);
                      }
                    }
                    _notice('已清空排队中的下载任务');
                  },
          ),
        ],
      ),
      body: queue.isEmpty
          ? classicEmptyState(
              context,
              icon: Icons.downloading_outlined,
              title: '下载队列为空',
              subtitle: '在漫画详情页或更新列表中点击下载即可加入队列。',
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  children: [
                    Row(
                      children: [
                        classicMetaPill(
                          context,
                          '共 ${queue.length} 项',
                          bg: cs.primaryContainer,
                          fg: cs.onPrimaryContainer,
                        ),
                        const SizedBox(width: 8),
                        if (paused)
                          classicMetaPill(
                            context,
                            '已暂停',
                            bg: cs.tertiaryContainer,
                            fg: cs.onTertiaryContainer,
                            icon: Icons.pause_rounded,
                          ),
                        const Spacer(),
                        Text(
                          '章节并发 ${lib.effectiveDownloadChapters} · 图片线程 ${lib.effectiveGlobalImageConcurrency}',
                          style: Theme.of(context)
                              .textTheme
                              .labelSmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                        onChanged: (v) =>
                            setState(() => _term = v.trim().toLowerCase()),
                        decoration: const InputDecoration(
                            hintText: '搜索漫画或章节',
                            prefixIcon: Icon(Icons.search))),
                    Wrap(spacing: 8, children: [
                      for (final (value, label) in const [
                        ('all', '全部'),
                        ('queued', '排队中'),
                        ('downloading', '下载中'),
                        ('paused', '已暂停'),
                        ('failed', '失败')
                      ])
                        ChoiceChip(
                            label: Text(label),
                            selected: _queueFilter == value,
                            onSelected: (_) =>
                                setState(() => _queueFilter = value)),
                    ]),
                    if (visible.isEmpty)
                      const Text('没有匹配的下载任务')
                    else
                      for (final (i, t) in visible)
                        Builder(
                          key: ValueKey(t.chapterId),
                          builder: (context) {
                            Widget tile(BuildContext context) => _buildTaskTile(
                                context, lib, t, i, queue.length, minMovable);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: GestureDetector(
                                onSecondaryTapUp: (d) =>
                                    _taskMenu(d.globalPosition, t),
                                onLongPress: () =>
                                    _taskMenu(_centerOf(context), t),
                                child: classicGroupCard(context, children: [
                                  if (t.status == 'downloading')
                                    ListenableBuilder(
                                      listenable: lib.downloadProgress,
                                      builder: (context, _) => tile(context),
                                    )
                                  else
                                    tile(context),
                                ]),
                              ),
                            );
                          },
                        ),
                  ],
                ),
              ),
            ),
    );

    final consoleBody = queue.isEmpty
        ? classicEmptyState(
            context,
            icon: Icons.downloading_outlined,
            title: '下载队列为空',
            subtitle: '在漫画详情页或更新列表中点击下载即可加入队列。',
          )
        : Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _consolePillButton(
                        context,
                        icon: paused
                            ? Icons.play_arrow_rounded
                            : Icons.pause_rounded,
                        label: paused ? '继续' : '暂停',
                        active: paused,
                        preferred: visible.isEmpty,
                        onTap: () {
                          if (paused) {
                            lib.resumeDownloads();
                          } else {
                            lib.pauseDownloads();
                          }
                        },
                      ),
                      if (failed.isNotEmpty)
                        _consolePillButton(
                          context,
                          icon: Icons.refresh_rounded,
                          label: '重试失败',
                          onTap: () async {
                            for (final t in failed) {
                              if (!mounted) break;
                              await _retryTask(t);
                            }
                          },
                        ),
                      _consolePillButton(
                        context,
                        icon: Icons.delete_sweep_outlined,
                        label: '清空队列',
                        destructive: true,
                        onTap: () {
                          for (final t in queue) {
                            if (t.status != 'downloading') {
                              lib.cancelDownload(t.chapterId);
                            }
                          }
                          _notice('已清空排队中的下载任务');
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (value, label) in const [
                        ('all', '全部'),
                        ('queued', '排队中'),
                        ('downloading', '下载中'),
                        ('paused', '已暂停'),
                        ('failed', '失败'),
                      ])
                        _consolePillButton(
                          context,
                          icon: _queueFilter == value
                              ? Icons.check_rounded
                              : Icons.filter_list_rounded,
                          label: label,
                          active: _queueFilter == value,
                          onTap: () => setState(() => _queueFilter = value),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (visible.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Text('没有匹配的下载任务'),
                    )
                  else
                    for (var idx = 0; idx < visible.length; idx++)
                      Builder(
                        key: ValueKey('console-${visible[idx].$2.chapterId}'),
                        builder: (context) {
                          final t = visible[idx].$2;
                          Widget row(BuildContext context) =>
                              _buildConsoleTaskTile(
                                context,
                                t,
                                preferred: idx == 0,
                              );
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: t.status == 'downloading'
                                ? ListenableBuilder(
                                    listenable: lib.downloadProgress,
                                    builder: (context, _) => row(context),
                                  )
                                : row(context),
                          );
                        },
                      ),
                ],
              ),
            ),
          );

    return _wrapConsolePage(
      context,
      title: '下载队列',
      pcChild: pcScaffold,
      body: consoleBody,
      confirmHint: '操作',
      secondaryHint: '菜单',
      headerStatus: [
        classicMetaPill(
          context,
          '共 ${queue.length} 项',
          bg: cs.primaryContainer,
          fg: cs.onPrimaryContainer,
        ),
        if (paused)
          classicMetaPill(
            context,
            '已暂停',
            bg: cs.tertiaryContainer,
            fg: cs.onTertiaryContainer,
            icon: Icons.pause_rounded,
          ),
      ],
    );
  }

  Widget _buildConsoleTaskTile(
    BuildContext context,
    DownloadTask t, {
    bool preferred = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isDownloading = t.status == 'downloading';
    final isFailed = t.status == 'failed';
    final statusLabel = switch (t.status) {
      'downloading' => '下载中',
      'queued' => '排队中',
      'paused' => '已暂停',
      'failed' => '失败',
      _ => t.status,
    };
    final statusColor = isFailed
        ? cs.errorContainer
        : isDownloading
            ? cs.primaryContainer
            : cs.secondaryContainer;
    final statusFg = isFailed
        ? cs.onErrorContainer
        : isDownloading
            ? cs.onPrimaryContainer
            : cs.onSecondaryContainer;

    return PadTile(
      preferred: preferred,
      onTap: () => _openConsoleTaskMenu(t),
      onHold: () => _openConsoleTaskMenu(t),
      child: Container(
        constraints: const BoxConstraints(minHeight: 72),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            classicIconBadge(
              context,
              isFailed
                  ? Icons.error_outline_rounded
                  : isDownloading
                      ? Icons.downloading_rounded
                      : t.status == 'paused'
                          ? Icons.pause_circle_outline_rounded
                          : Icons.schedule_rounded,
              color: isFailed ? cs.error : (isDownloading ? cs.primary : null),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${t.bookTitle} · ${t.chapterName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      classicMetaPill(
                        context,
                        statusLabel,
                        bg: statusColor,
                        fg: statusFg,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          isFailed && (t.error ?? '').isNotEmpty
                              ? t.error!
                              : '${(t.progress.clamp(0.0, 1.0) * 100).round()}%',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: isFailed ? cs.error : cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (isDownloading) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        minHeight: 5,
                        value: t.progress.clamp(0.0, 1.0).toDouble(),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Icon(Icons.more_horiz_rounded, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  Widget _buildTaskTile(
    BuildContext context,
    Library lib,
    DownloadTask t,
    int index,
    int total,
    int minMovable,
  ) {
    final cs = Theme.of(context).colorScheme;
    final isDownloading = t.status == 'downloading';
    final isFailed = t.status == 'failed';
    final statusLabel = switch (t.status) {
      'downloading' => '下载中',
      'queued' => '排队中',
      'paused' => '已暂停',
      'failed' => '失败',
      _ => t.status,
    };
    final statusColor = isFailed
        ? cs.errorContainer
        : isDownloading
            ? cs.primaryContainer
            : cs.secondaryContainer;
    final statusFg = isFailed
        ? cs.onErrorContainer
        : isDownloading
            ? cs.onPrimaryContainer
            : cs.onSecondaryContainer;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      leading: classicIconBadge(
        context,
        isFailed
            ? Icons.error_outline_rounded
            : isDownloading
                ? Icons.downloading_rounded
                : t.status == 'paused'
                    ? Icons.pause_circle_outline_rounded
                    : Icons.schedule_rounded,
        color: isFailed ? cs.error : (isDownloading ? cs.primary : null),
      ),
      title: Text(
        '${t.bookTitle} · ${t.chapterName}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isDownloading && t.route.isNotEmpty)
            Text(t.route, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          Row(
            children: [
              classicMetaPill(context, statusLabel,
                  bg: statusColor, fg: statusFg),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isFailed && (t.error ?? '').isNotEmpty
                      ? t.error!
                      : '${(t.progress.clamp(0.0, 1.0) * 100).round()}%',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: isFailed ? cs.error : cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          if (isDownloading) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                minHeight: 4,
                value: t.progress.clamp(0.0, 1.0).toDouble(),
              ),
            ),
          ],
        ],
      ),
      trailing: Wrap(
        spacing: 0,
        children: [
          if (isFailed)
            IconButton(
              tooltip: '重试',
              icon: const Icon(Icons.refresh_rounded, size: 20),
              onPressed: () => _retryTask(t),
            ),
          IconButton(
            tooltip: '置顶',
            icon: const Icon(Icons.vertical_align_top_rounded, size: 20),
            onPressed: (isDownloading || index <= minMovable)
                ? null
                : () => lib.moveDownloadToTop(t.chapterId),
          ),
          IconButton(
            tooltip: '上移',
            icon: const Icon(Icons.arrow_upward_rounded, size: 20),
            onPressed: (isDownloading || index <= minMovable)
                ? null
                : () => lib.reorderDownloadVisible(t.chapterId, -1),
          ),
          IconButton(
            tooltip: '下移',
            icon: const Icon(Icons.arrow_downward_rounded, size: 20),
            onPressed: (isDownloading || index >= total - 1)
                ? null
                : () => lib.reorderDownloadVisible(t.chapterId, 1),
          ),
          IconButton(
              tooltip: '移到队尾',
              icon: const Icon(Icons.vertical_align_bottom, size: 20),
              onPressed: isDownloading || index >= total - 1
                  ? null
                  : () => lib.moveDownloadToEnd(t.chapterId)),
          IconButton(
            tooltip: '取消下载',
            icon: const Icon(Icons.close_rounded, size: 20),
            onPressed: () => lib.cancelDownload(t.chapterId),
          ),
        ],
      ),
    );
  }
}

/// Full-page list of books with downloaded offline chapters.
class EmbeddedDownloadedMangasPage extends StatefulWidget {
  const EmbeddedDownloadedMangasPage({
    super.key,
    required this.library,
    required this.onOpenBook,
    this.onNotice,
  });

  final Library library;
  final Future<void> Function(int bookId) onOpenBook;
  final void Function(String message)? onNotice;

  @override
  State<EmbeddedDownloadedMangasPage> createState() =>
      _EmbeddedDownloadedMangasPageState();
}

class _EmbeddedDownloadedMangasPageState
    extends State<EmbeddedDownloadedMangasPage> {
  Object? _groupsCacheKey;
  List<({JsonMap book, int count, List<int> chapterIds})> _cachedGroups =
      const [];

  int _dbTotalChanges() {
    final rows = widget.library.db.select('SELECT total_changes() AS c');
    if (rows.isEmpty) return 0;
    return (rows.first['c'] as int?) ?? 0;
  }

  @override
  void initState() {
    super.initState();
    widget.library.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant EmbeddedDownloadedMangasPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      oldWidget.library.removeListener(_onChanged);
      widget.library.addListener(_onChanged);
      _groupsCacheKey = null;
    }
  }

  @override
  void dispose() {
    widget.library.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _refreshGroups() {
    if (mounted) {
      setState(() {
        _groupsCacheKey = null;
      });
    }
  }

  void _notice(String msg) {
    if (widget.onNotice != null) {
      widget.onNotice!(msg);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  List<({JsonMap book, int count, List<int> chapterIds})> _loadGroups() {
    final lib = widget.library;
    final data = lib.rows('''
      SELECT c.id AS chapterId, c.book AS bookId,
             b.id, b.source, b.url, b.title, b.cover, b.favorite
      FROM chapters c
      JOIN books b ON c.book = b.id
      WHERE c.offline IS NOT NULL AND c.book IN (${lib.visibleBookIdsSql})
      ORDER BY b.title COLLATE NOCASE ASC, c.ordinal ASC
    ''');
    final map = <int, ({JsonMap book, List<int> ids})>{};
    for (final row in data) {
      final bookId = row['bookId'] as int;
      final chId = row['chapterId'] as int;
      final existing = map[bookId];
      if (existing != null) {
        existing.ids.add(chId);
      } else {
        map[bookId] = (
          book: <String, dynamic>{
            'id': bookId,
            'source': row['source'],
            'url': row['url'],
            'title': row['title'] ?? '',
            'cover': row['cover'] ?? '',
            'favorite': row['favorite'] ?? 0,
          },
          ids: <int>[chId],
        );
      }
    }
    return map.values
        .map((e) => (book: e.book, count: e.ids.length, chapterIds: e.ids))
        .toList();
  }

  Future<void> _openConsoleBookMenu(JsonMap book, List<int> ids) async {
    final lib = widget.library;
    final items = <PadMenuItem>[
      (
        label: '打开详情',
        icon: Icons.open_in_new_rounded,
        run: () {
          if (!lib.isBookHidden(book['id'])) {
            widget.onOpenBook(book['id'] as int);
          }
        },
      ),
      (
        label: '打开目录',
        icon: Icons.folder_open_outlined,
        run: () async {
          try {
            final error = await openClassicDirectory(
              lib.downloadedBookDirectory(book['id'] as int),
            );
            if (mounted && error != null) _notice(error);
          } catch (e) {
            if (mounted) _notice('操作失败：$e');
          }
        },
      ),
      (
        label: '复制标题',
        icon: Icons.copy_rounded,
        run: () {
          copyMangaTitle(context, (book['title'] ?? '').toString());
        },
      ),
      (
        label: '删除离线',
        icon: Icons.delete_outline_rounded,
        run: () {
          _deleteBookOffline(book, ids);
        },
      ),
    ];
    final picked = await showPadMenu(
      context,
      items,
      active: items.first.label,
    );
    if (!mounted || picked == null) return;
    picked.run();
  }

  Future<void> _bookMenu(
      BuildContext ctx, Offset position, JsonMap book, List<int> ids) async {
    if (XboxGamepadService.instance.console.value) {
      await _openConsoleBookMenu(book, ids);
      return;
    }
    final choice = await showClassicContextMenu(ctx, position, const [
      SuwayomiMenuItem(value: 'open', label: '打开详情', icon: Icons.open_in_new),
      SuwayomiMenuItem(
          value: 'export', label: '导出', icon: Icons.drive_file_move_outlined),
      SuwayomiMenuItem(
          value: 'folder', label: '打开文件目录', icon: Icons.folder_open_outlined),
      SuwayomiMenuItem(
          value: 'copy', label: '复制标题', icon: Icons.copy, dividerBefore: true),
      SuwayomiMenuItem(
          value: 'delete',
          label: '删除已下载章节',
          icon: Icons.delete_outline,
          destructive: true),
    ]);
    if (!mounted || choice == null || widget.library.isBookHidden(book['id'])) {
      return;
    }
    final lib = widget.library;
    try {
      switch (choice) {
        case 'open':
          await widget.onOpenBook(book['id']);
        case 'delete':
          await _deleteBookOffline(book, ids);
        case 'copy':
          await copyMangaTitle(context, book['title']);
        case 'folder':
          final error = await openClassicDirectory(
              lib.downloadedBookDirectory(book['id'] as int));
          if (mounted && error != null) _notice(error);
        case 'export':
          final path = await pickDirectoryAdaptive(
            context,
            title: '选择导出目标目录',
          );
          if (path == null || !mounted) return;
          var count = 0;
          final selected = ids.toSet();
          for (final ch in lib.chapters(book['id'])) {
            if (!selected.contains(ch['id'])) continue;
            await lib.exportChapterCbz(book, ch, targetDir: path);
            count++;
          }
          _notice('已导出 $count 话到 $path');
      }
    } catch (e) {
      _notice('操作失败：$e');
    }
  }

  Future<void> _deleteBookOffline(
    JsonMap book,
    List<int> chapterIds,
  ) async {
    final title = (book['title'] ?? '').toString();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除离线章节'),
        content: Text('确定删除「$title」的 ${chapterIds.length} 个已下载章节吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    try {
      await widget.library.batchDeleteOffline(chapterIds);
      if (mounted) _notice('已删除「$title」的离线章节');
    } catch (e) {
      if (mounted) _notice('删除失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    final cs = Theme.of(context).colorScheme;
    final cacheKey = (_dbTotalChanges(), lib.visibleBookIdsSql);
    if (_groupsCacheKey != cacheKey) {
      _cachedGroups = _loadGroups();
      _groupsCacheKey = cacheKey;
    }
    final groups = _cachedGroups;
    final totalChapters = groups.fold<int>(0, (s, g) => s + g.count);

    final pcScaffold = Scaffold(
      appBar: AppBar(title: const Text('已下载漫画'), actions: [
        IconButton(
            tooltip: '刷新',
            onPressed: _refreshGroups,
            icon: const Icon(Icons.refresh))
      ]),
      body: groups.isEmpty
          ? classicEmptyState(
              context,
              icon: Icons.download_done_outlined,
              title: '暂无已下载章节',
              subtitle: '离线下载的章节会按作品汇总在此处，卸载插件后仍可继续阅读。',
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  children: [
                    Row(
                      children: [
                        classicMetaPill(
                          context,
                          '${groups.length} 部作品 · $totalChapters 话',
                          bg: cs.secondaryContainer,
                          fg: cs.onSecondaryContainer,
                          icon: Icons.offline_pin_outlined,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    classicGroupCard(
                      context,
                      children: [
                        for (final g in groups)
                          Builder(
                            builder: (tileCtx) => GestureDetector(
                              onSecondaryTapUp: (d) => _bookMenu(context,
                                  d.globalPosition, g.book, g.chapterIds),
                              onLongPress: () => _bookMenu(context,
                                  _centerOf(tileCtx), g.book, g.chapterIds),
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 6,
                                ),
                                leading: classicCoverThumb(
                                  context,
                                  lib,
                                  g.book,
                                  width: 44,
                                  height: 62,
                                  radius: 8,
                                ),
                                title: Text(
                                  (g.book['title'] ?? '').toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Row(
                                    children: [
                                      classicMetaPill(
                                        context,
                                        '已下载 ${g.count} 话',
                                        bg: const Color(0xFF1F6F36),
                                        fg: Colors.white,
                                      ),
                                      const SizedBox(width: 6),
                                      classicMetaPill(
                                        context,
                                        g.book['source'] == 'local'
                                            ? '本地'
                                            : (g.book['source'] ?? '')
                                                .toString(),
                                      ),
                                    ],
                                  ),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: '删除离线章节',
                                      icon: Icon(
                                        Icons.delete_outline_rounded,
                                        color: cs.error,
                                      ),
                                      onPressed: () => _deleteBookOffline(
                                          g.book, g.chapterIds),
                                    ),
                                    Builder(
                                        builder: (ctx) => IconButton(
                                            tooltip: '漫画操作',
                                            icon: const Icon(Icons.more_vert),
                                            onPressed: () {
                                              final box = ctx.findRenderObject()
                                                  as RenderBox;
                                              _bookMenu(
                                                  ctx,
                                                  box.localToGlobal(box.size
                                                      .center(Offset.zero)),
                                                  g.book,
                                                  g.chapterIds);
                                            })),
                                  ],
                                ),
                                onTap: () =>
                                    widget.onOpenBook(g.book['id'] as int),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
    );

    final consoleBody = groups.isEmpty
        ? classicEmptyState(
            context,
            icon: Icons.download_done_outlined,
            title: '暂无已下载章节',
            subtitle: '离线下载的章节会按作品汇总在此处，卸载插件后仍可继续阅读。',
          )
        : Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _consolePillButton(
                        context,
                        icon: Icons.refresh_rounded,
                        label: '刷新列表',
                        onTap: _refreshGroups,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  for (var idx = 0; idx < groups.length; idx++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: PadTile(
                        preferred: idx == 0,
                        onTap: () =>
                            widget.onOpenBook(groups[idx].book['id'] as int),
                        onHold: () => _openConsoleBookMenu(
                          groups[idx].book,
                          groups[idx].chapterIds,
                        ),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 76),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            children: [
                              classicCoverThumb(
                                context,
                                lib,
                                groups[idx].book,
                                width: 46,
                                height: 64,
                                radius: 8,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      (groups[idx].book['title'] ?? '')
                                          .toString(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Row(
                                      children: [
                                        classicMetaPill(
                                          context,
                                          '已下载 ${groups[idx].count} 话',
                                          bg: const Color(0xFF1F6F36),
                                          fg: Colors.white,
                                        ),
                                        const SizedBox(width: 8),
                                        classicMetaPill(
                                          context,
                                          groups[idx].book['source'] == 'local'
                                              ? '本地'
                                              : (groups[idx].book['source'] ??
                                                      '')
                                                  .toString(),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              Icon(Icons.chevron_right_rounded,
                                  color: cs.onSurfaceVariant),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );

    return _wrapConsolePage(
      context,
      title: '已下载漫画',
      pcChild: pcScaffold,
      body: consoleBody,
      confirmHint: '详情',
      secondaryHint: '菜单',
      headerStatus: [
        classicMetaPill(
          context,
          '${groups.length} 部作品 · $totalChapters 话',
          bg: cs.secondaryContainer,
          fg: cs.onSecondaryContainer,
          icon: Icons.offline_pin_outlined,
        ),
      ],
    );
  }
}

/// Full-page reading statistics styled in old Yomihime's grouped cards.
class EmbeddedStatsPage extends StatefulWidget {
  const EmbeddedStatsPage({
    super.key,
    required this.library,
    this.onOpenBook,
  });

  final Library library;
  final Future<void> Function(int bookId)? onOpenBook;

  @override
  State<EmbeddedStatsPage> createState() => _EmbeddedStatsPageState();
}

class _EmbeddedStatsPageState extends State<EmbeddedStatsPage> {
  final ScrollController _scrollController = ScrollController();
  Object? _statsCacheKey;
  ({
    JsonMap stats,
    List<SuwayomiChapter> activity,
    List<MapEntry<String, List<JsonMap>>> groups,
    List<MapEntry<String, int>> tags,
    Map<String, int> status,
    List<JsonMap> catRows,
    int maxCat,
    List<JsonMap> srcRows,
    int maxSrc,
  })? _cachedStats;

  int _dbTotalChanges() {
    final rows = widget.library.db.select('SELECT total_changes() AS c');
    if (rows.isEmpty) return 0;
    return (rows.first['c'] as int?) ?? 0;
  }

  @override
  void initState() {
    super.initState();
    widget.library.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant EmbeddedStatsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      oldWidget.library.removeListener(_onChanged);
      widget.library.addListener(_onChanged);
      _statsCacheKey = null;
      _cachedStats = null;
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    widget.library.removeListener(_onChanged);
    super.dispose();
  }

  void _notice(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null || !mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _refreshStats() {
    if (mounted) {
      setState(() {
        _statsCacheKey = null;
        _cachedStats = null;
      });
    }
  }

  int _pickInt(JsonMap stats, String key) {
    final v = stats[key];
    return v is num ? v.toInt() : 0;
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    final cs = Theme.of(context).colorScheme;
    final cacheKey = (_dbTotalChanges(), lib.visibleBookIdsSql);
    var data = _statsCacheKey == cacheKey ? _cachedStats : null;
    if (data == null) {
      final stats = lib.readingStats();
      final activity = lib
          .rows(
              'SELECT * FROM chapters WHERE visited>0 AND book IN (${lib.visibleBookIdsSql})')
          .map(classicChapter)
          .toList();
      final books = lib.rows(
          '''SELECT b.id,m.genres,m.status FROM books b LEFT JOIN book_meta m ON b.id=m.book
             WHERE b.favorite=1 AND b.id IN (${lib.visibleBookIdsSql})''');
      final groups = lib.groupBooks(books, 'status');
      final genres = <String, int>{};
      final status = <String, int>{};
      for (final b in books) {
        for (final name in lib.bookGenres(b['genres'])) {
          genres.update(name, (n) => n + 1, ifAbsent: () => 1);
        }
        final label = switch (b['status']) {
          1 => '连载中',
          2 => '已完结',
          3 => '已授权',
          4 => '出版结束',
          5 => '已取消',
          6 => '休刊中',
          _ => '未知'
        };
        status.update(label, (n) => n + 1, ifAbsent: () => 1);
      }
      final tags = genres.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final catRows = lib.rows('''
        SELECT m.category AS name, COUNT(*) AS n
        FROM membership m
        JOIN books b ON m.book = b.id
        WHERE b.favorite = 1 AND b.id IN (${lib.visibleBookIdsSql})
        GROUP BY m.category
        ORDER BY n DESC
        LIMIT 12
      ''');
      final maxCat = catRows.fold<int>(
        1,
        (prev, r) => ((r['n'] as int?) ?? 0) > prev ? (r['n'] as int) : prev,
      );
      final srcRows = lib.rows('''
        SELECT b.source AS name, COUNT(*) AS n
        FROM books b
        WHERE b.favorite = 1 AND b.id IN (${lib.visibleBookIdsSql})
        GROUP BY b.source
        ORDER BY n DESC
        LIMIT 10
      ''');
      final maxSrc = srcRows.fold<int>(
        1,
        (prev, r) => ((r['n'] as int?) ?? 0) > prev ? (r['n'] as int) : prev,
      );
      data = (
        stats: stats,
        activity: activity,
        groups: groups,
        tags: tags,
        status: status,
        catRows: catRows,
        maxCat: maxCat,
        srcRows: srcRows,
        maxSrc: maxSrc,
      );
      _statsCacheKey = cacheKey;
      _cachedStats = data;
    }

    final stats = data.stats;
    final activity = data.activity;
    final groups = data.groups;
    final tags = data.tags;
    final status = data.status;
    final totalBooks = _pickInt(stats, 'totalBooks');
    final localBooks = _pickInt(stats, 'localBooks');
    final onlineBooks = _pickInt(stats, 'onlineBooks');
    final totalChapters = _pickInt(stats, 'totalChapters');
    final readChapters = _pickInt(stats, 'readChapters');
    final bookmarks = _pickInt(stats, 'bookmarkedChapters');
    final offlineChapters = _pickInt(stats, 'offlineChapters');
    final categoriesCount = _pickInt(stats, 'categoriesCount');
    final sourcesCount = _pickInt(stats, 'sourcesCount');
    final readRatio = totalChapters > 0
        ? (readChapters / totalChapters).clamp(0.0, 1.0)
        : 0.0;
    final catRows = data.catRows;
    final maxCat = data.maxCat;
    final srcRows = data.srcRows;
    final maxSrc = data.maxSrc;

    Widget metricCard(IconData icon, String label, String value,
        {Color? color}) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: classicCardSurface(context),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: classicSubtleBorder(context), width: 0.9),
        ),
        child: Row(
          children: [
            classicIconBadge(context, icon, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value,
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    Widget barRow(String name, int count, int maxVal, Color color) {
      final frac = maxVal > 0 ? (count / maxVal).clamp(0.0, 1.0) : 0.0;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                classicMetaPill(context, '$count'),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: frac,
                minHeight: 6,
                color: color,
              ),
            ),
          ],
        ),
      );
    }

    Widget wrapFocus(
      bool isConsole, {
      required Object focusId,
      required String notice,
      required Widget child,
      double radius = 16,
      double scale = 1.012,
    }) {
      if (!isConsole) return child;
      return PadTile(
        focusId: focusId,
        borderRadius: radius,
        focusScale: scale,
        focusElevation: true,
        onTap: () => _notice(notice),
        child: child,
      );
    }

    Widget buildStatsContent({required bool isConsole}) {
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isConsole ? 960 : 820),
          child: ListView(
            controller: _scrollController,
            primary: false,
            padding: isConsole
                ? const EdgeInsets.fromLTRB(24, 16, 24, 32)
                : const EdgeInsets.fromLTRB(16, 14, 16, 28),
            children: [
              if (isConsole) ...[
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _consolePillButton(
                      context,
                      icon: Icons.refresh_rounded,
                      label: '刷新统计',
                      preferred: true,
                      onTap: _refreshStats,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 600 ? 3 : 2;
                  final spacing = isConsole ? 14.0 : 10.0;
                  final itemW =
                      (constraints.maxWidth - spacing * (cols - 1)) / cols;
                  Widget kpi(
                    IconData icon,
                    String label,
                    String value, {
                    Color? color,
                  }) =>
                      SizedBox(
                        width: itemW,
                        child: wrapFocus(
                          isConsole,
                          focusId: ValueKey('stats-metric-$label'),
                          notice: '$label：$value',
                          radius: 14,
                          scale: 1.02,
                          child: metricCard(icon, label, value, color: color),
                        ),
                      );
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      kpi(
                        Icons.collections_bookmark_outlined,
                        '书架作品',
                        '$totalBooks',
                      ),
                      kpi(
                        Icons.menu_book_outlined,
                        '已读章节',
                        '$readChapters / $totalChapters',
                      ),
                      kpi(
                        Icons.download_done_outlined,
                        '离线章节',
                        '$offlineChapters',
                        color: const Color(0xFF1F6F36),
                      ),
                      kpi(
                        Icons.bookmark_outline_rounded,
                        '书签章节',
                        '$bookmarks',
                      ),
                      kpi(
                        Icons.folder_outlined,
                        '本地 / 在线',
                        '$localBooks / $onlineBooks',
                      ),
                      kpi(
                        Icons.label_outline_rounded,
                        '分类 / 图源',
                        '$categoriesCount / $sourcesCount',
                      ),
                    ],
                  );
                },
              ),
              SizedBox(height: isConsole ? 22 : 18),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  '总体阅读进度',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: cs.primary,
                      ),
                ),
              ),
              wrapFocus(
                isConsole,
                focusId: const ValueKey('stats-progress'),
                notice: '总体阅读进度：已完成 ${(readRatio * 100).round()}%（$readChapters / $totalChapters 话）',
                child: classicGroupCard(
                  context,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                '已完成 ${(readRatio * 100).round()}%',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const Spacer(),
                              classicMetaPill(
                                context,
                                '$readChapters / $totalChapters 话',
                                bg: cs.primaryContainer,
                                fg: cs.onPrimaryContainer,
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(99),
                            child: LinearProgressIndicator(
                              value: readRatio,
                              minHeight: 8,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: isConsole ? 22 : 18),
              wrapFocus(
                isConsole,
                focusId: const ValueKey('stats-activity'),
                notice: '阅读活跃度与连续打卡 · 已记录 ${activity.length} 条阅读',
                child: readingActivityCard(activity),
              ),
              if (groups.isNotEmpty) ...[
                SizedBox(height: isConsole ? 22 : 18),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    '阅读状态分布',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                  ),
                ),
                wrapFocus(
                  isConsole,
                  focusId: const ValueKey('stats-reading-groups'),
                  notice: groups.map((g) => '${g.key} ${g.value.length}').join(' · '),
                  child: classicGroupCard(
                    context,
                    children: [
                      for (final g in groups)
                        barRow(g.key, g.value.length, totalBooks, cs.primary),
                    ],
                  ),
                ),
              ],
              if (tags.isNotEmpty) ...[
                SizedBox(height: isConsole ? 22 : 18),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    '题材 / 标签分布 Top 15',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                  ),
                ),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final tag in tags.take(15))
                    wrapFocus(
                      isConsole,
                      focusId: ValueKey('stats-tag-${tag.key}'),
                      notice: '标签「${tag.key}」共 ${tag.value} 部作品',
                      radius: 999,
                      scale: 1.03,
                      child: Chip(label: Text('${tag.key} · ${tag.value}')),
                    ),
                ]),
              ],
              if (status.isNotEmpty) ...[
                SizedBox(height: isConsole ? 22 : 18),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    '出版状态分布',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                  ),
                ),
                wrapFocus(
                  isConsole,
                  focusId: const ValueKey('stats-status-dist'),
                  notice: status.entries.map((e) => '${e.key} ${e.value}').join(' · '),
                  child: classicGroupCard(
                    context,
                    children: [
                      for (final e in status.entries)
                        barRow(e.key, e.value, totalBooks, cs.secondary),
                    ],
                  ),
                ),
              ],
              if (catRows.isNotEmpty) ...[
                SizedBox(height: isConsole ? 22 : 18),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    '分类分布',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                  ),
                ),
                wrapFocus(
                  isConsole,
                  focusId: const ValueKey('stats-cat-dist'),
                  notice: '共 $categoriesCount 个分类',
                  child: classicGroupCard(
                    context,
                    children: [
                      for (final r in catRows)
                        barRow(
                          (r['name'] ?? '').toString(),
                          (r['n'] as int?) ?? 0,
                          maxCat,
                          cs.primary,
                        ),
                    ],
                  ),
                ),
              ],
              if (srcRows.isNotEmpty) ...[
                SizedBox(height: isConsole ? 22 : 18),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    '图源分布',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                  ),
                ),
                wrapFocus(
                  isConsole,
                  focusId: const ValueKey('stats-src-dist'),
                  notice: '共 $sourcesCount 个图源',
                  child: classicGroupCard(
                    context,
                    children: [
                      for (final r in srcRows)
                        barRow(
                          r['name'] == 'local'
                              ? '本地'
                              : (r['name'] ?? '').toString(),
                          (r['n'] as int?) ?? 0,
                          maxSrc,
                          cs.secondary,
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final pcScaffold = Scaffold(
      appBar: AppBar(title: const Text('阅读统计'), actions: [
        IconButton(
            tooltip: '刷新统计',
            onPressed: _refreshStats,
            icon: const Icon(Icons.refresh))
      ]),
      body: buildStatsContent(isConsole: false),
    );

    return _wrapConsolePage(
      context,
      title: '阅读统计',
      pcChild: pcScaffold,
      body: buildStatsContent(isConsole: true),
      confirmHint: '确认',
      headerStatus: [
        classicMetaPill(
          context,
          '$totalBooks 部作品',
          bg: cs.primaryContainer,
          fg: cs.onPrimaryContainer,
        ),
      ],
    );
  }
}

/// Full-page library update error records.
class EmbeddedUpdateErrorsPage extends StatefulWidget {
  const EmbeddedUpdateErrorsPage({
    super.key,
    required this.library,
    required this.onOpenBook,
    this.onNotice,
  });

  final Library library;
  final Future<void> Function(int bookId) onOpenBook;
  final void Function(String message)? onNotice;

  @override
  State<EmbeddedUpdateErrorsPage> createState() =>
      _EmbeddedUpdateErrorsPageState();
}

class _EmbeddedUpdateErrorsPageState extends State<EmbeddedUpdateErrorsPage> {
  @override
  void initState() {
    super.initState();
    widget.library.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant EmbeddedUpdateErrorsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      oldWidget.library.removeListener(_onChanged);
      widget.library.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    widget.library.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _notice(String msg) {
    if (widget.onNotice != null) {
      widget.onNotice!(msg);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _retryError(JsonMap e, String bookTitle) async {
    try {
      await widget.library.retryUpdateError(e);
      _notice('已重新更新「$bookTitle」');
    } catch (err) {
      _notice('重试失败：$err');
    }
  }

  Future<void> _openConsoleErrorMenu(
    JsonMap e,
    String bookTitle,
    int? bookId,
  ) async {
    final items = <PadMenuItem>[
      (
        label: '重试',
        icon: Icons.refresh_rounded,
        run: () {
          _retryError(e, bookTitle);
        },
      ),
      if (bookId != null)
        (
          label: '打开详情',
          icon: Icons.open_in_new_rounded,
          run: () {
            widget.onOpenBook(bookId);
          },
        ),
      (
        label: '清除此条',
        icon: Icons.close_rounded,
        run: () {
          widget.library.clearUpdateError(e);
        },
      ),
    ];
    final picked = await showPadMenu(
      context,
      items,
      active: items.first.label,
    );
    if (!mounted || picked == null) return;
    picked.run();
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    final cs = Theme.of(context).colorScheme;
    final errors = lib.updateErrors;

    final pcScaffold = Scaffold(
      appBar: AppBar(
        title: const Text('库更新错误'),
        actions: [
          if (errors.isNotEmpty)
            TextButton.icon(
              icon: const Icon(Icons.delete_sweep_outlined, size: 18),
              label: const Text('全部清除'),
              onPressed: () {
                lib.clearUpdateErrors();
                _notice('已清除全部更新错误记录');
              },
            ),
        ],
      ),
      body: errors.isEmpty
          ? classicEmptyState(
              context,
              icon: Icons.check_circle_outline_rounded,
              title: '没有更新错误',
              subtitle: '书架更新过程中若图源请求或解析失败，会记录在此处方便重试。',
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  itemCount: errors.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final e = errors[i];
                    final bookTitle = (e['book'] ?? '').toString();
                    final message = (e['message'] ?? '').toString();
                    final time = (e['time'] ?? '').toString();
                    final bookId =
                        e['bookId'] is int ? e['bookId'] as int : null;
                    return Container(
                      decoration: BoxDecoration(
                        color: cs.errorContainer.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: cs.error.withValues(alpha: 0.35),
                          width: 0.9,
                        ),
                      ),
                      child: Material(
                          type: MaterialType.transparency,
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            leading: classicIconBadge(
                              context,
                              Icons.error_outline_rounded,
                              color: cs.error,
                            ),
                            title: Text(
                              bookTitle,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                time.isEmpty ? message : '$message\n$time',
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                            trailing:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(
                                  tooltip: '清除记录',
                                  icon: const Icon(Icons.close),
                                  onPressed: () => lib.clearUpdateError(e)),
                              IconButton(
                                tooltip: '重试更新',
                                icon: const Icon(Icons.refresh_rounded),
                                onPressed: () => _retryError(e, bookTitle),
                              )
                            ]),
                            onTap: bookId == null
                                ? null
                                : () => widget.onOpenBook(bookId),
                          )),
                    );
                  },
                ),
              ),
            ),
    );

    final consoleBody = errors.isEmpty
        ? classicEmptyState(
            context,
            icon: Icons.check_circle_outline_rounded,
            title: '没有更新错误',
            subtitle: '书架更新过程中若图源请求或解析失败，会记录在此处方便重试。',
          )
        : Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _consolePillButton(
                        context,
                        icon: Icons.refresh_rounded,
                        label: '全部重试',
                        onTap: () async {
                          for (final e in List<JsonMap>.from(errors)) {
                            if (!mounted) break;
                            await _retryError(e, (e['book'] ?? '').toString());
                          }
                        },
                      ),
                      _consolePillButton(
                        context,
                        icon: Icons.delete_sweep_outlined,
                        label: '全部清除',
                        destructive: true,
                        onTap: () {
                          lib.clearUpdateErrors();
                          _notice('已清除全部更新错误记录');
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  for (var i = 0; i < errors.length; i++)
                    Builder(
                      builder: (context) {
                        final e = errors[i];
                        final bookTitle = (e['book'] ?? '').toString();
                        final message = (e['message'] ?? '').toString();
                        final time = (e['time'] ?? '').toString();
                        final bookId =
                            e['bookId'] is int ? e['bookId'] as int : null;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: PadTile(
                            preferred: i == 0,
                            onTap: () => _retryError(e, bookTitle),
                            onHold: () =>
                                _openConsoleErrorMenu(e, bookTitle, bookId),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 74),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: cs.errorContainer.withValues(alpha: 0.4),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: cs.error.withValues(alpha: 0.35),
                                  width: 0.9,
                                ),
                              ),
                              child: Row(
                                children: [
                                  classicIconBadge(
                                    context,
                                    Icons.error_outline_rounded,
                                    color: cs.error,
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          bookTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          time.isEmpty
                                              ? message
                                              : '$message · $time',
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Icon(Icons.refresh_rounded, color: cs.error),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          );

    return _wrapConsolePage(
      context,
      title: '库更新错误',
      pcChild: pcScaffold,
      body: consoleBody,
      confirmHint: '重试',
      secondaryHint: '菜单',
      headerStatus: errors.isEmpty
          ? null
          : [
              classicMetaPill(
                context,
                '${errors.length} 条错误',
                bg: cs.errorContainer,
                fg: cs.onErrorContainer,
              ),
            ],
    );
  }
}

/// Full-page update calendar grouped by day.

class EmbeddedUpdateCalendarPage extends StatefulWidget {
  const EmbeddedUpdateCalendarPage(
      {super.key,
      required this.library,
      required this.onOpenBook,
      required this.onUpdate});
  final Library library;
  final Future<void> Function(int bookId) onOpenBook;
  final Future<void> Function() onUpdate;
  @override
  State<EmbeddedUpdateCalendarPage> createState() => _CalendarState();
}

class _CalendarState extends State<EmbeddedUpdateCalendarPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late DateTime _month;
  DateTime? _selected;
  bool _dueOnly = false;
  bool _busy = false;
  Object? _forecastCacheKey;
  List<({JsonMap book, MangaUpdateEstimate estimate})> _cachedEstimates =
      const [];
  Object? _recentCacheKey;
  Map<String, List<JsonMap>> _cachedRecentGrouped = const {};
  List<String> _cachedRecentDates = const [];

  int _dbTotalChanges() {
    final rows = widget.library.db.select('SELECT total_changes() AS c');
    if (rows.isEmpty) return 0;
    return (rows.first['c'] as int?) ?? 0;
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(_onTabChanged);
    XboxGamepadService.instance.detailPageSteps.add(_handleTabStep);
  }

  void _onTabChanged() {
    if (mounted) setState(() {});
  }

  void _setTab(int index) {
    final target = index.clamp(0, 1);
    if (_tabController.index != target) {
      _tabController.animateTo(target);
      setState(() {});
    }
  }

  bool _handleTabStep(int delta) {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        !XboxGamepadService.instance.console.value) {
      return false;
    }
    final next = (_tabController.index + delta) % 2;
    _setTab(next);
    return true;
  }

  @override
  void dispose() {
    XboxGamepadService.instance.detailPageSteps.remove(_handleTabStep);
    _tabController
      ..removeListener(_onTabChanged)
      ..dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant EmbeddedUpdateCalendarPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      _forecastCacheKey = null;
      _recentCacheKey = null;
    }
  }

  void _shiftMonth(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta);
      _selected = null;
      _dueOnly = false;
    });
  }

  void _showHelp() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('如何估算更新日期？'),
        content: const Text(
          '日历取历史章节上传间隔（至少 1 天，上限 180 天）的中位数，加到最近一章的上传日期，得到预计更新日期。\n\n'
          '• 样本不足：相邻章节上传间隔均不足 1 天（24 小时）或有效上传记录不足以计算间隔时暂不生成估算，会单独列在「样本不足」分组。\n'
          '• 已逾期：已过预计日期且尚未检测到新章节，并不代表图源延更。\n'
          '• 实际更新时间以图源为准，可右键作品选择「立即检查更新」。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _showConsoleBookMenu(JsonMap book) async {
    final items = <PadMenuItem>[
      (
        label: '打开详情',
        icon: Icons.menu_book_rounded,
        run: () {
          widget.onOpenBook(book['id'] as int);
        },
      ),
      (
        label: '立即检查更新',
        icon: Icons.refresh_rounded,
        run: () {
          _update(book);
        },
      ),
    ];
    final picked = await showPadMenu(
      context,
      items,
      active: items.first.label,
    );
    if (!mounted || picked == null) return;
    picked.run();
  }

  Future<void> _showBookMenu(Offset globalPosition, JsonMap book) async {
    if (XboxGamepadService.instance.console.value) {
      await _showConsoleBookMenu(book);
      return;
    }
    final choice = await showClassicContextMenu(context, globalPosition, const [
      SuwayomiMenuItem(
        value: 'open',
        label: '打开详情',
        icon: Icons.menu_book_rounded,
      ),
      SuwayomiMenuItem(
        value: 'refresh',
        label: '立即检查更新',
        icon: Icons.refresh_rounded,
      ),
    ]);
    if (!mounted || choice == null) return;
    if (choice == 'open') {
      await widget.onOpenBook(book['id'] as int);
    } else if (choice == 'refresh') {
      await _update(book);
    }
  }

  Future<void> _update([JsonMap? book]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (book == null) {
        await widget.onUpdate();
      } else {
        await widget.library.updateBook(book);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('更新失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pcScaffold = Scaffold(
      appBar: AppBar(
        title: const Text('更新日历'),
        actions: [
          IconButton(
            tooltip: '如何估算更新日期？',
            onPressed: _showHelp,
            icon: const Icon(Icons.help_outline_rounded),
          ),
          IconButton(
            tooltip: '更新书架',
            onPressed: _busy ? null : () => _update(),
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: const [Tab(text: '预计更新'), Tab(text: '最近更新')],
        ),
      ),
      body: ListenableBuilder(
        listenable: widget.library,
        builder: (_, __) => TabBarView(
          controller: _tabController,
          children: [_forecast(isConsole: false), _recent(isConsole: false)],
        ),
      ),
    );

    final consoleBody = ListenableBuilder(
      listenable: widget.library,
      builder: (_, __) => _tabController.index == 0
          ? _forecast(isConsole: true)
          : _recent(isConsole: true),
    );

    return _wrapConsolePage(
      context,
      title: '更新日历',
      pcChild: pcScaffold,
      body: consoleBody,
      tabs: const [
        (label: '预计更新', icon: Icons.event_note_rounded, badge: null),
        (label: '最近更新', icon: Icons.history_rounded, badge: null),
      ],
      activeTab: _tabController.index,
      onSelectTab: _setTab,
      confirmHint: '详情',
      secondaryHint: '菜单',
      extraHints: const [('LB / RB', '切换标签')],
    );
  }

  Widget _buildSectionHeader(
      BuildContext context, String label, int count, Color color) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
      child: Row(
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
          ),
          const SizedBox(width: 8),
          classicMetaPill(context, '$count 本'),
          const SizedBox(width: 10),
          const Expanded(child: Divider(height: 1)),
        ],
      ),
    );
  }

  Widget _buildForecastTile(
    BuildContext context,
    JsonMap book,
    String subtitle, {
    required bool isConsole,
    bool preferred = false,
  }) {
    if (isConsole) {
      final cs = Theme.of(context).colorScheme;
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: PadTile(
          preferred: preferred,
          onTap: () => widget.onOpenBook(book['id'] as int),
          onHold: () => _showConsoleBookMenu(book),
          child: Container(
            constraints: const BoxConstraints(minHeight: 72),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                classicCoverThumb(context, widget.library, book,
                    width: 44, height: 58, radius: 8),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        book['title'].toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
              ],
            ),
          ),
        ),
      );
    }
    return Builder(
      builder: (tileCtx) => GestureDetector(
        onSecondaryTapUp: (d) => _showBookMenu(d.globalPosition, book),
        onLongPress: () => _showBookMenu(_centerOf(tileCtx), book),
        child: ListTile(
          leading: classicCoverThumb(context, widget.library, book,
              width: 42, height: 54),
          title: Text(book['title'].toString(),
              maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(subtitle),
          trailing: IconButton(
            tooltip: '刷新目录',
            onPressed: _busy ? null : () => _update(book),
            icon: const Icon(Icons.refresh),
          ),
          onTap: () => widget.onOpenBook(book['id'] as int),
        ),
      ),
    );
  }

  Widget _forecast({required bool isConsole}) {
    final lib = widget.library;
    final cs = Theme.of(context).colorScheme;
    final today = DateUtils.dateOnly(DateTime.now());
    final cacheKey = (_dbTotalChanges(), lib.visibleBookIdsSql, today);
    if (_forecastCacheKey != cacheKey) {
      final books = lib.rows(
          "SELECT * FROM books WHERE favorite=1 AND source!='local' AND id IN (${lib.visibleBookIdsSql}) ORDER BY title");
      final uploads = <int, List<int>>{};
      for (final row
          in lib.db.select('''SELECT c.book, m.uploaded FROM chapter_meta m
          JOIN chapters c ON c.id=m.chapter WHERE m.uploaded>0
          AND (c.active=1 OR c.offline IS NOT NULL)
          AND c.book IN (SELECT id FROM books WHERE favorite=1 AND source!='local'
              AND id IN (${lib.visibleBookIdsSql}))''')) {
        (uploads[row['book'] as int] ??= <int>[]).add(row['uploaded'] as int);
      }
      final nextEstimates = [
        for (final b in books)
          (
            book: b,
            estimate:
                classicUploadEstimate(uploads[b['id']] ?? const [], now: today)
          )
      ];
      nextEstimates.sort((a, b) =>
          (a.estimate.nextDate?.millisecondsSinceEpoch ?? 9223372036854775807)
              .compareTo(b.estimate.nextDate?.millisecondsSinceEpoch ??
                  9223372036854775807));
      _cachedEstimates = nextEstimates;
      _forecastCacheKey = cacheKey;
    }
    final estimates = _cachedEstimates;

    final isCurrentMonth = DateUtils.isSameMonth(_month, today);
    final monthDays = <DateTime, int>{};
    for (final e in estimates) {
      final raw = e.estimate.nextDate;
      if (raw == null) continue;
      final d = DateUtils.dateOnly(raw);
      if (DateUtils.isSameMonth(d, _month)) {
        monthDays.update(d, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final monthDayList = monthDays.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final monthTotal = monthDays.values.fold<int>(0, (a, b) => a + b);

    final day = _selected;
    final filtered = estimates.where((e) {
      final raw = e.estimate.nextDate;
      if (_dueOnly) {
        return raw != null && !DateUtils.dateOnly(raw).isAfter(today);
      }
      if (day != null) {
        return raw != null && DateUtils.isSameDay(raw, day);
      }
      if (raw == null) return true;
      final d = DateUtils.dateOnly(raw);
      return DateUtils.isSameMonth(d, _month) ||
          (isCurrentMonth && d.isBefore(today));
    }).toList();

    final overdue = [
      for (final e in filtered)
        if (e.estimate.nextDate != null &&
            DateUtils.dateOnly(e.estimate.nextDate!).isBefore(today))
          e
    ];
    final upcoming = [
      for (final e in filtered)
        if (e.estimate.nextDate != null &&
            !DateUtils.dateOnly(e.estimate.nextDate!).isBefore(today))
          e
    ];
    final insufficient = [
      for (final e in filtered)
        if (e.estimate.nextDate == null) e
    ];
    final monthLabel =
        '${_month.year} 年 ${_month.month.toString().padLeft(2, '0')} 月';

    return Center(
        child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: isConsole ? 960 : 820),
            child: ListView(
                padding: isConsole
                    ? const EdgeInsets.fromLTRB(24, 16, 24, 32)
                    : const EdgeInsets.all(16),
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (isConsole)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _consolePillButton(
                          context,
                          icon: Icons.chevron_left_rounded,
                          label: '上个月',
                          onTap: () => _shiftMonth(-1),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text(
                            '$monthLabel（$monthTotal 本）',
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        _consolePillButton(
                          context,
                          icon: Icons.chevron_right_rounded,
                          label: '下个月',
                          onTap: () => _shiftMonth(1),
                        ),
                        _consolePillButton(
                          context,
                          icon: Icons.today_rounded,
                          label: '今天',
                          onTap: () => setState(() {
                            _month = DateTime(today.year, today.month);
                            _selected = null;
                            _dueOnly = false;
                          }),
                        ),
                        _consolePillButton(
                          context,
                          icon: Icons.calendar_month_rounded,
                          label: '本月 (${filtered.length})',
                          active: day == null && !_dueOnly,
                          onTap: () => setState(() {
                            _selected = null;
                            _dueOnly = false;
                          }),
                        ),
                        _consolePillButton(
                          context,
                          icon: Icons.notifications_active_outlined,
                          label: '仅看已到期',
                          active: _dueOnly,
                          onTap: () => setState(() {
                            _selected = null;
                            _dueOnly = !_dueOnly;
                          }),
                        ),
                        _consolePillButton(
                          context,
                          icon: Icons.refresh_rounded,
                          label: '更新书架',
                          onTap: _busy ? null : () => _update(),
                        ),
                        _consolePillButton(
                          context,
                          icon: Icons.help_outline_rounded,
                          label: '估算说明',
                          onTap: _showHelp,
                        ),
                      ],
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        IconButton(
                          tooltip: '上个月',
                          onPressed: () => _shiftMonth(-1),
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Text(
                          '$monthLabel（$monthTotal 本）',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        IconButton(
                          tooltip: '下个月',
                          onPressed: () => _shiftMonth(1),
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            _month = DateTime(today.year, today.month);
                            _selected = null;
                            _dueOnly = false;
                          }),
                          child: const Text('今天'),
                        ),
                        ChoiceChip(
                            label: Text('本月 (${filtered.length})'),
                            selected: day == null && !_dueOnly,
                            onSelected: (_) => setState(() {
                                  _selected = null;
                                  _dueOnly = false;
                                })),
                        ChoiceChip(
                            label: const Text('仅看已到期'),
                            selected: _dueOnly,
                            onSelected: (v) => setState(() {
                                  _selected = null;
                                  _dueOnly = v;
                                })),
                      ],
                    ),
                  if (monthDayList.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final e in monthDayList)
                          if (isConsole)
                            _consolePillButton(
                              context,
                              icon: Icons.event_rounded,
                              label: '${e.key.month}/${e.key.day} · ${e.value} 本',
                              active:
                                  day != null && DateUtils.isSameDay(day, e.key),
                              onTap: () => setState(() {
                                final same = day != null &&
                                    DateUtils.isSameDay(day, e.key);
                                _selected = same ? null : e.key;
                                _dueOnly = false;
                              }),
                            )
                          else
                            FilterChip(
                              label: Text(
                                  '${e.key.month}/${e.key.day} · ${e.value} 本'),
                              selected: day != null &&
                                  DateUtils.isSameDay(day, e.key),
                              onSelected: (selected) => setState(() {
                                _selected = selected ? e.key : null;
                                _dueOnly = false;
                              }),
                            ),
                      ],
                    ),
                  ],
                  if (filtered.isEmpty)
                    const Padding(
                        padding: EdgeInsets.all(20), child: Text('暂无符合条件的作品')),
                  if (overdue.isNotEmpty) ...[
                    _buildSectionHeader(
                        context, '已逾期', overdue.length, cs.error),
                    for (var i = 0; i < overdue.length; i++)
                      _buildForecastTile(
                        context,
                        overdue[i].book,
                        overdue[i].estimate.label,
                        isConsole: isConsole,
                        preferred: i == 0,
                      ),
                  ],
                  if (upcoming.isNotEmpty) ...[
                    _buildSectionHeader(
                        context, '即将更新', upcoming.length, cs.primary),
                    for (var i = 0; i < upcoming.length; i++)
                      _buildForecastTile(
                        context,
                        upcoming[i].book,
                        upcoming[i].estimate.label,
                        isConsole: isConsole,
                        preferred: overdue.isEmpty && i == 0,
                      ),
                  ],
                  if (insufficient.isNotEmpty) ...[
                    _buildSectionHeader(context, '样本不足', insufficient.length,
                        cs.onSurfaceVariant),
                    for (var i = 0; i < insufficient.length; i++)
                      _buildForecastTile(
                        context,
                        insufficient[i].book,
                        insufficient[i].estimate.label,
                        isConsole: isConsole,
                        preferred:
                            overdue.isEmpty && upcoming.isEmpty && i == 0,
                      ),
                  ],
                ])));
  }

  Widget _recent({required bool isConsole}) {
    final library = widget.library;
    final onOpenBook = widget.onOpenBook;
    final cs = Theme.of(context).colorScheme;
    final today = DateUtils.dateOnly(DateTime.now());
    final cacheKey = (_dbTotalChanges(), library.visibleBookIdsSql, today);
    if (_recentCacheKey != cacheKey) {
      final entries = library.updateCalendar(days: 30);
      final nextGrouped = <String, List<JsonMap>>{};
      for (final e in entries) {
        final date = (e['date'] ?? '').toString();
        nextGrouped.putIfAbsent(date, () => []).add(e);
      }
      _cachedRecentGrouped = nextGrouped;
      _cachedRecentDates = nextGrouped.keys.toList();
      _recentCacheKey = cacheKey;
    }
    final grouped = _cachedRecentGrouped;
    final dates = _cachedRecentDates;

    return dates.isEmpty
        ? classicEmptyState(
            context,
            icon: Icons.calendar_month_outlined,
            title: '近 30 天无更新记录',
            subtitle: '更新书架后，新章节的日期分布将在此按天展示。',
          )
        : Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isConsole ? 960 : 820),
              child: ListView(
                padding: isConsole
                    ? const EdgeInsets.fromLTRB(24, 16, 24, 32)
                    : const EdgeInsets.fromLTRB(16, 14, 16, 28),
                children: [
                  for (var dateIdx = 0; dateIdx < dates.length; dateIdx++) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                      child: Row(
                        children: [
                          Text(
                            dates[dateIdx],
                            style: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: cs.primary,
                                ),
                          ),
                          const SizedBox(width: 8),
                          classicMetaPill(
                              context, '${grouped[dates[dateIdx]]!.length} 部'),
                          const SizedBox(width: 10),
                          const Expanded(child: Divider(height: 1)),
                        ],
                      ),
                    ),
                    if (isConsole)
                      for (var itemIdx = 0;
                          itemIdx < grouped[dates[dateIdx]]!.length;
                          itemIdx++)
                        Builder(
                          builder: (context) {
                            final item = grouped[dates[dateIdx]]![itemIdx];
                            final book = (item['book'] as JsonMap?) ??
                                library.book(item['bookId'] as int);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: PadTile(
                                preferred: dateIdx == 0 && itemIdx == 0,
                                onTap: () => onOpenBook(item['bookId'] as int),
                                onHold: () => _showConsoleBookMenu(book),
                                child: Container(
                                  constraints:
                                      const BoxConstraints(minHeight: 74),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainerHigh,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Row(
                                    children: [
                                      classicCoverThumb(
                                        context,
                                        library,
                                        (item['book'] as JsonMap?) ?? item,
                                        width: 44,
                                        height: 60,
                                        radius: 8,
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              (item['title'] ?? '').toString(),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              '新增 ${item['chapters'] ?? 1} 话',
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: cs.onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Icon(Icons.chevron_right_rounded,
                                          color: cs.onSurfaceVariant),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        )
                    else
                      classicGroupCard(
                        context,
                        children: [
                          for (final item in grouped[dates[dateIdx]]!)
                            Builder(
                              builder: (tileCtx) => GestureDetector(
                                onSecondaryTapUp: (d) => _showBookMenu(
                                  d.globalPosition,
                                  (item['book'] as JsonMap?) ??
                                      library.book(item['bookId'] as int),
                                ),
                                onLongPress: () => _showBookMenu(
                                  _centerOf(tileCtx),
                                  (item['book'] as JsonMap?) ??
                                      library.book(item['bookId'] as int),
                                ),
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 6,
                                  ),
                                  leading: classicCoverThumb(
                                    context,
                                    library,
                                    (item['book'] as JsonMap?) ?? item,
                                    width: 42,
                                    height: 58,
                                    radius: 8,
                                  ),
                                  title: Text(
                                    (item['title'] ?? '').toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      '新增 ${item['chapters'] ?? 1} 话',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  trailing:
                                      const Icon(Icons.chevron_right_rounded),
                                  onTap: () =>
                                      onOpenBook(item['bookId'] as int),
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ],
              ),
            ),
          );
  }
}

/// Full-page Komikku-style recommendations page combining:
/// 1. Community recommendations (AniList votes/relations + Bangumi relations/tags)
/// 2. Local shelf similarity (`Library.recommendations`)
/// 3. Cross-source live search (`globalSearchStream`)
class EmbeddedRecommendationsPage extends StatefulWidget {
  const EmbeddedRecommendationsPage({
    super.key,
    required this.library,
    required this.onOpenBook,
    this.seedBook,
    this.onOpenGlobalSearch,
    this.communityService,
  });

  final Library library;
  final Future<void> Function(int bookId) onOpenBook;
  final JsonMap? seedBook;
  final Future<void> Function(String query)? onOpenGlobalSearch;
  final CommunityRecommendations? communityService;

  @override
  State<EmbeddedRecommendationsPage> createState() =>
      _EmbeddedRecommendationsPageState();
}

enum _RecMode { community, local, crossSource }

typedef _RecResult = ({
  List<JsonMap> items,
  List<({String id, String name, String error})> failedSources,
  int totalSources,
  bool cancelled,
});

class _EmbeddedRecommendationsPageState
    extends State<EmbeddedRecommendationsPage> {
  Future<_RecResult>? _future;
  JsonMap? _activeSeed;
  List<JsonMap> _cachedOnlineItems = const [];
  _RecResult? _lastOnlineResult;
  late final CommunityRecommendations _community;
  late _RecMode _mode;
  int _generation = 0;
  bool _hideInLibrary = true;
  bool _opening = false;

  bool get _online => _mode == _RecMode.crossSource;

  bool get _isWidgetTest {
    try {
      return Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  @override
  void initState() {
    super.initState();
    _community = widget.communityService ??
        CommunityRecommendations(adult: widget.library.showNsfw);
    final canDefaultCommunity = widget.communityService != null ||
        (widget.onOpenGlobalSearch != null && !_isWidgetTest);
    _mode = canDefaultCommunity ? _RecMode.community : _RecMode.local;
    _load();
  }
  SuwayomiManga _asManga(JsonMap b) => SuwayomiManga(
      id: b['id'] is int ? b['id'] : 0,
      title: b['title'] ?? '',
      sourceId: b['source'] ?? '',
      sourceName: '',
      thumbnailUrl: b['cover'],
      author: b['author'],
      artist: b['artist'],
      description: b['description'],
      genres: (b['genres'] as List? ?? const []).whereType<String>().toList(),
      status: '',
      inLibrary: b['favorite'] == 1,
      unreadCount: 0,
      downloadCount: 0,
      categoryIds: const [],
      note: '');

  Future<_RecResult> _searchOnline(
    JsonMap seed,
    int generation, {
    List<String>? onlySourceIds,
    List<JsonMap> existing = const [],
  }) async {
    final lib = widget.library;
    final ranker =
        RecommendationRanker(_asManga({...seed, ...lib.bookMeta(seed['id'])}));
    final hidden = lib.hiddenSources;
    final allIds = [
      for (final source in lib.sources)
        if (!hidden.contains(source['id']) && classicSourceEnabled(lib, source))
          source['id'] as String
    ];
    final ids = onlySourceIds != null
        ? allIds.where(onlySourceIds.contains).toList()
        : allIds;
    if (ids.isEmpty) {
      return (
        items: existing,
        failedSources: const <({String id, String name, String error})>[],
        totalSources: allIds.length,
        cancelled: false,
      );
    }
    final known = {
      for (final b in lib.rows('SELECT * FROM books'))
        (b['source'], b['url']): b
    };
    final results = <(String, String), JsonMap>{
      for (final entry in existing)
        if (entry['book'] is JsonMap)
          (
            (entry['book'] as JsonMap)['source']?.toString() ?? '',
            (entry['book'] as JsonMap)['url']?.toString() ?? '',
          ): entry,
    };
    final failedBySource = <String, ({String id, String name, String error})>{};
    final prefs = SuwayomiService.instance;
    bool cancelled() =>
        !mounted ||
        generation != _generation ||
        (prefs.appLockEnabled && !prefs.appUnlocked);
    for (final query in ranker.queries) {
      if (cancelled()) {
        return (
          items: existing,
          failedSources: const <({String id, String name, String error})>[],
          totalSources: allIds.length,
          cancelled: true,
        );
      }
      await for (final group in lib.globalSearchStream(query,
          sourceIds: ids, isCancelled: cancelled)) {
        if (cancelled()) {
          return (
            items: existing,
            failedSources: const <({String id, String name, String error})>[],
            totalSources: allIds.length,
            cancelled: true,
          );
        }
        final source = group.source['id'] as String;
        final sourceName =
            (group.source['name'] ?? group.source['lang'] ?? source).toString();
        if (group.error != null && group.error!.trim().isNotEmpty) {
          failedBySource[source] = (
            id: source,
            name: sourceName,
            error: group.error!.trim(),
          );
          continue;
        }
        failedBySource.remove(source);
        for (final item in group.items) {
          final url = item['url'] as String? ?? '';
          if (url.isEmpty || (source == seed['source'] && url == seed['url'])) {
            continue;
          }
          final key = (source, url);
          final stored = known[key];
          if (stored != null &&
              (lib.isBookHidden(stored['id']) ||
                  (stored['favorite'] == 1 &&
                      prefs.browseHideInLibrarySources))) {
            continue;
          }
          final candidate = stored ??
              ({...item, 'source': source}
                ..remove('id')
                ..remove('favorite'));
          final match = ranker.rate(_asManga(candidate));
          if ((results[key]?['score'] ?? -1) < match.score) {
            results[key] = {
              'book': candidate,
              'score': match.score,
              'reason': match.reason
            };
          }
        }
      }
    }
    final merged = results.values.toList()
      ..sort((a, b) {
        final score = (b['score'] as int).compareTo(a['score']);
        if (score != 0) return score;
        final fav = (a['book']['favorite'] as int? ?? 0)
            .compareTo(b['book']['favorite'] as int? ?? 0);
        return fav != 0
            ? fav
            : a['book']['title'].toString().compareTo(b['book']['title']);
      });
    if (cancelled()) {
      return (
        items: existing,
        failedSources: const <({String id, String name, String error})>[],
        totalSources: allIds.length,
        cancelled: true,
      );
    }
    _cachedOnlineItems = merged;
    final result = (
      items: merged,
      failedSources: failedBySource.values.toList(),
      totalSources: allIds.length,
      cancelled: false,
    );
    _lastOnlineResult = result;
    return result;
  }

  Future<void> _openCandidate(JsonMap book, {bool toggle = false}) async {
    if (_opening) return;
    _opening = true;
    try {
      final lib = widget.library;
      final id = book['id'] as int? ?? await lib.add(book, favorite: toggle);
      if (!mounted || lib.isBookHidden(id)) return;
      if (toggle) {
        if (book['id'] != null) lib.favorite(id, book['favorite'] != 1);
      } else {
        await widget.onOpenBook(id);
      }
      if (mounted) {
        setState(() {
          if (_online) {
            final updatedBook = Map<String, dynamic>.from(book)
              ..addAll(lib.book(id));
            final targetSource = book['source'];
            final targetUrl = book['url'];
            _cachedOnlineItems = [
              for (final entry in _cachedOnlineItems)
                if (entry['book'] is JsonMap &&
                    (entry['book'] as JsonMap)['source'] == targetSource &&
                    (entry['book'] as JsonMap)['url'] == targetUrl)
                  {...entry, 'book': updatedBook}
                else
                  entry,
            ];
            final prev = _lastOnlineResult;
            if (prev != null) {
              final nextResult = (
                items: _cachedOnlineItems,
                failedSources: prev.failedSources,
                totalSources: prev.totalSources,
                cancelled: false,
              );
              _lastOnlineResult = nextResult;
              _future = Future.value(nextResult);
            }
          } else {
            _load();
          }
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('操作失败：$e')));
      }
    } finally {
      _opening = false;
    }
  }

  Future<_RecResult> _fetchCommunity(
    JsonMap seed,
    int generation, {
    bool forceRefresh = false,
  }) async {
    final seedTitle = (seed['title'] ?? '').toString();
    final binding = widget.communityService == null
        ? await Bangumi.forLibrary(widget.library.home).manualRating(
            Bangumi.cacheKey(seed['source'] ?? '', seed['url'] ?? ''),
          )
        : null;
    if (!mounted || generation != _generation) {
      return (
        items: const <JsonMap>[],
        failedSources: const <({String id, String name, String error})>[],
        totalSources: 0,
        cancelled: true,
      );
    }
    final recs = await _community.fetch(
      binding?.name ?? seedTitle,
      bgmSubjectId: binding?.anilist == false ? binding?.id : null,
      aniListId: binding?.anilist == true ? binding?.id : null,
      forceRefresh: forceRefresh,
      limit: 24,
    );
    if (!mounted || generation != _generation) {
      return (
        items: const <JsonMap>[],
        failedSources: const <({String id, String name, String error})>[],
        totalSources: 0,
        cancelled: true,
      );
    }
    // Cross-match community recommendations against local shelf by normalized title.
    final byKey = <String, JsonMap>{};
    for (final b in widget.library.books) {
      final k = RatingTitle((b['title'] ?? '').toString()).key;
      if (k.isNotEmpty) byKey.putIfAbsent(k, () => b);
    }
    final items = <JsonMap>[
      for (final rec in recs)
        () {
          final k1 = RatingTitle(rec.title).key;
          final k2 = rec.nativeTitle != null
              ? RatingTitle(rec.nativeTitle!).key
              : '';
          final localBook = (k1.isNotEmpty ? byKey[k1] : null) ??
              (k2.isNotEmpty ? byKey[k2] : null);
          return <String, dynamic>{
            'community': rec,
            'localBook': localBook,
            'reason': rec.reason,
            'score': rec.score,
            'fallback': false,
            'book': localBook ??
                <String, dynamic>{
                  'title': rec.title,
                  'cover': rec.coverUrl ?? '',
                  'source': rec.sourcePlatform,
                  'favorite': 0,
                },
          };
        }(),
    ];
    return (
      items: items,
      failedSources: const <({String id, String name, String error})>[],
      totalSources: items.length,
      cancelled: false,
    );
  }

  Future<void> _openCommunityRec(
    CommunityRecommendation rec,
    JsonMap? localBook, {
    String? queryOverride,
  }) async {
    if (queryOverride != null && widget.onOpenGlobalSearch != null) {
      await widget.onOpenGlobalSearch!(queryOverride);
      return;
    }
    if (localBook != null && localBook['id'] is int) {
      await widget.onOpenBook(localBook['id'] as int);
      return;
    }
    if (widget.onOpenGlobalSearch != null) {
      await widget.onOpenGlobalSearch!(rec.title);
    } else if (rec.siteUrl != null) {
      final uri = Uri.tryParse(rec.siteUrl!);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    }
  }

  Future<void> _openCommunityMenu(
    BuildContext ctx,
    Offset point,
    CommunityRecommendation rec,
    JsonMap? localBook,
  ) async {
    final hasSearch = widget.onOpenGlobalSearch != null;
    final hasNative =
        rec.nativeTitle != null && rec.nativeTitle!.trim().isNotEmpty && rec.nativeTitle != rec.title;
    if (XboxGamepadService.instance.console.value) {
      final menuItems = <PadMenuItem>[
        if (hasSearch)
          (
            label: '全局搜源（中文名）',
            icon: Icons.travel_explore_rounded,
            run: () => unawaited(
                _openCommunityRec(rec, localBook, queryOverride: rec.title)),
          ),
        if (hasSearch && hasNative)
          (
            label: '全局搜源（原文名）',
            icon: Icons.translate_rounded,
            run: () => unawaited(_openCommunityRec(rec, localBook,
                queryOverride: rec.nativeTitle)),
          ),
        if (localBook != null && localBook['id'] is int)
          (
            label: '打开书架详情',
            icon: Icons.menu_book_rounded,
            run: () => unawaited(widget.onOpenBook(localBook['id'] as int)),
          ),
        if (rec.siteUrl != null)
          (
            label: '在浏览器查看',
            icon: Icons.open_in_browser_rounded,
            run: () {
              final uri = Uri.tryParse(rec.siteUrl!);
              if (uri != null) {
                unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
              }
            },
          ),
        (
          label: '复制标题',
          icon: Icons.copy_rounded,
          run: () => unawaited(copyMangaTitle(ctx, rec.title)),
        ),
      ];
      final picked = await showPadMenu(
        ctx,
        menuItems,
        active: menuItems.first.label,
      );
      if (!mounted || picked == null) return;
      picked.run();
      return;
    }
    final choice = await showClassicContextMenu(
      ctx,
      point,
      [
        if (hasSearch)
          const SuwayomiMenuItem(
            value: 'search',
            label: '全局搜源（中文名）',
            icon: Icons.travel_explore_rounded,
          ),
        if (hasSearch && hasNative)
          const SuwayomiMenuItem(
            value: 'search_native',
            label: '全局搜源（原文名）',
            icon: Icons.translate_rounded,
          ),
        if (localBook != null && localBook['id'] is int)
          const SuwayomiMenuItem(
            value: 'open',
            label: '打开书架详情',
            icon: Icons.menu_book_rounded,
          ),
        if (rec.siteUrl != null)
          const SuwayomiMenuItem(
            value: 'browser',
            label: '在浏览器查看',
            icon: Icons.open_in_browser_rounded,
          ),
        const SuwayomiMenuItem(
          value: 'copy',
          label: '复制标题',
          icon: Icons.copy_rounded,
        ),
      ],
    );
    if (!ctx.mounted) return;
    if (choice == 'search') {
      await _openCommunityRec(rec, localBook, queryOverride: rec.title);
    } else if (choice == 'search_native') {
      await _openCommunityRec(rec, localBook, queryOverride: rec.nativeTitle);
    } else if (choice == 'open' && localBook != null) {
      await widget.onOpenBook(localBook['id'] as int);
    } else if (choice == 'browser' && rec.siteUrl != null) {
      final uri = Uri.tryParse(rec.siteUrl!);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } else if (choice == 'copy') {
      await copyMangaTitle(ctx, rec.title);
    }
  }

  Widget _communityCard(
    BuildContext context,
    CommunityRecommendation rec,
    JsonMap? localBook,
  ) {
    final cs = Theme.of(context).colorScheme;
    final inLib = localBook != null && localBook['favorite'] == 1;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(
            color: cs.surfaceContainerHigh,
            child: (rec.coverUrl != null && rec.coverUrl!.startsWith('http'))
                ? Image.network(
                    rec.coverUrl!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Center(
                      child: Icon(Icons.menu_book_rounded,
                          size: 36, color: cs.onSurfaceVariant),
                    ),
                  )
                : Center(
                    child: Icon(Icons.menu_book_rounded,
                        size: 36, color: cs.onSurfaceVariant),
                  ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.2),
                  Colors.black.withValues(alpha: 0.86),
                ],
                stops: const [0.42, 0.65, 1.0],
              ),
            ),
          ),
          Positioned(
            top: 6,
            right: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: inLib
                    ? const Color(0xFF1F6F36).withValues(alpha: 0.92)
                    : cs.primary.withValues(alpha: 0.88),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                inLib ? '在书架' : rec.sourcePlatform,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    rec.reason,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  rec.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _load({List<String>? retrySourceIds, bool forceRefresh = false}) {
    JsonMap? seed = widget.seedBook;
    if (seed == null) {
      final visible = widget.library.rows(
          'SELECT * FROM books WHERE favorite=1 AND id IN (${widget.library.visibleBookIdsSql}) ORDER BY id DESC LIMIT 1');
      if (visible.isNotEmpty) seed = visible.first;
    }
    _activeSeed = seed;
    _generation++;
    if (retrySourceIds == null) {
      _cachedOnlineItems = const [];
      _lastOnlineResult = null;
    }
    if (seed == null) {
      _future = Future.value((
        items: const <JsonMap>[],
        failedSources: const <({String id, String name, String error})>[],
        totalSources: 0,
        cancelled: false,
      ));
      return;
    }
    switch (_mode) {
      case _RecMode.community:
        _future = _fetchCommunity(seed, _generation, forceRefresh: forceRefresh);
      case _RecMode.crossSource:
        _future = _searchOnline(
          seed,
          _generation,
          onlySourceIds: retrySourceIds,
          existing: retrySourceIds == null ? const [] : _cachedOnlineItems,
        );
      case _RecMode.local:
        _future = widget.library.recommendations(seed, limit: 24).then(
              (list) => (
                items: list,
                failedSources:
                    const <({String id, String name, String error})>[],
                totalSources: list.length,
                cancelled: false,
              ),
            );
    }
  }

  Future<void> _openConsoleRecMenu(JsonMap book) async {
    final items = <PadMenuItem>[
      (
        label: book['favorite'] == 1 ? '移出书架' : '加入书架',
        icon: Icons.bookmark_outline_rounded,
        run: () {
          _openCandidate(book, toggle: true);
        },
      ),
      if (book['source'] != 'local')
        (
          label: '在浏览器打开',
          icon: Icons.open_in_browser_rounded,
          run: () {
            openClassicBookWebsite(context, widget.library, book);
          },
        ),
      (
        label: '打开详情',
        icon: Icons.menu_book_rounded,
        run: () {
          _openCandidate(book);
        },
      ),
      (
        label: '复制标题',
        icon: Icons.copy_rounded,
        run: () {
          copyMangaTitle(context, (book['title'] ?? '').toString());
        },
      ),
    ];
    final picked = await showPadMenu(
      context,
      items,
      active: items.first.label,
    );
    if (!mounted || picked == null) return;
    picked.run();
  }

  Future<void> _showRecMenu(
      BuildContext ctx, Offset point, JsonMap book) async {
    if (XboxGamepadService.instance.console.value) {
      await _openConsoleRecMenu(book);
      return;
    }
    final choice = await showClassicContextMenu(
      ctx,
      point,
      [
        SuwayomiMenuItem(
            value: 'favorite',
            label: book['favorite'] == 1 ? '移出书架' : '加入书架',
            icon: Icons.bookmark_outline),
        if (book['source'] != 'local')
          const SuwayomiMenuItem(
              value: 'browser',
              label: '在浏览器打开',
              icon: Icons.open_in_browser),
        const SuwayomiMenuItem(
          value: 'open',
          label: '打开详情',
          icon: Icons.menu_book_rounded,
        ),
        const SuwayomiMenuItem(
          value: 'copy',
          label: '复制标题',
          icon: Icons.copy_rounded,
        ),
      ],
    );
    if (!ctx.mounted) return;
    if (choice == 'browser') {
      await openClassicBookWebsite(ctx, widget.library, book);
    } else if (choice == 'favorite') {
      await _openCandidate(book, toggle: true);
    } else if (choice == 'open') {
      await _openCandidate(book);
    } else if (choice == 'copy') {
      await copyMangaTitle(
        ctx,
        (book['title'] ?? '').toString(),
      );
    }
  }

  Widget _buildBody(BuildContext context, {required bool isConsole}) {
    final cs = Theme.of(context).colorScheme;
    return FutureBuilder<_RecResult>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return classicEmptyState(
            context,
            icon: Icons.error_outline_rounded,
            title: '加载推荐失败',
            subtitle: '${snap.error}',
            actionLabel: '重试',
            actionIcon: Icons.refresh,
            onAction: () => setState(_load),
          );
        }
        final result = snap.data ??
            (
              items: const <JsonMap>[],
              failedSources:
                  const <({String id, String name, String error})>[],
              totalSources: 0,
              cancelled: false,
            );
        if (result.cancelled) {
          return classicEmptyState(
            context,
            icon: Icons.pause_circle_outline_rounded,
            title: '查询已取消',
            subtitle: '页面已切换或应用已锁定，可点击重试重新加载。',
            actionLabel: '重新加载',
            actionIcon: Icons.refresh,
            onAction: () => setState(_load),
          );
        }
        final rawItems = result.items;
        final hideOwned =
            (_mode == _RecMode.community || _mode == _RecMode.crossSource) &&
                _hideInLibrary;
        final items = hideOwned
            ? rawItems.where((entry) {
                final b = entry['book'] as JsonMap? ?? entry;
                return b['favorite'] != 1;
              }).toList()
            : rawItems;
        final realMatchCount = _mode != _RecMode.local
            ? items.length
            : items.where((e) => e['fallback'] != true).length;
        final showCrossSourceHint = _mode == _RecMode.local &&
            realMatchCount < 4 &&
            _activeSeed != null &&
            _activeSeed!['source'] != 'local';
        final failed = result.failedSources;
        final total = result.totalSources;
        if (_online && total == 0 && rawItems.isEmpty) {
          return classicEmptyState(
            context,
            icon: Icons.extension_off_outlined,
            title: '无可用图源',
            subtitle: '当前没有启用且可见的在线图源，请先在「浏览 → 图源」中启用或安装图源。',
          );
        }
        if (_online &&
            rawItems.isEmpty &&
            failed.isNotEmpty &&
            failed.length >= total) {
          return classicEmptyState(
            context,
            icon: Icons.cloud_off_outlined,
            title: '全部图源查询失败',
            subtitle:
                failed.map((f) => '${f.name}：${f.error}').take(4).join('\n'),
            actionLabel: '重试全部',
            actionIcon: Icons.refresh,
            onAction: () => setState(_load),
          );
        }
        if (rawItems.isEmpty && failed.isNotEmpty) {
          return classicEmptyState(
            context,
            icon: Icons.warning_amber_rounded,
            title: '部分图源查询失败（${failed.length}/$total）',
            subtitle:
                '其余图源暂未返回相关作品。失败图源：${failed.map((f) => f.name).join('、')}',
            actionLabel: '重试失败图源',
            actionIcon: Icons.refresh,
            onAction: () => setState(() => _load(
                  retrySourceIds: failed.map((f) => f.id).toList(),
                )),
          );
        }
        if (rawItems.isEmpty) {
          return classicEmptyState(
            context,
            icon: Icons.auto_awesome_outlined,
            title: '暂无推荐结果',
            subtitle: switch (_mode) {
              _RecMode.community =>
                'Bangumi / AniList 暂未匹配到该作品的社区推荐，可切换「书架相似」或「跨源搜索」。',
              _RecMode.crossSource =>
                '可见图源未返回相关作品，请检查图源或稍后重试。',
              _RecMode.local =>
                '暂未匹配到同作者、相似题材或标题的书架作品，可切换社区推荐发现新作品。',
            },
            actionLabel: _mode == _RecMode.community ? '切换书架相似' : '切换社区推荐',
            actionIcon:
                _mode == _RecMode.community ? Icons.book_rounded : Icons.forum_rounded,
            onAction: () => setState(() {
              _mode = _mode == _RecMode.community
                  ? _RecMode.local
                  : _RecMode.community;
              _load();
            }),
          );
        }
        return Column(
          children: [
            if (isConsole)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 14, 24, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _consolePillButton(
                        context,
                        icon: Icons.forum_rounded,
                        label: '社区推荐',
                        active: _mode == _RecMode.community,
                        onTap: () => setState(() {
                          _mode = _RecMode.community;
                          _load();
                        }),
                      ),
                      _consolePillButton(
                        context,
                        icon: Icons.book_rounded,
                        label: '书架相似',
                        active: _mode == _RecMode.local,
                        onTap: () => setState(() {
                          _mode = _RecMode.local;
                          _load();
                        }),
                      ),
                      if (_activeSeed != null &&
                          _activeSeed!['source'] != 'local')
                        _consolePillButton(
                          context,
                          icon: Icons.public,
                          label: '跨源搜索',
                          active: _mode == _RecMode.crossSource,
                          onTap: () => setState(() {
                            _mode = _RecMode.crossSource;
                            _load();
                          }),
                        ),
                      if (_mode == _RecMode.community ||
                          _mode == _RecMode.crossSource)
                        _consolePillButton(
                          context,
                          icon: _hideInLibrary
                              ? Icons.visibility_off_rounded
                              : Icons.visibility_rounded,
                          label: '隐藏已在书架',
                          active: _hideInLibrary,
                          onTap: () => setState(
                              () => _hideInLibrary = !_hideInLibrary),
                        ),
                      _consolePillButton(
                        context,
                        icon: Icons.refresh_rounded,
                        label: '刷新推荐',
                        onTap: () => setState(() => _load(forceRefresh: true)),
                      ),
                    ],
                  ),
                ),
              ),
            if (showCrossSourceHint)
              Container(
                width: double.infinity,
                margin: EdgeInsets.fromLTRB(
                    isConsole ? 24 : 16, 10, isConsole ? 24 : 16, 0),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: cs.secondaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: cs.secondary.withValues(alpha: 0.28)),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(Icons.auto_awesome_rounded,
                        size: 18, color: cs.secondary),
                    Text(
                      '本地相似度匹配较少（$realMatchCount 部），可切换社区推荐或跨源搜索发现新作品。',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (isConsole)
                      _consolePillButton(
                        context,
                        icon: Icons.forum_rounded,
                        label: '切换社区推荐',
                        onTap: () => setState(() {
                          _mode = _RecMode.community;
                          _load();
                        }),
                      )
                    else
                      TextButton.icon(
                        onPressed: () => setState(() {
                          _mode = _RecMode.community;
                          _load();
                        }),
                        icon: const Icon(Icons.forum_rounded, size: 16),
                        label: const Text('切换社区推荐'),
                      ),
                  ],
                ),
              ),
            if (failed.isNotEmpty)
              Container(
                width: double.infinity,
                margin: EdgeInsets.fromLTRB(
                    isConsole ? 24 : 16, 12, isConsole ? 24 : 16, 0),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: cs.errorContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.error.withValues(alpha: 0.3)),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(Icons.warning_amber_rounded,
                        size: 18, color: cs.error),
                    Text(
                      '部分图源查询失败（${failed.length}/$total）：${failed.map((f) => f.name).join('、')}，已保留成功结果。',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (isConsole)
                      _consolePillButton(
                        context,
                        icon: Icons.refresh_rounded,
                        label: '重试失败图源',
                        onTap: () => setState(() => _load(
                              retrySourceIds: failed.map((f) => f.id).toList(),
                            )),
                      )
                    else
                      TextButton.icon(
                        onPressed: () => setState(() => _load(
                              retrySourceIds: failed.map((f) => f.id).toList(),
                            )),
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('重试失败图源'),
                      ),
                  ],
                ),
              ),
            if (items.isEmpty && hideOwned)
              Expanded(
                child: classicEmptyState(
                  context,
                  icon: Icons.library_add_check_outlined,
                  title: '结果均已在书架中',
                  subtitle: '当前推荐结果（${rawItems.length} 部）均已收藏，可关闭筛选查看全部。',
                  actionLabel: '显示全部结果',
                  actionIcon: Icons.visibility_rounded,
                  onAction: () => setState(() => _hideInLibrary = false),
                ),
              )
            else
              Expanded(
                child: GridView.builder(
                  primary: false,
                  padding: isConsole
                    ? const EdgeInsets.fromLTRB(24, 16, 24, 28)
                    : const EdgeInsets.all(16),
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: isConsole ? 220 : 175,
                  mainAxisSpacing: isConsole ? 18 : 12,
                  crossAxisSpacing: isConsole ? 18 : 12,
                  childAspectRatio: 0.66,
                ),
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final entry = items[i];
                  final comm = entry['community'];
                  if (comm is CommunityRecommendation) {
                    final localBook = entry['localBook'] as JsonMap?;
                    if (isConsole) {
                      return PadTile(
                        focusId: ValueKey('rec-comm-${comm.aniListId ?? ''}-${comm.bgmId ?? ''}-${comm.title}'),
                        preferred: i == 0,
                        borderRadius: 12,
                        focusScale: 1.024,
                        focusElevation: true,
                        onTap: () => _openCommunityRec(comm, localBook),
                        onHold: () => _openCommunityMenu(
                            context, _centerOf(context), comm, localBook),
                        child: _communityCard(context, comm, localBook),
                      );
                    }
                    return Builder(
                      builder: (cardCtx) => GestureDetector(
                        onTap: () => _openCommunityRec(comm, localBook),
                        onLongPress: () => _openCommunityMenu(
                            cardCtx, _centerOf(cardCtx), comm, localBook),
                        onSecondaryTapUp: (d) => _openCommunityMenu(
                            cardCtx, d.globalPosition, comm, localBook),
                        child: _communityCard(cardCtx, comm, localBook),
                      ),
                    );
                  }
                  final book = entry['book'] as JsonMap? ?? entry;
                  final reason = (entry['reason'] ?? '').toString();
                  if (isConsole) {
                    return PadTile(
                      preferred: i == 0,
                      onTap: () => _openCandidate(book),
                      onHold: () => _openConsoleRecMenu(book),
                      child: IgnorePointer(
                        child: ClassicMangaCard(
                          library: widget.library,
                          book: book,
                          title: (book['title'] ?? '').toString(),
                          categoryTag: reason.isEmpty ? null : reason,
                          isLocal: book['source'] == 'local',
                          inLibrary: book['favorite'] == 1,
                        ),
                      ),
                    );
                  }
                  return Builder(
                    builder: (cardCtx) => ClassicMangaCard(
                      library: widget.library,
                      book: book,
                      title: (book['title'] ?? '').toString(),
                      categoryTag: reason.isEmpty ? null : reason,
                      isLocal: book['source'] == 'local',
                      inLibrary: book['favorite'] == 1,
                      onTap: () => _openCandidate(book),
                      onLongPress: () =>
                          _showRecMenu(cardCtx, _centerOf(cardCtx), book),
                      onSecondaryTapUp: (d) =>
                          _showRecMenu(cardCtx, d.globalPosition, book),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final seedTitle = (_activeSeed?['title'] ?? '').toString();
    final pageTitle = seedTitle.isEmpty ? '相关推荐' : '推荐 · $seedTitle';
    final pcScaffold = Scaffold(
      appBar: AppBar(
        actions: [
          PopupMenuButton<_RecMode>(
            tooltip: '推荐来源',
            initialValue: _mode,
            onSelected: (m) => setState(() {
              _mode = m;
              _load();
            }),
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: _RecMode.community,
                child: Text('社区推荐（Bangumi / AniList）'),
              ),
              const PopupMenuItem(
                value: _RecMode.local,
                child: Text('书架相似'),
              ),
              if (_activeSeed != null && _activeSeed!['source'] != 'local')
                const PopupMenuItem(
                  value: _RecMode.crossSource,
                  child: Text('跨源搜索'),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(switch (_mode) {
                    _RecMode.community => Icons.forum_rounded,
                    _RecMode.local => Icons.book_rounded,
                    _RecMode.crossSource => Icons.public,
                  }),
                  const SizedBox(width: 6),
                  Text(switch (_mode) {
                    _RecMode.community => '社区推荐',
                    _RecMode.local => '书架相似',
                    _RecMode.crossSource => '跨源搜索',
                  }),
                ],
              ),
            ),
          ),
          if (_mode == _RecMode.community || _mode == _RecMode.crossSource)
            IconButton(
              tooltip: _hideInLibrary ? '当前隐藏已在书架作品' : '当前显示全部作品',
              onPressed: () =>
                  setState(() => _hideInLibrary = !_hideInLibrary),
              icon: Icon(_hideInLibrary
                  ? Icons.visibility_off_rounded
                  : Icons.visibility_rounded),
            ),
          IconButton(
              tooltip: '刷新推荐',
              onPressed: () => setState(() => _load(forceRefresh: true)),
              icon: const Icon(Icons.refresh))
        ],
        title: Text(pageTitle),
      ),
      body: _buildBody(context, isConsole: false),
    );

    return _wrapConsolePage(
      context,
      title: pageTitle,
      pcChild: pcScaffold,
      body: _buildBody(context, isConsole: true),
      confirmHint: '详情',
      secondaryHint: '菜单',
    );
  }
}

/// Full-page hub for WebDAV sync, legacy M5 migration, M6 backup/restore,
/// KOReader sync, 7 trackers, and scheduled tasks.
class EmbeddedSyncBackupPage extends StatefulWidget {
  const EmbeddedSyncBackupPage({
    super.key,
    required this.library,
    this.onNotice,
    this.onOpenServicesDialog,
    this.onOpenDav,
    this.onOpenLegacyDavMigration,
    this.onOpenBackupRestore,
    this.onExportCsv,
    this.onExportJson,
    this.onOpenKoSync,
    this.onOpenTrackers,
    this.onOpenScheduledTasks,
  });

  final Library library;
  final void Function(String message)? onNotice;
  final Future<void> Function()? onOpenServicesDialog, onOpenDav;
  final Future<void> Function()? onOpenLegacyDavMigration;
  final Future<void> Function()? onOpenBackupRestore;
  final Future<void> Function()? onExportCsv;
  final Future<void> Function()? onExportJson;
  final Future<void> Function()? onOpenKoSync;
  final Future<void> Function()? onOpenTrackers;
  final Future<void> Function()? onOpenScheduledTasks;

  @override
  State<EmbeddedSyncBackupPage> createState() => _EmbeddedSyncBackupPageState();
}

class _EmbeddedSyncBackupPageState extends State<EmbeddedSyncBackupPage> {
  @override
  void initState() {
    super.initState();
    widget.library.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant EmbeddedSyncBackupPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      oldWidget.library.removeListener(_onChanged);
      widget.library.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    widget.library.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _invoke(Future<void> Function()? primary) async {
    final fn = primary ?? widget.onOpenServicesDialog;
    if (fn != null) {
      await fn();
      if (mounted) setState(() {});
    } else if (widget.onNotice != null) {
      widget.onNotice!('请从书架「更多」或「设置」打开完整同步面板');
    }
  }

  Widget _sectionLabel(BuildContext context, String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }

  Future<void> _openConsoleExportDialog() async {
    final choice = await showPadChoiceDialog<String>(
      context: context,
      title: '导出书架列表',
      current: 'csv',
      options: const [
        (value: 'csv', label: '导出 CSV', subtitle: '表格格式，原版 8 字段，自动排除隐藏分类'),
        (value: 'json', label: '导出 JSON', subtitle: '结构化格式，原版 8 字段，自动排除隐藏分类'),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'csv') {
      await _invoke(widget.onExportCsv ?? widget.onOpenBackupRestore);
    } else if (choice == 'json') {
      await _invoke(widget.onExportJson ?? widget.onOpenBackupRestore);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    final davUrl = lib.option('dav');
    final davTarget = (() {
      if (davUrl.isEmpty) return '';
      try {
        return lib.resolveDavFolderUri().toString();
      } catch (_) {
        return davUrl;
      }
    })();
    final davLastError = lib.option('lastDavError');
    final davLastSuccess = lib.option('lastDav');
    final backupInterval = lib.option('interval.backup', '0');
    final davInterval = lib.option('interval.dav', '0');
    String intervalLabel(String hours) => switch (hours) {
          '0' || '' => '关闭',
          '168' => '每周（168 小时）',
          _ => '$hours 小时',
        };
    final koUrl = lib.option('ko');
    final koPolicyText = switch (lib.koPolicy) {
      'disabled' => '关闭',
      'keep_local' => '保留本地',
      'use_remote' => '使用远端',
      _ => '每次询问',
    };
    final koChecksumText = lib.koChecksumMode == 'content' ? '内容 MD5' : '文件名';
    final davSubtitle = davUrl.isEmpty
        ? '未配置 WebDAV 服务器'
        : [
            davTarget,
            if (davLastError.isNotEmpty) '最近失败：$davLastError',
            if (davLastError.isEmpty && davLastSuccess.isNotEmpty)
              '上次成功：$davLastSuccess',
          ].join(' · ');
    final koSubtitle = koUrl.isEmpty
        ? '未配置 · 策略：$koPolicyText · $koChecksumText · 容差 ${lib.koToleranceLabel}'
        : '$koUrl · $koPolicyText · $koChecksumText · 容差 ${lib.koToleranceLabel}';
    final scheduledSubtitle = [
      '备份：${intervalLabel(backupInterval)}',
      'WebDAV：${intervalLabel(davInterval)}',
      if (lib.option('taskStatus').isNotEmpty) lib.option('taskStatus'),
    ].join(' · ');

    final pcScaffold = Scaffold(
      appBar: AppBar(
        title: const Text('备份、同步与追踪'),
        actions: [
          if (widget.onOpenServicesDialog != null)
            IconButton(
              tooltip: '打开完整服务面板',
              icon: const Icon(Icons.tune_rounded),
              onPressed: () => _invoke(widget.onOpenServicesDialog),
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
            children: [
              _sectionLabel(context, '云端同步与迁移'),
              classicGroupCard(
                context,
                children: [
                  ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    leading:
                        classicIconBadge(context, Icons.cloud_sync_outlined),
                    title: const Text(
                      'WebDAV 同步',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      davSubtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _invoke(widget.onOpenDav),
                  ),
                  ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    leading:
                        classicIconBadge(context, Icons.history_edu_outlined),
                    title: const Text(
                      '旧版 WebDAV 备份迁移（yomihime_sync.tachibk）',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text('自动检测、转换预览、迁移前自动备份，不修改远端原件'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _invoke(widget.onOpenLegacyDavMigration),
                  ),
                ],
              ),
              _sectionLabel(context, '本地备份与恢复'),
              classicGroupCard(
                context,
                children: [
                  ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    leading: classicIconBadge(context, Icons.backup_outlined),
                    title: const Text(
                      '书库备份与合并恢复',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text('支持备注、7 大追踪器、分类与章节状态完整往返及冲突报告'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _invoke(widget.onOpenBackupRestore),
                  ),
                  ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    leading:
                        classicIconBadge(context, Icons.file_download_outlined),
                    title: const Text(
                      '导出书架列表（CSV / JSON）',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text('原版 8 字段，另存为，自动排除锁定隐藏分类'),
                    trailing: Wrap(spacing: 4, children: [
                      TextButton(
                        onPressed: widget.onExportCsv == null
                            ? () => _invoke(widget.onOpenBackupRestore)
                            : () => _invoke(widget.onExportCsv),
                        child: const Text('CSV'),
                      ),
                      TextButton(
                        onPressed: widget.onExportJson == null
                            ? () => _invoke(widget.onOpenBackupRestore)
                            : () => _invoke(widget.onExportJson),
                        child: const Text('JSON'),
                      ),
                    ]),
                  ),
                ],
              ),
              _sectionLabel(context, '进度同步与追踪'),
              classicGroupCard(
                context,
                children: [
                  ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    leading: classicIconBadge(context, Icons.sync_alt_rounded),
                    title: const Text(
                      'KOReader 进度同步',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      koSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _invoke(widget.onOpenKoSync),
                  ),
                  ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    leading:
                        classicIconBadge(context, Icons.track_changes_rounded),
                    title: const Text(
                      '追踪器服务（7 项）',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'AniList、MAL、Kitsu、Shikimori、MangaUpdates、Bangumi、MangaBaka',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _invoke(widget.onOpenTrackers),
                  ),
                ],
              ),
              _sectionLabel(context, '定时任务'),
              classicGroupCard(
                context,
                children: [
                  ListTile(
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    leading: classicIconBadge(context, Icons.schedule_rounded),
                    title: const Text(
                      '自动备份与定时同步',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      scheduledSubtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _invoke(widget.onOpenScheduledTasks),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    final consoleBody = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          children: [
            _sectionLabel(context, '云端同步与迁移'),
            PadActionRow(
              preferred: true,
              icon: Icons.cloud_sync_outlined,
              title: 'WebDAV 同步',
              subtitle: davSubtitle,
              onTap: () => _invoke(widget.onOpenDav),
            ),
            PadActionRow(
              icon: Icons.history_edu_outlined,
              title: '旧版 WebDAV 备份迁移（yomihime_sync.tachibk）',
              subtitle: '自动检测、转换预览、迁移前自动备份，不修改远端原件',
              onTap: () => _invoke(widget.onOpenLegacyDavMigration),
            ),
            _sectionLabel(context, '本地备份与恢复'),
            PadActionRow(
              icon: Icons.backup_outlined,
              title: '书库备份与合并恢复',
              subtitle: '支持备注、7 大追踪器、分类与章节状态完整往返及冲突报告',
              onTap: () => _invoke(widget.onOpenBackupRestore),
            ),
            PadActionRow(
              icon: Icons.file_download_outlined,
              title: '导出书架列表',
              subtitle: '原版 8 字段，另存为，自动排除锁定隐藏分类',
              trailingText: 'CSV / JSON',
              onTap: _openConsoleExportDialog,
            ),
            _sectionLabel(context, '进度同步与追踪'),
            PadActionRow(
              icon: Icons.sync_alt_rounded,
              title: 'KOReader 进度同步',
              subtitle: koSubtitle,
              onTap: () => _invoke(widget.onOpenKoSync),
            ),
            PadActionRow(
              icon: Icons.track_changes_rounded,
              title: '追踪器服务（7 项）',
              subtitle:
                  'AniList、MAL、Kitsu、Shikimori、MangaUpdates、Bangumi、MangaBaka',
              onTap: () => _invoke(widget.onOpenTrackers),
            ),
            _sectionLabel(context, '定时任务'),
            PadActionRow(
              icon: Icons.schedule_rounded,
              title: '自动备份与定时同步',
              subtitle: scheduledSubtitle,
              onTap: () => _invoke(widget.onOpenScheduledTasks),
            ),
            if (widget.onOpenServicesDialog != null) ...[
              _sectionLabel(context, '高级'),
              PadActionRow(
                icon: Icons.tune_rounded,
                title: '打开完整服务面板',
                onTap: () => _invoke(widget.onOpenServicesDialog),
              ),
            ],
          ],
        ),
      ),
    );

    return _wrapConsolePage(
      context,
      title: '备份、同步与追踪',
      pcChild: pcScaffold,
      body: consoleBody,
      confirmHint: '打开',
    );
  }
}
