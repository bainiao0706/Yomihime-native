import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:material_ui/material_ui.dart';

import '../suwayomi/gamepad_console.dart';
import '../suwayomi/gamepad_cover_tint.dart';
import '../suwayomi/gamepad_focus.dart';
import '../suwayomi/xbox_gamepad_service.dart';
import 'classic_ui.dart';
import 'console_quick_preview.dart';
import 'extension_host.dart';
import 'library.dart';

part 'console_browse.dart';

String _bookIdentityKey(JsonMap book) {
  final source = (book['source'] as String?) ?? '';
  final url = (book['url'] as String?) ?? '';
  return '$source|$url';
}

JsonMap _withSourceId(String sourceId, JsonMap raw) {
  final existing = raw['source'];
  if (existing is String && existing.isNotEmpty) {
    return Map<String, dynamic>.from(raw);
  }
  return <String, dynamic>{...raw, 'source': sourceId};
}

Set<String> _readLibraryKeys(Library library) {
  return <String>{
    for (final book in library.rows(
        'SELECT source,url FROM books WHERE favorite=1 AND id IN (${library.visibleBookIdsSql})'))
      _bookIdentityKey(book),
  };
}

String _resolveSourceName(Library library, String sourceId, String? override) {
  if (override != null && override.trim().isNotEmpty) {
    return override.trim();
  }
  for (final source in library.sources) {
    if (source['id'] == sourceId) {
      final name = (source['name'] as String?)?.trim() ?? '';
      if (name.isNotEmpty) return name;
    }
  }
  return sourceId;
}

String _cleanError(Object error) {
  final text = error.toString().trim();
  const prefixes = ['Exception: ', 'StateError: ', 'Bad state: '];
  for (final prefix in prefixes) {
    if (text.startsWith(prefix)) {
      return text.substring(prefix.length).trim();
    }
  }
  return text;
}

