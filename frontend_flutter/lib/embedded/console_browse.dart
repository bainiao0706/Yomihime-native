part of 'classic_browse_pages.dart';

bool _consoleQuickPreviewOpening = false;

Future<void> _openConsoleBrowseQuickPreview({
  required BuildContext context,
  required Library library,
  required JsonMap book,
  VoidCallback? onRead,
  VoidCallback? onDetail,
}) async {
  if (_consoleQuickPreviewOpening) return;
  _consoleQuickPreviewOpening = true;
  try {
    JsonMap target = book;
    final rawId = book['id'];
    if (rawId is int && rawId > 0) {
      try {
        target = library.book(rawId);
      } catch (_) {}
    } else {
      final source = (book['source'] as String?) ?? '';
      final url = (book['url'] as String?) ?? '';
      final existing = source.isNotEmpty && url.isNotEmpty
          ? library
              .rows(
                'SELECT * FROM books WHERE source=? AND url=?',
                [source, url],
              )
              .firstOrNull
          : null;
      if (existing != null) {
        target = existing;
      } else if (source.isNotEmpty && url.isNotEmpty) {
        try {
          final id = await library.add(book, favorite: false);
          target = library.book(id);
        } catch (_) {
          // Fall back gracefully to the raw book map so preview shows cover.
        }
      }
    }
    if (!context.mounted) return;
    await showConsoleQuickPreview(
      context: context,
      lib: library,
      book: target,
      onRead: onRead,
      onDetail: onDetail,
    );
  } finally {
    _consoleQuickPreviewOpening = false;
  }
}

Widget _consolePillButton(
  BuildContext context, {
  required String label,
  IconData? icon,
  required VoidCallback? onTap,
  bool primary = false,
  bool destructive = false,
  bool preferred = false,
}) {
  final cs = Theme.of(context).colorScheme;
  final enabled = onTap != null;
  final bg = destructive
      ? cs.errorContainer
      : primary
          ? cs.primary
          : cs.surfaceContainerHigh;
  final fg = destructive
      ? cs.onErrorContainer
      : primary
          ? cs.onPrimary
          : cs.onSurface;
  return PadTile(
    preferred: preferred,
    onTap: onTap ?? () {},
    child: Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: primary
              ? null
              : Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.45),
                ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 19, color: fg),
              const SizedBox(width: 7),
            ],
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Widget _consoleEmptyPanel(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String subtitle,
  String? actionLabel,
  IconData? actionIcon,
  VoidCallback? onAction,
}) {
  final cs = Theme.of(context).colorScheme;
  return Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: cs.primary.withValues(alpha: 0.25)),
            ),
            child: Icon(icon, size: 34, color: cs.primary),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 18),
            _consolePillButton(
              context,
              label: actionLabel,
              icon: actionIcon ?? Icons.refresh_rounded,
              onTap: onAction,
              primary: true,
              preferred: true,
            ),
          ],
        ],
      ),
    ),
  );
}

