import 'classic_browse_pages.dart' show classicSourceEnabled;
import 'package:pica_comic/suwayomi/suwayomi_models.dart' show SuwayomiManga;
import 'package:pica_comic/suwayomi/suwayomi_recommendations_page.dart'
    show RecommendationRanker;
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:pica_comic/suwayomi/suwayomi_stats_page.dart'
    show readingActivityCard;
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/embedded/classic_ui.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';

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
  Future<void> _taskMenu(Offset point, DownloadTask t) async {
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

    return Scaffold(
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
                          '章节并发 ${lib.downloadConcurrency} · 图片线程 ${lib.downloadImageThreads}',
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
                      classicGroupCard(context, children: [
                        for (final (i, t) in visible)
                          GestureDetector(
                              onSecondaryTapUp: (d) =>
                                  _taskMenu(d.globalPosition, t),
                              child: _buildTaskTile(context, lib, t, i,
                                  queue.length, minMovable)),
                      ]),
                  ],
                ),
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

  Future<void> _bookMenu(
      BuildContext ctx, Offset position, JsonMap book, List<int> ids) async {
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
          final dir = lib.offlineDirectory(ids.first);
          if (dir == null || !await launchUrl(dir.uri)) {
            _notice('找不到下载目录');
          }
        case 'export':
          final path = await FilePicker.platform
              .getDirectoryPath(dialogTitle: '选择导出目标目录');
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
    if (ok != true) return;
    try {
      await widget.library.batchDeleteOffline(chapterIds);
      _notice('已删除「$title」的离线章节');
    } catch (e) {
      _notice('删除失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    final cs = Theme.of(context).colorScheme;
    final groups = _loadGroups();
    final totalChapters = groups.fold<int>(0, (s, g) => s + g.count);

    return Scaffold(
      appBar: AppBar(title: const Text('已下载漫画'), actions: [
        IconButton(
            tooltip: '刷新',
            onPressed: _onChanged,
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
                          GestureDetector(
                              onSecondaryTapUp: (d) => _bookMenu(context,
                                  d.globalPosition, g.book, g.chapterIds),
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
                              )),
                      ],
                    ),
                  ],
                ),
              ),
            ),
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

  int _pickInt(JsonMap stats, String key) {
    final v = stats[key];
    return v is num ? v.toInt() : 0;
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    final cs = Theme.of(context).colorScheme;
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

    return Scaffold(
      appBar: AppBar(title: const Text('阅读统计'), actions: [
        IconButton(
            tooltip: '刷新统计',
            onPressed: _onChanged,
            icon: const Icon(Icons.refresh))
      ]),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 600 ? 3 : 2;
                  const spacing = 10.0;
                  final itemW =
                      (constraints.maxWidth - spacing * (cols - 1)) / cols;
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      SizedBox(
                        width: itemW,
                        child: metricCard(
                          Icons.collections_bookmark_outlined,
                          '书架作品',
                          '$totalBooks',
                        ),
                      ),
                      SizedBox(
                        width: itemW,
                        child: metricCard(
                          Icons.menu_book_outlined,
                          '已读章节',
                          '$readChapters / $totalChapters',
                        ),
                      ),
                      SizedBox(
                        width: itemW,
                        child: metricCard(
                          Icons.download_done_outlined,
                          '离线章节',
                          '$offlineChapters',
                          color: const Color(0xFF1F6F36),
                        ),
                      ),
                      SizedBox(
                        width: itemW,
                        child: metricCard(
                          Icons.bookmark_outline_rounded,
                          '书签章节',
                          '$bookmarks',
                        ),
                      ),
                      SizedBox(
                        width: itemW,
                        child: metricCard(
                          Icons.folder_outlined,
                          '本地 / 在线',
                          '$localBooks / $onlineBooks',
                        ),
                      ),
                      SizedBox(
                        width: itemW,
                        child: metricCard(
                          Icons.label_outline_rounded,
                          '分类 / 图源',
                          '$categoriesCount / $sourcesCount',
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 18),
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
              classicGroupCard(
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
              const SizedBox(height: 18),
              readingActivityCard(activity),
              if (groups.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text('阅读状态分布'),
                for (final g in groups)
                  barRow(g.key, g.value.length, totalBooks, cs.primary),
              ],
              if (tags.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text('题材 / 标签分布 Top 15'),
                Wrap(spacing: 6, children: [
                  for (final tag in tags.take(15))
                    Chip(label: Text('${tag.key} · ${tag.value}'))
                ]),
              ],
              if (status.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text('出版状态分布'),
                for (final e in status.entries)
                  barRow(e.key, e.value, totalBooks, cs.secondary),
              ],
              if (catRows.isNotEmpty) ...[
                const SizedBox(height: 18),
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
                classicGroupCard(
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
              ],
              if (srcRows.isNotEmpty) ...[
                const SizedBox(height: 18),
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
                classicGroupCard(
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
              ],
            ],
          ),
        ),
      ),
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

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    final cs = Theme.of(context).colorScheme;
    final errors = lib.updateErrors;

    return Scaffold(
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
                                onPressed: () async {
                                  try {
                                    await lib.retryUpdateError(e);
                                    _notice('已重新更新「$bookTitle」');
                                  } catch (err) {
                                    _notice('重试失败：$err');
                                  }
                                },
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

class _CalendarState extends State<EmbeddedUpdateCalendarPage> {
  late DateTime _month;
  DateTime? _selected;
  bool _dueOnly = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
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

  Future<void> _showBookMenu(Offset globalPosition, JsonMap book) async {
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
  Widget build(BuildContext context) => DefaultTabController(
      length: 2,
      child: Scaffold(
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
                    icon: const Icon(Icons.refresh)),
              ],
              bottom:
                  const TabBar(tabs: [Tab(text: '预计更新'), Tab(text: '最近更新')])),
          body: ListenableBuilder(
              listenable: widget.library,
              builder: (_, __) =>
                  TabBarView(children: [_forecast(), _recent()]))));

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
      BuildContext context, JsonMap book, String subtitle) {
    return GestureDetector(
      onSecondaryTapUp: (d) => _showBookMenu(d.globalPosition, book),
      child: ListTile(
        leading:
            classicCoverThumb(context, widget.library, book, width: 42, height: 54),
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
    );
  }

  Widget _forecast() {
    final lib = widget.library;
    final cs = Theme.of(context).colorScheme;
    final today = DateUtils.dateOnly(DateTime.now());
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
    final estimates = [
      for (final b in books)
        (
          book: b,
          estimate:
              classicUploadEstimate(uploads[b['id']] ?? const [], now: today)
        )
    ];
    estimates.sort((a, b) =>
        (a.estimate.nextDate?.millisecondsSinceEpoch ?? 9223372036854775807)
            .compareTo(b.estimate.nextDate?.millisecondsSinceEpoch ??
                9223372036854775807));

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
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(padding: const EdgeInsets.all(16), children: [
              if (_busy) const LinearProgressIndicator(),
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
                      FilterChip(
                        label: Text(
                            '${e.key.month}/${e.key.day} · ${e.value} 本'),
                        selected: day != null && DateUtils.isSameDay(day, e.key),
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
                _buildSectionHeader(context, '已逾期', overdue.length, cs.error),
                for (final e in overdue)
                  _buildForecastTile(context, e.book, e.estimate.label),
              ],
              if (upcoming.isNotEmpty) ...[
                _buildSectionHeader(
                    context, '即将更新', upcoming.length, cs.primary),
                for (final e in upcoming)
                  _buildForecastTile(context, e.book, e.estimate.label),
              ],
              if (insufficient.isNotEmpty) ...[
                _buildSectionHeader(
                    context, '样本不足', insufficient.length, cs.onSurfaceVariant),
                for (final e in insufficient)
                  _buildForecastTile(context, e.book, e.estimate.label),
              ],
            ])));
  }

  Widget _recent() {
    final library = widget.library;
    final onOpenBook = widget.onOpenBook;
    final cs = Theme.of(context).colorScheme;
    final entries = library.updateCalendar(days: 30);
    final grouped = <String, List<JsonMap>>{};
    for (final e in entries) {
      final date = (e['date'] ?? '').toString();
      grouped.putIfAbsent(date, () => []).add(e);
    }
    final dates = grouped.keys.toList();

    return dates.isEmpty
        ? classicEmptyState(
            context,
            icon: Icons.calendar_month_outlined,
            title: '近 30 天无更新记录',
            subtitle: '更新书架后，新章节的日期分布将在此按天展示。',
          )
        : Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                children: [
                  for (final date in dates) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                      child: Row(
                        children: [
                          Text(
                            date,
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
                              context, '${grouped[date]!.length} 部'),
                          const SizedBox(width: 10),
                          const Expanded(child: Divider(height: 1)),
                        ],
                      ),
                    ),
                    classicGroupCard(
                      context,
                      children: [
                        for (final item in grouped[date]!)
                          GestureDetector(
                            onSecondaryTapUp: (d) => _showBookMenu(
                              d.globalPosition,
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
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () => onOpenBook(item['bookId'] as int),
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

/// Full-page recommendations grid built on `Library.recommendations()`.
class EmbeddedRecommendationsPage extends StatefulWidget {
  const EmbeddedRecommendationsPage({
    super.key,
    required this.library,
    required this.onOpenBook,
    this.seedBook,
  });

  final Library library;
  final Future<void> Function(int bookId) onOpenBook;
  final JsonMap? seedBook;

  @override
  State<EmbeddedRecommendationsPage> createState() =>
      _EmbeddedRecommendationsPageState();
}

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

  @override
  void initState() {
    super.initState();
    _load();
  }

  int _generation = 0;
  bool _online = false;
  bool _opening = false;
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
        final fav = (b['book']['favorite'] as int? ?? 0)
            .compareTo(a['book']['favorite'] as int? ?? 0);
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
    return (
      items: merged,
      failedSources: failedBySource.values.toList(),
      totalSources: allIds.length,
      cancelled: false,
    );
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
            book.addAll(lib.book(id));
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

  void _load({List<String>? retrySourceIds}) {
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
    if (_online) {
      _future = _searchOnline(
        seed,
        _generation,
        onlySourceIds: retrySourceIds,
        existing: retrySourceIds == null ? const [] : _cachedOnlineItems,
      );
    } else {
      _future = widget.library.recommendations(seed, limit: 24).then(
            (list) => (
              items: list,
              failedSources: const <({String id, String name, String error})>[],
              totalSources: list.length,
              cancelled: false,
            ),
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final seedTitle = (_activeSeed?['title'] ?? '').toString();
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        actions: [
          if (_activeSeed != null && _activeSeed!['source'] != 'local')
            TextButton.icon(
                onPressed: () => setState(() {
                      _online = !_online;
                      _load();
                    }),
                icon: Icon(_online ? Icons.book : Icons.public),
                label: Text(_online ? '本地推荐' : '跨源推荐')),
          IconButton(
              tooltip: '刷新推荐',
              onPressed: () => setState(_load),
              icon: const Icon(Icons.refresh))
        ],
        title: Text(seedTitle.isEmpty ? '相关推荐' : '推荐 · $seedTitle'),
      ),
      body: FutureBuilder<_RecResult>(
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
          final items = result.items;
          final failed = result.failedSources;
          final total = result.totalSources;
          if (_online && total == 0 && items.isEmpty) {
            return classicEmptyState(
              context,
              icon: Icons.extension_off_outlined,
              title: '无可用图源',
              subtitle: '当前没有启用且可见的在线图源，请先在「浏览 → 图源」中启用或安装图源。',
            );
          }
          if (_online &&
              items.isEmpty &&
              failed.isNotEmpty &&
              failed.length >= total) {
            return classicEmptyState(
              context,
              icon: Icons.cloud_off_outlined,
              title: '全部图源查询失败',
              subtitle: failed
                  .map((f) => '${f.name}：${f.error}')
                  .take(4)
                  .join('\n'),
              actionLabel: '重试全部',
              actionIcon: Icons.refresh,
              onAction: () => setState(_load),
            );
          }
          if (items.isEmpty && failed.isNotEmpty) {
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
          if (items.isEmpty) {
            return classicEmptyState(
              context,
              icon: Icons.auto_awesome_outlined,
              title: '暂无推荐结果',
              subtitle: _online
                  ? '可见图源未返回相关作品，请检查图源或稍后重试。'
                  : '添加更多作品和分类后，可根据标题与分类为您生成本地相似推荐。',
            );
          }
          return Column(
            children: [
              if (failed.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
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
                      TextButton.icon(
                        onPressed: () => setState(() => _load(
                              retrySourceIds:
                                  failed.map((f) => f.id).toList(),
                            )),
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('重试失败图源'),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 175,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.66,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final entry = items[i];
                    final book = entry['book'] as JsonMap? ?? entry;
                    final reason = (entry['reason'] ?? '').toString();
                    return ClassicMangaCard(
                      library: widget.library,
                      book: book,
                      title: (book['title'] ?? '').toString(),
                      categoryTag: reason.isEmpty ? null : reason,
                      isLocal: book['source'] == 'local',
                      inLibrary: book['favorite'] == 1,
                      onTap: () => _openCandidate(book),
                      onSecondaryTapUp: (d) async {
                        final choice = await showClassicContextMenu(
                          context,
                          d.globalPosition,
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
                        if (!context.mounted) return;
                        if (choice == 'browser') {
                          await openClassicBookWebsite(
                              context, widget.library, book);
                        } else if (choice == 'favorite') {
                          await _openCandidate(book, toggle: true);
                        } else if (choice == 'open') {
                          await _openCandidate(book);
                        } else if (choice == 'copy') {
                          await copyMangaTitle(
                            context,
                            (book['title'] ?? '').toString(),
                          );
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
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

    return Scaffold(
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
                      davUrl.isEmpty
                          ? '未配置 WebDAV 服务器'
                          : [
                              davTarget,
                              if (davLastError.isNotEmpty) '最近失败：$davLastError',
                              if (davLastError.isEmpty &&
                                  davLastSuccess.isNotEmpty)
                                '上次成功：$davLastSuccess',
                            ].join(' · '),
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
                    leading: classicIconBadge(context, Icons.file_download_outlined),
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
                      koUrl.isEmpty
                          ? '未配置 · 策略：$koPolicyText · $koChecksumText · 容差 ${lib.koToleranceLabel}'
                          : '$koUrl · $koPolicyText · $koChecksumText · 容差 ${lib.koToleranceLabel}',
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
                      [
                        '备份：${intervalLabel(backupInterval)}',
                        'WebDAV：${intervalLabel(davInterval)}',
                        if (lib.option('taskStatus').isNotEmpty)
                          lib.option('taskStatus'),
                      ].join(' · '),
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
  }
}
