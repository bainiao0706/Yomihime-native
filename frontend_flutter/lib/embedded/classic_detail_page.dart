import 'package:pica_comic/hime/hime_hooks.dart' show HimeEventBus;
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/embedded/classic_ui.dart';

import 'classic_more_pages.dart' show EmbeddedDownloadQueuePage;
import 'extension_host.dart';
import 'library.dart';
import 'bangumi_card.dart';
import '../foundation/bangumi.dart';
import 'dart:math' as math;
import 'dart:typed_data';
import '../suwayomi/xbox_gamepad_service.dart';
import '../suwayomi/gamepad_focus.dart';
import '../suwayomi/gamepad_console.dart';
import '../components/input_mode.dart';
import '../components/motion.dart';
import '../foundation/app.dart';
part 'console_detail.dart';

class EmbeddedMangaDetailPage extends StatefulWidget {
  const EmbeddedMangaDetailPage({
    super.key,
    required this.library,
    required this.bookId,
    required this.onReadChapter,
    this.panoramaCover = true,
    this.onOpenGlobalSearch,
    this.onOpenMigrate,
    this.onOpenRecommendations,
    this.onOpenWebViewVerify,
    this.onManageCategories,
    this.onEditNote,
    this.onOpenTrackers,
    this.onExportPdf,
    this.onExportCbz,
    this.onRefreshBook,
    this.onNotice,
    this.onChanged,
  });

  final Library library;
  final int bookId;
  final Future<void> Function(JsonMap book, int chapterId) onReadChapter;
  final bool panoramaCover;
  final Future<void> Function(String query)? onOpenGlobalSearch;
  final Future<void> Function(JsonMap book)? onOpenMigrate;
  final Future<void> Function(JsonMap book)? onOpenRecommendations;
  final Future<void> Function(JsonMap book)? onOpenWebViewVerify;
  final Future<void> Function(JsonMap book)? onManageCategories;
  final Future<void> Function(JsonMap book)? onEditNote;
  final Future<void> Function(JsonMap book)? onOpenTrackers;
  final Future<void> Function(JsonMap book, JsonMap chapter)? onExportPdf;
  final Future<void> Function(JsonMap book, JsonMap chapter)? onExportCbz;
  final Future<void> Function(JsonMap book)? onRefreshBook;
  final void Function(String message)? onNotice;
  final VoidCallback? onChanged;

  @override
  State<EmbeddedMangaDetailPage> createState() =>
      _EmbeddedMangaDetailPageState();
}

class _EmbeddedMangaDetailPageState extends State<EmbeddedMangaDetailPage> {
  Library get lib => widget.library;

  late final bool Function() _menuHandler = _showConsoleMenu;
  bool _refreshing = false;
  bool _refreshingCover = false;
  bool _descExpanded = false;
  bool _chapterSortDesc = true;
  String _chapterSortBy = 'source'; // source | number | date
  String _chapterFilter = 'all'; // all | unread | downloaded | bookmarked | dup
  bool _chapterSelectMode = false;
  final Set<int> _selectedChapterIds = <int>{};
  int _coverRevision = 0;
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _showAppBarTitle = ValueNotifier<bool>(false);

  void _onDetailScroll() {
    if (!_scrollController.hasClients) return;
    final show = _scrollController.offset > 120;
    if (show != _showAppBarTitle.value) {
      _showAppBarTitle.value = show;
    }
  }

  Object? _detailCacheKey;
  ({
    JsonMap? book,
    JsonMap meta,
    String description,
    List<String> genres,
    String note,
    List<JsonMap> allChapters,
    List<JsonMap> sourceAsc,
    List<String> availableScanlators,
    Set<String> availableScanlatorKeys,
    Set<String> activeHiddenScanlators,
    Set<int> duplicateChapterIds,
    bool hasAnyDup,
    List<JsonMap> asc,
    List<JsonMap> sorted,
    int unreadCount,
    int downloadedCount,
    double readRatio,
    bool showDescToggle,
    bool showPanorama,
  })? _detailCache;

  int _dbTotalChanges() {
    final rows = lib.db.select('SELECT total_changes() AS c');
    if (rows.isEmpty) return 0;
    return (rows.first['c'] as int?) ?? 0;
  }

  @override
  void initState() {
    super.initState();
    if (!lib.isBookHidden(widget.bookId)) {
      HimeEventBus.emitAppEvent(HimeEventBus.bookOpened);
    }
    _scrollController.addListener(_onDetailScroll);
    XboxGamepadService.instance.console.addListener(_onLibraryChanged);
    XboxGamepadService.instance.detailMenus.add(_menuHandler);
    lib.addListener(_onLibraryChanged);
    _loadMissingMetadata();
  }

  Future<void> _loadMissingMetadata() async {
    final prefs = SuwayomiService.instance;
    if (prefs.incognitoMode ||
        lib.downloadedOnly ||
        (prefs.appLockEnabled && !prefs.appUnlocked)) {
      return;
    }
    final book = _currentBook();
    if (book == null ||
        book['source'] == 'local' ||
        lib.rows(
            "SELECT 1 FROM book_meta WHERE book=? AND (author<>'' OR description<>'' OR genres<>'[]' OR status<>0)",
            [widget.bookId]).isNotEmpty) {
      return;
    }
    try {
      await lib.fetchDetails(book);
    } catch (_) {
      // Existing chapters remain usable when a source is offline.
    }
  }