extension _ConsoleSourceBrowse on _EmbeddedSourceBrowsePageState {
  bool _canHandleConsoleInput() {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        !XboxGamepadService.instance.console.value) {
      return false;
    }
    final prefs = SuwayomiService.instance;
    if (prefs.appLockEnabled && !prefs.appUnlocked) return false;
    return true;
  }

  bool _stepConsoleMode(int delta) {
    if (!_canHandleConsoleInput() || !_supportsLatest || delta == 0) {
      return false;
    }
    _setLatestMode(!_latest);
    return true;
  }

  bool _showConsoleMenu() {
    if (!_canHandleConsoleInput()) return false;
    final prefs = SuwayomiService.instance;
    final actions = <PadMenuItem>[
      (
        label: '返回',
        icon: Icons.arrow_back_rounded,
        run: () => Navigator.of(context).maybePop(),
      ),
      if (widget.onOpenFilters != null)
        (
          label: _criteria.isNotEmpty ? '筛选条件（已启用）' : '筛选条件',
          icon: Icons.filter_list_rounded,
          run: _handleFilterTap,
        ),
      if (_supportsLatest)
        (
          label: _latest ? '切换至热门' : '切换至最新',
          icon: Icons.swap_horiz_rounded,
          run: () => _setLatestMode(!_latest),
        ),
      if (widget.onOpenSourcePrefs != null)
        (
          label: '图源设置',
          icon: Icons.tune_rounded,
          run: () => _handleMenuAction('prefs'),
        ),
      if (widget.onOpenWebViewLogin != null)
        (
          label: 'WebView 登录',
          icon: Icons.login_rounded,
          run: () => _handleMenuAction('login'),
        ),
      if (widget.onImportCookies != null)
        (
          label: '导入 Cookie',
          icon: Icons.cookie_outlined,
          run: () => _handleMenuAction('import_cookies'),
        ),
      if (widget.onManageCookies != null)
        (
          label: '管理 Cookie',
          icon: Icons.manage_accounts_outlined,
          run: () => _handleMenuAction('manage_cookies'),
        ),
      if (widget.onClearSession != null)
        (
          label: '清除会话',
          icon: Icons.logout_rounded,
          run: () => _handleMenuAction('clear_session'),
        ),
      (
        label: '鼠标模式',
        icon: Icons.mouse_outlined,
        run: () => XboxGamepadService.instance.chooseConsole(false),
      ),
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

  void _showConsoleCardMenu(JsonMap book) {
    if (!mounted) return;
    final inLib = _libraryKeys.contains(_bookIdentityKey(book));
    final actions = <PadMenuItem>[
      (
        label: '打开详情',
        icon: Icons.open_in_new_rounded,
        run: () => _openBook(book),
      ),
      (
        label: inLib ? '移出书架' : '加入书架',
        icon: inLib
            ? Icons.bookmark_remove_outlined
            : Icons.bookmark_add_outlined,
        run: () {
          if (inLib) {
            _removeFavorite(widget.library, book);
          } else {
            _addToLibrary(book);
          }
        },
      ),
      (
        label: '在浏览器打开',
        icon: Icons.open_in_browser_rounded,
        run: () => openClassicBookWebsite(context, widget.library, book),
      ),
      (
        label: '复制标题',
        icon: Icons.copy_rounded,
        run: () => copyMangaTitle(context, (book['title'] as String?) ?? ''),
      ),
    ];
    showPadMenu(context, actions, active: '打开详情').then((item) {
      if (mounted && XboxGamepadService.instance.console.value) {
        item?.run();
      }
    });
  }

  Widget _buildConsoleSourceBrowse(BuildContext context) {
    final title =
        _resolveSourceName(widget.library, widget.sourceId, widget.sourceName);
    final hasActiveFilters = _criteria.isNotEmpty;

    return PadShell(
      pageTitle: title,
      onBack: () => Navigator.of(context).maybePop(),
      tint: _consoleTint,
      confirmHint: '打开详情',
      secondaryHint: '更多操作',
      extraHints: const [
        (key: 'LB / RB', label: '热门/最新', color: null),
        (key: 'Xbox', label: '图源菜单', color: null),
      ],
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: PadSearchField(
                        controller: _queryController,
                        hintText: '在 $title 中搜索',
                        onChanged: (_) => _refreshQueryUi(),
                        onSubmitted: (_) => _load(reset: true),
                        onClear: _clearQueryAndReload,
                      ),
                    ),
                    const SizedBox(width: 10),
                    _consolePillButton(
                      context,
                      label: '搜索',
                      icon: Icons.search_rounded,
                      primary: true,
                      onTap: _loading ? null : () => _load(reset: true),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    PadFilterChip(
                      label: '热门',
                      icon: Icons.local_fire_department_rounded,
                      selected: !_latest,
                      onTap: () => _setLatestMode(false),
                    ),
                    if (_supportsLatest)
                      PadFilterChip(
                        label: '最新',
                        icon: Icons.schedule_rounded,
                        selected: _latest,
                        onTap: () => _setLatestMode(true),
                      ),
                    if (widget.onOpenFilters != null)
                      PadFilterChip(
                        label: hasActiveFilters ? '筛选 · 已启用' : '筛选',
                        icon: hasActiveFilters
                            ? Icons.filter_alt_rounded
                            : Icons.filter_list_rounded,
                        selected: hasActiveFilters,
                        count: hasActiveFilters ? _criteria.length : null,
                        onTap: _handleFilterTap,
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (_loading || _opening) const LinearProgressIndicator(minHeight: 2),
          Expanded(child: _buildConsoleSourceBody(context)),
        ],
      ),
    );
  }

  Widget _buildConsoleSourceBody(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final visible = SuwayomiService.instance.browseHideInLibrarySources
        ? _items
            .where((b) => !_libraryKeys.contains(_bookIdentityKey(b)))
            .toList()
        : _items;

    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return _consoleEmptyPanel(
        context,
        icon: Icons.error_outline_rounded,
        title: '加载失败',
        subtitle: _error!,
        actionLabel: '重试',
        actionIcon: Icons.refresh_rounded,
        onAction: () => _load(reset: true),
      );
    }
    if (visible.isEmpty && !_more) {
      return _consoleEmptyPanel(
        context,
        icon: Icons.manage_search_rounded,
        title: '暂无结果',
        subtitle: _queryController.text.trim().isEmpty
            ? '当前列表没有返回作品，请稍后重试或按 LB / RB 切换排序。'
            : '没有找到匹配「${_queryController.text.trim()}」的作品。',
        actionLabel: '重新加载',
        actionIcon: Icons.refresh_rounded,
        onAction: () => _load(reset: true),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = _gridColumnCount(constraints.maxWidth - 40);
        return CustomScrollView(
          slivers: [
            if (_error != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                  child: Row(
                    children: [
                      Icon(Icons.warning_amber_rounded,
                          size: 18, color: cs.error),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _error!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: cs.error),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  childAspectRatio: 0.66,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final book = visible[index];
                    final key = _bookIdentityKey(book);
                    final isLocal = book['source'] == 'local';
                    return PadTile(
                      key: ValueKey('console-browse-$key-$index'),
                      preferred: index == 0,
                      coverTint: _consoleTint,
                      onTap: _opening ? () {} : () => _openBook(book),
                      onHold: () => _showConsoleCardMenu(book),
                      onQuickPreview: _opening
                          ? null
                          : () => _openConsoleBrowseQuickPreview(
                                context: context,
                                library: widget.library,
                                book: book,
                                onRead: () => _openBook(book),
                                onDetail: () => _openBook(book),
                              ),
                      child: ClassicMangaCard(
                        library: widget.library,
                        book: book,
                        inLibrary: _libraryKeys.contains(key),
                        isLocal: isLocal,
                      ),
                    );
                  },
                  childCount: visible.length,
                ),
              ),
            ),
            if (_more)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                  child: Center(
                    child: PadTile(
                      onTap: _loadingMore ? () {} : () => _load(reset: false),
                      child: Container(
                        constraints: const BoxConstraints(
                          minWidth: 220,
                          minHeight: 52,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 28,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: cs.primaryContainer,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (_loadingMore)
                              SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: cs.onPrimaryContainer,
                                ),
                              )
                            else
                              Icon(
                                Icons.expand_more_rounded,
                                color: cs.onPrimaryContainer,
                              ),
                            const SizedBox(width: 8),
                            Text(
                              _loadingMore ? '正在加载...' : '加载更多',
                              style: TextStyle(
                                color: cs.onPrimaryContainer,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else
              const SliverToBoxAdapter(child: SizedBox(height: 20)),
          ],
        );
      },
    );
  }
}

extension _ConsoleGlobalSearch on _EmbeddedGlobalSearchPageState {
  static const _kFilters = <String>['全部可见', '已置顶', '仅有结果'];

  bool _canHandleConsoleInput() {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        !XboxGamepadService.instance.console.value) {
      return false;
    }
    final prefs = SuwayomiService.instance;
    if (prefs.appLockEnabled && !prefs.appUnlocked) return false;
    return true;
  }

  bool _stepConsoleFilter(int delta) {
    if (!_canHandleConsoleInput() || delta == 0) return false;
    final idx = _kFilters.indexOf(_filter);
    final base = idx < 0 ? 0 : idx;
    final next = (base + delta) % _kFilters.length;
    _setResultFilter(_kFilters[next < 0 ? next + _kFilters.length : next]);
    return true;
  }

  bool _showConsoleMenu() {
    if (!_canHandleConsoleInput()) return false;
    final prefs = SuwayomiService.instance;
    final displayed = _filteredGroups();
    final actions = <PadMenuItem>[
      (
        label: '返回',
        icon: Icons.arrow_back_rounded,
        run: () => Navigator.of(context).maybePop(),
      ),
      (
        label: _searching ? '停止搜索' : '开始搜索',
        icon: _searching ? Icons.stop_rounded : Icons.search_rounded,
        run: _searching ? _stopSearch : _startSearch,
      ),
      if (widget.onConfigureSources != null)
        (
          label: '来源顺序 / 筛选',
          icon: Icons.sort_rounded,
          run: _openSourceConfig,
        ),
      (
        label: '切换结果筛选（$_filter）',
        icon: Icons.filter_list_rounded,
        run: () => _stepConsoleFilter(1),
      ),
      (
        label: _selectMode ? '退出多选' : '进入多选',
        icon: _selectMode ? Icons.close_rounded : Icons.checklist_rounded,
        run: _selectMode ? _exitSelection : _enterSelectMode,
      ),
      if (_selectMode) ...[
        (
          label: '全选 / 取消全选',
          icon: Icons.select_all_rounded,
          run: () => _selectAllDisplayed(displayed),
        ),
        if (_selectedBooks.isNotEmpty) ...[
          (
            label: '批量加入书架（${_selectedBooks.length}）',
            icon: Icons.bookmark_add_outlined,
            run: _batchAddSelected,
          ),
          (
            label: '批量移出书架（${_selectedBooks.length}）',
            icon: Icons.bookmark_remove_outlined,
            run: _batchRemoveSelected,
          ),
        ],
      ],
      (
        label: '鼠标模式',
        icon: Icons.mouse_outlined,
        run: () => XboxGamepadService.instance.chooseConsole(false),
      ),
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

  void _showConsoleCardMenu(JsonMap book) {
    if (!mounted) return;
    final key = _bookIdentityKey(book);
    final isSelected = _selectedBooks.containsKey(key);
    final inLib = _libraryKeys.contains(key);
    final actions = <PadMenuItem>[
      (
        label: '打开详情',
        icon: Icons.open_in_new_rounded,
        run: () => _openBook(book),
      ),
      (
        label: isSelected ? '取消选择' : '多选',
        icon: isSelected
            ? Icons.deselect_rounded
            : Icons.check_circle_outline_rounded,
        run: () => _toggleSelection(book),
      ),
      (
        label: inLib ? '移出书架' : '加入书架',
        icon: inLib
            ? Icons.bookmark_remove_outlined
            : Icons.bookmark_add_outlined,
        run: () {
          if (inLib) {
            _removeFavorite(widget.library, book);
          } else {
            _addSingle(book);
          }
        },
      ),
      (
        label: '在浏览器打开',
        icon: Icons.open_in_browser_rounded,
        run: () => openClassicBookWebsite(context, widget.library, book),
      ),
      (
        label: '复制标题',
        icon: Icons.copy_rounded,
        run: () => copyMangaTitle(context, (book['title'] as String?) ?? ''),
      ),
    ];
    showPadMenu(context, actions, active: '打开详情').then((item) {
      if (mounted && XboxGamepadService.instance.console.value) {
        item?.run();
      }
    });
  }

  Widget _buildConsoleGlobalSearch(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pinned = widget.library.pinnedSources;
    final displayed = _filteredGroups();
    final totalHits = displayed.fold<int>(0, (sum, g) => sum + g.items.length);
    final hasAnySources = widget.library.sources.isNotEmpty;

    return PadShell(
      pageTitle: '全局搜索',
      onBack: () => Navigator.of(context).maybePop(),
      tint: _consoleTint,
      confirmHint: _selectMode ? '选择/取消' : '打开详情',
      secondaryHint: '操作菜单',
      extraHints: const [
        (key: 'LB / RB', label: '切换筛选', color: null),
        (key: 'Xbox', label: '搜索菜单', color: null),
      ],
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: PadSearchField(
                        controller: _queryController,
                        hintText: '输入关键词搜索所有可见图源',
                        onChanged: (_) => _refreshQueryUi(),
                        onSubmitted: (_) => _startSearch(),
                        onClear: _clearQuery,
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (_searching)
                      _consolePillButton(
                        context,
                        label: '停止',
                        icon: Icons.stop_rounded,
                        destructive: true,
                        onTap: _stopSearch,
                      )
                    else
                      _consolePillButton(
                        context,
                        label: '搜索',
                        icon: Icons.search_rounded,
                        primary: true,
                        onTap: hasAnySources ? _startSearch : null,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final label in _kFilters)
                      PadFilterChip(
                        label: label,
                        selected: _filter == label,
                        onTap: () => _setResultFilter(label),
                      ),
                    if (widget.onConfigureSources != null)
                      _consolePillButton(
                        context,
                        label: '来源顺序',
                        icon: Icons.sort_rounded,
                        onTap: _openSourceConfig,
                      ),
                  ],
                ),
                if (_selectMode) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: cs.primary.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '已选 ${_selectedBooks.length} 项',
                          style: TextStyle(
                            color: cs.primary,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        _consolePillButton(
                          context,
                          label: '全选',
                          icon: Icons.select_all_rounded,
                          onTap: _batchAdding
                              ? null
                              : () => _selectAllDisplayed(displayed),
                        ),
                        _consolePillButton(
                          context,
                          label: '加入书架',
                          icon: Icons.bookmark_add_outlined,
                          primary: true,
                          onTap: _batchAdding || _selectedBooks.isEmpty
                              ? null
                              : _batchAddSelected,
                        ),
                        _consolePillButton(
                          context,
                          label: '移出书架',
                          icon: Icons.bookmark_remove_outlined,
                          onTap: _batchAdding || _selectedBooks.isEmpty
                              ? null
                              : _batchRemoveSelected,
                        ),
                        _consolePillButton(
                          context,
                          label: '退出多选',
                          icon: Icons.close_rounded,
                          onTap: _batchAdding ? null : _exitSelection,
                        ),
                      ],
                    ),
                  ),
                ],
                if (_searched) ...[
                  const SizedBox(height: 8),
                  Text(
                    _searching
                        ? '正在检索 $_completedCount / $_totalCount · 已命中 $totalHits 条'
                        : '已完成 $_completedCount / $_totalCount · 共命中 $totalHits 条',
                    style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
          if (_searching || _opening || _batchAdding)
            const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _buildConsoleGlobalSearchBody(
              context,
              displayed,
              pinned,
              hasAnySources,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConsoleGlobalSearchBody(
    BuildContext context,
    List<_SearchGroup> displayed,
    Set<String> pinned,
    bool hasAnySources,
  ) {
    if (!hasAnySources) {
      return _consoleEmptyPanel(
        context,
        icon: Icons.extension_off_outlined,
        title: '还没有可用图源',
        subtitle: '请先安装图源插件后再使用全局搜索。',
      );
    }
    if (!_searched) {
      return _consoleEmptyPanel(
        context,
        icon: Icons.travel_explore_rounded,
        title: '搜索全部可见图源',
        subtitle: '按 Y 打开屏幕键盘输入关键词后点击搜索，按 X 打开卡片菜单或进入多选。',
      );
    }
    if (_error != null && _groups.isEmpty) {
      return _consoleEmptyPanel(
        context,
        icon: Icons.error_outline_rounded,
        title: '搜索出错',
        subtitle: _error!,
        actionLabel: '重试',
        actionIcon: Icons.refresh_rounded,
        onAction: _startSearch,
      );
    }
    if (_searching && displayed.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (displayed.isEmpty) {
      final filteredOut = _groups.isNotEmpty;
      return _consoleEmptyPanel(
        context,
        icon: Icons.search_off_rounded,
        title: filteredOut ? '当前筛选下无结果' : '未找到匹配作品',
        subtitle: filteredOut
            ? '按 LB / RB 切换结果筛选，或调整来源顺序。'
            : '可以尝试更换关键词或检查图源状态。',
      );
    }

    final firstNonEmptyIdx = displayed.indexWhere((g) => g.items.isNotEmpty);

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
      itemCount: displayed.length,
      separatorBuilder: (_, __) => const SizedBox(height: 18),
      itemBuilder: (context, index) {
        final group = displayed[index];
        final sourceId = (group.source['id'] as String?) ?? '';
        final sourceName = (group.source['name'] as String?) ?? sourceId;
        final isPinned = pinned.contains(sourceId);
        return _SourceCarouselSection(
          library: widget.library,
          sourceId: sourceId,
          sourceName: sourceName,
          isPinned: isPinned,
          items: group.items,
          error: group.error,
          libraryKeys: _libraryKeys,
          selectedKeys: _selectedBooks.keys.toSet(),
          selectMode: _selectMode,
          consoleMode: true,
          coverTint: _consoleTint,
          preferFirstCard: index == firstNonEmptyIdx,
          actionLabel: widget.onOpenSourceBrowse != null
              ? '${group.items.length} 条 · 进入'
              : null,
          onHeaderAction: widget.onOpenSourceBrowse != null
              ? () => widget.onOpenSourceBrowse!(sourceId, _activeQuery)
              : null,
          onCardTap: (book) {
            if (_selectMode) {
              _toggleSelection(book);
              return;
            }
            _openBook(book);
          },
          onCardLongPress: _showConsoleCardMenu,
          onCardQuickPreview: _opening
              ? null
              : (book) => _openConsoleBrowseQuickPreview(
                    context: context,
                    library: widget.library,
                    book: book,
                    onRead: () => _openBook(book),
                    onDetail: () => _openBook(book),
                  ),
        );
      },
    );
  }
}

extension _ConsoleMigrateManga on _EmbeddedMigrateMangaPageState {
  bool _canHandleConsoleInput() {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        !XboxGamepadService.instance.console.value) {
      return false;
    }
    final prefs = SuwayomiService.instance;
    if (prefs.appLockEnabled && !prefs.appUnlocked) return false;
    return true;
  }

  bool _showConsoleMenu() {
    if (!_canHandleConsoleInput()) return false;
    final prefs = SuwayomiService.instance;
    final actions = <PadMenuItem>[
      (
        label: '返回',
        icon: Icons.arrow_back_rounded,
        run: () => Navigator.of(context).maybePop(),
      ),
      (
        label: _searching ? '停止搜索' : '重新搜索',
        icon: _searching ? Icons.stop_rounded : Icons.refresh_rounded,
        run: _searching ? _stopSearch : _startSearch,
      ),
      (
        label: '鼠标模式',
        icon: Icons.mouse_outlined,
        run: () => XboxGamepadService.instance.chooseConsole(false),
      ),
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

  void _showConsoleCardMenu(JsonMap candidate) {
    if (!mounted) return;
    final actions = <PadMenuItem>[
      (
        label: '迁移到此作品',
        icon: Icons.swap_horiz_rounded,
        run: () => _selectCandidate(candidate),
      ),
      (
        label: '复制标题',
        icon: Icons.copy_rounded,
        run: () =>
            copyMangaTitle(context, (candidate['title'] as String?) ?? ''),
      ),
    ];
    showPadMenu(context, actions, active: '迁移到此作品').then((item) {
      if (mounted && XboxGamepadService.instance.console.value) {
        item?.run();
      }
    });
  }

  Widget _buildConsoleMigrate(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final title = (widget.sourceBook['title'] as String?) ?? '';
    final pinned = widget.library.pinnedSources;
    final hasTargets =
        _resolveMigrateTargets(widget.library, _sourceId).isNotEmpty;

    return PadShell(
      pageTitle: '迁移作品',
      onBack: () => Navigator.of(context).maybePop(),
      tint: _consoleTint,
      confirmHint: '迁移到此',
      secondaryHint: '更多操作',
      extraHints: const [
        (key: 'Xbox', label: '菜单', color: null),
      ],
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: PadSearchField(
                        controller: _queryController,
                        hintText: '搜索目标图源中的对应作品',
                        onChanged: (_) => _refreshQueryUi(),
                        onSubmitted: (_) => _startSearch(),
                        onClear: _clearQuery,
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (_searching)
                      _consolePillButton(
                        context,
                        label: '停止',
                        icon: Icons.stop_rounded,
                        destructive: true,
                        onTap: _stopSearch,
                      )
                    else
                      _consolePillButton(
                        context,
                        label: '搜索',
                        icon: Icons.search_rounded,
                        primary: true,
                        onTap: hasTargets ? _startSearch : null,
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _searched
                      ? '迁移「$title」· 已完成 $_completedCount / $_totalCount'
                      : '迁移「$title」· 将排除当前来源与已隐藏图源',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (_searching || _selecting)
            const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _buildConsoleMigrateBody(context, pinned, hasTargets),
          ),
        ],
      ),
    );
  }

  Widget _buildConsoleMigrateBody(
    BuildContext context,
    Set<String> pinned,
    bool hasTargets,
  ) {
    if (!hasTargets) {
      return _consoleEmptyPanel(
        context,
        icon: Icons.extension_off_outlined,
        title: '没有可迁移的目标图源',
        subtitle: '当前来源与已隐藏图源已排除，请先安装或取消隐藏其他图源。',
      );
    }
    if (!_searched) {
      return _consoleEmptyPanel(
        context,
        icon: Icons.swap_horiz_rounded,
        title: '搜索迁移目标',
        subtitle: '输入关键词搜索其他可见图源，按 A 选择候选卡片即可迁移。',
      );
    }
    if (_error != null && _groups.isEmpty) {
      return _consoleEmptyPanel(
        context,
        icon: Icons.error_outline_rounded,
        title: '迁移搜索出错',
        subtitle: _error!,
        actionLabel: '重试',
        actionIcon: Icons.refresh_rounded,
        onAction: _startSearch,
      );
    }
    if (_searching && _groups.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_groups.isEmpty) {
      return _consoleEmptyPanel(
        context,
        icon: Icons.search_off_rounded,
        title: '未找到迁移候选',
        subtitle: '请尝试简化或更换关键词后重新搜索。',
      );
    }

    final firstNonEmptyIdx = _groups.indexWhere((g) => g.items.isNotEmpty);

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
      itemCount: _groups.length,
      separatorBuilder: (_, __) => const SizedBox(height: 18),
      itemBuilder: (context, index) {
        final group = _groups[index];
        final sourceId = (group.source['id'] as String?) ?? '';
        final sourceName = (group.source['name'] as String?) ?? sourceId;
        return _SourceCarouselSection(
          library: widget.library,
          sourceId: sourceId,
          sourceName: sourceName,
          isPinned: pinned.contains(sourceId),
          items: group.items,
          error: group.error,
          libraryKeys: _libraryKeys,
          consoleMode: true,
          coverTint: _consoleTint,
          preferFirstCard: index == firstNonEmptyIdx,
          onCardTap: _selecting ? (_) {} : _selectCandidate,
          onCardLongPress: _showConsoleCardMenu,
          onCardQuickPreview: _selecting
              ? null
              : (candidate) => _openConsoleBrowseQuickPreview(
                    context: context,
                    library: widget.library,
                    book: candidate,
                    onRead: () => _selectCandidate(candidate),
                    onDetail: () => _selectCandidate(candidate),
                  ),
        );
      },
    );
  }
}
