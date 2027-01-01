part of 'classic_detail_page.dart';

extension _ConsoleBook on _EmbeddedMangaDetailPageState {
  bool _showConsoleMenu() {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return false;
    final prefs = SuwayomiService.instance;
    final root = App.navigatorKey.currentState;
    if ((prefs.appLockEnabled && !prefs.appUnlocked) ||
        (root != null && root != Navigator.of(context) && root.canPop())) {
      return false;
    }
    final book = _currentBook();
    if (book == null) return false;
    final title = book['title']?.toString() ?? '';
    final isLocal = book['source'] == 'local';
    final hasDownloads =
        lib.chapters(widget.bookId).any((c) => c['offline'] != null);
    final actions = <PadMenuItem>[
      (
        label: '返回',
        icon: Icons.arrow_back,
        run: () => Navigator.maybePop(context)
      ),
      if (!isLocal)
        (
          label: _refreshing ? '刷新中…' : '刷新元数据与章节',
          icon: Icons.refresh_rounded,
          run: () {
            if (!_refreshing) _refreshBook(book);
          }
        ),
      if (!isLocal)
        (
          label: _refreshingCover ? '刷新封面中…' : '刷新封面',
          icon: Icons.image_outlined,
          run: () {
            if (!_refreshingCover) _refreshCoverOnly(book);
          }
        ),
      if (widget.onManageCategories != null)
        (
          label: '分类管理',
          icon: Icons.category_outlined,
          run: () => widget.onManageCategories!(book)
        ),
      if (widget.onEditNote != null)
        (
          label: '编辑备注',
          icon: Icons.edit_note_rounded,
          run: () => widget.onEditNote!(book)
        ),
      if (!isLocal && widget.onOpenMigrate != null)
        (
          label: '迁移作品',
          icon: Icons.swap_horiz_rounded,
          run: () => widget.onOpenMigrate!(book)
        ),
      if (!isLocal && widget.onOpenWebViewVerify != null)
        (
          label: '网页验证',
          icon: Icons.public_rounded,
          run: () => widget.onOpenWebViewVerify!(book)
        ),
      if (!isLocal)
        (
          label: '在浏览器打开',
          icon: Icons.open_in_browser_rounded,
          run: () => openClassicBookWebsite(context, lib, book)
        ),
      if (!isLocal && hasDownloads)
        (
          label: '打开文件目录',
          icon: Icons.folder_open_outlined,
          run: () => _openOfflineFolder()
        ),
      (
        label: '下载队列',
        icon: Icons.downloading_rounded,
        run: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => EmbeddedDownloadQueuePage(library: lib),
            ))
      ),
      if (widget.onOpenTrackers != null)
        (
          label: '追踪进度',
          icon: Icons.track_changes_rounded,
          run: () => widget.onOpenTrackers!(book)
        ),
      if (widget.onOpenRecommendations != null)
        (
          label: '相关推荐',
          icon: Icons.auto_awesome_rounded,
          run: () => widget.onOpenRecommendations!(book)
        ),
      if (widget.onOpenGlobalSearch != null)
        (
          label: '全局搜索同名',
          icon: Icons.search_rounded,
          run: () => widget.onOpenGlobalSearch!(title)
        ),
      (
        label: '复制标题',
        icon: Icons.copy_rounded,
        run: () => copyMangaTitle(context, title)
      ),
      (
        label: '鼠标模式',
        icon: Icons.mouse_outlined,
        run: () => XboxGamepadService.instance.chooseConsole(false)
      )
    ];
    showPadMenu(context, actions, active: '返回').then((item) {
      if (mounted &&
          XboxGamepadService.instance.console.value &&
          !(prefs.appLockEnabled && !prefs.appUnlocked)) {
        item?.run();
      }
    });
    return true;
  }

  Future<void> _openConsoleScanlatorFilter(
    List<String> availableScanlators,
    Set<String> availableKeys,
  ) async {
    final excluded = Set<String>.from(
      lib.filteredScanlators.map((e) => e.trim()),
    );
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final c = Theme.of(ctx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            title: const Text('汉化组筛选'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460, maxHeight: 420),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '点击切换显示或隐藏对应汉化组的章节',
                        style: TextStyle(
                          color: c.onSurfaceVariant,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    for (final name in availableScanlators)
                      Builder(
                        builder: (_) {
                          final lower = name.toLowerCase();
                          final isHidden =
                              excluded.any((e) => e.toLowerCase() == lower);
                          return PadSwitchRow(
                            title: name,
                            icon: Icons.groups_outlined,
                            value: !isHidden,
                            onChanged: (show) {
                              update(() {
                                excluded.removeWhere(
                                  (e) => e.toLowerCase() == lower,
                                );
                                if (!show) excluded.add(name);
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
              PadTile(
                onTap: () {
                  final kept = lib.filteredScanlators.where(
                    (e) => !availableKeys.contains(e.trim().toLowerCase()),
                  );
                  lib.setFilteredScanlators(kept);
                  Navigator.pop(ctx);
                },
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Text('显示全部', style: TextStyle(color: c.primary)),
                ),
              ),
              PadTile(
                preferred: true,
                onTap: () {
                  lib.setFilteredScanlators(excluded);
                  Navigator.pop(ctx);
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  decoration: BoxDecoration(
                    color: c.primary,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '应用',
                    style: TextStyle(
                      color: c.onPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (mounted) _notifyChanged();
  }

  Future<void> _showConsoleChapterMenu(
    JsonMap book,
    JsonMap ch,
    List<JsonMap> asc,
  ) async {
    final cid = ch['id'] as int;
    final isLocal = book['source'] == 'local';
    final finished = ch['finished'] == 1;
    final bookmarked = ch['bookmark'] == 1;
    final downloaded = ch['offline'] != null;
    final visited = _EmbeddedMangaDetailPageState._asInt(ch['visited']) > 0;
    final task = _tasksByChapter[cid];
    final isFailed = task != null && task.status == 'failed';
    final isActiveDownload = lib.downloads.containsKey(cid) ||
        (task != null && task.status != 'failed');
    final idx = asc.indexWhere((e) => e['id'] == cid);

    final actions = <PadMenuItem>[
      (
        label: '阅读此话',
        icon: Icons.menu_book_rounded,
        run: () => widget.onReadChapter(book, cid),
      ),
      (
        label: bookmarked ? '取消书签' : '加入书签',
        icon: bookmarked
            ? Icons.bookmark_remove_outlined
            : Icons.bookmark_add_outlined,
        run: () {
          lib.bookmark(cid, !bookmarked);
          _notifyChanged();
        },
      ),
      (
        label: finished ? '标为未读' : '标为已读',
        icon: finished
            ? Icons.radio_button_unchecked_rounded
            : Icons.check_circle_outline_rounded,
        run: () => _markChapters([cid], !finished),
      ),
      if (idx >= 0) ...[
        (
          label: '此话及之前已读',
          icon: Icons.done_all_rounded,
          run: () => _markChapters(
                asc.sublist(0, idx + 1).map((e) => e['id'] as int),
                true,
              ),
        ),
        (
          label: '此话及之前未读',
          icon: Icons.remove_done_rounded,
          run: () => _markChapters(
                asc.sublist(0, idx + 1).map((e) => e['id'] as int),
                false,
              ),
        ),
        (
          label: '此话及之后已读',
          icon: Icons.playlist_add_check_rounded,
          run: () => _markChapters(
                asc.sublist(idx).map((e) => e['id'] as int),
                true,
              ),
        ),
      ],
      if (!isLocal)
        if (isFailed)
          (
            label: '重试下载',
            icon: Icons.refresh_rounded,
            run: () => _enqueueChapters(book, [ch]),
          )
        else if (isActiveDownload)
          (
            label: '取消下载',
            icon: Icons.cancel_outlined,
            run: () {
              lib.cancelDownload(cid);
              _notify('已取消下载：${ch['name']}');
            },
          )
        else if (downloaded)
          (
            label: '删除离线',
            icon: Icons.delete_outline_rounded,
            run: () => _confirmAndDeleteOffline(ch),
          )
        else
          (
            label: '下载此话',
            icon: Icons.download_rounded,
            run: () => _enqueueChapters(book, [ch]),
          ),
      if (!isLocal && downloaded)
        (
          label: '打开文件目录',
          icon: Icons.folder_open_outlined,
          run: () => _openOfflineFolder(cid),
        ),
      if (downloaded)
        (
          label: '导出 CBZ',
          icon: Icons.folder_zip_outlined,
          run: () => _exportCbz(book, ch),
        ),
      (
        label: '导出 PDF',
        icon: Icons.picture_as_pdf_outlined,
        run: () => _exportPdf(book, ch),
      ),
      if (visited)
        (
          label: '清除此章历史',
          icon: Icons.history_toggle_off_rounded,
          run: () {
            lib.clearHistory(chapterId: cid);
            _notify('已清除此章历史');
            _notifyChanged();
          },
        ),
      (
        label: '复制章节名',
        icon: Icons.copy_rounded,
        run: () => _copyChapterName(ch),
      ),
    ];

    final chosen = await showPadMenu(context, actions, active: '阅读此话');
    if (mounted && chosen != null) {
      chosen.run();
    }
  }

  Widget _consoleDetail(
    JsonMap book,
    JsonMap meta,
    List<JsonMap> chapters,
    List<JsonMap> sorted,
    String description,
    List<String> genres,
    double ratio,
    int downloads, {
    required List<JsonMap> allChapters,
    required String note,
    required List<String> availableScanlators,
    required Set<String> availableScanlatorKeys,
    required Set<String> activeHiddenScanlators,
    required Set<int> duplicateChapterIds,
    required bool hasAnyDup,
    required List<JsonMap> asc,
    required int unreadCount,
  }) {
    final theme = Theme.of(context), c = theme.colorScheme;
    final resume = classicResumeChapter(chapters);
    final favorite = book['favorite'] == 1;
    final title = book['title']?.toString() ?? '漫画详情';
    final sourceId = (book['source'] as String?) ?? '';
    final isLocal = sourceId == 'local';
    final author = meta['author']?.toString().trim() ?? '';
    final artist = meta['artist']?.toString().trim() ?? '';
    final statusText = _EmbeddedMangaDetailPageState._statusLabel(
        _EmbeddedMangaDetailPageState._asInt(meta['status']));
    final estimate = classicUpdateEstimate(chapters);
    final creatorEntries = <({String name, IconData icon})>[
      if (author.isNotEmpty) (name: author, icon: Icons.person_outline),
      if (artist.isNotEmpty && artist != author)
        (name: artist, icon: Icons.brush_outlined),
    ];
    final canGlobalSearch = widget.onOpenGlobalSearch != null;
    final started = resume != null &&
        _EmbeddedMangaDetailPageState._asInt(resume['visited']) > 0 &&
        resume['finished'] != 1;
    final undownloaded =
        allChapters.where((ch) => ch['offline'] == null).toList();
    final unreadUndownloaded = allChapters
        .where((ch) => ch['finished'] != 1 && ch['offline'] == null)
        .toList();
    final effectiveFilter =
        !hasAnyDup && _chapterFilter == 'dup' ? 'all' : _chapterFilter;
    final sortFieldLabel = switch (_chapterSortBy) {
      'number' => '序号',
      'date' => '日期',
      _ => '来源',
    };
    final sortDirLabel = _chapterSortDesc ? '倒序' : '正序';
    final sortPillLabel = _chapterSortBy == 'source'
        ? '排序 · $sortDirLabel'
        : '排序 · $sortFieldLabel $sortDirLabel';
    final filterActiveCount = (effectiveFilter != 'all' ? 1 : 0) +
        activeHiddenScanlators.length;
    final filterPillLabel =
        filterActiveCount > 0 ? '筛选 ($filterActiveCount)' : '筛选';

    Widget pillControl({
      required String label,
      IconData? icon,
      bool active = false,
      bool destructive = false,
      required VoidCallback onTap,
    }) {
      final fg = destructive
          ? c.error
          : (active ? c.primary : c.onSurface.withValues(alpha: 0.9));
      final bg = destructive
          ? c.errorContainer.withValues(alpha: 0.5)
          : (active ? c.primaryContainer : c.surfaceContainerHigh);
      final borderColor = destructive
          ? c.error.withValues(alpha: 0.45)
          : (active
              ? c.primary.withValues(alpha: 0.55)
              : c.outlineVariant.withValues(alpha: 0.45));
      return PadTile(
        borderRadius: 999,
        focusScale: 1.02,
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.quick(context),
          curve: AppMotion.morphIn,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      );
    }

    Widget actionButton(
      String label,
      IconData icon,
      VoidCallback tap, {
      bool primary = false,
      bool expand = false,
      bool compact = false,
    }) {
      final fg = primary ? c.onPrimary : c.onSurface;
      final bg = primary ? c.primary : c.surfaceContainerHighest;
      final tile = PadTile(
        preferred: primary,
        borderRadius: 12,
        focusScale: 1.02,
        onTap: tap,
        child: Container(
          padding: EdgeInsets.symmetric(
            vertical: compact ? 9 : 13,
            horizontal: compact ? 11 : 14,
          ),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: primary
                ? Border.all(
                    color: Colors.white.withValues(alpha: 0.18),
                    width: 0.8,
                  )
                : Border.all(
                    color: c.outlineVariant.withValues(alpha: .5),
                  ),
            boxShadow: primary
                ? [
                    BoxShadow(
                      color: c.primary.withValues(alpha: 0.32),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: fg, size: compact ? 18 : 20),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w600,
                    fontSize: compact ? 14.5 : 16,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return expand ? Expanded(child: tile) : tile;
    }

    Widget coverCard(double maxCoverH) => KeyedSubtree(
          key: ValueKey('console-detail-cover-${widget.bookId}-$_coverRevision'),
          child: _ConsoleAdaptiveCover(
            lib: lib,
            book: book,
            maxHeight: maxCoverH,
          ),
        );

    Widget actionsBox({bool compact = false}) => Container(
          padding: EdgeInsets.all(compact ? 9 : 12),
          decoration: BoxDecoration(
            color: c.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: c.outlineVariant.withValues(alpha: .45),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (resume != null) ...[
                    actionButton(
                      started ? '继续阅读' : '开始阅读',
                      Icons.play_arrow_rounded,
                      () => widget.onReadChapter(book, resume['id'] as int),
                      primary: true,
                      expand: true,
                      compact: compact,
                    ),
                    const SizedBox(width: 10),
                  ],
                  actionButton(
                    favorite ? '已在书架' : '加入书架',
                    favorite ? Icons.favorite : Icons.favorite_border,
                    () => _toggleBookFavorite(widget.bookId, favorite, isLocal),
                    expand: true,
                    compact: compact,
                  ),
                ],
              ),
              if (started)
                Padding(
                  padding: EdgeInsets.only(top: compact ? 5 : 8, left: 2, right: 2),
                  child: Row(
                    children: [
                      Icon(Icons.history_rounded, size: 14, color: c.primary),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          '上次阅读：${resume['name']?.toString() ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.primary,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );

    Widget synopsisCard({bool compact = false, int? lines}) => PadTile(
          borderRadius: 14,
          focusScale: 1.012,
          onTap: () => showAppMotionDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(title),
              content: SingleChildScrollView(
                child: Text(description.isEmpty ? '暂无简介' : description),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('返回'),
                ),
              ],
            ),
          ),
          child: Container(
            width: double.infinity,
            padding: EdgeInsets.all(compact ? 10 : 14),
            decoration: BoxDecoration(
              color: c.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: c.outlineVariant.withValues(alpha: .35),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '简介',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: c.onSurface,
                      ),
                    ),
                    const Spacer(),
                    if (description.isNotEmpty)
                      Text(
                        '点击查看全文',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                SizedBox(height: compact ? 4 : 8),
                Text(
                  description.isEmpty ? '暂无简介' : description,
                  maxLines: lines ?? (compact ? 2 : 4),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.onSurfaceVariant,
                    fontSize: compact ? 13 : 14,
                    height: compact ? 1.38 : 1.5,
                  ),
                ),
              ],
            ),
          ),
        );

    Widget noteCard({bool compact = false}) {
      if (note.isEmpty) return const SizedBox.shrink();
      return PadTile(
        onTap: widget.onEditNote != null ? () => widget.onEditNote!(book) : () {},
        child: Container(
          width: double.infinity,
          padding: EdgeInsets.all(compact ? 10 : 13),
          decoration: BoxDecoration(
            color: c.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: c.primary.withValues(alpha: .28),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.edit_note_rounded, color: c.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '笔记',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: c.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      note,
                      maxLines: compact ? 2 : 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.onSurfaceVariant,
                        fontSize: compact ? 12.5 : 13,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    Widget tagsWrap({bool compact = false}) {
      if (genres.isEmpty) return const SizedBox.shrink();
      return Wrap(
        spacing: compact ? 6 : 8,
        runSpacing: compact ? 6 : 8,
        children: [
          for (final genre in genres)
            PadTile(
              onTap: canGlobalSearch
                  ? () => widget.onOpenGlobalSearch!(genre)
                  : () => _copyText(genre),
              onHold: () => _copyText(genre),
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 9 : 11,
                  vertical: compact ? 4 : 6,
                ),
                decoration: BoxDecoration(
                  color: c.secondaryContainer,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: c.outlineVariant.withValues(alpha: .35),
                  ),
                ),
                child: Text(
                  genre,
                  style: TextStyle(
                    color: c.onSecondaryContainer,
                    fontSize: compact ? 12 : 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
        ],
      );
    }

    Widget metaPill(
      String text, {
      IconData? icon,
      Color? fg,
      Color? bg,
      Color? borderColor,
      double fontSize = 13.5,
      double iconSize = 15,
      EdgeInsetsGeometry padding =
          const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
    }) {
      final effectiveFg = fg ?? c.onSurfaceVariant;
      final effectiveBg = bg ?? c.surfaceContainerHigh;
      final effectiveBorder = borderColor ??
          (fg != null
              ? fg.withValues(alpha: 0.28)
              : classicSubtleBorder(context, alpha: 0.85));
      return Container(
        padding: padding,
        decoration: BoxDecoration(
          color: effectiveBg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: effectiveBorder, width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: iconSize, color: effectiveFg),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: effectiveFg,
                  fontSize: fontSize,
                  fontWeight: FontWeight.w600,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ),
      );
    }

    Widget titleAndMetaBlock({bool compact = false}) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PadTile(
              onTap: canGlobalSearch
                  ? () => widget.onOpenGlobalSearch!(title)
                  : () => copyMangaTitle(context, title),
              onHold: () => copyMangaTitle(context, title),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontSize: compact ? 18 : 20,
                          fontWeight: FontWeight.w700,
                          height: 1.24,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      canGlobalSearch
                          ? Icons.search_rounded
                          : Icons.copy_rounded,
                      size: 16,
                      color: c.onSurfaceVariant.withValues(alpha: 0.78),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(height: compact ? 4 : 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (creatorEntries.isNotEmpty) ...[
                        Wrap(
                          spacing: 7,
                          runSpacing: 6,
                          children: [
                            for (final entry in creatorEntries)
                              PadTile(
                                onTap: canGlobalSearch
                                    ? () =>
                                        widget.onOpenGlobalSearch!(entry.name)
                                    : () => _copyText(entry.name),
                                onHold: () => _copyText(entry.name),
                                child: metaPill(
                                  entry.name,
                                  icon: entry.icon,
                                  fg: c.onSurface.withValues(alpha: 0.92),
                                  fontSize: 14.5,
                                  iconSize: 16,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 6),
                                ),
                              ),
                          ],
                        ),
                        SizedBox(height: compact ? 5 : 7),
                      ],
                      Wrap(
                        spacing: 7,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          metaPill(
                            _sourceName(sourceId),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 5),
                          ),
                          if (!isLocal && estimate.nextDate != null)
                            metaPill(
                              estimate.label,
                              icon: Icons.calendar_today_outlined,
                              iconSize: 15,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 11, vertical: 5),
                            ),
                          if (statusText.isNotEmpty)
                            metaPill(
                              statusText,
                              fg: c.primary,
                              bg: c.primary.withValues(alpha: 0.14),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 11, vertical: 5),
                            ),
                          metaPill(
                            favorite ? '已在书架' : '未在书架',
                            icon: favorite
                                ? Icons.bookmark_added_rounded
                                : Icons.bookmark_border_rounded,
                            iconSize: 15,
                            fg: favorite ? c.primary : c.onSurfaceVariant,
                            bg: favorite
                                ? c.primaryContainer
                                : c.surfaceContainerHigh,
                            borderColor: favorite
                                ? c.primary.withValues(alpha: .35)
                                : c.outlineVariant.withValues(alpha: .6),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 5),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                _ConsoleRatingBox(
                  book: book,
                  service: Bangumi.forLibrary(lib.home),
                  compact: compact,
                  onTap: () => showAppMotionDialog<void>(
                    context: context,
                    builder: (ctx) => Dialog(
                      insetPadding: const EdgeInsets.symmetric(
                          horizontal: 40, vertical: 24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                '评分详情',
                                style: theme.textTheme.headlineSmall,
                              ),
                              const SizedBox(height: 16),
                              Flexible(
                                child: SingleChildScrollView(
                                  child: _ratingCard(book),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Align(
                                alignment: Alignment.centerRight,
                                child: PadTile(
                                  onTap: () => Navigator.pop(ctx),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 16, vertical: 10),
                                    child: Text(
                                      '返回',
                                      style: TextStyle(
                                        color: c.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );

    Future<void> openSortMenu() async {
      final items = <PadMenuItem>[
        (
          label: '正序',
          icon: !_chapterSortDesc
              ? Icons.check_circle_rounded
              : Icons.arrow_upward_rounded,
          run: () => _updateState(() => _chapterSortDesc = false),
        ),
        (
          label: '倒序',
          icon: _chapterSortDesc
              ? Icons.check_circle_rounded
              : Icons.arrow_downward_rounded,
          run: () => _updateState(() => _chapterSortDesc = true),
        ),
        (
          label: '来源',
          icon: _chapterSortBy == 'source'
              ? Icons.check_circle_rounded
              : Icons.sort_rounded,
          run: () => _updateState(() => _chapterSortBy = 'source'),
        ),
        (
          label: '序号',
          icon: _chapterSortBy == 'number'
              ? Icons.check_circle_rounded
              : Icons.format_list_numbered_rounded,
          run: () => _updateState(() => _chapterSortBy = 'number'),
        ),
        (
          label: '日期',
          icon: _chapterSortBy == 'date'
              ? Icons.check_circle_rounded
              : Icons.calendar_today_outlined,
          run: () => _updateState(() => _chapterSortBy = 'date'),
        ),
      ];
      final chosen = await showPadMenu(
        context,
        items,
        active: _chapterSortDesc ? '倒序' : '正序',
      );
      if (mounted && chosen != null) chosen.run();
    }

    Future<void> openFilterMenu() async {
      final dupLabel = '重复 (${duplicateChapterIds.length})';
      final items = <PadMenuItem>[
        (
          label: '全部',
          icon: effectiveFilter == 'all'
              ? Icons.check_circle_rounded
              : Icons.apps_rounded,
          run: () => _updateState(() => _chapterFilter = 'all'),
        ),
        (
          label: '未读',
          icon: effectiveFilter == 'unread'
              ? Icons.check_circle_rounded
              : Icons.visibility_off_outlined,
          run: () => _updateState(() => _chapterFilter = 'unread'),
        ),
        (
          label: '已下载',
          icon: effectiveFilter == 'downloaded'
              ? Icons.check_circle_rounded
              : Icons.offline_pin_outlined,
          run: () => _updateState(() => _chapterFilter = 'downloaded'),
        ),
        (
          label: '已书签',
          icon: effectiveFilter == 'bookmarked'
              ? Icons.check_circle_rounded
              : Icons.bookmark_border_rounded,
          run: () => _updateState(() => _chapterFilter = 'bookmarked'),
        ),
        if (hasAnyDup)
          (
            label: dupLabel,
            icon: effectiveFilter == 'dup'
                ? Icons.check_circle_rounded
                : Icons.warning_amber_rounded,
            run: () => _updateState(() => _chapterFilter = 'dup'),
          ),
        if (availableScanlators.length > 1)
          (
            label: activeHiddenScanlators.isEmpty
                ? '汉化组筛选'
                : '汉化组筛选 (已滤 ${activeHiddenScanlators.length})',
            icon: Icons.groups_outlined,
            run: () => _openConsoleScanlatorFilter(
              availableScanlators,
              availableScanlatorKeys,
            ),
          ),
      ];
      final activeLabel = switch (effectiveFilter) {
        'unread' => '未读',
        'downloaded' => '已下载',
        'bookmarked' => '已书签',
        'dup' => dupLabel,
        _ => '全部',
      };
      final chosen = await showPadMenu(
        context,
        items,
        active: activeLabel,
      );
      if (mounted && chosen != null) chosen.run();
    }

    Future<void> openBatchMenu() async {
      final items = <PadMenuItem>[
        if (!isLocal && unreadUndownloaded.isNotEmpty) ...[
          (
            label:
                '下载未读前 5 话 (${unreadUndownloaded.length < 5 ? unreadUndownloaded.length : 5})',
            icon: Icons.download_rounded,
            run: () =>
                _enqueueChapters(book, unreadUndownloaded.take(5).toList()),
          ),
          (
            label:
                '下载未读前 10 话 (${unreadUndownloaded.length < 10 ? unreadUndownloaded.length : 10})',
            icon: Icons.download_rounded,
            run: () =>
                _enqueueChapters(book, unreadUndownloaded.take(10).toList()),
          ),
          (
            label: '下载全部未读 (${unreadUndownloaded.length})',
            icon: Icons.download_for_offline_outlined,
            run: () => _enqueueChapters(book, unreadUndownloaded),
          ),
        ],
        if (!isLocal && undownloaded.isNotEmpty)
          (
            label: '下载全部 (${undownloaded.length})',
            icon: Icons.cloud_download_outlined,
            run: () => _enqueueChapters(book, undownloaded),
          ),
        (
          label: _chapterSelectMode ? '退出多选模式' : '进入多选模式',
          icon: Icons.checklist_rounded,
          run: () => _updateState(() {
                _chapterSelectMode = !_chapterSelectMode;
                if (!_chapterSelectMode) _selectedChapterIds.clear();
              }),
        ),
      ];
      final chosen = await showPadMenu(
        context,
        items,
        active: items.first.label,
      );
      if (mounted && chosen != null) chosen.run();
    }

    Widget selectActionBar() {
      final selectedChapters = allChapters
          .where((ch) => _selectedChapterIds.contains(ch['id']))
          .toList();
      final selectedOfflineIds = selectedChapters
          .where((ch) => ch['offline'] != null)
          .map((ch) => ch['id'] as int)
          .toList();
      return Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: c.primaryContainer.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: c.primary.withValues(alpha: 0.35)),
        ),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '已选 ${_selectedChapterIds.length} 话',
              style: TextStyle(
                color: c.primary,
                fontWeight: FontWeight.w700,
                fontSize: 13.5,
              ),
            ),
            pillControl(
              label: '全选',
              icon: Icons.select_all_rounded,
              onTap: () => _updateState(() {
                _selectedChapterIds
                  ..clear()
                  ..addAll(sorted.map((ch) => ch['id'] as int));
              }),
            ),
            pillControl(
              label: '反选',
              icon: Icons.flip_to_back_rounded,
              onTap: () => _updateState(() {
                final allIds = sorted.map((ch) => ch['id'] as int).toSet();
                final next = allIds.difference(_selectedChapterIds);
                _selectedChapterIds
                  ..clear()
                  ..addAll(next);
              }),
            ),
            if (_selectedChapterIds.isNotEmpty) ...[
              pillControl(
                label: '标为已读',
                icon: Icons.done_all_rounded,
                active: true,
                onTap: () {
                  _markChapters(_selectedChapterIds, true);
                  _updateState(() {
                    _selectedChapterIds.clear();
                    _chapterSelectMode = false;
                  });
                },
              ),
              pillControl(
                label: '标为未读',
                icon: Icons.remove_done_rounded,
                onTap: () {
                  _markChapters(_selectedChapterIds, false);
                  _updateState(() {
                    _selectedChapterIds.clear();
                    _chapterSelectMode = false;
                  });
                },
              ),
              if (!isLocal)
                pillControl(
                  label: '下载所选',
                  icon: Icons.download_rounded,
                  onTap: () {
                    final targets = selectedChapters
                        .where((ch) => ch['offline'] == null)
                        .toList();
                    _enqueueChapters(book, targets);
                    _updateState(() {
                      _selectedChapterIds.clear();
                      _chapterSelectMode = false;
                    });
                  },
                ),
              if (!isLocal && selectedOfflineIds.isNotEmpty)
                pillControl(
                  label: '删除离线',
                  icon: Icons.delete_outline_rounded,
                  destructive: true,
                  onTap: () =>
                      _confirmAndBatchDeleteOffline(selectedOfflineIds),
                ),
            ],
            pillControl(
              label: '退出多选',
              icon: Icons.close_rounded,
              onTap: () => _updateState(() {
                _chapterSelectMode = false;
                _selectedChapterIds.clear();
              }),
            ),
          ],
        ),
      );
    }

    Widget catalogHeader() {
      final countLabel = sorted.length == allChapters.length
          ? '目录 · ${allChapters.length} 话  未读 $unreadCount  已读 ${(ratio * 100).round()}%  已下载 $downloads'
          : '目录 · ${sorted.length}/${allChapters.length} 话  未读 $unreadCount  已读 ${(ratio * 100).round()}%  已下载 $downloads';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            countLabel,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 6,
            ),
          ),
          if (hasAnyDup)
            Container(
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: c.tertiaryContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: c.tertiary.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: c.onTertiaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      availableScanlators.length > 1
                          ? '检测到 ${duplicateChapterIds.length} 条重复章节，可筛选「重复」或按汉化组筛选查看。'
                          : '检测到 ${duplicateChapterIds.length} 条重复章节（当前图源未标注多个汉化组），可筛选「重复」对比处理。',
                      style: TextStyle(
                        fontSize: 12,
                        color: c.onTertiaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (allChapters.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                pillControl(
                  label: sortPillLabel,
                  icon: Icons.sort_rounded,
                  active: !_chapterSortDesc || _chapterSortBy != 'source',
                  onTap: openSortMenu,
                ),
                pillControl(
                  label: filterPillLabel,
                  icon: Icons.filter_list_rounded,
                  active: filterActiveCount > 0,
                  onTap: openFilterMenu,
                ),
                pillControl(
                  label: '批量',
                  icon: Icons.tune_rounded,
                  active: _chapterSelectMode,
                  onTap: openBatchMenu,
                ),
              ],
            ),
          ],
          if (_chapterSelectMode) selectActionBar(),
          if (allChapters.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: actionButton(
                '刷新章节',
                Icons.refresh,
                () => _refreshBook(book),
              ),
            )
          else if (sorted.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: Text(
                '没有符合筛选条件的章节',
                style: TextStyle(color: c.onSurfaceVariant),
              ),
            ),
        ],
      );
    }

    Widget chapterDownloadBadge(JsonMap ch) {
      final cid = ch['id'] as int;
      final task = _tasksByChapter[cid];
      final activeProgress = lib.downloads[cid];
      Widget buildBadge() {
        final curProgress = lib.downloads[cid] ?? task?.progress ?? 0.0;
        if (task != null && task.status == 'failed') {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, color: c.error, size: 16),
              const SizedBox(width: 3),
              Text(
                '失败',
                style: TextStyle(
                  color: c.error,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          );
        }
        if (lib.downloads.containsKey(cid) || task != null) {
          final isDownloading =
              lib.downloads.containsKey(cid) || task?.status == 'downloading';
          final isPaused = task?.status == 'paused' && !lib.downloads.containsKey(cid);
          if (isDownloading) {
            final pct = (curProgress.clamp(0.0, 1.0) * 100).round();
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: curProgress > 0 ? curProgress.clamp(0.0, 1.0) : null,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '$pct%',
                  style: TextStyle(
                    color: c.primary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            );
          }
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isPaused ? Icons.pause_circle_outline : Icons.schedule_rounded,
                color: c.onSurfaceVariant,
                size: 15,
              ),
              const SizedBox(width: 3),
              Text(
                isPaused ? '暂停' : '排队',
                style: TextStyle(color: c.onSurfaceVariant, fontSize: 11),
              ),
            ],
          );
        }
        if (ch['offline'] != null) {
          return Icon(Icons.offline_pin, color: c.primary, size: 18);
        }
        return const SizedBox.shrink();
      }

      if (activeProgress != null || task?.status == 'downloading') {
        return ListenableBuilder(
          listenable: lib.downloadProgress,
          builder: (_, __) => buildBadge(),
        );
      }
      return buildBadge();
    }

    Widget chapterGridSliver() => SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 360,
            mainAxisExtent: 86,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
          ),
          itemCount: sorted.length,
          itemBuilder: (row, i) {
            final ch = sorted[i];
            final cid = ch['id'] as int;
            final finished = ch['finished'] == 1;
            final bookmarked = ch['bookmark'] == 1;
            final visited =
                _EmbeddedMangaDetailPageState._asInt(ch['visited']) > 0;
            final page = _EmbeddedMangaDetailPageState._asInt(ch['page'], 1);
            final total = _EmbeddedMangaDetailPageState._asInt(ch['total']);
            final scanlator = (ch['scanlator'] as String? ?? '').trim();
            final uploaded = _EmbeddedMangaDetailPageState._asInt(ch['uploaded']);
            final dateText = uploaded > 0
                ? _EmbeddedMangaDetailPageState._formatDate(uploaded)
                : '';
            final isDup = duplicateChapterIds.contains(cid);
            final isSelected =
                _chapterSelectMode && _selectedChapterIds.contains(cid);
            final progressText = visited && !finished
                ? (total > 0 ? '读至 $page/$total' : '读至 $page 页')
                : (finished ? '已读' : '未读');
            final subtitleParts = <String>[
              progressText,
              if (scanlator.isNotEmpty) scanlator,
              if (dateText.isNotEmpty) dateText,
            ];

            return PadTile(
              onTap: () {
                if (_chapterSelectMode) {
                  _updateState(() {
                    if (!_selectedChapterIds.remove(cid)) {
                      _selectedChapterIds.add(cid);
                    }
                  });
                } else {
                  widget.onReadChapter(book, cid);
                }
              },
              onHold: () => _showConsoleChapterMenu(book, ch, asc),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                decoration: BoxDecoration(
                  color: isSelected
                      ? c.primaryContainer.withValues(alpha: 0.5)
                      : c.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isSelected
                        ? c.primary
                        : c.outlineVariant.withValues(alpha: .35),
                    width: isSelected ? 1.5 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      _chapterSelectMode
                          ? (isSelected
                              ? Icons.check_box_rounded
                              : Icons.check_box_outline_blank_rounded)
                          : (finished
                              ? Icons.check_circle
                              : Icons.menu_book_rounded),
                      color: finished && !_chapterSelectMode
                          ? c.primary.withValues(alpha: 0.55)
                          : c.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (bookmarked)
                                Padding(
                                  padding: const EdgeInsets.only(right: 4),
                                  child: Icon(
                                    Icons.bookmark_rounded,
                                    color: c.primary,
                                    size: 15,
                                  ),
                                ),
                              Expanded(
                                child: Text(
                                  ch['name'].toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: finished
                                        ? FontWeight.w400
                                        : FontWeight.w600,
                                    color: finished
                                        ? c.onSurface.withValues(alpha: 0.65)
                                        : c.onSurface,
                                  ),
                                ),
                              ),
                              if (isDup) ...[
                                const SizedBox(width: 5),
                                classicMetaPill(
                                  context,
                                  '重复',
                                  fg: c.onTertiaryContainer,
                                  bg: c.tertiaryContainer
                                      .withValues(alpha: 0.72),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 5, vertical: 1),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            subtitleParts.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: visited && !finished
                                  ? c.primary
                                  : c.onSurfaceVariant,
                              fontWeight: visited && !finished
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    chapterDownloadBadge(ch),
                  ],
                ),
              ),
            );
          },
        );

    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (outerCtx, outerConstraints) {
            final isCompactVertical = outerConstraints.maxHeight < 740;
            return Column(
              children: [
                if (_refreshing || _refreshingCover)
                  const LinearProgressIndicator(minHeight: 2.5),
                Expanded(
                  child: LayoutBuilder(
                    builder: (ctx, constraints) {
                      final isShort = constraints.maxHeight < 820;
                      final prefs = SuwayomiService.instance;
                      final first = chapters.firstOrNull;
                      final remote =
                          book['source'] != 'local' && first?['offline'] == null;
                      final canPreview = !remote ||
                          !(lib.downloadedOnly ||
                              prefs.incognitoMode ||
                              (prefs.appLockEnabled && !prefs.appUnlocked));
                      final preview = _ConsolePreview(
                        key: ValueKey((
                          widget.bookId,
                          first?['id'],
                          _coverRevision,
                          canPreview,
                        )),
                        lib: lib,
                        book: book,
                        chapter: canPreview ? first : null,
                      );

                      if (constraints.maxWidth < 820) {
                        final maxCoverH =
                            (constraints.maxHeight * 0.48).clamp(220.0, 400.0);
                        return CustomScrollView(
                          slivers: [
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(26, 12, 26, 0),
                              sliver: SliverToBoxAdapter(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    coverCard(maxCoverH),
                                    SizedBox(height: isShort ? 10 : 12),
                                    titleAndMetaBlock(compact: isShort),
                                    SizedBox(height: isShort ? 10 : 12),
                                    actionsBox(compact: isShort),
                                    SizedBox(height: isShort ? 10 : 14),
                                    SizedBox(
                                      height: isShort ? 250 : 300,
                                      child: preview,
                                    ),
                                    if (note.isNotEmpty) ...[
                                      SizedBox(height: isShort ? 8 : 12),
                                      noteCard(compact: isShort),
                                    ],
                                    SizedBox(height: isShort ? 10 : 12),
                                    synopsisCard(compact: isShort),
                                    if (genres.isNotEmpty) ...[
                                      SizedBox(height: isShort ? 8 : 12),
                                      tagsWrap(compact: isShort),
                                    ],
                                    const SizedBox(height: 16),
                                    catalogHeader(),
                                  ],
                                ),
                              ),
                            ),
                            SliverPadding(
                              padding:
                                  const EdgeInsets.fromLTRB(26, 12, 26, 24),
                              sliver: chapterGridSliver(),
                            ),
                          ],
                        );
                      }

                      final effectiveW = math.min(constraints.maxWidth, 1920.0);
                      final leftWidth =
                          (effectiveW * 0.34).clamp(300.0, 400.0);
                      // Reserve space for metadata, actions and synopsis before
                      // allocating the remaining vertical space to the cover.
                      final summaryHeight = (isShort ? 368.0 : 474.0) +
                          (note.isEmpty ? 0 : 86) +
                          (genres.length > 5 ? 36 : 0);
                      final maxCoverH = (constraints.maxHeight - summaryHeight)
                          .clamp(240.0, 480.0);
                      final previewH =
                          (constraints.maxHeight * 0.50).clamp(240.0, 520.0);

                      return Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1920),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                                26, isShort ? 10 : 14, 26, 0),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: leftWidth,
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.only(bottom: 24),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        coverCard(maxCoverH),
                                        SizedBox(height: isShort ? 8 : 12),
                                        titleAndMetaBlock(compact: isShort),
                                        SizedBox(height: isShort ? 8 : 12),
                                        actionsBox(compact: isShort),
                                        if (note.isNotEmpty) ...[
                                          SizedBox(height: isShort ? 8 : 12),
                                          noteCard(compact: isShort),
                                        ],
                                        SizedBox(height: isShort ? 8 : 12),
                                        synopsisCard(
                                          compact: isShort,
                                          lines: constraints.maxHeight >= 990 && note.isEmpty ? 6 : null,
                                        ),
                                        if (genres.isNotEmpty) ...[
                                          SizedBox(height: isShort ? 8 : 10),
                                          tagsWrap(compact: isShort),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 20),
                                Expanded(
                                  child: CustomScrollView(
                                    slivers: [
                                      SliverToBoxAdapter(
                                        child: SizedBox(
                                          height: previewH,
                                          child: preview,
                                        ),
                                      ),
                                      SliverPadding(
                                        padding: const EdgeInsets.fromLTRB(
                                            0, 14, 0, 12),
                                        sliver: SliverToBoxAdapter(
                                          child: catalogHeader(),
                                        ),
                                      ),
                                      SliverPadding(
                                        padding:
                                            const EdgeInsets.only(bottom: 24),
                                        sliver: chapterGridSliver(),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: isCompactVertical ? 6 : 10,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      children: [
                        PadTile(
                          onTap: _showConsoleMenu,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: PadKeyHint('Xbox', '菜单', c.onSurface),
                          ),
                        ),
                        PadKeyHint('A', '确认', c.primary),
                        const PadKeyHint('B', '返回', Color(0xffff9a99)),
                        const PadKeyHint('X', '章节操作', Color(0xff92c3ff)),
                        PadKeyHint('LB / RB', '翻试读页', c.onSurface),
                        PadKeyHint('RS', '滚动', c.onSurface),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Full-width cover frame that adapts height to the cover's natural aspect
/// ratio and fills the rounded frame edge-to-edge with [BoxFit.cover].
class _ConsoleAdaptiveCover extends StatefulWidget {
  const _ConsoleAdaptiveCover({
    required this.lib,
    required this.book,
    required this.maxHeight,
  });

  final Library lib;
  final JsonMap book;
  final double maxHeight;

  @override
  State<_ConsoleAdaptiveCover> createState() => _ConsoleAdaptiveCoverState();
}

class _ConsoleAdaptiveCoverState extends State<_ConsoleAdaptiveCover> {
  static const double _defaultAspectRatio = 0.72;

  int _loadGen = 0;
  String _sourceKey = '';
  double _aspectRatio = _defaultAspectRatio;
  MemoryImage? _imageProvider;
  ImageStream? _imageStream;
  ImageStreamListener? _streamListener;
  bool _decodeFailed = false;

  @override
  void initState() {
    super.initState();
    _syncCover(fromInit: true);
  }

  @override
  void didUpdateWidget(covariant _ConsoleAdaptiveCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_computeSourceKey(widget.book) != _sourceKey ||
        oldWidget.lib != widget.lib) {
      _syncCover(fromInit: false);
    }
  }

  @override
  void dispose() {
    _loadGen++;
    _detachStream();
    super.dispose();
  }

  String _computeSourceKey(JsonMap book) =>
      '${book['id']}|${book['source']}|${book['cover']}';

  void _detachStream() {
    if (_imageStream != null && _streamListener != null) {
      _imageStream!.removeListener(_streamListener!);
    }
    _imageStream = null;
    _streamListener = null;
  }

  void _syncCover({required bool fromInit}) {
    final gen = ++_loadGen;
    _sourceKey = _computeSourceKey(widget.book);
    _detachStream();
    _aspectRatio = _defaultAspectRatio;
    _decodeFailed = false;
    _imageProvider = null;

    final cached = widget.lib.cachedCoverBytes(widget.book);
    if (cached != null && cached.isNotEmpty) {
      _resolveAspectRatio(cached, gen, allowSetState: !fromInit);
      return;
    }
    _loadCoverAsync(gen);
  }

  Future<void> _loadCoverAsync(int gen) async {
    Uint8List? bytes;
    try {
      final coverUrl = (widget.book['cover'] as String?) ?? '';
      final source = (widget.book['source'] as String?) ?? '';
      if (coverUrl.isNotEmpty) {
        final loaded = await widget.lib.coverBytes(widget.book);
        if (loaded.isNotEmpty) bytes = loaded;
      } else if (source == 'local' && widget.book['id'] is int) {
        final chapters = widget.lib.chapters(widget.book['id'] as int);
        if (chapters.isNotEmpty) {
          final firstChapter = chapters.first;
          final pages = await widget.lib.pages(widget.book, firstChapter);
          if (pages.isNotEmpty) {
            final loaded = await widget.lib
                .image(widget.book, firstChapter, pages.first, 0);
            if (loaded.isNotEmpty) bytes = loaded;
          }
        }
      }
    } catch (_) {
      bytes = null;
    }
    if (!mounted || gen != _loadGen || bytes == null || bytes.isEmpty) return;
    _resolveAspectRatio(bytes, gen, allowSetState: true);
    setState(() {});
  }

  void _resolveAspectRatio(
    Uint8List bytes,
    int gen, {
    required bool allowSetState,
  }) {
    _detachStream();
    final provider = MemoryImage(bytes);
    _imageProvider = provider;
    final stream = provider.resolve(ImageConfiguration.empty);
    _imageStream = stream;
    _streamListener = ImageStreamListener(
      (ImageInfo info, bool synchronousCall) {
        if (!mounted || gen != _loadGen) return;
        final w = info.image.width;
        final h = info.image.height;
        if (w <= 0 || h <= 0) return;
        final nextRatio = (w / h).clamp(0.45, 2.5);
        if ((nextRatio - _aspectRatio).abs() > 0.005) {
          if (synchronousCall || !allowSetState) {
            _aspectRatio = nextRatio;
          } else {
            setState(() => _aspectRatio = nextRatio);
          }
        }
      },
      onError: (_, __) {
        if (!mounted || gen != _loadGen) return;
        if (allowSetState) {
          setState(() => _decodeFailed = true);
        } else {
          _decodeFailed = true;
        }
      },
    );
    stream.addListener(_streamListener!);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(14);
    final minH = math.min(180.0, widget.maxHeight);

    return LayoutBuilder(
      builder: (context, constraints) {
        final frameW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 360.0;
        final targetH = (frameW / _aspectRatio).clamp(minH, widget.maxHeight);

        Widget content;
        if (_imageProvider != null && !_decodeFailed) {
          content = Image(
            image: _imageProvider!,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            width: double.infinity,
            height: double.infinity,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, __, ___) => Center(
              child: Icon(
                Icons.menu_book_outlined,
                size: 36,
                color: c.outline,
              ),
            ),
          );
        } else if (_decodeFailed) {
          content = classicCoverThumb(
            context,
            widget.lib,
            widget.book,
            width: frameW,
            height: targetH,
            radius: 14,
          );
        } else {
          content = Center(
            child: Icon(
              Icons.menu_book_outlined,
              size: 36,
              color: c.outline,
            ),
          );
        }

        return AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: double.infinity,
          height: targetH,
          decoration: BoxDecoration(
            borderRadius: radius,
            color: c.surfaceContainerHigh,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: classicSubtleBorder(context, alpha: 0.9),
              width: 0.8,
            ),
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: content,
          ),
        );
      },
    );
  }
}

/// Preview a page without opening the reader or recording progress.
class _ConsolePreview extends StatefulWidget {
  const _ConsolePreview(
      {super.key,
      required this.lib,
      required this.book,
      required this.chapter});
  final Library lib;
  final JsonMap book;
  final JsonMap? chapter;
  @override
  State<_ConsolePreview> createState() => _ConsolePreviewState();
}

class _ConsolePreviewState extends State<_ConsolePreview> {
  int index = 0;
  int _pageCount = 0;
  bool _doublePage = true;
  late final pages = widget.lib.pages(widget.book, widget.chapter!);
  late final bool Function(int) _pageStepHandler = _stepPage;
  final Map<int, Future<Uint8List>> _pageFutures = {};

  Future<Uint8List> _futureFor(int i) =>
      _pageFutures.putIfAbsent(i, () => load(i));

  @override
  void initState() {
    super.initState();
    if (widget.chapter != null) {
      XboxGamepadService.instance.detailPageSteps.add(_pageStepHandler);
      pages.then((list) {
        if (mounted && _pageCount != list.length) {
          setState(() => _pageCount = list.length);
        }
      }, onError: (_) {});
    }
  }

  @override
  void dispose() {
    XboxGamepadService.instance.detailPageSteps.remove(_pageStepHandler);
    super.dispose();
  }

  bool _stepPage(int step) {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        widget.chapter == null ||
        _pageCount < 2) {
      return false;
    }
    if (_doublePage && _pageCount > 1) {
      if (_pageCount < 3) return false;
      final aligned = index.isOdd ? index - 1 : index;
      final lastSpreadStart = ((_pageCount - 1) ~/ 2) * 2;
      final next = step > 0
          ? (aligned + 2 < _pageCount ? aligned + 2 : 0)
          : (aligned - 2 >= 0 ? aligned - 2 : lastSpreadStart);
      setState(() => index = next);
    } else {
      setState(() => index = (index + step) % _pageCount);
    }
    return true;
  }

  Future<Uint8List> load(int i) async {
    final list = await pages;
    if (!mounted || list.isEmpty) throw StateError('暂无预览');
    if (_pageCount != list.length) {
      setState(() => _pageCount = list.length);
    }
    return widget.lib.image(widget.book, widget.chapter!, list[i], i);
  }

  Widget _errorPlaceholder({required VoidCallback onRetry}) {
    final c = Theme.of(context).colorScheme;
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        decoration: BoxDecoration(
          color: c.surfaceContainerHigh.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: c.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.wifi_off_rounded,
              size: 32,
              color: c.onSurfaceVariant,
            ),
            const SizedBox(height: 8),
            Text(
              '试读页暂不可用',
              style: TextStyle(
                color: c.onSurface,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '当前离线或图源加载失败',
              style: TextStyle(
                color: c.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 10),
            PadTile(
              onTap: onRetry,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: c.primaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '重试',
                  style: TextStyle(
                    color: c.onPrimaryContainer,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPage(
    int pageIndex, {
    Alignment alignment = Alignment.center,
    int cacheWidth = 900,
  }) {
    void retry() => setState(() {
          _pageFutures.remove(pageIndex);
        });
    return FutureBuilder<Uint8List>(
      future: _futureFor(pageIndex),
      builder: (_, snapshot) {
        if (snapshot.hasError) return _errorPlaceholder(onRetry: retry);
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return AnimatedSwitcher(
          duration: InteractionTheme.reduced(context)
              ? Duration.zero
              : const Duration(milliseconds: 140),
          switchInCurve: AppMotion.morphIn,
          switchOutCurve: AppMotion.morphOut,
          child: Image.memory(
            snapshot.data!,
            key: ValueKey('preview-page-$pageIndex'),
            fit: BoxFit.contain,
            alignment: alignment,
            gaplessPlayback: true,
            cacheWidth: cacheWidth,
            errorBuilder: (_, __, ___) => _errorPlaceholder(onRetry: retry),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    Widget cover() => Center(
          child: AspectRatio(
            aspectRatio: .7,
            child: classicCoverThumb(
              context,
              widget.lib,
              widget.book,
              width: 440,
              height: 600,
            ),
          ),
        );

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: LayoutBuilder(
        builder: (_, constraints) {
          final doublePage =
              widget.chapter != null && constraints.maxWidth >= 560;
          _doublePage = doublePage;
          final showSpread =
              doublePage && _pageCount > 1 && index + 1 < _pageCount;

          return Stack(
            fit: StackFit.expand,
            children: [
              classicCoverBackdrop(context, widget.lib, widget.book),
              if (widget.chapter == null)
                cover()
              else if (showSpread)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 52, vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildPage(
                          index,
                          alignment: Alignment.centerRight,
                          cacheWidth: 900,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _buildPage(
                          index + 1,
                          alignment: Alignment.centerLeft,
                          cacheWidth: 900,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 52, vertical: 8),
                  child: _buildPage(
                    index,
                    alignment: Alignment.center,
                    cacheWidth: 1100,
                  ),
                ),
              if (widget.chapter != null)
                FutureBuilder<List<JsonMap>>(
                  future: pages,
                  builder: (_, snapshot) {
                    final count = snapshot.data?.length ?? 0;
                    if (doublePage ? count < 3 : count < 2) {
                      return const SizedBox.shrink();
                    }
                    Widget arrow(int step) => PadTile(
                          onTap: () => _stepPage(step),
                          child: Container(
                            padding: EdgeInsets.fromLTRB(
                              step < 0 ? 8 : 6,
                              5,
                              step > 0 ? 8 : 6,
                              5,
                            ),
                            decoration: BoxDecoration(
                              color: c.surfaceContainerHighest
                                  .withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: c.outlineVariant.withValues(alpha: 0.45),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (step < 0) ...[
                                  Icon(
                                    Icons.chevron_left_rounded,
                                    color: c.onSurface,
                                    size: 22,
                                  ),
                                  Text(
                                    'LB',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: c.onSurfaceVariant,
                                    ),
                                  ),
                                ] else ...[
                                  Text(
                                    'RB',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: c.onSurfaceVariant,
                                    ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    color: c.onSurface,
                                    size: 22,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                    return Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [arrow(-1), arrow(1)],
                      ),
                    );
                  },
                ),
              Positioned(
                bottom: 12,
                left: 14,
                child: Material(
                  borderRadius: BorderRadius.circular(8),
                  color: c.surfaceContainerHigh,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
                    child: Text(
                      widget.chapter == null
                          ? '封面'
                          : (showSpread
                              ? '试读 · 第 ${index + 1}-${index + 2} 页 · 共 $_pageCount 页'
                              : (_pageCount > 0
                                  ? '试读 · 第 ${index + 1} 页 · 共 $_pageCount 页'
                                  : '试读 · 第 ${index + 1} 页')),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Compact rating box shown beside the metadata pills on the console detail page.
class _ConsoleRatingBox extends StatefulWidget {
  const _ConsoleRatingBox({
    required this.book,
    required this.service,
    this.compact = false,
    this.onTap,
  });

  final JsonMap book;
  final Bangumi service;
  final bool compact;
  final VoidCallback? onTap;

  @override
  State<_ConsoleRatingBox> createState() => _ConsoleRatingBoxState();
}

class _ConsoleRatingBoxState extends State<_ConsoleRatingBox> {
  BgmRating? _rating;
  int _loadGen = 0;

  String get _identity =>
      Bangumi.cacheKey(widget.book['source'] ?? '', widget.book['url'] ?? '');
  String get _title => widget.book['title']?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ConsoleRatingBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIdentity = Bangumi.cacheKey(
        oldWidget.book['source'] ?? '', oldWidget.book['url'] ?? '');
    final oldTitle = oldWidget.book['title']?.toString() ?? '';
    if (oldIdentity != _identity ||
        oldTitle != _title ||
        oldWidget.service != widget.service) {
      _load();
    }
  }

  @override
  void dispose() {
    _loadGen++;
    super.dispose();
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    final identity = _identity;
    final title = _title;
    final service = widget.service;
    try {
      final result = await service.load(identity, title);
      if (!mounted || gen != _loadGen) return;
      setState(() => _rating = result);
    } catch (_) {
      if (!mounted || gen != _loadGen) return;
      setState(() => _rating = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final rating = _rating;
    final hasScore = rating != null && rating.score > 0;
    final scoreText = hasScore
        ? '${rating.anilist ? rating.score.toStringAsFixed(0) : rating.score.toStringAsFixed(1)}分'
        : '暂无数据';

    return PadTile(
      onTap: widget.onTap ?? () {},
      borderRadius: 12,
      focusScale: 1.02,
      child: Container(
        constraints: BoxConstraints(minWidth: widget.compact ? 76 : 86),
        padding: EdgeInsets.symmetric(
          horizontal: widget.compact ? 10 : 12,
          vertical: widget.compact ? 6 : 8,
        ),
        decoration: BoxDecoration(
          color: hasScore
              ? Color.lerp(c.surfaceContainerHigh, c.primaryContainer, 0.28)
              : c.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: hasScore
                ? c.primary.withValues(alpha: 0.35)
                : classicSubtleBorder(context, alpha: 0.9),
            width: 0.9,
          ),
          boxShadow: hasScore
              ? [
                  BoxShadow(
                    color: c.primary.withValues(alpha: 0.14),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              '评分',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: c.onSurfaceVariant,
                height: 1.15,
              ),
            ),
            SizedBox(height: widget.compact ? 2 : 3),
            Text(
              scoreText,
              style: hasScore
                  ? TextStyle(
                      fontSize: widget.compact ? 17 : 19,
                      fontWeight: FontWeight.w700,
                      color: c.primary,
                      height: 1.15,
                    )
                  : TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: c.onSurfaceVariant,
                      height: 1.2,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