  @override
  void didUpdateWidget(covariant EmbeddedMangaDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      oldWidget.library.removeListener(_onLibraryChanged);
      widget.library.addListener(_onLibraryChanged);
      _detailCacheKey = null;
      _detailCache = null;
    }
    if (oldWidget.bookId != widget.bookId) {
      _chapterSelectMode = false;
      _selectedChapterIds.clear();
      _descExpanded = false;
      _chapterFilter = 'all';
      _detailCacheKey = null;
      _detailCache = null;
      _showAppBarTitle.value = false;
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onDetailScroll);
    _scrollController.dispose();
    _showAppBarTitle.dispose();
    XboxGamepadService.instance.console.removeListener(_onLibraryChanged);
    XboxGamepadService.instance.detailMenus.remove(_menuHandler);
    lib.removeListener(_onLibraryChanged);
    super.dispose();
  }

  void _toggleBookFavorite(int id, bool isFav, bool isLocal) {
    lib.favorite(id, !isFav);
    _notifyChanged();
    if (!isFav && !lib.isBookHidden(id)) {
      final prefs = SuwayomiService.instance;
      if (prefs.shouldAutoOpenTrackOnAdd) {
        widget.onOpenTrackers?.call(lib.book(id));
      }
      if (prefs.libraryAutoFetchOnAdd && !isLocal) {
        _refreshBook(lib.book(id));
      }
    }
  }

  Widget _ratingCard(JsonMap book) => BangumiCard(
        book: book,
        service: Bangumi.forLibrary(lib.home),
      );

  void _onLibraryChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _updateState(VoidCallback fn) {
    if (!mounted) return;
    setState(fn);
  }

  void _notify(String message) {
    if (widget.onNotice != null) {
      widget.onNotice!(message);
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _notifyChanged() => widget.onChanged?.call();

  JsonMap? _currentBook() {
    final found = lib.rows(
        'SELECT * FROM books WHERE id=? AND id IN (${lib.visibleBookIdsSql})',
        [widget.bookId]);
    return found.firstOrNull;
  }

  String _sourceName(String sourceId) {
    if (sourceId == 'local') return '本地漫画';
    for (final s in lib.sources) {
      if (s['id'] == sourceId) {
        final name = (s['name'] as String? ?? '').trim();
        if (name.isNotEmpty) return name;
      }
    }
    return sourceId;
  }

  static String _statusLabel(int status) => switch (status) {
        1 => '连载中',
        2 => '已完结',
        3 => '已授权',
        4 => '出版已完结',
        5 => '已取消',
        6 => '休刊中',
        _ => '',
      };

  static DateTime? _parseTimestamp(int raw) {
    if (raw <= 0) return null;
    if (raw > 1000000000000000) {
      return DateTime.fromMicrosecondsSinceEpoch(raw);
    }
    if (raw > 1000000000000) {
      return DateTime.fromMillisecondsSinceEpoch(raw);
    }
    if (raw > 1000000000) {
      return DateTime.fromMillisecondsSinceEpoch(raw * 1000);
    }
    return null;
  }

  static String _formatDate(int raw) {
    final dt = _parseTimestamp(raw);
    if (dt == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
  }

  static double? _parseChapterNum(JsonMap ch) {
    final raw = ch['number'];
    double? value;
    if (raw is num) {
      value = raw.toDouble();
    } else if (raw is String) {
      value = double.tryParse(raw.trim());
    }
    if (value == null || !value.isFinite || value <= 0) return null;
    return value;
  }

  static int _asInt(Object? raw, [int fallback = 0]) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim()) ?? fallback;
    return fallback;
  }

  DownloadTask? _downloadTaskFor(int chapterId) {
    for (final task in lib.downloadQueue) {
      if (task.chapterId == chapterId) return task;
    }
    return null;
  }

  Future<bool> _confirmDialog({
    required String title,
    required String content,
    String confirmLabel = '确定',
    bool destructive = false,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error,
                    foregroundColor: Theme.of(ctx).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _refreshBook(JsonMap book) async {
    if (_refreshing || book['source'] == 'local') return;
    setState(() => _refreshing = true);
    try {
      if (widget.onRefreshBook != null) {
        await widget.onRefreshBook!(book);
      } else {
        final isFav = book['favorite'] == 1;
        await lib.fetchDetails(book);
        await lib.add(book, favorite: isFav);
        _notify('详情与目录已刷新');
      }
      _notifyChanged();
    } catch (e) {
      if (mounted) _notify('刷新失败：$e');
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _refreshCoverOnly(JsonMap book) async {
    if (_refreshingCover || book['source'] == 'local') return;
    setState(() => _refreshingCover = true);
    try {
      await lib.refreshCover(book);
      await clearClassicCoverThumbCache();
      if (!mounted) return;
      setState(() => _coverRevision++);
      _notify('封面已刷新');
      _notifyChanged();
    } catch (e) {
      if (mounted) _notify('刷新封面失败：$e');
    } finally {
      if (mounted) setState(() => _refreshingCover = false);
    }
  }

  void _enqueueChapters(JsonMap book, List<JsonMap> targets) {
    if (targets.isEmpty || book['source'] == 'local') return;
    final added = lib.enqueueChapters(
        book, targets.where((ch) => ch['offline'] == null));
    if (added == 0) {
      _notify('没有符合条件的待下载章节');
      return;
    }
    if (lib.downloadsPaused) {
      _notify('已加入下载队列 $added 话（当前已暂停）');
    } else {
      _notify(added == 1
          ? '已加入下载队列：${targets.first['name']}'
          : '已将 $added 话加入下载队列');
    }
    _notifyChanged();
  }

  Future<void> _confirmAndDeleteOffline(JsonMap ch) async {
    final cid = ch['id'] as int;
    final ok = await _confirmDialog(
      title: '删除已下载章节',
      content: '确定删除「${ch['name']}」的本地离线文件？将保留阅读进度和书签。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await lib.deleteOffline(cid);
      if (!mounted) return;
      _notify('已删除离线章节：${ch['name']}');
      _notifyChanged();
    } catch (e) {
      if (mounted) _notify('删除失败：$e');
    }
  }

  Future<void> _confirmAndBatchDeleteOffline(List<int> ids) async {
    if (ids.isEmpty) return;
    final ok = await _confirmDialog(
      title: '批量删除离线章节？',
      content: '将移除已选 ${ids.length} 话的离线文件，保留阅读进度和书签。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await lib.batchDeleteOffline(ids);
      if (!mounted) return;
      setState(() {
        _selectedChapterIds.clear();
        _chapterSelectMode = false;
      });
      _notify('已删除 ${ids.length} 话离线文件');
      _notifyChanged();
    } catch (e) {
      if (mounted) _notify('删除下载失败：$e');
    }
  }

  void _markChapters(Iterable<int> ids, bool read) {
    final list = ids.toSet().toList();
    if (list.isEmpty) return;
    lib.markChaptersRead(list, read);
    _notifyChanged();
  }

  Future<void> _exportCbz(JsonMap book, JsonMap ch) async {
    try {
      if (widget.onExportCbz != null) {
        await widget.onExportCbz!(book, ch);
      } else {
        final file = await lib.exportChapterCbz(book, ch);
        if (mounted) _notify('已导出 CBZ 到 ${file.path}');
      }
    } catch (e) {
      if (mounted) _notify('导出 CBZ 失败：$e');
    }
  }

  Future<void> _exportPdf(JsonMap book, JsonMap ch) async {
    try {
      if (widget.onExportPdf != null) {
        await widget.onExportPdf!(book, ch);
      } else {
        final file = await lib.exportChapterPdf(book, ch);
        if (mounted) _notify('已导出 PDF 到 ${file.path}');
      }
    } catch (e) {
      if (mounted) _notify('导出 PDF 失败：$e');
    }
  }

  Future<void> _copyChapterName(JsonMap ch) async {
    final name = (ch['name'] as String?) ?? '';
    await Clipboard.setData(ClipboardData(text: name));
    if (mounted) _notify('已复制章节名：$name');
  }

  Future<void> _copyText(String value) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: trimmed));
    if (mounted) _notify('已复制：$trimmed');
  }

  Future<void> _openScanlatorFilter(
    List<String> availableScanlators,
    Set<String> availableKeys,
  ) async {
    final excluded = Set<String>.from(
      lib.filteredScanlators.map((e) => e.trim()),
    );
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('汉化组筛选'),
          content: SizedBox(
            width: 340,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: ListView(
                shrinkWrap: true,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('取消勾选可隐藏对应汉化组的章节'),
                  ),
                  for (final name in availableScanlators)
                    Builder(
                      builder: (_) {
                        final lower = name.toLowerCase();
                        final isHidden =
                            excluded.any((e) => e.toLowerCase() == lower);
                        return CheckboxListTile(
                          dense: true,
                          title: Text(name),
                          value: !isHidden,
                          onChanged: (checked) {
                            update(() {
                              excluded.removeWhere(
                                (e) => e.toLowerCase() == lower,
                              );
                              if (checked != true) {
                                excluded.add(name);
                              }
                            });
                          },
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                final kept = lib.filteredScanlators.where(
                  (e) => !availableKeys.contains(e.trim().toLowerCase()),
                );
                lib.setFilteredScanlators(kept);
                Navigator.pop(ctx);
              },
              child: const Text('显示全部'),
            ),
            FilledButton(
              onPressed: () {
                lib.setFilteredScanlators(excluded);
                Navigator.pop(ctx);
              },
              child: const Text('应用'),
            ),
          ],
        ),
      ),
    );
    if (mounted) _notifyChanged();
  }

  Future<void> _openOfflineFolder([int? chapterId]) async {
    final error = await openClassicDirectory(chapterId == null
        ? lib.downloadedBookDirectory(widget.bookId)
        : lib.offlineDirectory(chapterId));
    if (mounted && error != null) _notify(error);
  }

  Future<void> _showChapterMenu(
    JsonMap book,
    JsonMap ch,
    List<JsonMap> asc,
    Offset globalPosition,
  ) async {
    final cid = ch['id'] as int;
    final isLocal = book['source'] == 'local';
    final finished = ch['finished'] == 1;
    final bookmarked = ch['bookmark'] == 1;
    final downloaded = ch['offline'] != null;
    final visited = _asInt(ch['visited']) > 0;
    final task = _downloadTaskFor(cid);
    final isActiveDownload = lib.downloads.containsKey(cid) ||
        (task != null && task.status != 'failed');
    final idx = asc.indexWhere((e) => e['id'] == cid);

    final action = await showClassicContextMenu(
      context,
      globalPosition,
      [
        const SuwayomiMenuItem(
          value: 'read',
          label: '阅读此话',
          icon: Icons.menu_book_rounded,
        ),
        SuwayomiMenuItem(
          value: 'toggle_read',
          label: finished ? '标记未读' : '标记已读',
          icon: finished
              ? Icons.radio_button_unchecked_rounded
              : Icons.check_circle_outline_rounded,
        ),
        SuwayomiMenuItem(
          value: 'toggle_bookmark',
          label: bookmarked ? '取消书签' : '添加书签',
          icon: bookmarked
              ? Icons.bookmark_remove_outlined
              : Icons.bookmark_add_outlined,
        ),
        if (!isLocal)
          SuwayomiMenuItem(
            value: isActiveDownload
                ? 'cancel_download'
                : (downloaded ? 'delete_offline' : 'download'),
            label: isActiveDownload ? '取消下载' : (downloaded ? '删除离线' : '下载此话'),
            icon: isActiveDownload
                ? Icons.cancel_outlined
                : (downloaded
                    ? Icons.delete_outline_rounded
                    : Icons.download_rounded),
            destructive: downloaded && !isActiveDownload,
          ),
        SuwayomiMenuItem(
          value: 'prev_read',
          label: '标记此话及之前已读',
          icon: Icons.done_all_rounded,
          enabled: idx >= 0,
        ),
        if (!isLocal && downloaded)
          const SuwayomiMenuItem(
            value: 'folder',
            label: '打开文件目录',
            icon: Icons.folder_open_outlined,
          ),
        if (downloaded)
          const SuwayomiMenuItem(
            value: 'export_cbz',
            label: '导出为 CBZ',
            icon: Icons.folder_zip_outlined,
            dividerBefore: true,
          ),
        SuwayomiMenuItem(
          value: 'export_pdf',
          label: '导出为 PDF',
          icon: Icons.picture_as_pdf_outlined,
          dividerBefore: !downloaded,
        ),
        if (visited)
          const SuwayomiMenuItem(
            value: 'clear_history',
            label: '清除此章历史',
            icon: Icons.history_toggle_off_rounded,
            destructive: true,
          ),
        const SuwayomiMenuItem(
          value: 'copy_name',
          label: '复制章节名',
          icon: Icons.copy_rounded,
          dividerBefore: true,
        ),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'read':
        await widget.onReadChapter(book, cid);
      case 'toggle_read':
        _markChapters([cid], !finished);
      case 'toggle_bookmark':
        lib.bookmark(cid, !bookmarked);
        _notifyChanged();
      case 'download':
        _enqueueChapters(book, [ch]);
      case 'cancel_download':
        lib.cancelDownload(cid);
        _notify('已取消下载：${ch['name']}');
      case 'delete_offline':
        await _confirmAndDeleteOffline(ch);
      case 'prev_read':
        if (idx >= 0) {
          _markChapters(
              asc.sublist(0, idx + 1).map((e) => e['id'] as int), true);
        }
      case 'folder':
        await _openOfflineFolder(cid);
      case 'export_cbz':
        await _exportCbz(book, ch);
      case 'export_pdf':
        await _exportPdf(book, ch);
      case 'clear_history':
        lib.clearHistory(chapterId: cid);
        _notify('已清除此章历史');
        _notifyChanged();
      case 'copy_name':
        await _copyChapterName(ch);
    }
  }

  Map<int, DownloadTask> _tasksByChapter = const {};

  Widget _buildChapterDownloadAction(JsonMap book, JsonMap ch) {
    final task = _tasksByChapter[ch['id']];
    if (task?.status == 'downloading' || lib.downloads.containsKey(ch['id'])) {
      return ListenableBuilder(
        listenable: lib.downloadProgress,
        builder: (_, __) => _downloadButton(book, ch, task),
      );
    }
    return _downloadButton(book, ch, task);
  }

  Widget _downloadButton(JsonMap book, JsonMap ch, DownloadTask? task) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cid = ch['id'] as int;
    final activeProgress = lib.downloads[cid];
    final downloaded = ch['offline'] != null;

    if (task != null && task.status == 'failed') {
      return IconButton(
        tooltip: '下载失败，点击重试\n${task.error ?? ''}',
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        icon: Icon(Icons.error_outline_rounded, size: 19, color: cs.error),
        onPressed: () => _enqueueChapters(book, [ch]),
      );
    }
    if (activeProgress != null || task != null) {
      final rawProgress = activeProgress ?? task?.progress ?? 0.0;
      final isDownloading =
          activeProgress != null || task?.status == 'downloading';
      final isPaused = task?.status == 'paused' && activeProgress == null;
      final pct = (rawProgress.clamp(0.0, 1.0) * 100).round();
      return IconButton(
        tooltip: isDownloading
            ? '下载中 $pct%，点击取消'
            : (isPaused ? '已暂停，点击取消' : '排队中，点击取消'),
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        icon: SizedBox(
          width: 20,
          height: 20,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CircularProgressIndicator(
                strokeWidth: 2.1,
                value: !isDownloading ? 0 : rawProgress > 0
                    ? rawProgress.clamp(0.0, 1.0)
                    : null,
              ),
              const Icon(Icons.close_rounded, size: 11),
            ],
          ),
        ),
        onPressed: () {
          lib.cancelDownload(cid);
          _notify('已取消下载：${ch['name']}');
        },
      );
    }
    if (downloaded) {
      return IconButton(
        tooltip: '已下载，点击删除',
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        icon: Icon(
          Icons.download_done_rounded,
          size: 19,
          color: isDark ? const Color(0xFF81C784) : const Color(0xFF1B5E20),
        ),
        onPressed: () => _confirmAndDeleteOffline(ch),
      );
    }
    return IconButton(
      tooltip: '下载此话',
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
      icon: const Icon(Icons.download_rounded, size: 19),
      onPressed: () => _enqueueChapters(book, [ch]),
    );
  }

  PreferredSizeWidget _buildAppBar({
    required JsonMap book,
    required List<JsonMap> allChapters,
    required List<JsonMap> sortedChapters,
  }) {
    final cs = Theme.of(context).colorScheme;
    final title = (book['title'] as String?) ?? '';
    final isLocal = book['source'] == 'local';

    if (_chapterSelectMode) {
      final selectedChapters = allChapters
          .where((c) => _selectedChapterIds.contains(c['id']))
          .toList();
      final selectedOfflineIds = selectedChapters
          .where((c) => c['offline'] != null)
          .map((c) => c['id'] as int)
          .toList();

      return AppBar(
        backgroundColor: cs.surfaceContainerHigh,
        leading: IconButton(
          tooltip: '退出选择',
          icon: const Icon(Icons.close_rounded),
          onPressed: () => setState(() {
            _chapterSelectMode = false;
            _selectedChapterIds.clear();
          }),
        ),
        title: Text('已选 ${_selectedChapterIds.length} 话'),
        actions: [
          IconButton(
            tooltip: '全选',
            icon: const Icon(Icons.select_all_rounded),
            onPressed: sortedChapters.isEmpty
                ? null
                : () => setState(() {
                      _selectedChapterIds
                        ..clear()
                        ..addAll(sortedChapters.map((c) => c['id'] as int));
                    }),
          ),
          IconButton(
            tooltip: '反选',
            icon: const Icon(Icons.flip_to_back_rounded),
            onPressed: sortedChapters.isEmpty
                ? null
                : () => setState(() {
                      final all =
                          sortedChapters.map((c) => c['id'] as int).toSet();
                      final next = all.difference(_selectedChapterIds);
                      _selectedChapterIds
                        ..clear()
                        ..addAll(next);
                    }),
          ),
          IconButton(
            tooltip: '标记已读',
            icon: const Icon(Icons.done_all_rounded),
            onPressed: _selectedChapterIds.isEmpty
                ? null
                : () {
                    _markChapters(_selectedChapterIds, true);
                    setState(() {
                      _selectedChapterIds.clear();
                      _chapterSelectMode = false;
                    });
                  },
          ),
          IconButton(
            tooltip: '标记未读',
            icon: const Icon(Icons.remove_done_rounded),
            onPressed: _selectedChapterIds.isEmpty
                ? null
                : () {
                    _markChapters(_selectedChapterIds, false);
                    setState(() {
                      _selectedChapterIds.clear();
                      _chapterSelectMode = false;
                    });
                  },
          ),
          if (!isLocal)
            IconButton(
              tooltip: '批量下载',
              icon: const Icon(Icons.download_rounded),
              onPressed: _selectedChapterIds.isEmpty
                  ? null
                  : () {
                      final targets = selectedChapters
                          .where((c) => c['offline'] == null)
                          .toList();
                      _enqueueChapters(book, targets);
                      setState(() {
                        _selectedChapterIds.clear();
                        _chapterSelectMode = false;
                      });
                    },
            ),
          if (!isLocal)
            IconButton(
              tooltip: '删除离线',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: selectedOfflineIds.isEmpty
                  ? null
                  : () => _confirmAndBatchDeleteOffline(selectedOfflineIds),
            ),
        ],
      );
    }

    final tasks = _tasksByChapter.values.where((t) => t.bookId == widget.bookId);
    final failed = tasks.where((t) => t.status == 'failed').length;
    final active = tasks.where((t) => t.status == 'downloading').length;
    final waiting = tasks.length - active - failed;
    return AppBar(
      title: ValueListenableBuilder<bool>(
        valueListenable: _showAppBarTitle,
        builder: (_, show, __) => show
            ? Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              )
            : const SizedBox.shrink(),
      ),
      actions: [
        if (tasks.isNotEmpty)
          IconButton(
            tooltip: '下载队列 · 下载中 $active · 等待 $waiting · 失败 $failed',
            icon: Badge.count(
              count: tasks.length,
              child: Icon(failed > 0
                  ? Icons.error_outline_rounded
                  : Icons.downloading_rounded),
            ),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => EmbeddedDownloadQueuePage(library: lib),
            )),
          ),
        IconButton(
          tooltip: '复制标题',
          icon: const Icon(Icons.copy_rounded),
          onPressed: () => copyMangaTitle(context, title),
        ),
        IconButton(
          tooltip: '章节多选',
          icon: const Icon(Icons.checklist_rounded),
          onPressed: allChapters.isEmpty
              ? null
              : () => setState(() => _chapterSelectMode = true),
        ),
        if (widget.onOpenGlobalSearch != null)
          IconButton(
            tooltip: '全局搜索相似作品',
            icon: const Icon(Icons.travel_explore_rounded),
            onPressed: () => widget.onOpenGlobalSearch!(title),
          ),
        if (!isLocal && widget.onOpenWebViewVerify != null)
          IconButton(
            tooltip: '网页验证 / 浏览器',
            icon: const Icon(Icons.public_rounded),
            onPressed: () => widget.onOpenWebViewVerify!(book),
          ),
        if (!isLocal)
          IconButton(
            tooltip: '刷新详情与目录',
            icon: _refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
            onPressed: _refreshing ? null : () => _refreshBook(book),
          ),
      ],
    );
  }

  Widget _buildHeader(
    BuildContext context, {
    required JsonMap book,
    required JsonMap meta,
    required List<JsonMap> allChapters,
    required List<JsonMap> sourceAsc,
    required bool panorama,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final id = book['id'] as int;
    final title = (book['title'] as String?) ?? '';
    final sourceId = (book['source'] as String?) ?? '';
    final isLocal = sourceId == 'local';
    final isFav = book['favorite'] == 1;
    final author = (meta['author'] as String? ?? '').trim();
    final artist = (meta['artist'] as String? ?? '').trim();
    final status = _asInt(meta['status']);
    final statusText = _statusLabel(status);
    final estimate = classicUpdateEstimate(sourceAsc);
    final resumeCh = classicResumeChapter(sourceAsc);
    final resumeInProgress = resumeCh != null &&
        _asInt(resumeCh['visited']) > 0 &&
        resumeCh['finished'] != 1;
    final creatorEntries = <({String name, IconData icon})>[
      if (author.isNotEmpty) (name: author, icon: Icons.person_outline),
      if (artist.isNotEmpty && artist != author)
        (name: artist, icon: Icons.brush_outlined),
    ];
    final canGlobalSearch = widget.onOpenGlobalSearch != null;
    final searchCopyHint =
        canGlobalSearch ? '点击全局搜索 · 长按或右键复制' : '长按或右键复制';

    return LayoutBuilder(
      builder: (headerCtx, headerConstraints) {
        final maxW = headerConstraints.maxWidth;
        final isStacked = maxW < 400;
        final isCompactHeader = maxW < 540;
        final coverWidth = isStacked
            ? 80.0
            : (isCompactHeader ? 96.0 : (panorama ? 142.0 : 104.0));
        final coverHeight = isStacked
            ? 118.0
            : (isCompactHeader ? 140.0 : (panorama ? 208.0 : 152.0));
        final headerPadding = isCompactHeader
            ? const EdgeInsets.all(16)
            : (panorama
                ? const EdgeInsets.fromLTRB(24, 34, 24, 24)
                : const EdgeInsets.fromLTRB(20, 20, 20, 18));

        final coverWidget = Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: panorama ? 0.48 : 0.22),
                blurRadius: panorama ? 24 : 12,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Container(
            padding: const EdgeInsets.all(0.9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: Colors.white.withValues(alpha: isDark ? 0.14 : 0.55),
            ),
            child: KeyedSubtree(
              key: ValueKey('detail-cover-$id-$_coverRevision'),
              child: classicCoverThumb(
                headerCtx,
                lib,
                book,
                width: coverWidth,
                height: coverHeight,
                radius: 11.2,
              ),
            ),
          ),
        );

        final tonalStyle = OutlinedButton.styleFrom(
          backgroundColor: isDark
              ? Colors.white.withValues(alpha: 0.07)
              : Colors.white.withValues(alpha: 0.72),
          foregroundColor: cs.onSurface,
          side: BorderSide(
            color: classicSubtleBorder(headerCtx, alpha: 1.25),
            width: 0.85,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          visualDensity: VisualDensity.compact,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        );
        final inLibStyle = OutlinedButton.styleFrom(
          backgroundColor: cs.primary.withValues(alpha: 0.14),
          foregroundColor: cs.primary,
          side: BorderSide(
            color: cs.primary.withValues(alpha: 0.4),
            width: 0.9,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          visualDensity: VisualDensity.compact,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        );

        final metaColumn = Column(
          mainAxisAlignment: MainAxisAlignment.end,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Tooltip(
              message: searchCopyHint,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: canGlobalSearch
                      ? () => widget.onOpenGlobalSearch!(title)
                      : null,
                  onLongPress: () => copyMangaTitle(context, title),
                  onSecondaryTap: () => copyMangaTitle(context, title),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 2, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            style: Theme.of(headerCtx)
                                .textTheme
                                .headlineSmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          canGlobalSearch
                              ? Icons.search_rounded
                              : Icons.copy_rounded,
                          size: 16,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (creatorEntries.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final entry in creatorEntries)
                    Tooltip(
                      message: searchCopyHint,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: canGlobalSearch
                              ? () => widget.onOpenGlobalSearch!(entry.name)
                              : null,
                          onLongPress: () => _copyText(entry.name),
                          onSecondaryTap: () => _copyText(entry.name),
                          child: classicMetaPill(
                            headerCtx,
                            entry.name,
                            icon: entry.icon,
                            fg: cs.onSurface.withValues(alpha: 0.88),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3.5),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                classicMetaPill(
                  headerCtx,
                  _sourceName(sourceId),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                ),
                if (!isLocal && estimate.nextDate != null)
                  classicMetaPill(headerCtx, estimate.label,
                      icon: Icons.calendar_today_outlined),
                if (statusText.isNotEmpty)
                  classicMetaPill(
                    headerCtx,
                    statusText,
                    fg: cs.primary,
                    bg: cs.primary.withValues(alpha: 0.14),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  ),
                classicMetaPill(
                  headerCtx,
                  '${allChapters.length} 话',
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                ),
                if (isFav)
                  classicMetaPill(
                    headerCtx,
                    '已在书架',
                    icon: Icons.favorite_rounded,
                    fg: cs.primary,
                    bg: cs.primary.withValues(alpha: 0.12),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (resumeCh != null)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 8),
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 19),
                    label: Text(resumeInProgress ? '继续阅读' : '开始阅读'),
                    onPressed: () =>
                        widget.onReadChapter(book, resumeCh['id'] as int),
                  ),
                OutlinedButton.icon(
                  style: isFav ? inLibStyle : tonalStyle,
                  icon: Icon(
                    isFav
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    size: 17,
                  ),
                  label: Text(isFav ? '已在书架' : '加入书架'),
                  onPressed: () {
                    _toggleBookFavorite(id, isFav, isLocal);
                  },
                ),
                if (widget.onManageCategories != null)
                  OutlinedButton.icon(
                    style: tonalStyle,
                    icon: const Icon(Icons.label_outline_rounded, size: 16),
                    label: const Text('分类'),
                    onPressed: () => widget.onManageCategories!(book),
                  ),
                if (widget.onEditNote != null)
                  OutlinedButton.icon(
                    style: tonalStyle,
                    icon: const Icon(Icons.edit_note_rounded, size: 17),
                    label: const Text('笔记'),
                    onPressed: () => widget.onEditNote!(book),
                  ),
                if (widget.onOpenTrackers != null)
                  OutlinedButton.icon(
                    style: tonalStyle,
                    icon: const Icon(Icons.track_changes_outlined, size: 16),
                    label: const Text('追踪'),
                    onPressed: () => widget.onOpenTrackers!(book),
                  ),
                if (!isLocal && widget.onOpenMigrate != null)
                  OutlinedButton.icon(
                    style: tonalStyle,
                    icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                    label: const Text('迁移'),
                    onPressed: () => widget.onOpenMigrate!(book),
                  ),
                if (widget.onOpenRecommendations != null)
                  OutlinedButton.icon(
                    style: tonalStyle,
                    icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                    label: const Text('相关推荐'),
                    onPressed: () => widget.onOpenRecommendations!(book),
                  ),
                if (!isLocal && widget.onOpenWebViewVerify != null)
                  OutlinedButton.icon(
                    style: tonalStyle,
                    icon: const Icon(Icons.public_rounded, size: 16),
                    label: const Text('网页验证'),
                    onPressed: () => widget.onOpenWebViewVerify!(book),
                  ),
                PopupMenuButton<String>(
                  tooltip: '更多操作',
                  onSelected: (value) async {
                    switch (value) {
                      case 'folder':
                        await _openOfflineFolder();
                      case 'refresh_cover':
                        await _refreshCoverOnly(book);
                      case 'refresh_book':
                        await _refreshBook(book);
                      case 'browser':
                        await openClassicBookWebsite(context, lib, book);
                      case 'copy_title':
                        await copyMangaTitle(context, title);
                    }
                  },
                  itemBuilder: (_) => [
                    if (!isLocal &&
                        allChapters.any((c) => c['offline'] != null))
                      const PopupMenuItem(
                        value: 'folder',
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.folder_open_outlined, size: 18),
                            SizedBox(width: 10),
                            Text('打开文件目录'),
                          ],
                        ),
                      ),
                    if (!isLocal)
                      const PopupMenuItem(
                          value: 'browser',
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.open_in_browser, size: 18),
                            SizedBox(width: 10),
                            Text('在浏览器打开')
                          ])),
                    if (!isLocal)
                      PopupMenuItem(
                        value: 'refresh_cover',
                        enabled: !_refreshingCover,
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.image_outlined, size: 18),
                            SizedBox(width: 10),
                            Text('刷新封面'),
                          ],
                        ),
                      ),
                    if (!isLocal)
                      PopupMenuItem(
                        value: 'refresh_book',
                        enabled: !_refreshing,
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.refresh_rounded, size: 18),
                            SizedBox(width: 10),
                            Text('刷新详情与目录'),
                          ],
                        ),
                      ),
                    const PopupMenuItem(
                      value: 'copy_title',
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.copy_rounded, size: 18),
                          SizedBox(width: 10),
                          Text('复制标题'),
                        ],
                      ),
                    ),
                  ],
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.07)
                          : Colors.white.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: classicSubtleBorder(headerCtx, alpha: 1.25),
                        width: 0.85,
                      ),
                    ),
                    child: Icon(
                      Icons.more_horiz_rounded,
                      size: 18,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );

        return Padding(
          padding: headerPadding,
          child: isStacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    coverWidget,
                    const SizedBox(height: 12),
                    metaColumn,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    coverWidget,
                    SizedBox(
                      width: isCompactHeader ? 12 : (panorama ? 22 : 16),
                    ),
                    Expanded(child: metaColumn),
                  ],
                ),
        );
      },
    );
  }

  Widget _buildChapterSectionHeader({
    required JsonMap book,
    required List<JsonMap> allChapters,
    required List<JsonMap> sortedChapters,
    required int unreadCount,
    required int downloadedCount,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isLocal = book['source'] == 'local';
    final undownloaded =
        allChapters.where((c) => c['offline'] == null).toList();
    final unreadUndownloaded = allChapters
        .where((c) => c['finished'] != 1 && c['offline'] == null)
        .toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${sortedChapters.length}/${allChapters.length} 话',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  '未读 $unreadCount · 已下载 $downloadedCount',
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                IconButton(
                  tooltip: _chapterSortDesc ? '切换为正序' : '切换为倒序',
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints(minWidth: 32, minHeight: 32),
                  icon: Icon(
                    _chapterSortDesc
                        ? Icons.arrow_downward_rounded
                        : Icons.arrow_upward_rounded,
                    size: 18,
                  ),
                  onPressed: () =>
                      setState(() => _chapterSortDesc = !_chapterSortDesc),
                ),
                PopupMenuButton<String>(
                  tooltip: '排序字段',
                  initialValue: _chapterSortBy,
                  icon: const Icon(Icons.sort_rounded, size: 18),
                  onSelected: (v) => setState(() => _chapterSortBy = v),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'source', child: Text('按图源顺序')),
                    PopupMenuItem(value: 'number', child: Text('按章节编号')),
                    PopupMenuItem(value: 'date', child: Text('按上传时间')),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (!isLocal && allChapters.isNotEmpty)
            undownloaded.isEmpty
                ? TextButton.icon(
                    icon: const Icon(Icons.download_done_rounded, size: 16),
                    label: const Text('已全部下载'),
                    onPressed: null,
                  )
                : PopupMenuButton<String>(
                    tooltip: '批量下载章节',
                    onSelected: (mode) {
                      final list = switch (mode) {
                        'unread5' => unreadUndownloaded.take(5).toList(),
                        'unread10' => unreadUndownloaded.take(10).toList(),
                        'unreadAll' => unreadUndownloaded,
                        _ => undownloaded,
                      };
                      _enqueueChapters(book, list);
                    },
                    itemBuilder: (_) => [
                      if (unreadUndownloaded.isNotEmpty)
                        PopupMenuItem(
                          value: 'unread5',
                          child: Text(
                            '下载未读前 5 话 (${unreadUndownloaded.length < 5 ? unreadUndownloaded.length : 5})',
                          ),
                        ),
                      if (unreadUndownloaded.isNotEmpty)
                        PopupMenuItem(
                          value: 'unread10',
                          child: Text(
                            '下载未读前 10 话 (${unreadUndownloaded.length < 10 ? unreadUndownloaded.length : 10})',
                          ),
                        ),
                      if (unreadUndownloaded.isNotEmpty)
                        PopupMenuItem(
                          value: 'unreadAll',
                          child: Text('下载全部未读 (${unreadUndownloaded.length})'),
                        ),
                      PopupMenuItem(
                        value: 'all',
                        child: Text('下载全部未下载 (${undownloaded.length})'),
                      ),
                    ],
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: cs.secondaryContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 7),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.download_rounded,
                              size: 16,
                              color: cs.onSecondaryContainer,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              '批量下载 (${undownloaded.length})',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: cs.onSecondaryContainer,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.arrow_drop_down_rounded,
                              size: 18,
                              color: cs.onSecondaryContainer,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          if (!isLocal && allChapters.isEmpty && !_refreshing)
            TextButton.icon(
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('刷新目录'),
              onPressed: () => _refreshBook(book),
            ),
        ],
      ),
    );
  }

  Widget _buildChapterRow({
    required JsonMap book,
    required JsonMap ch,
    required int displayIndex,
    required List<JsonMap> asc,
    required bool isDuplicate,
  }) {
    final cs = Theme.of(context).colorScheme;
    final cid = ch['id'] as int;
    final isLocal = book['source'] == 'local';
    final finished = ch['finished'] == 1;
    final bookmarked = ch['bookmark'] == 1;
    final downloaded = ch['offline'] != null;
    final visited = _asInt(ch['visited']) > 0;
    final page = _asInt(ch['page'], 1);
    final total = _asInt(ch['total']);
    final scanlator = (ch['scanlator'] as String? ?? '').trim();
    final uploaded = _asInt(ch['uploaded']);
    final uploadText = uploaded > 0 ? _formatDate(uploaded) : '';
    final isSelected = _chapterSelectMode && _selectedChapterIds.contains(cid);
    final idx = asc.indexWhere((e) => e['id'] == cid);

    final statusLabel = visited && !finished
        ? (total > 0 ? '读至第 $page / $total 页' : '读至第 $page 页')
        : (finished ? '已读' : '未读');
    final extraMeta = [
      if (scanlator.isNotEmpty) scanlator,
      if (uploadText.isNotEmpty) uploadText,
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapUp: _chapterSelectMode
            ? null
            : (details) => _showChapterMenu(
                  book,
                  ch,
                  asc,
                  details.globalPosition,
                ),
        child: ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          contentPadding: const EdgeInsets.fromLTRB(10, 2, 6, 2),
          hoverColor: cs.primary.withValues(alpha: 0.055),
          selected: isSelected,
          selectedTileColor: cs.primary.withValues(alpha: 0.12),
          leading: _chapterSelectMode
              ? Checkbox(
                  value: isSelected,
                  onChanged: (_) => setState(() {
                    if (!_selectedChapterIds.remove(cid)) {
                      _selectedChapterIds.add(cid);
                    }
                  }),
                )
              : SizedBox(
                  width: 28,
                  child: Center(
                    child: !finished
                        ? Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: cs.primary,
                              shape: BoxShape.circle,
                            ),
                          )
                        : Text(
                            '$displayIndex',
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                            ),
                          ),
                  ),
                ),
          title: Row(
            children: [
              if (bookmarked)
                Padding(
                  padding: const EdgeInsets.only(right: 5),
                  child: Icon(
                    Icons.bookmark_rounded,
                    size: 16,
                    color: cs.primary,
                  ),
                ),
              Flexible(
                child: Text(
                  (ch['name'] as String?) ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.8,
                    fontWeight: finished ? FontWeight.w400 : FontWeight.w600,
                    color: finished
                        ? cs.onSurface.withValues(alpha: 0.45)
                        : cs.onSurface,
                  ),
                ),
              ),
              if (isDuplicate) ...[
                const SizedBox(width: 6),
                classicMetaPill(
                  context,
                  '重复',
                  fg: cs.onTertiaryContainer,
                  bg: cs.tertiaryContainer.withValues(alpha: 0.72),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                ),
              ],
            ],
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: statusLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: visited && !finished
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: visited && !finished
                          ? cs.primary
                          : cs.onSurfaceVariant.withValues(
                              alpha: finished ? 0.65 : 0.88,
                            ),
                    ),
                  ),
                  if (extraMeta.isNotEmpty)
                    TextSpan(
                      text: ' · $extraMeta',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: cs.onSurfaceVariant.withValues(
                          alpha: finished ? 0.55 : 0.78,
                        ),
                      ),
                    ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: bookmarked ? '取消书签' : '添加书签',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                icon: Icon(
                  bookmarked
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  size: 19,
                  color: bookmarked
                      ? cs.primary
                      : cs.onSurfaceVariant
                          .withValues(alpha: finished ? 0.55 : 0.9),
                ),
                onPressed: () {
                  lib.bookmark(cid, !bookmarked);
                  _notifyChanged();
                },
              ),
              IconButton(
                tooltip: finished ? '标记未读' : '标记已读',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                icon: Icon(
                  finished
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 19,
                  color: finished
                      ? cs.primary.withValues(alpha: 0.72)
                      : cs.onSurfaceVariant,
                ),
                onPressed: () => _markChapters([cid], !finished),
              ),
              if (!isLocal) _buildChapterDownloadAction(book, ch),
              PopupMenuButton<String>(
                tooltip: '更多',
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 18,
                  color: cs.onSurfaceVariant,
                ),
                onSelected: (action) async {
                  switch (action) {
                    case 'prev_read':
                      if (idx >= 0) {
                        _markChapters(
                          asc.sublist(0, idx + 1).map((e) => e['id'] as int),
                          true,
                        );
                      }
                    case 'prev_unread':
                      if (idx >= 0) {
                        _markChapters(
                          asc.sublist(0, idx + 1).map((e) => e['id'] as int),
                          false,
                        );
                      }
                    case 'next_read':
                      if (idx >= 0) {
                        _markChapters(
                          asc.sublist(idx).map((e) => e['id'] as int),
                          true,
                        );
                      }
                    case 'folder':
                      await _openOfflineFolder(cid);
                    case 'export_cbz':
                      await _exportCbz(book, ch);
                    case 'export_pdf':
                      await _exportPdf(book, ch);
                    case 'clear_history':
                      lib.clearHistory(chapterId: cid);
                      _notify('已清除此章历史');
                      _notifyChanged();
                    case 'delete_offline':
                      await _confirmAndDeleteOffline(ch);
                    case 'copy_name':
                      await _copyChapterName(ch);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'prev_read',
                    child: Text('标记此话及之前已读'),
                  ),
                  const PopupMenuItem(
                    value: 'prev_unread',
                    child: Text('标记此话及之前未读'),
                  ),
                  const PopupMenuItem(
                    value: 'next_read',
                    child: Text('标记此话及之后已读'),
                  ),
                  const PopupMenuDivider(),
                  if (!isLocal && downloaded)
                    const PopupMenuItem(
                      value: 'folder',
                      child: Text('打开文件目录'),
                    ),
                  if (downloaded)
                    const PopupMenuItem(
                      value: 'export_cbz',
                      child: Text('导出为 CBZ'),
                    ),
                  const PopupMenuItem(
                    value: 'export_pdf',
                    child: Text('导出为 PDF'),
                  ),
                  if (visited)
                    const PopupMenuItem(
                      value: 'clear_history',
                      child: Text('清除此章历史'),
                    ),
                  if (!isLocal && downloaded)
                    const PopupMenuItem(
                      value: 'delete_offline',
                      child: Text('删除离线'),
                    ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: 'copy_name',
                    child: Text('复制章节名'),
                  ),
                ],
              ),
            ],
          ),
          onLongPress: () => setState(() {
            _chapterSelectMode = true;
            _selectedChapterIds.add(cid);
          }),
          onTap: () {
            if (_chapterSelectMode) {
              setState(() {
                if (!_selectedChapterIds.remove(cid)) {
                  _selectedChapterIds.add(cid);
                }
              });
            } else {
              widget.onReadChapter(book, cid);
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    _tasksByChapter = {for (final t in lib.downloadQueue) t.chapterId: t};
    final cacheKey = (
      _dbTotalChanges(),
      lib.visibleBookIdsSql,
      widget.bookId,
      lib.filteredScanlators.join('\x00'),
      _chapterSortBy,
      _chapterSortDesc,
      _chapterFilter,
      widget.panoramaCover,
    );
    var cached = _detailCacheKey == cacheKey ? _detailCache : null;
    if (cached == null) {
      final fetchedBook = _currentBook();
      if (fetchedBook == null) {
        cached = (
          book: null,
          meta: const <String, dynamic>{},
          description: '',
          genres: const <String>[],
          note: '',
          allChapters: const <JsonMap>[],
          sourceAsc: const <JsonMap>[],
          availableScanlators: const <String>[],
          availableScanlatorKeys: const <String>{},
          activeHiddenScanlators: const <String>{},
          duplicateChapterIds: const <int>{},
          hasAnyDup: false,
          asc: const <JsonMap>[],
          sorted: const <JsonMap>[],
          unreadCount: 0,
          downloadedCount: 0,
          readRatio: 0.0,
          showDescToggle: false,
          showPanorama: false,
        );
      } else {
        final id = fetchedBook['id'] as int;
        final meta = lib.bookMeta(id);
        final description = (meta['description'] as String? ?? '').trim();
        final genres = (meta['genres'] as List? ?? const [])
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
        final note = (meta['note'] as String? ?? '').trim();
        final allChapters = lib.chapters(id);
        final sourceAsc = List<JsonMap>.from(allChapters)
          ..sort((a, b) {
            final cmp = _asInt(a['ordinal']).compareTo(_asInt(b['ordinal']));
            return cmp != 0 ? cmp : _asInt(a['id']).compareTo(_asInt(b['id']));
          });

        final scanlatorMap = <String, String>{};
        final numCounts = <double, int>{};
        for (final ch in allChapters) {
          final s = (ch['scanlator'] as String? ?? '').trim();
          if (s.isNotEmpty) {
            scanlatorMap.putIfAbsent(s.toLowerCase(), () => s);
          }
          final numVal = _parseChapterNum(ch);
          if (numVal != null) {
            numCounts[numVal] = (numCounts[numVal] ?? 0) + 1;
          }
        }
        final availableScanlators = scanlatorMap.values.toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
        final availableScanlatorKeys =
            availableScanlators.map((e) => e.toLowerCase()).toSet();
        final hiddenScanlators =
            lib.filteredScanlators.map((e) => e.trim().toLowerCase()).toSet();
        final activeHiddenScanlators =
            hiddenScanlators.intersection(availableScanlatorKeys);
        final duplicateChapterIds = <int>{
          for (final ch in allChapters)
            if (_parseChapterNum(ch) != null &&
                (numCounts[_parseChapterNum(ch)!] ?? 0) >= 2)
              ch['id'] as int,
        };
        final hasAnyDup = duplicateChapterIds.isNotEmpty;
        final effectiveFilter =
            !hasAnyDup && _chapterFilter == 'dup' ? 'all' : _chapterFilter;

        final asc = List<JsonMap>.from(allChapters)
          ..sort((a, b) {
            final cmp = switch (_chapterSortBy) {
              'number' => (_parseChapterNum(a) ?? double.infinity)
                  .compareTo(_parseChapterNum(b) ?? double.infinity),
              'date' => _asInt(a['uploaded']).compareTo(_asInt(b['uploaded'])),
              _ => _asInt(a['ordinal']).compareTo(_asInt(b['ordinal'])),
            };
            return cmp != 0 ? cmp : _asInt(a['id']).compareTo(_asInt(b['id']));
          });

        final ordered = _chapterSortDesc ? asc.reversed.toList() : asc;
        final sorted = ordered.where((ch) {
          final s = (ch['scanlator'] as String? ?? '').trim().toLowerCase();
          if (s.isNotEmpty && hiddenScanlators.contains(s)) return false;
          final cid = ch['id'] as int;
          return switch (effectiveFilter) {
            'unread' => ch['finished'] != 1,
            'downloaded' => ch['offline'] != null,
            'bookmarked' => ch['bookmark'] == 1,
            'dup' => duplicateChapterIds.contains(cid),
            _ => true,
          };
        }).toList();

        final unreadCount = allChapters.where((c) => c['finished'] != 1).length;
        final downloadedCount =
            allChapters.where((c) => c['offline'] != null).length;
        final readRatio = allChapters.isEmpty
            ? 0.0
            : ((allChapters.length - unreadCount) / allChapters.length)
                .clamp(0.0, 1.0);
        final showDescToggle =
            description.length > 90 || description.contains('\n');
        final coverUrl = (fetchedBook['cover'] as String? ?? '').trim();
        final showPanorama = widget.panoramaCover &&
            (coverUrl.isNotEmpty || fetchedBook['source'] == 'local');

        cached = (
          book: fetchedBook,
          meta: meta,
          description: description,
          genres: genres,
          note: note,
          allChapters: allChapters,
          sourceAsc: sourceAsc,
          availableScanlators: availableScanlators,
          availableScanlatorKeys: availableScanlatorKeys,
          activeHiddenScanlators: activeHiddenScanlators,
          duplicateChapterIds: duplicateChapterIds,
          hasAnyDup: hasAnyDup,
          asc: asc,
          sorted: sorted,
          unreadCount: unreadCount,
          downloadedCount: downloadedCount,
          readRatio: readRatio,
          showDescToggle: showDescToggle,
          showPanorama: showPanorama,
        );
      }
      _detailCacheKey = cacheKey;
      _detailCache = cached;
    }

    final book = cached.book;
    if (book == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('漫画详情')),
        body: const Center(child: Text('作品不存在或已被移除')),
      );
    }

    final meta = cached.meta;
    final description = cached.description;
    final genres = cached.genres;
    final note = cached.note;
    final allChapters = cached.allChapters;
    final sourceAsc = cached.sourceAsc;
    final availableScanlators = cached.availableScanlators;
    final availableScanlatorKeys = cached.availableScanlatorKeys;
    final activeHiddenScanlators = cached.activeHiddenScanlators;
    final duplicateChapterIds = cached.duplicateChapterIds;
    final hasAnyDup = cached.hasAnyDup;
    final asc = cached.asc;
    final sorted = cached.sorted;
    final unreadCount = cached.unreadCount;
    final downloadedCount = cached.downloadedCount;
    final readRatio = cached.readRatio;
    final showDescToggle = cached.showDescToggle;
    final showPanorama = cached.showPanorama;
    if (XboxGamepadService.instance.console.value) {
      return _consoleDetail(
        book,
        meta,
        sourceAsc,
        sorted,
        description,
        genres,
        readRatio,
        downloadedCount,
        allChapters: allChapters,
        note: note,
        availableScanlators: availableScanlators,
        availableScanlatorKeys: availableScanlatorKeys,
        activeHiddenScanlators: activeHiddenScanlators,
        duplicateChapterIds: duplicateChapterIds,
        hasAnyDup: hasAnyDup,
        asc: asc,
        unreadCount: unreadCount,
      );
    }

    return Scaffold(
      appBar: _buildAppBar(
        book: book,
        allChapters: allChapters,
        sortedChapters: sorted,
      ),
      body: ListView(
        controller: _scrollController,
        children: [
          Stack(
            children: [
              if (showPanorama)
                Positioned.fill(
                  child: classicCoverBackdrop(context, lib, book),
                ),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: _buildHeader(
                    context,
                    book: book,
                    meta: meta,
                    allChapters: allChapters,
                    sourceAsc: sourceAsc,
                    panorama: showPanorama,
                  ),
                ),
              ),
            ],
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_refreshing || _refreshingCover)
                    const LinearProgressIndicator(minHeight: 2),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: _ratingCard(book),
                  ),
                  if (description.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AnimatedSize(
                            duration: InteractionTheme.reduced(context)
                                ? Duration.zero
                                : (_descExpanded
                                    ? AppMotion.standard(context)
                                    : AppMotion.quick(context)),
                            curve: AppMotion.morphIn,
                            alignment: Alignment.topCenter,
                            child: Text(
                              description,
                              maxLines: _descExpanded ? 20 : 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.55,
                                color: cs.onSurface.withValues(alpha: 0.88),
                              ),
                            ),
                          ),
                          if (showDescToggle)
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                style: TextButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 8),
                                  minimumSize: const Size(0, 28),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                iconAlignment: IconAlignment.end,
                                icon: AnimatedRotation(
                                  turns: _descExpanded &&
                                          !InteractionTheme.reduced(context)
                                      ? 0.5
                                      : 0.0,
                                  duration: _descExpanded
                                      ? AppMotion.standard(context)
                                      : AppMotion.quick(context),
                                  curve: _descExpanded
                                      ? AppMotion.morphIn
                                      : AppMotion.morphOut,
                                  child: Icon(
                                    _descExpanded &&
                                            InteractionTheme.reduced(context)
                                        ? Icons.expand_less_rounded
                                        : Icons.expand_more_rounded,
                                    size: 18,
                                  ),
                                ),
                                onPressed: () => setState(
                                    () => _descExpanded = !_descExpanded),
                                label: Text(_descExpanded ? '收起简介' : '展开简介'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (genres.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final g in genres)
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: widget.onOpenGlobalSearch != null
                                  ? () => widget.onOpenGlobalSearch!(g)
                                  : null,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.06)
                                      : cs.surfaceContainerHighest
                                          .withValues(alpha: 0.65),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: classicSubtleBorder(context),
                                    width: 0.7,
                                  ),
                                ),
                                child: Text(
                                  g,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (note.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                      child: Container(
                        decoration: BoxDecoration(
                          color: classicCardSurface(context),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: classicSubtleBorder(context),
                            width: 0.8,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          leading: Icon(
                            Icons.edit_note_rounded,
                            color: cs.primary,
                          ),
                          title: const Text(
                            '笔记',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            note,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5, height: 1.4),
                          ),
                          onTap: widget.onEditNote != null
                              ? () => widget.onEditNote!(book)
                              : null,
                        ),
                      ),
                    ),
                  Divider(
                    height: 1,
                    color: classicSubtleBorder(context, alpha: 0.75),
                  ),
                  _buildChapterSectionHeader(
                    book: book,
                    allChapters: allChapters,
                    sortedChapters: sorted,
                    unreadCount: unreadCount,
                    downloadedCount: downloadedCount,
                  ),
                  if (allChapters.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: LinearProgressIndicator(
                                minHeight: 5,
                                backgroundColor: isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : cs.surfaceContainerHighest,
                                value: readRatio,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          classicMetaPill(
                            context,
                            '已读 ${(readRatio * 100).round()}%',
                            fg: cs.primary,
                            bg: cs.primary.withValues(alpha: 0.12),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2.5),
                          ),
                        ],
                      ),
                    ),
                  if (hasAnyDup)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: cs.tertiaryContainer
                              .withValues(alpha: isDark ? 0.35 : 0.55),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: cs.tertiary.withValues(alpha: 0.25),
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 16,
                              color: cs.onTertiaryContainer,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                availableScanlators.length > 1
                                    ? '检测到 ${duplicateChapterIds.length} 条重复章节，可点击「仅重复」或按汉化组筛选查看。'
                                    : '检测到 ${duplicateChapterIds.length} 条重复章节（当前图源未标注多个汉化组），可点击「仅重复」对比处理。',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onTertiaryContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (allChapters.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final entry in [
                              ('all', '全部'),
                              ('unread', '未读'),
                              ('downloaded', '已下载'),
                              ('bookmarked', '已书签'),
                              if (hasAnyDup)
                                ('dup', '仅重复 (${duplicateChapterIds.length})'),
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(
                                    entry.$2,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  selected: _chapterFilter == entry.$1,
                                  onSelected: (_) =>
                                      setState(() => _chapterFilter = entry.$1),
                                ),
                              ),
                            if (availableScanlators.isNotEmpty) ...[
                              const SizedBox(width: 4),
                              ActionChip(
                                visualDensity: VisualDensity.compact,
                                avatar: Icon(
                                  Icons.groups_outlined,
                                  size: 15,
                                  color: activeHiddenScanlators.isNotEmpty
                                      ? cs.primary
                                      : null,
                                ),
                                label: Text(
                                  activeHiddenScanlators.isEmpty
                                      ? '汉化组'
                                      : '汉化组 (已过滤 ${activeHiddenScanlators.length})',
                                  style: const TextStyle(fontSize: 12),
                                ),
                                onPressed: () => _openScanlatorFilter(
                                  availableScanlators,
                                  availableScanlatorKeys,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  if (sorted.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 48),
                      child: Center(child: Text('没有符合筛选条件的章节')),
                    )
                ],
              ),
            ),
          ),
          // Keep chapter rows as direct list children so off-screen chapters
          // don't participate in every download state change.
          for (final (i, chapter) in sorted.indexed)
            Builder(
              key: ValueKey(chapter['id']),
              builder: (_) => Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: _buildChapterRow(
                    book: book,
                    ch: chapter,
                    displayIndex: _chapterSortDesc ? sorted.length - i : i + 1,
                    asc: asc,
                    isDuplicate: duplicateChapterIds.contains(chapter['id']),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