void _emitNotice(
  BuildContext context,
  void Function(String message)? onNotice,
  String message,
) {
  if (onNotice != null) {
    onNotice(message);
    return;
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

int _gridColumnCount(double width) {
  if (width <= 0) return 2;
  return (width / 168).floor().clamp(2, 12);
}

bool classicSourceEnabled(Library lib, JsonMap s) =>
    (lib.showNsfw || lib.option('source.nsfw.${s['id']}') != '1') &&
    !SuwayomiService.instance.disabledSourceLangs
        .contains((s['lang'] ?? '').toString().toLowerCase());

Future<int> _addFavorite(Library lib, JsonMap book) async {
  final id = await lib.add(book);
  if (SuwayomiService.instance.libraryAutoFetchOnAdd) {
    try {
      await lib.fetchDetails(lib.book(id));
    } catch (_) {
      // The chapter list was saved. Metadata can be refreshed from details.
    }
  }
  return id;
}

void _removeFavorite(Library lib, JsonMap book) {
  final row = lib.rows(
      'SELECT id FROM books WHERE source=? AND url=? AND id IN (${lib.visibleBookIdsSql})',
      [book['source'], book['url']]).firstOrNull;
  if (row != null) lib.favorite(row['id'], false);
}

List<String> _resolveVisibleSearchTargets(Library library) {
  final hidden = library.hiddenSources;
  final installed =
      library.sources.where((s) => classicSourceEnabled(library, s));
  final byId = <String, JsonMap>{
    for (final s in installed)
      if (s['id'] is String) s['id'] as String: s,
  };
  final configured = library.searchSourceIds;
  if (configured.isNotEmpty) {
    final seen = <String>{};
    return <String>[
      for (final id in configured)
        if (seen.add(id) && !hidden.contains(id) && byId.containsKey(id)) id,
    ];
  }
  return <String>[
    for (final s in installed)
      if (s['id'] is String && !hidden.contains(s['id'] as String))
        s['id'] as String,
  ];
}

List<String> _resolveMigrateTargets(Library library, String excludeSourceId) {
  final hidden = library.hiddenSources;
  final pinned = library.pinnedSources;
  final configuredOrder = <String, int>{
    for (final (i, id) in library.searchSourceIds.indexed) id: i,
  };
  final candidates = <String>[
    for (final s in library.sources)
      if (s['id'] is String &&
          classicSourceEnabled(library, s) &&
          s['id'] != excludeSourceId &&
          !hidden.contains(s['id'] as String))
        s['id'] as String,
  ];
  candidates.sort((a, b) {
    final aPinned = pinned.contains(a);
    final bPinned = pinned.contains(b);
    if (aPinned != bPinned) return aPinned ? -1 : 1;
    final aIdx = configuredOrder[a];
    final bIdx = configuredOrder[b];
    if (aIdx != null && bIdx != null) return aIdx.compareTo(bIdx);
    if (aIdx != null) return -1;
    if (bIdx != null) return 1;
    return 0;
  });
  return candidates;
}

typedef _SearchGroup = ({
  JsonMap source,
  List<JsonMap> items,
  String? error,
});

/// Pushed browse/search page for a single embedded source.
class EmbeddedSourceBrowsePage extends StatefulWidget {
  const EmbeddedSourceBrowsePage({
    super.key,
    required this.library,
    required this.sourceId,
    this.sourceName,
    this.initialQuery,
    required this.onOpenBook,
    this.onAdded,
    this.onOpenSourcePrefs,
    this.onOpenWebViewLogin,
    this.onImportCookies,
    this.onManageCookies,
    this.onClearSession,
    this.onOpenFilters,
    this.onNotice,
  });

  final Library library;
  final String sourceId;
  final String? sourceName;
  final String? initialQuery;
  final Future<void> Function(int bookId) onOpenBook;
  final Future<void> Function(int bookId)? onAdded;
  final Future<void> Function(String sourceId)? onOpenSourcePrefs;
  final Future<void> Function(String sourceId)? onOpenWebViewLogin;
  final Future<void> Function(String sourceId)? onImportCookies;
  final Future<void> Function(String sourceId)? onManageCookies;
  final Future<void> Function(String sourceId)? onClearSession;
  final Future<void> Function(
    String sourceId,
    JsonMap criteria,
    void Function(JsonMap) onApply,
  )? onOpenFilters;
  final void Function(String message)? onNotice;

  @override
  State<EmbeddedSourceBrowsePage> createState() =>
      _EmbeddedSourceBrowsePageState();
}

class _EmbeddedSourceBrowsePageState extends State<EmbeddedSourceBrowsePage> {
  late final TextEditingController _queryController;
  final PadCoverTint _consoleTint = PadCoverTint();
  late final bool Function() _menuHandler = _showConsoleMenu;
  late final bool Function(int) _stepHandler = _stepConsoleMode;
  bool _latest = false;
  bool _supportsLatest = true;
  JsonMap _criteria = <String, dynamic>{};
  List<JsonMap> _items = const <JsonMap>[];
  Set<String> _libraryKeys = const <String>{};
  int _page = 1;
  bool _more = false;
  bool _loading = false;
  bool _loadingMore = false;
  bool _opening = false;
  String? _error;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(text: widget.initialQuery ?? '');
    _libraryKeys = _readLibraryKeys(widget.library);
    widget.library.addListener(_onLibraryChanged);
    XboxGamepadService.instance.detailMenus.add(_menuHandler);
    XboxGamepadService.instance.detailPageSteps.add(_stepHandler);
    _checkSiteCapabilities();
    _load(reset: true);
    if (SuwayomiService.instance.expandSearchFiltersDefault) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          _handleFilterTap();
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant EmbeddedSourceBrowsePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      oldWidget.library.removeListener(_onLibraryChanged);
      widget.library.addListener(_onLibraryChanged);
      _libraryKeys = _readLibraryKeys(widget.library);
    }
    if (oldWidget.sourceId != widget.sourceId) {
      _criteria = <String, dynamic>{};
      _latest = false;
      _supportsLatest = true;
      _queryController.text = widget.initialQuery ?? '';
      _checkSiteCapabilities();
      _load(reset: true);
    } else if (oldWidget.initialQuery != widget.initialQuery &&
        widget.initialQuery != null &&
        widget.initialQuery != _queryController.text) {
      _queryController.text = widget.initialQuery!;
      _load(reset: true);
    }
  }

  @override
  void dispose() {
    _loadGen++;
    XboxGamepadService.instance.detailMenus.remove(_menuHandler);
    XboxGamepadService.instance.detailPageSteps.remove(_stepHandler);
    widget.library.removeListener(_onLibraryChanged);
    _consoleTint.dispose();
    _queryController.dispose();
    super.dispose();
  }

  void _setLatestMode(bool latest) {
    if (_latest == latest) return;
    setState(() => _latest = latest);
    _load(reset: true);
  }

  void _clearQueryAndReload() {
    setState(_queryController.clear);
    _load(reset: true);
  }

  void _refreshQueryUi() {
    if (mounted) setState(() {});
  }

  void _onLibraryChanged() {
    if (!mounted) return;
    setState(() => _libraryKeys = _readLibraryKeys(widget.library));
  }

  Future<void> _checkSiteCapabilities() async {
    final targetSource = widget.sourceId;
    try {
      final info = await widget.library.site(targetSource);
      if (!mounted || widget.sourceId != targetSource) return;
      final supportsLatest = info['latest'] != false;
      widget.library
          .setOption('site.latest.$targetSource', supportsLatest ? '1' : '0');
      final shouldSwitch = !supportsLatest && _latest;
      setState(() {
        _supportsLatest = supportsLatest;
        if (shouldSwitch) _latest = false;
      });
      if (shouldSwitch) {
        await _load(reset: true);
      }
    } catch (_) {
      // Keep default capability state when site metadata probe fails.
    }
  }

  Future<void> _load({required bool reset}) async {
    if (!reset && (_loading || _loadingMore || !_more)) return;
    final token = ++_loadGen;
    final nextPage = reset ? 1 : _page + 1;
    final query = _queryController.text.trim();
    final targetSource = widget.sourceId;
    final useLatest = _latest && _supportsLatest;
    final activeFilters =
        _criteria.isEmpty ? null : Map<String, dynamic>.from(_criteria);

    setState(() {
      if (reset) {
        _loading = true;
        _loadingMore = false;
        _error = null;
      } else {
        _loadingMore = true;
      }
    });

    try {
      final data = await widget.library.search(
        targetSource,
        query,
        nextPage,
        filters: activeFilters,
        latest: useLatest,
      );
      if (!mounted || token != _loadGen || widget.sourceId != targetSource) {
        return;
      }
      final rawItems = data['items'];
      final fetched = rawItems is List
          ? rawItems
              .whereType<JsonMap>()
              .map((row) => _withSourceId(targetSource, row))
              .toList()
          : const <JsonMap>[];
      setState(() {
        _items = reset ? fetched : <JsonMap>[..._items, ...fetched];
        _page = nextPage;
        _more = data['more'] == true;
        _error = null;
      });
    } catch (e) {
      if (!mounted || token != _loadGen || widget.sourceId != targetSource) {
        return;
      }
      final msg = _cleanError(e);
      if (reset) {
        setState(() => _error = msg);
      } else {
        _emitNotice(context, widget.onNotice, '加载更多失败：$msg');
      }
    } finally {
      if (mounted && token == _loadGen) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _openBook(JsonMap book) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final id = await widget.library.add(book, favorite: false);
      if (!mounted) return;
      await widget.onOpenBook(id);
    } catch (e) {
      if (!mounted) return;
      _emitNotice(context, widget.onNotice, _cleanError(e));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _addToLibrary(JsonMap book) async {
    try {
      final id = await _addFavorite(widget.library, book);
      if (!mounted) return;
      setState(() => _libraryKeys = _readLibraryKeys(widget.library));
      _emitNotice(context, widget.onNotice, '已加入书架');
      await widget.onAdded?.call(id);
    } catch (e) {
      if (!mounted) return;
      _emitNotice(context, widget.onNotice, _cleanError(e));
    }
  }

  Future<void> _showCardMenu(Offset globalPosition, JsonMap book) async {
    final action = await showClassicContextMenu(
      context,
      globalPosition,
      <SuwayomiMenuItem<String>>[
        const SuwayomiMenuItem<String>(
          value: 'open',
          label: '打开详情',
          icon: Icons.open_in_new_rounded,
        ),
        SuwayomiMenuItem<String>(
          value:
              _libraryKeys.contains(_bookIdentityKey(book)) ? 'remove' : 'add',
          label:
              _libraryKeys.contains(_bookIdentityKey(book)) ? '移出书架' : '加入书架',
          icon: Icons.bookmark_add_outlined,
        ),
        const SuwayomiMenuItem<String>(
          value: 'browser',
          label: '在浏览器打开',
          icon: Icons.open_in_browser,
        ),
        const SuwayomiMenuItem<String>(
          value: 'copy',
          label: '复制标题',
          icon: Icons.copy_rounded,
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'open':
        await _openBook(book);
      case 'browser':
        await openClassicBookWebsite(context, widget.library, book);
      case 'remove':
        _removeFavorite(widget.library, book);
      case 'add':
        await _addToLibrary(book);
      case 'copy':
        await copyMangaTitle(context, (book['title'] as String?) ?? '');
    }
  }

  Future<void> _handleFilterTap() async {
    final handler = widget.onOpenFilters;
    if (handler == null) return;
    await handler(
      widget.sourceId,
      Map<String, dynamic>.from(_criteria),
      (next) {
        if (!mounted) return;
        setState(() {
          _latest = false;
          _criteria = Map<String, dynamic>.from(next);
        });
        _load(reset: true);
      },
    );
  }

  Future<void> _handleMenuAction(String value) async {
    try {
      switch (value) {
        case 'prefs':
          await widget.onOpenSourcePrefs?.call(widget.sourceId);
        case 'login':
          await widget.onOpenWebViewLogin?.call(widget.sourceId);
        case 'import_cookies':
          await widget.onImportCookies?.call(widget.sourceId);
        case 'manage_cookies':
          await widget.onManageCookies?.call(widget.sourceId);
        case 'clear_session':
          await widget.onClearSession?.call(widget.sourceId);
      }
    } catch (e) {
      if (!mounted) return;
      _emitNotice(context, widget.onNotice, _cleanError(e));
    }
  }

  List<PopupMenuEntry<String>> _buildMenuItems() {
    return <PopupMenuEntry<String>>[
      if (widget.onOpenSourcePrefs != null)
        const PopupMenuItem<String>(
          value: 'prefs',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.tune_rounded, size: 20),
            title: Text('图源设置'),
          ),
        ),
      if (widget.onOpenWebViewLogin != null)
        const PopupMenuItem<String>(
          value: 'login',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.login_rounded, size: 20),
            title: Text('WebView 登录'),
          ),
        ),
      if (widget.onImportCookies != null)
        const PopupMenuItem<String>(
          value: 'import_cookies',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.cookie_outlined, size: 20),
            title: Text('导入 Cookie'),
          ),
        ),
      if (widget.onManageCookies != null)
        const PopupMenuItem<String>(
          value: 'manage_cookies',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.manage_accounts_outlined, size: 20),
            title: Text('管理 Cookie'),
          ),
        ),
      if (widget.onClearSession != null)
        const PopupMenuItem<String>(
          value: 'clear_session',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.logout_rounded, size: 20),
            title: Text('清除会话'),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: XboxGamepadService.instance.console,
      builder: (context, isConsole, _) {
        if (isConsole) return _buildConsoleSourceBrowse(context);
        return _buildClassicSourceBrowse(context);
      },
    );
  }

  Widget _buildClassicSourceBrowse(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final title =
        _resolveSourceName(widget.library, widget.sourceId, widget.sourceName);
    final menuItems = _buildMenuItems();
    final hasActiveFilters = _criteria.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (widget.onOpenFilters != null)
            IconButton(
              tooltip: hasActiveFilters ? '筛选条件（已启用）' : '筛选条件',
              onPressed: _handleFilterTap,
              icon: Badge(
                isLabelVisible: hasActiveFilters,
                smallSize: 8,
                child: const Icon(Icons.filter_list_rounded),
              ),
            ),
          if (menuItems.isNotEmpty)
            PopupMenuButton<String>(
              tooltip: '图源操作',
              onSelected: _handleMenuAction,
              itemBuilder: (_) => menuItems,
            ),
        ],
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: classicCardSurface(context),
              border: Border(
                bottom: BorderSide(color: classicSubtleBorder(context)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text('热门'),
                      selected: !_latest,
                      onSelected: (selected) {
                        if (!selected || !_latest) return;
                        setState(() => _latest = false);
                        _load(reset: true);
                      },
                    ),
                    Tooltip(
                      message: _supportsLatest ? '查看最新更新' : '此图源不支持最新列表',
                      child: ChoiceChip(
                        label: const Text('最新'),
                        selected: _supportsLatest && _latest,
                        onSelected: _supportsLatest
                            ? (selected) {
                                if (!selected || _latest) return;
                                setState(() => _latest = true);
                                _load(reset: true);
                              }
                            : null,
                      ),
                    ),
                    if (hasActiveFilters)
                      classicMetaPill(
                        context,
                        '已应用筛选',
                        bg: cs.primaryContainer,
                        fg: cs.onPrimaryContainer,
                        icon: Icons.filter_alt_rounded,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _queryController,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _load(reset: true),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '在 $title 中搜索',
                          prefixIcon:
                              const Icon(Icons.search_rounded, size: 20),
                          suffixIcon: _queryController.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清空',
                                  onPressed: () {
                                    setState(_queryController.clear);
                                    _load(reset: true);
                                  },
                                  icon:
                                      const Icon(Icons.clear_rounded, size: 18),
                                ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _loading ? null : () => _load(reset: true),
                      child: const Text('搜索'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_loading || _opening) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _buildBody(context),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final visible = SuwayomiService.instance.browseHideInLibrarySources
        ? _items
            .where((b) => !_libraryKeys.contains(_bookIdentityKey(b)))
            .toList()
        : _items;
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return classicEmptyState(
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
      return classicEmptyState(
        context,
        icon: Icons.manage_search_rounded,
        title: '暂无结果',
        subtitle: _queryController.text.trim().isEmpty
            ? '当前列表没有返回作品，请稍后重试或切换排序。'
            : '没有找到匹配「${_queryController.text.trim()}」的作品。',
        actionLabel: '重新加载',
        actionIcon: Icons.refresh_rounded,
        onAction: () => _load(reset: true),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = _gridColumnCount(constraints.maxWidth - 32);
        return CustomScrollView(
          slivers: [
            if (_error != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _error!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  childAspectRatio: 0.66,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final book = visible[index];
                    final key = _bookIdentityKey(book);
                    final isLocal = book['source'] == 'local';
                    return Builder(
                      builder: (cardCtx) => ClassicMangaCard(
                        key: ValueKey('browse-$key-$index'),
                        library: widget.library,
                        book: book,
                        inLibrary: _libraryKeys.contains(key),
                        isLocal: isLocal,
                        onTap: _opening ? null : () => _openBook(book),
                        onLongPress: () {
                          final rb = cardCtx.findRenderObject();
                          final pos = rb is RenderBox
                              ? rb.localToGlobal(rb.size.center(Offset.zero))
                              : const Offset(120, 120);
                          _showCardMenu(pos, book);
                        },
                        onSecondaryTapUp: (details) =>
                            _showCardMenu(details.globalPosition, book),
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
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  child: Center(
                    child: FilledButton.tonal(
                      onPressed:
                          _loadingMore ? null : () => _load(reset: false),
                      child: _loadingMore
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('加载更多'),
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

/// Pushed global search page streaming results from all visible sources.
class EmbeddedGlobalSearchPage extends StatefulWidget {
  const EmbeddedGlobalSearchPage({
    super.key,
    required this.library,
    this.initialQuery = '',
    required this.onOpenBook,
    this.onAdded,
    this.onOpenSourceBrowse,
    this.onConfigureSources,
    this.onNotice,
  });

  final Library library;
  final String initialQuery;
  final Future<void> Function(int bookId) onOpenBook;
  final Future<void> Function(int bookId)? onAdded;
  final Future<void> Function(String sourceId, String query)?
      onOpenSourceBrowse;
  final Future<void> Function()? onConfigureSources;
  final void Function(String message)? onNotice;

  @override
  State<EmbeddedGlobalSearchPage> createState() =>
      _EmbeddedGlobalSearchPageState();
}

class _EmbeddedGlobalSearchPageState extends State<EmbeddedGlobalSearchPage> {
  late final TextEditingController _queryController;
  final PadCoverTint _consoleTint = PadCoverTint();
  late final bool Function() _menuHandler = _showConsoleMenu;
  late final bool Function(int) _stepHandler = _stepConsoleFilter;
  List<_SearchGroup> _groups = const <_SearchGroup>[];
  Set<String> _libraryKeys = const <String>{};
  final Map<String, JsonMap> _selectedBooks = <String, JsonMap>{};
  bool _selectMode = false;
  bool _searching = false;
  bool _searched = false;
  bool _opening = false;
  bool _batchAdding = false;
  String _filter = '全部可见';
  String _activeQuery = '';
  String? _error;
  int _completedCount = 0;
  int _totalCount = 0;
  int _searchGen = 0;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(text: widget.initialQuery);
    _libraryKeys = _readLibraryKeys(widget.library);
    widget.library.addListener(_onLibraryChanged);
    XboxGamepadService.instance.detailMenus.add(_menuHandler);
    XboxGamepadService.instance.detailPageSteps.add(_stepHandler);
    if (widget.initialQuery.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startSearch();
      });
    }
  }

  @override
  void didUpdateWidget(covariant EmbeddedGlobalSearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      oldWidget.library.removeListener(_onLibraryChanged);
      widget.library.addListener(_onLibraryChanged);
      _libraryKeys = _readLibraryKeys(widget.library);
    }
  }

  @override
  void dispose() {
    _searchGen++;
    XboxGamepadService.instance.detailMenus.remove(_menuHandler);
    XboxGamepadService.instance.detailPageSteps.remove(_stepHandler);
    widget.library.removeListener(_onLibraryChanged);
    _consoleTint.dispose();
    _queryController.dispose();
    super.dispose();
  }

  void _setResultFilter(String filter) {
    if (_filter == filter) return;
    setState(() => _filter = filter);
  }

  void _clearQuery() {
    setState(_queryController.clear);
  }

  void _refreshQueryUi() {
    if (mounted) setState(() {});
  }

  void _enterSelectMode() {
    if (!_selectMode) setState(() => _selectMode = true);
  }

  void _batchRemoveSelected() {
    if (_batchAdding || _selectedBooks.isEmpty) return;
    for (final b in _selectedBooks.values.toList()) {
      _removeFavorite(widget.library, b);
    }
    _exitSelection();
  }

  void _onLibraryChanged() {
    if (!mounted) return;
    setState(() => _libraryKeys = _readLibraryKeys(widget.library));
  }

  void _stopSearch() {
    _searchGen++;
    if (mounted) {
      setState(() => _searching = false);
    }
  }

  Future<void> _startSearch() async {
    final term = _queryController.text.trim();
    if (term.isEmpty) return;
    final token = ++_searchGen;
    final targetIds = _resolveVisibleSearchTargets(widget.library);
    setState(() {
      _activeQuery = term;
      _searching = true;
      _searched = true;
      _error = null;
      _groups = const <_SearchGroup>[];
      _completedCount = 0;
      _totalCount = targetIds.length;
      _selectMode = false;
      _selectedBooks.clear();
    });

    if (targetIds.isEmpty) {
      setState(() => _searching = false);
      return;
    }

    try {
      await for (final entry in widget.library.globalSearchStream(
        term,
        sourceIds: targetIds,
        isCancelled: () => !mounted || token != _searchGen,
      )) {
        if (!mounted || token != _searchGen) return;
        final sourceId = (entry.source['id'] as String?) ?? '';
        final items = entry.items
            .map((row) => _withSourceId(sourceId, row))
            .toList(growable: false);
        setState(() {
          _completedCount++;
          _groups = <_SearchGroup>[
            ..._groups,
            (
              source: entry.source,
              items: items,
              error: entry.error == null ? null : _cleanError(entry.error!),
            ),
          ];
        });
      }
    } catch (e) {
      if (!mounted || token != _searchGen) return;
      setState(() => _error = _cleanError(e));
    } finally {
      if (mounted && token == _searchGen) {
        setState(() => _searching = false);
      }
    }
  }

  void _exitSelection() {
    setState(() {
      _selectMode = false;
      _selectedBooks.clear();
    });
  }

  void _toggleSelection(JsonMap book) {
    final key = _bookIdentityKey(book);
    setState(() {
      if (_selectedBooks.containsKey(key)) {
        _selectedBooks.remove(key);
        if (_selectedBooks.isEmpty) _selectMode = false;
      } else {
        _selectMode = true;
        _selectedBooks[key] = book;
      }
    });
  }

  void _selectAllDisplayed(List<_SearchGroup> displayed) {
    final all = <String, JsonMap>{
      for (final group in displayed)
        for (final item in group.items) _bookIdentityKey(item): item,
    };
    if (all.isEmpty) return;
    final allSelected = all.keys.every((k) => _selectedBooks.containsKey(k));
    setState(() {
      if (allSelected) {
        for (final k in all.keys) {
          _selectedBooks.remove(k);
        }
        if (_selectedBooks.isEmpty) _selectMode = false;
      } else {
        _selectMode = true;
        _selectedBooks.addAll(all);
      }
    });
  }

  Future<void> _batchAddSelected() async {
    if (_batchAdding || _selectedBooks.isEmpty) return;
    final targets = _selectedBooks.values.toList(growable: false);
    setState(() => _batchAdding = true);
    var added = 0;
    var failed = 0;
    for (final book in targets) {
      try {
        await _addFavorite(widget.library, book);
        added++;
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    setState(() {
      _batchAdding = false;
      _libraryKeys = _readLibraryKeys(widget.library);
      _selectMode = false;
      _selectedBooks.clear();
    });
    final message =
        failed == 0 ? '已将 $added 部作品加入书架' : '已加入 $added 部，失败 $failed 部';
    _emitNotice(context, widget.onNotice, message);
  }

  Future<void> _openBook(JsonMap book) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final id = await widget.library.add(book, favorite: false);
      if (!mounted) return;
      await widget.onOpenBook(id);
    } catch (e) {
      if (!mounted) return;
      _emitNotice(context, widget.onNotice, _cleanError(e));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _addSingle(JsonMap book) async {
    try {
      final id = await _addFavorite(widget.library, book);
      if (!mounted) return;
      setState(() => _libraryKeys = _readLibraryKeys(widget.library));
      _emitNotice(context, widget.onNotice, '已加入书架');
      await widget.onAdded?.call(id);
    } catch (e) {
      if (!mounted) return;
      _emitNotice(context, widget.onNotice, _cleanError(e));
    }
  }

  Future<void> _showCardMenu(Offset globalPosition, JsonMap book) async {
    final key = _bookIdentityKey(book);
    final isSelected = _selectedBooks.containsKey(key);
    final action = await showClassicContextMenu(
      context,
      globalPosition,
      <SuwayomiMenuItem<String>>[
        const SuwayomiMenuItem<String>(
          value: 'open',
          label: '打开详情',
          icon: Icons.open_in_new_rounded,
        ),
        SuwayomiMenuItem<String>(
          value:
              _libraryKeys.contains(_bookIdentityKey(book)) ? 'remove' : 'add',
          label:
              _libraryKeys.contains(_bookIdentityKey(book)) ? '移出书架' : '加入书架',
          icon: Icons.bookmark_add_outlined,
        ),
        SuwayomiMenuItem<String>(
          value: 'select',
          label: isSelected ? '取消选择' : '多选',
          icon: isSelected
              ? Icons.deselect_rounded
              : Icons.check_circle_outline_rounded,
        ),
        const SuwayomiMenuItem<String>(
          value: 'browser',
          label: '在浏览器打开',
          icon: Icons.open_in_browser,
        ),
        const SuwayomiMenuItem<String>(
          value: 'copy',
          label: '复制标题',
          icon: Icons.copy_rounded,
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'open':
        await _openBook(book);
      case 'browser':
        await openClassicBookWebsite(context, widget.library, book);
      case 'remove':
        _removeFavorite(widget.library, book);
      case 'add':
        await _addSingle(book);
      case 'select':
        _toggleSelection(book);
      case 'copy':
        await copyMangaTitle(context, (book['title'] as String?) ?? '');
    }
  }

  List<_SearchGroup> _filteredGroups() {
    final pinned = widget.library.pinnedSources;
    final groups = SuwayomiService.instance.browseHideInLibrarySources
        ? _groups
            .map((g) => (
                  source: g.source,
                  error: g.error,
                  items: g.items
                      .where((b) => !_libraryKeys.contains(_bookIdentityKey(b)))
                      .toList()
                ))
            .toList()
        : _groups;
    return switch (_filter) {
      '已置顶' => groups
          .where((g) => pinned.contains(g.source['id']))
          .toList(growable: false),
      '仅有结果' => groups.where((g) => g.items.isNotEmpty).toList(growable: false),
      _ => groups,
    };
  }

  Future<void> _openSourceConfig() async {
    final handler = widget.onConfigureSources;
    if (handler == null) return;
    await handler();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: XboxGamepadService.instance.console,
      builder: (context, isConsole, _) {
        if (isConsole) return _buildConsoleGlobalSearch(context);
        return _buildClassicGlobalSearch(context);
      },
    );
  }

  Widget _buildClassicGlobalSearch(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pinned = widget.library.pinnedSources;
    final displayed = _filteredGroups();
    final totalHits = displayed.fold<int>(0, (sum, g) => sum + g.items.length);
    final hasAnySources = widget.library.sources.isNotEmpty;

    return Scaffold(
      appBar: _selectMode
          ? AppBar(
              backgroundColor: cs.surfaceContainerHigh,
              leading: IconButton(
                tooltip: '退出多选',
                onPressed: _batchAdding ? null : _exitSelection,
                icon: const Icon(Icons.close_rounded),
              ),
              title: Text('已选 ${_selectedBooks.length} 项'),
              actions: [
                IconButton(
                  tooltip: '全选 / 取消全选',
                  onPressed: _batchAdding
                      ? null
                      : () => _selectAllDisplayed(displayed),
                  icon: const Icon(Icons.select_all_rounded),
                ),
                IconButton(
                    tooltip: '批量移出书架',
                    onPressed: _batchAdding || _selectedBooks.isEmpty
                        ? null
                        : () {
                            for (final b in _selectedBooks.values.toList()) {
                              _removeFavorite(widget.library, b);
                            }
                            _exitSelection();
                          },
                    icon: const Icon(Icons.bookmark_remove_outlined)),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilledButton.icon(
                    onPressed: _batchAdding || _selectedBooks.isEmpty
                        ? null
                        : _batchAddSelected,
                    icon: _batchAdding
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.bookmark_add_outlined, size: 18),
                    label: const Text('加入书架'),
                  ),
                ),
              ],
            )
          : AppBar(
              title: const Text('全局搜索'),
            ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: classicCardSurface(context),
              border: Border(
                bottom: BorderSide(color: classicSubtleBorder(context)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _queryController,
                        autofocus: widget.initialQuery.trim().isEmpty,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _startSearch(),
                        decoration: InputDecoration(
                          isDense: true,
                          prefixIcon: const Icon(Icons.travel_explore_rounded,
                              size: 20),
                          hintText: '输入关键词搜索所有可见图源',
                          suffixIcon: _queryController.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清空',
                                  onPressed: () {
                                    setState(_queryController.clear);
                                  },
                                  icon:
                                      const Icon(Icons.clear_rounded, size: 18),
                                ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (_searching)
                      OutlinedButton.icon(
                        onPressed: _stopSearch,
                        icon: const Icon(Icons.stop_rounded, size: 18),
                        label: const Text('停止搜索'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: hasAnySources ? _startSearch : null,
                        icon: const Icon(Icons.search_rounded, size: 18),
                        label: const Text('搜索'),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final label in const ['全部可见', '已置顶', '仅有结果'])
                      ChoiceChip(
                        label: Text(label),
                        selected: _filter == label,
                        onSelected: (selected) {
                          if (!selected) return;
                          setState(() => _filter = label);
                        },
                      ),
                    if (widget.onConfigureSources != null)
                      OutlinedButton.icon(
                        onPressed: _openSourceConfig,
                        icon: const Icon(Icons.sort_rounded, size: 17),
                        label: const Text('来源顺序 / 筛选'),
                      ),
                  ],
                ),
                if (_searched) ...[
                  const SizedBox(height: 8),
                  Text(
                    _searching
                        ? '正在检索 $_completedCount / $_totalCount · 已命中 $totalHits 条'
                        : '已完成 $_completedCount / $_totalCount · 共命中 $totalHits 条',
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_searching || _opening || _batchAdding)
            const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _buildBody(context, displayed, pinned, hasAnySources),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    List<_SearchGroup> displayed,
    Set<String> pinned,
    bool hasAnySources,
  ) {
    if (!hasAnySources) {
      return classicEmptyState(
        context,
        icon: Icons.extension_off_outlined,
        title: '还没有可用图源',
        subtitle: '请先安装图源插件后再使用全局搜索。',
      );
    }
    if (!_searched) {
      return classicEmptyState(
        context,
        icon: Icons.travel_explore_rounded,
        title: '搜索全部可见图源',
        subtitle: '输入作品名称后点击搜索，结果将按图源实时流式返回。长按或右键卡片可多选批量加入书架。',
      );
    }
    if (_error != null && _groups.isEmpty) {
      return classicEmptyState(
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
      return classicEmptyState(
        context,
        icon: Icons.search_off_rounded,
        title: filteredOut ? '当前筛选下无结果' : '未找到匹配作品',
        subtitle:
            filteredOut ? '切换筛选条件或点击「来源顺序 / 筛选」调整可见图源。' : '可以尝试更换关键词或检查图源状态。',
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      itemCount: displayed.length,
      separatorBuilder: (_, __) => const SizedBox(height: 16),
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
          onCardLongPress: _toggleSelection,
          onCardSecondaryTapUp: (details, book) =>
              _showCardMenu(details.globalPosition, book),
        );
      },
    );
  }
}

/// Pushed migration search page excluding the current source and hidden sources.
class EmbeddedMigrateMangaPage extends StatefulWidget {
  const EmbeddedMigrateMangaPage({
    super.key,
    required this.library,
    required this.sourceBook,
    required this.onSelectCandidate,
    this.onNotice,
  });

  final Library library;
  final JsonMap sourceBook;
  final Future<void> Function(JsonMap sourceBook, JsonMap candidate)
      onSelectCandidate;
  final void Function(String message)? onNotice;

  @override
  State<EmbeddedMigrateMangaPage> createState() =>
      _EmbeddedMigrateMangaPageState();
}

class _EmbeddedMigrateMangaPageState extends State<EmbeddedMigrateMangaPage> {
  late final TextEditingController _queryController;
  final PadCoverTint _consoleTint = PadCoverTint();
  late final bool Function() _menuHandler = _showConsoleMenu;
  List<_SearchGroup> _groups = const <_SearchGroup>[];
  Set<String> _libraryKeys = const <String>{};
  bool _searching = false;
  bool _searched = false;
  bool _selecting = false;
  String? _error;
  int _completedCount = 0;
  int _totalCount = 0;
  int _searchGen = 0;

  String get _sourceId => (widget.sourceBook['source'] as String?) ?? '';

  @override
  void initState() {
    super.initState();
    final title = (widget.sourceBook['title'] as String?) ?? '';
    _queryController = TextEditingController(text: title);
    _libraryKeys = _readLibraryKeys(widget.library);
    widget.library.addListener(_onLibraryChanged);
    XboxGamepadService.instance.detailMenus.add(_menuHandler);
    if (title.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startSearch();
      });
    }
  }

  @override
  void didUpdateWidget(covariant EmbeddedMigrateMangaPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) {
      oldWidget.library.removeListener(_onLibraryChanged);
      widget.library.addListener(_onLibraryChanged);
      _libraryKeys = _readLibraryKeys(widget.library);
    }
    if (oldWidget.sourceBook['id'] != widget.sourceBook['id'] ||
        oldWidget.sourceBook['source'] != widget.sourceBook['source']) {
      final title = (widget.sourceBook['title'] as String?) ?? '';
      _queryController.text = title;
      if (title.trim().isNotEmpty) {
        _startSearch();
      }
    }
  }

  @override
  void dispose() {
    _searchGen++;
    XboxGamepadService.instance.detailMenus.remove(_menuHandler);
    widget.library.removeListener(_onLibraryChanged);
    _consoleTint.dispose();
    _queryController.dispose();
    super.dispose();
  }

  void _clearQuery() {
    setState(_queryController.clear);
  }

  void _refreshQueryUi() {
    if (mounted) setState(() {});
  }

  void _onLibraryChanged() {
    if (!mounted) return;
    setState(() => _libraryKeys = _readLibraryKeys(widget.library));
  }

  void _stopSearch() {
    _searchGen++;
    if (mounted) {
      setState(() => _searching = false);
    }
  }

  Future<void> _startSearch() async {
    final term = _queryController.text.trim();
    if (term.isEmpty) return;
    final token = ++_searchGen;
    final hidden = widget.library.hiddenSources;
    final targetIds = _resolveMigrateTargets(widget.library, _sourceId)
        .where((id) => id != _sourceId && !hidden.contains(id))
        .toList(growable: false);

    setState(() {
      _searching = true;
      _searched = true;
      _error = null;
      _groups = const <_SearchGroup>[];
      _completedCount = 0;
      _totalCount = targetIds.length;
    });

    if (targetIds.isEmpty) {
      setState(() => _searching = false);
      return;
    }

    try {
      await for (final entry in widget.library.globalSearchStream(
        term,
        sourceIds: targetIds,
        includeHidden: false,
        isCancelled: () => !mounted || token != _searchGen,
      )) {
        if (!mounted || token != _searchGen) return;
        final sourceId = (entry.source['id'] as String?) ?? '';
        if (sourceId == _sourceId || hidden.contains(sourceId)) continue;
        final items = entry.items
            .map((row) => _withSourceId(sourceId, row))
            .toList(growable: false);
        setState(() {
          _completedCount++;
          _groups = <_SearchGroup>[
            ..._groups,
            (
              source: entry.source,
              items: items,
              error: entry.error == null ? null : _cleanError(entry.error!),
            ),
          ];
        });
      }
    } catch (e) {
      if (!mounted || token != _searchGen) return;
      setState(() => _error = _cleanError(e));
    } finally {
      if (mounted && token == _searchGen) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _selectCandidate(JsonMap candidate) async {
    if (_selecting) return;
    setState(() => _selecting = true);
    try {
      await widget.onSelectCandidate(widget.sourceBook, candidate);
    } catch (e) {
      if (!mounted) return;
      _emitNotice(context, widget.onNotice, _cleanError(e));
    } finally {
      if (mounted) setState(() => _selecting = false);
    }
  }

  Future<void> _showCardMenu(Offset globalPosition, JsonMap candidate) async {
    final action = await showClassicContextMenu(
      context,
      globalPosition,
      const <SuwayomiMenuItem<String>>[
        SuwayomiMenuItem<String>(
          value: 'select',
          label: '迁移到此作品',
          icon: Icons.swap_horiz_rounded,
        ),
        SuwayomiMenuItem<String>(
          value: 'copy',
          label: '复制标题',
          icon: Icons.copy_rounded,
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'select':
        await _selectCandidate(candidate);
      case 'copy':
        await copyMangaTitle(context, (candidate['title'] as String?) ?? '');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: XboxGamepadService.instance.console,
      builder: (context, isConsole, _) {
        if (isConsole) return _buildConsoleMigrate(context);
        return _buildClassicMigrate(context);
      },
    );
  }

  Widget _buildClassicMigrate(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final title = (widget.sourceBook['title'] as String?) ?? '';
    final pinned = widget.library.pinnedSources;
    final hasTargets =
        _resolveMigrateTargets(widget.library, _sourceId).isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '迁移「$title」',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: classicCardSurface(context),
              border: Border(
                bottom: BorderSide(color: classicSubtleBorder(context)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _queryController,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _startSearch(),
                        decoration: InputDecoration(
                          isDense: true,
                          prefixIcon:
                              const Icon(Icons.swap_horiz_rounded, size: 20),
                          hintText: '搜索目标图源中的对应作品',
                          suffixIcon: _queryController.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清空',
                                  onPressed: () {
                                    setState(_queryController.clear);
                                  },
                                  icon:
                                      const Icon(Icons.clear_rounded, size: 18),
                                ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (_searching)
                      OutlinedButton.icon(
                        onPressed: _stopSearch,
                        icon: const Icon(Icons.stop_rounded, size: 18),
                        label: const Text('停止'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: hasTargets ? _startSearch : null,
                        icon: const Icon(Icons.search_rounded, size: 18),
                        label: const Text('搜索'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _searched
                      ? '已完成 $_completedCount / $_totalCount'
                      : '将排除当前来源与已隐藏图源',
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (_searching || _selecting)
            const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _buildBody(context, pinned, hasTargets),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    Set<String> pinned,
    bool hasTargets,
  ) {
    if (!hasTargets) {
      return classicEmptyState(
        context,
        icon: Icons.extension_off_outlined,
        title: '没有可迁移的目标图源',
        subtitle: '当前来源与已隐藏图源已排除，请先安装或取消隐藏其他图源。',
      );
    }
    if (!_searched) {
      return classicEmptyState(
        context,
        icon: Icons.swap_horiz_rounded,
        title: '搜索迁移目标',
        subtitle: '输入关键词搜索其他可见图源，点击候选卡片即可选择迁移目标。',
      );
    }
    if (_error != null && _groups.isEmpty) {
      return classicEmptyState(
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
      return classicEmptyState(
        context,
        icon: Icons.search_off_rounded,
        title: '未找到迁移候选',
        subtitle: '请尝试简化或更换关键词后重新搜索。',
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      itemCount: _groups.length,
      separatorBuilder: (_, __) => const SizedBox(height: 16),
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
          onCardTap: _selecting ? (_) {} : _selectCandidate,
          onCardLongPress: (book) =>
              _showCardMenu(const Offset(120, 120), book),
          onCardSecondaryTapUp: (details, book) =>
              _showCardMenu(details.globalPosition, book),
        );
      },
    );
  }
}

class _SourceCarouselSection extends StatelessWidget {
  const _SourceCarouselSection({
    required this.library,
    required this.sourceId,
    required this.sourceName,
    required this.isPinned,
    required this.items,
    this.error,
    required this.libraryKeys,
    this.selectedKeys = const <String>{},
    this.selectMode = false,
    this.consoleMode = false,
    this.coverTint,
    this.preferFirstCard = false,
    this.actionLabel,
    this.onHeaderAction,
    required this.onCardTap,
    this.onCardLongPress,
    this.onCardSecondaryTapUp,
    this.onCardQuickPreview,
  });

  final Library library;
  final String sourceId;
  final String sourceName;
  final bool isPinned;
  final List<JsonMap> items;
  final String? error;
  final Set<String> libraryKeys;
  final Set<String> selectedKeys;
  final bool selectMode;
  final bool consoleMode;
  final PadCoverTint? coverTint;
  final bool preferFirstCard;
  final String? actionLabel;
  final VoidCallback? onHeaderAction;
  final void Function(JsonMap book) onCardTap;
  final void Function(JsonMap book)? onCardLongPress;
  final void Function(TapUpDetails details, JsonMap book)? onCardSecondaryTapUp;
  final void Function(JsonMap book)? onCardQuickPreview;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasError = error != null && error!.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      sourceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: consoleMode ? 16 : null,
                          ),
                    ),
                  ),
                  if (isPinned) ...[
                    const SizedBox(width: 6),
                    classicMetaPill(
                      context,
                      '置顶',
                      bg: cs.primaryContainer,
                      fg: cs.onPrimaryContainer,
                      icon: Icons.push_pin_rounded,
                    ),
                  ],
                  const SizedBox(width: 6),
                  if (hasError)
                    classicMetaPill(
                      context,
                      '失败',
                      bg: cs.errorContainer,
                      fg: cs.onErrorContainer,
                      icon: Icons.error_outline_rounded,
                    )
                  else
                    classicMetaPill(context, '${items.length} 条'),
                ],
              ),
            ),
            if (actionLabel != null && onHeaderAction != null)
              consoleMode
                  ? PadTile(
                      onTap: onHeaderAction!,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: cs.outlineVariant.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              actionLabel!,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: cs.primary,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(Icons.chevron_right_rounded,
                                size: 18, color: cs.primary),
                          ],
                        ),
                      ),
                    )
                  : TextButton.icon(
                      onPressed: onHeaderAction,
                      icon: const Icon(Icons.chevron_right_rounded, size: 18),
                      iconAlignment: IconAlignment.end,
                      label: Text(actionLabel!),
                    ),
          ],
        ),
        if (hasError) ...[
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: cs.errorContainer.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: cs.error.withValues(alpha: 0.25),
                width: 0.7,
              ),
            ),
            child: Text(
              error!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: cs.onErrorContainer),
            ),
          ),
        ] else if (items.isEmpty) ...[
          const SizedBox(height: 4),
          Text(
            '无匹配结果',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ] else ...[
          const SizedBox(height: 8),
          SizedBox(
            height: consoleMode ? 224 : 205,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              separatorBuilder: (_, __) =>
                  SizedBox(width: consoleMode ? 12 : 10),
              itemBuilder: (context, index) {
                final book = items[index];
                final key = _bookIdentityKey(book);
                if (consoleMode) {
                  return SizedBox(
                    width: 146,
                    child: PadTile(
                      key: ValueKey('console-carousel-$sourceId-$key-$index'),
                      preferred: preferFirstCard && index == 0,
                      coverTint: coverTint,
                      onTap: () => onCardTap(book),
                      onHold: onCardLongPress == null
                          ? null
                          : () => onCardLongPress!(book),
                      onQuickPreview: onCardQuickPreview == null
                          ? null
                          : () => onCardQuickPreview!(book),
                      child: ClassicMangaCard(
                        library: library,
                        book: book,
                        compact: true,
                        inLibrary: libraryKeys.contains(key),
                        isLocal: book['source'] == 'local',
                        selected: selectedKeys.contains(key),
                        selectMode: selectMode,
                      ),
                    ),
                  );
                }
                return SizedBox(
                  width: 132,
                  child: ClassicMangaCard(
                    key: ValueKey('carousel-$sourceId-$key-$index'),
                    library: library,
                    book: book,
                    compact: true,
                    inLibrary: libraryKeys.contains(key),
                    isLocal: book['source'] == 'local',
                    selected: selectedKeys.contains(key),
                    selectMode: selectMode,
                    onTap: () => onCardTap(book),
                    onLongPress: onCardLongPress == null
                        ? null
                        : () => onCardLongPress!(book),
                    onSecondaryTapUp: onCardSecondaryTapUp == null
                        ? null
                        : (details) => onCardSecondaryTapUp!(details, book),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}
