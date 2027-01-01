part of 'bookshelf.dart';

const double _kConsoleMaxContentWidth = 2040.0;

double _consoleEdgeFor(double width) => width > 900 ? 42.0 : 20.0;

double _consolePadFor(double width) {
  final edge = _consoleEdgeFor(width);
  final centered = (width - _kConsoleMaxContentWidth) / 2;
  return centered > edge ? centered : edge;
}

double _consoleGridExtentFor(double width) {
  if (width >= 2400) return 280.0;
  if (width >= 1800) return 250.0;
  return 222.0;
}

Widget _consoleHeaderTitle(BuildContext context, String text) {
  final c = Theme.of(context).colorScheme;
  return Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      fontSize: 22,
      color: c.onSurface,
      fontWeight: FontWeight.w700,
    ),
  );
}

Widget _consoleBadgePill(
  String text,
  Color bg,
  Color fg, {
  IconData? icon,
  Color? borderColor,
}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      border: borderColor == null
          ? null
          : Border.all(color: borderColor, width: 0.75),
      boxShadow: const [
        BoxShadow(
          color: Color(0x44000000),
          blurRadius: 4,
          offset: Offset(0, 1),
        ),
      ],
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 12.5, color: fg),
          const SizedBox(width: 4),
        ],
        Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: fg,
            fontSize: 11.5,
            height: 1.15,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

Widget _consoleSourceBadge(
  BuildContext context, {
  required String label,
  String? iconPath,
  String? iconUrl,
}) {
  const darkPill = Color(0xcc0b1220);
  final border = Colors.white.withValues(alpha: 0.22);
  Widget fallback() => ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 100),
        child: _consoleBadgePill(
          label,
          darkPill,
          Colors.white,
          borderColor: border,
        ),
      );
  Widget frame(Widget child) => Container(
        width: 24,
        height: 24,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: darkPill,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: border, width: 0.75),
          boxShadow: const [
            BoxShadow(
              color: Color(0x44000000),
              blurRadius: 4,
              offset: Offset(0, 1),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: child,
        ),
      );

  final path = (iconPath ?? '').trim();
  final url = (iconUrl ?? '').trim();
  final isHttp = url.startsWith('http://') || url.startsWith('https://');

  Widget netIcon() => Image.network(
        url,
        width: 20,
        height: 20,
        cacheWidth: 64,
        cacheHeight: 64,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        frameBuilder: (_, child, __, ___) => frame(child),
        errorBuilder: (_, __, ___) => fallback(),
      );

  if (path.isNotEmpty) {
    return Image.file(
      File(path),
      width: 20,
      height: 20,
      cacheWidth: 64,
      cacheHeight: 64,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      frameBuilder: (_, child, __, ___) => frame(child),
      errorBuilder: (_, __, ___) => isHttp ? netIcon() : fallback(),
    );
  }
  if (isHttp) return netIcon();
  return fallback();
}

Widget _consoleCompactHeader(
  BuildContext context,
  double pad, {
  required String title,
  List<Widget> actions = const [],
  double bottom = 10,
}) {
  return LayoutBuilder(
    builder: (ctx, bounds) {
      final narrow = bounds.maxWidth < 680;
      if (narrow || actions.isEmpty) {
        return Padding(
          padding: EdgeInsets.fromLTRB(pad, 16, pad, bottom),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _consoleHeaderTitle(ctx, title),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < actions.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        actions[i],
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      }
      return Padding(
        padding: EdgeInsets.fromLTRB(pad, 16, pad, bottom),
        child: Row(
          children: [
            Expanded(child: _consoleHeaderTitle(ctx, title)),
            const SizedBox(width: 12),
            for (var i = 0; i < actions.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              actions[i],
            ],
          ],
        ),
      );
    },
  );
}

Widget _consolePillStrip(
  double pad,
  List<Widget> children, {
  PageStorageKey<String>? storageKey,
  double bottom = 12,
}) {
  return Padding(
    padding: EdgeInsets.only(bottom: bottom),
    child: SizedBox(
      height: 48,
      child: ListView.separated(
        key: storageKey,
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: pad),
        itemCount: children.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) => Center(child: children[i]),
      ),
    ),
  );
}

Future<bool> _showConsoleStagedFilterDialog({
  required BuildContext context,
  required String title,
  String? subtitle,
  required List<Widget> Function(
    BuildContext dialogContext,
    StateSetter setDialogState,
  ) buildRows,
  required void Function(StateSetter setDialogState) onReset,
}) async {
  final result = await showAppMotionDialog<bool>(
    context: context,
    barrierDismissible: true,
    beginScale: 0.945,
    builder: (ctx) {
      final c = Theme.of(ctx).colorScheme;
      return StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          final rows = buildRows(dialogCtx, setDialogState);
          return Dialog(
            backgroundColor: Colors.transparent,
            elevation: 0,
            insetPadding: const EdgeInsets.all(20),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: 540,
                maxHeight: 620,
              ),
              child: Material(
                color: c.surface,
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: c.outlineVariant),
                  borderRadius: BorderRadius.circular(24),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.filter_list_rounded,
                            color: c.primary,
                            size: 26,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: c.onSurface,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (subtitle != null &&
                                    subtitle.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: c.onSurfaceVariant,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Flexible(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(6),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: rows,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: PadTile(
                                borderRadius: 12,
                                onTap: () => onReset(setDialogState),
                                child: Container(
                                  height: 48,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: c.surfaceContainerHigh,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    '重置',
                                    style: TextStyle(
                                      color: c.onSurface,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: PadTile(
                                borderRadius: 12,
                                onTap: () => Navigator.of(dialogCtx).pop(false),
                                child: Container(
                                  height: 48,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: c.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    '取消',
                                    style: TextStyle(
                                      color: c.onSurface,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: PadTile(
                                preferred: true,
                                borderRadius: 12,
                                onTap: () => Navigator.of(dialogCtx).pop(true),
                                child: Container(
                                  height: 48,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: c.primary,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    '确定',
                                    style: TextStyle(
                                      color: c.onPrimary,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );
  return result == true;
}

extension _ConsoleLibrary on _Shelf {
  void _setConsoleState(VoidCallback fn) {
    fn();
    refreshView();
  }

  void _openConsoleQuickPreview(JsonMap book, {VoidCallback? onRead}) {
    unawaited(
      showConsoleQuickPreview(
        context: context,
        lib: lib,
        book: book,
        onRead: onRead,
        onDetail: () => detail(book),
      ),
    );
  }

  void _consoleNotice(Object text) {
    if (!mounted) return;
    if (Scaffold.maybeOf(context) != null) {
      notice(text);
    } else {
      XboxGamepadService.instance.showNotice(text.toString());
    }
  }

  Future<void> _consoleSearchPrompt({
    required String title,
    required TextEditingController controller,
    VoidCallback? onUpdated,
  }) async {
    final text = await showPadTextInputDialog(
      context: context,
      title: title,
      initialValue: controller.text,
      hintText: '输入关键词，留空可清除',
      confirmLabel: '应用',
    );
    if (!mounted || text == null) return;
    _setConsoleState(() {
      controller.text = text.trim();
      onUpdated?.call();
    });
  }

  Future<void> _consolePickSort() async {
    final options = <({String value, String label, String? subtitle})>[
      for (final choice in _shelfSortChoices)
        (
          value: choice,
          label: choice,
          subtitle: choice == order
              ? '当前：${sortAscending ? '升序' : '降序'}'
              : null,
        ),
    ];
    final picked = await showPadChoiceDialog<String>(
      context: context,
      title: '书架排序',
      options: options,
      current: order,
    );
    if (!mounted || picked == null) return;
    _setConsoleState(() {
      if (picked == order) {
        sortAscending = !sortAscending;
      } else {
        order = picked;
      }
      if (prefs.libraryPerCategorySort &&
          category != null &&
          category!.isNotEmpty) {
        lib.setCategorySort(category!, order, sortAscending);
      }
    });
  }

  void _consoleRunMenu(List<PadMenuItem> items, {String? active}) {
    if (items.isEmpty) return;
    unawaited(() async {
      final picked = await showPadMenu(
        context,
        items,
        active: active ?? items.first.label,
      );
      if (mounted &&
          picked != null &&
          XboxGamepadService.instance.console.value &&
          !(prefs.appLockEnabled && !prefs.appUnlocked)) {
        picked.run();
      }
    }());
  }

  void _consoleOpenLibraryMenu() {
    final hasQuery = query.text.trim().isNotEmpty;
    final hasFilter = _hasActiveLibraryFilters;
    final items = <PadMenuItem>[
      (
        label: '排序方式：$order',
        icon: Icons.sort_rounded,
        run: () => unawaited(_consolePickSort()),
      ),
      (
        label: sortAscending ? '切换升/降序（当前升序）' : '切换升/降序（当前降序）',
        icon: sortAscending
            ? Icons.arrow_upward_rounded
            : Icons.arrow_downward_rounded,
        run: () => _setConsoleState(() {
          sortAscending = !sortAscending;
          if (prefs.libraryPerCategorySort &&
              category != null &&
              category!.isNotEmpty) {
            lib.setCategorySort(category!, order, sortAscending);
          }
        }),
      ),
      (
        label: hasFilter ? '高级筛选（已启用）' : '高级筛选',
        icon: Icons.filter_list_rounded,
        run: () => unawaited(libraryFilters()),
      ),
      if (_updatingLibrary)
        (
          label: '停止更新 ($_updateDone/$_updateTotal)',
          icon: Icons.stop_rounded,
          run: () {
            if (!_cancelLibraryUpdate) {
              _setConsoleState(() => _cancelLibraryUpdate = true);
            }
          },
        )
      else
        (
          label: '立即更新书架',
          icon: Icons.refresh_rounded,
          run: () => unawaited(_runLibraryUpdate()),
        ),
      (
        label: lib.downloadedOnly ? '仅限已下载（已开启）' : '仅限已下载（已关闭）',
        icon: lib.downloadedOnly
            ? Icons.check_box_rounded
            : Icons.check_box_outline_blank_rounded,
        run: () => lib.setDownloadedOnly(!lib.downloadedOnly),
      ),
      if (hasQuery)
        (
          label: '清除搜索',
          icon: Icons.close_rounded,
          run: () => _setConsoleState(() => query.clear()),
        ),
      if (hasFilter)
        (
          label: '清除全部筛选',
          icon: Icons.filter_alt_off_rounded,
          run: _consoleClearShelfFilters,
        ),
    ];
    _consoleRunMenu(items);
  }

  void _consoleClearShelfFilters() {
    _setConsoleState(() {
      query.clear();
      origin = null;
      flags.clear();
      includeCategories.clear();
      excludeCategories.clear();
      groupBy = 'none';
    });
  }

  Widget _consoleEmptyCard({
    Key? tileKey,
    required IconData icon,
    String? eyebrow,
    required String title,
    required String subtitle,
    String? ctaLabel,
    required VoidCallback onTap,
    bool preferred = true,
  }) {
    final c = Theme.of(context).colorScheme;
    final isDarkCard = Theme.of(context).brightness == Brightness.dark;
    return PadTile(
      key: tileKey,
      preferred: preferred,
      borderRadius: 18,
      focusScale: 1.016,
      focusElevation: true,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 170),
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(c.surfaceContainerHigh, c.primaryContainer, 0.18)!,
              c.surfaceContainerHigh,
            ],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: Colors.white.withValues(alpha: isDarkCard ? 0.10 : 0.45),
            width: 0.9,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDarkCard ? 0.28 : 0.08),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 64,
              color: c.primary.withValues(alpha: .72),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (eyebrow != null) ...[
                    Text(
                      eyebrow,
                      style: TextStyle(
                        color: c.primary,
                        fontSize: 15,
                        letterSpacing: 3,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Text(
                    title,
                    style: TextStyle(
                      color: c.onSurface,
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: c.onSurfaceVariant,
                      fontSize: 15,
                    ),
                  ),
                  if (ctaLabel != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: c.primary,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        ctaLabel,
                        style: TextStyle(
                          color: c.onPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _consoleBookCard(
    JsonMap book,
    _ShelfRenderSnapshot snap, {
    required bool preferred,
  }) {
    final c = Theme.of(context).colorScheme;
    final bookId = book['id'] as int;
    final src = (book['source'] as String?) ?? '';
    final counts =
        snap.countsByBook[bookId] ?? (total: 0, unread: 0, downloaded: 0);
    final totalChapters = counts.total;
    final unreadCount = counts.unread;
    final downloadedCount = counts.downloaded;
    final finishedCount = (totalChapters - unreadCount).clamp(0, totalChapters);
    final isLocal = src == 'local';
    final lang = snap.langBadge
        ? (snap.sourcesById[src]?['lang']?.toString().trim() ?? '')
        : '';
    final sourceLabel = snap.sourceBadge
        ? _sourceLabelFromMap(book, snap.sourcesById)
        : '';
    final iconInfo = snap.sourceIconsById[src];
    final showUnread = snap.unreadBadge && totalChapters > 0;
    final showDownloaded = snap.downloadedBadge && downloadedCount > 0;
    final showLocal = snap.localBadge && isLocal;
    final showLang = snap.langBadge && lang.isNotEmpty;
    final showSource = snap.sourceBadge && sourceLabel.isNotEmpty;
    final showLeft = showUnread || showDownloaded;
    final showRight = showLocal || showLang || showSource;
    final hasProgress = finishedCount > 0 && finishedCount < totalChapters;
    final labels = snap.categoryTags
        ? (snap.labelsByBook[bookId] ?? const <String>[])
        : const <String>[];
    const dlGreen = Color(0xFF1F6F36);
    const darkPill = Color(0xcc0b1220);
    final border = Colors.white.withValues(alpha: 0.16);

    final isDarkCard = Theme.of(context).brightness == Brightness.dark;
    return PadTile(
      key: ValueKey(book['id']),
      preferred: preferred,
      borderRadius: 14,
      focusScale: 1.024,
      focusElevation: true,
      coverTint: InputControlConfig.instance.coverTint ? _coverTint : null,
      onTap: () => _quickRead(book, lib.chapters(bookId)),
      onHold: () => detail(book),
      onQuickPreview: () => _openConsoleQuickPreview(
        book,
        onRead: () => _quickRead(book, lib.chapters(bookId)),
      ),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDarkCard ? 0.34 : 0.12),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: Colors.white.withValues(alpha: isDarkCard ? 0.14 : 0.32),
                width: 0.9,
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
            ColoredBox(color: c.surfaceContainerHigh),
            LayoutBuilder(
              builder: (ctx, cardBounds) {
                final w = cardBounds.maxWidth.isFinite
                    ? cardBounds.maxWidth
                    : 222.0;
                final h = cardBounds.maxHeight.isFinite
                    ? cardBounds.maxHeight
                    : 326.0;
                return classicCoverThumb(
                  ctx,
                  lib,
                  book,
                  width: w,
                  height: h,
                  radius: 0,
                );
              },
            ),
            if (snap.showTitleOverlay)
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Color(0x99050b14),
                      Color(0xec050b14),
                    ],
                    stops: [.44, .74, 1],
                  ),
                ),
              ),
            if (showLeft || showRight)
              Positioned(
                top: 8,
                left: 8,
                right: 8,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (showLeft)
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (showUnread)
                              unreadCount == 0
                                  ? _consoleBadgePill(
                                      '已读完',
                                      darkPill,
                                      Colors.white,
                                      icon: Icons.check_circle_rounded,
                                      borderColor: border,
                                    )
                                  : _consoleBadgePill(
                                      '$unreadCount',
                                      c.primary,
                                      c.onPrimary,
                                    ),
                            if (showUnread && showDownloaded)
                              const SizedBox(width: 4),
                            if (showDownloaded)
                              _consoleBadgePill(
                                '$downloadedCount',
                                dlGreen,
                                Colors.white,
                              ),
                          ],
                        ),
                      ),
                    const Spacer(),
                    if (showRight)
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (showLocal)
                              _consoleBadgePill(
                                '本地',
                                darkPill,
                                Colors.white,
                                borderColor: border,
                              ),
                            if (showLocal && (showLang || showSource))
                              const SizedBox(width: 4),
                            if (showLang)
                              Container(
                                padding: const EdgeInsets.all(2.5),
                                decoration: BoxDecoration(
                                  color: darkPill,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.22),
                                    width: 0.75,
                                  ),
                                ),
                                child: LanguageFlagIcon(
                                  lang: lang,
                                  width: 20,
                                  height: 14,
                                ),
                              ),
                            if (showLang && showSource)
                              const SizedBox(width: 4),
                            if (showSource)
                              Flexible(
                                child: _consoleSourceBadge(
                                  context,
                                  label: sourceLabel,
                                  iconPath: iconInfo?.path,
                                  iconUrl: iconInfo?.url,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            if (snap.showTitleOverlay)
              Align(
                alignment: Alignment.bottomLeft,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    12,
                    12,
                    12,
                    hasProgress ? 14 : 12,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (labels.isNotEmpty) ...[
                        Text(
                          labels.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.8),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 2),
                      ],
                      Text(
                        book['title'].toString(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                          fontSize: 17,
                          shadows: [
                            Shadow(
                              color: Color(0x99000000),
                              blurRadius: 6,
                              offset: Offset(0, 1),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (hasProgress)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LinearProgressIndicator(
                  minHeight: 3.5,
                  value: (finishedCount / totalChapters).clamp(0.0, 1.0),
                  color: c.primary,
                  backgroundColor: Colors.white.withValues(alpha: .22),
                ),
              ),
          ],
        ),
          ),
        ),
      ),
    );
  }

  Widget _consoleBookListRow(
    JsonMap book,
    _ShelfRenderSnapshot snap, {
    required bool preferred,
  }) {
    final c = Theme.of(context).colorScheme;
    final bookId = book['id'] as int;
    final src = (book['source'] as String?) ?? '';
    final counts =
        snap.countsByBook[bookId] ?? (total: 0, unread: 0, downloaded: 0);
    final parts = <String>[
      '${counts.total} 章',
      if (snap.unreadBadge && counts.total > 0)
        counts.unread == 0 ? '已读完' : '${counts.unread} 未读',
      if (snap.downloadedBadge && counts.downloaded > 0)
        '${counts.downloaded} 离线',
      if (snap.sourceBadge) _sourceLabelFromMap(book, snap.sourcesById),
      if (snap.localBadge && src == 'local') '本地',
    ];
    final finished = (counts.total - counts.unread).clamp(0, counts.total);
    final isDarkRow = Theme.of(context).brightness == Brightness.dark;
    return PadTile(
      key: ValueKey(book['id']),
      preferred: preferred,
      borderRadius: 14,
      focusScale: 1.016,
      focusElevation: true,
      coverTint: InputControlConfig.instance.coverTint ? _coverTint : null,
      onTap: () => _quickRead(book, lib.chapters(bookId)),
      onHold: () => detail(book),
      onQuickPreview: () => _openConsoleQuickPreview(
        book,
        onRead: () => _quickRead(book, lib.chapters(bookId)),
      ),
      child: Container(
        height: 98,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.surfaceContainerHigh.withValues(alpha: isDarkRow ? 0.88 : 0.96),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: Colors.white.withValues(alpha: isDarkRow ? 0.08 : 0.45),
            width: 0.8,
          ),
        ),
        child: Row(
          children: [
            classicCoverThumb(
              context,
              lib,
              book,
              width: 68,
              height: 98,
              radius: 0,
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      book['title'].toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.onSurface,
                        fontWeight: FontWeight.w600,
                        fontSize: 17.5,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      parts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.onSurfaceVariant,
                        fontSize: 13.5,
                      ),
                    ),
                    if (finished > 0 && finished < counts.total) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          minHeight: 3,
                          value: (finished / counts.total).clamp(0.0, 1.0),
                          color: c.primary,
                          backgroundColor: c.surfaceContainerHighest,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Icon(
                Icons.play_arrow_rounded,
                color: c.primary,
                size: 26,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _consoleContinueStrip(List<JsonMap> items, double pad) {
    final c = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: pad),
              child: const PadSectionHeader(title: '继续阅读'),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 102,
              child: ListView.separated(
                key: const PageStorageKey('console-continue-strip'),
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: pad),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (ctx, i) {
                  final ch = items[i];
                  final book = _recentBook(ch);
                  final page = ch['page'] as int? ?? 0;
                  final total = ch['total'] as int? ?? 0;
                  final progress = total > 0 ? (page / total).clamp(0.0, 1.0) : 0.0;
                  return PadTile(
                    preferred: false,
                    borderRadius: 16,
                    focusScale: 1.024,
                    focusElevation: true,
                    coverTint: InputControlConfig.instance.coverTint
                        ? _coverTint
                        : null,
                    onTap: () => read(book, ch['id'] as int),
                    onHold: () => _consoleChapterActions(ch),
                    onQuickPreview: () => _openConsoleQuickPreview(
                      book,
                      onRead: () => read(book, ch['id'] as int),
                    ),
                    child: Container(
                      width: 316,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(c.surfaceContainerHigh,
                                c.primaryContainer, isDark ? 0.22 : 0.16)!,
                            c.surfaceContainerHigh
                                .withValues(alpha: isDark ? 0.92 : 0.98),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: Colors.white
                              .withValues(alpha: isDark ? 0.12 : 0.48),
                          width: 0.9,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black
                                .withValues(alpha: isDark ? 0.30 : 0.10),
                            blurRadius: 12,
                            offset: const Offset(0, 5),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          classicCoverThumb(
                            ctx,
                            lib,
                            book,
                            width: 72,
                            height: 102,
                            radius: 0,
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 11,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          book['title']?.toString() ?? '',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: c.onSurface,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        width: 24,
                                        height: 24,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: c.primary
                                              .withValues(alpha: 0.18),
                                          shape: BoxShape.circle,
                                        ),
                                        child: Icon(
                                          Icons.play_arrow_rounded,
                                          size: 16,
                                          color: c.primary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    total > 0
                                        ? '${ch['name']} · $page/$total'
                                        : ch['name']?.toString() ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: c.onSurfaceVariant,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                  if (total > 0) ...[
                                    const SizedBox(height: 8),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(99),
                                      child: LinearProgressIndicator(
                                        minHeight: 3.5,
                                        value: progress,
                                        color: c.primary,
                                        backgroundColor:
                                            c.surfaceContainerHighest,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _consoleLibrary(List<JsonMap> books) {
    final c = Theme.of(context).colorScheme;
    final catData = _categoryBarData();
    final showCategoryBar =
        catData.names.isNotEmpty || category != null || _hasHiddenCategories;
    final showCounts = _displayFlag('itemCount');
    final catItems = <String?>[null, '', ...catData.names];
    final hasHidden = _hasHiddenCategories;
    final hasQuery = query.text.trim().isNotEmpty;
    final hasFilter = _hasActiveLibraryFilters;
    final showTools = books.isNotEmpty || hasQuery || hasFilter || _updatingLibrary;
    final filterBadgeCount = flags.length +
        includeCategories.length +
        excludeCategories.length +
        (origin != null ? 1 : 0) +
        (groupBy != 'none' ? 1 : 0) +
        (lib.downloadedOnly ? 1 : 0);
    final sortOrFilterActive =
        hasFilter || order != '新增' || sortAscending || lib.downloadedOnly || _updatingLibrary;
    final showContinueStrip = prefs.showContinueReadingStrip &&
        !_hideContinueStrip &&
        !hasQuery &&
        category == null &&
        !hasFilter &&
        books.isNotEmpty;
    final continueItems = showContinueStrip
        ? lib.recent(
            history: true,
            deduplicateBooks: true,
            offlineOnly: lib.downloadedOnly,
            limit: 8,
          )
        : const <JsonMap>[];
    final isListView = lib.option('ui.viewMode') == 'list';
    final snap = books.isEmpty ? null : _makeShelfSnapshot();

    return LayoutBuilder(
      builder: (ctx, bounds) {
        final width = bounds.maxWidth;
        final pad = _consolePadFor(width);
        final gridExtent = _consoleGridExtentFor(width);
        final gridAspect = panoramaCover ? 1.18 : 0.68;
        final gridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: gridExtent,
          childAspectRatio: gridAspect,
          crossAxisSpacing: 20,
          mainAxisSpacing: 22,
        );

        final slivers = <Widget>[
          SliverToBoxAdapter(
            child: _consoleCompactHeader(
              ctx,
              pad,
              title: '我的书架   ${books.length}',
              bottom: showCategoryBar ? 8 : 12,
              actions: showTools
                  ? [
                      PadFilterChip(
                        label: hasQuery ? '搜索: ${query.text.trim()}' : '搜索',
                        icon: Icons.search_rounded,
                        selected: hasQuery,
                        onTap: () => _consoleSearchPrompt(
                          title: '搜索书架',
                          controller: query,
                        ),
                      ),
                      PadFilterChip(
                        label: _updatingLibrary
                            ? '筛选排序 · $_updateDone/$_updateTotal'
                            : '筛选排序',
                        icon: Icons.tune_rounded,
                        count: filterBadgeCount > 0 ? filterBadgeCount : null,
                        selected: sortOrFilterActive,
                        onTap: _consoleOpenLibraryMenu,
                      ),
                    ]
                  : const [],
            ),
          ),
          if (showCategoryBar)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SizedBox(
                  height: 50,
                  child: ListView.separated(
                    key: const PageStorageKey('console-categories'),
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.symmetric(horizontal: pad),
                    itemCount: catItems.length + (hasHidden ? 1 : 0),
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (_, idx) {
                      if (hasHidden && idx == catItems.length) {
                        final unlocked = lib.hiddenCategoriesUnlocked;
                        return Center(
                          child: PadTile(
                            key: const ValueKey(
                              'console-cat-__hidden_toggle__',
                            ),
                            borderRadius: 999,
                            preferred: false,
                            onTap: _toggleHidden,
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 42),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: c.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    unlocked
                                        ? Icons.lock_open_rounded
                                        : Icons.lock_outline_rounded,
                                    size: 16,
                                    color: unlocked ? c.primary : c.onSurface,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    unlocked ? '锁定隐藏' : '解锁隐藏',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: c.onSurface,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }
                      final name = catItems[idx];
                      final active = category == name;
                      final isHidden = name != null &&
                          name.isNotEmpty &&
                          lib.categoryMeta(name)['isHidden'] == true;
                      final baseLabel = name == '' ? '未分类' : name ?? '全部';
                      final label = showCounts
                          ? '$baseLabel (${catData.counts[name] ?? 0})'
                          : baseLabel;
                      final fg = active ? c.onPrimary : c.onSurface;
                      return Center(
                        child: PadTile(
                          key: ValueKey('console-cat-${name ?? '__all__'}'),
                          borderRadius: 999,
                          focusScale: 1.02,
                          preferred: false,
                          onTap: () => _selectCategory(name),
                          child: AnimatedContainer(
                            duration: AppMotion.quick(context),
                            curve: AppMotion.morphIn,
                            constraints: const BoxConstraints(minHeight: 42),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: active
                                  ? c.primary
                                  : c.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: active
                                    ? c.primary.withValues(alpha: 0.45)
                                    : c.outlineVariant.withValues(alpha: 0.4),
                                width: 0.8,
                              ),
                              boxShadow: active
                                  ? [
                                      BoxShadow(
                                        color:
                                            c.primary.withValues(alpha: 0.30),
                                        blurRadius: 10,
                                        offset: const Offset(0, 2),
                                      ),
                                    ]
                                  : null,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isHidden) ...[
                                  Icon(Icons.lock_outline, size: 16, color: fg),
                                  const SizedBox(width: 6),
                                ],
                                Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: fg,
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
              ),
            ),
          if (continueItems.isNotEmpty)
            _consoleContinueStrip(continueItems, pad),
        ];

        if (books.isEmpty && category != null) {
          slivers.add(
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 12, pad, 20),
              sliver: SliverToBoxAdapter(
                child: _consoleEmptyCard(
                  tileKey: const ValueKey('console-cat-empty'),
                  icon: Icons.folder_open_rounded,
                  title: '「${category!.isEmpty ? '未分类' : category}」暂无漫画',
                  subtitle: '按 A 返回「全部」，或向上切换其他分类。',
                  ctaLabel: '查看全部',
                  onTap: () => _selectCategory(null),
                  preferred: true,
                ),
              ),
            ),
          );
        } else if (books.isEmpty && (hasQuery || hasFilter)) {
          slivers.add(
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 12, pad, 20),
              sliver: SliverToBoxAdapter(
                child: _consoleEmptyCard(
                  tileKey: const ValueKey('console-filtered-empty'),
                  icon: Icons.filter_alt_off_rounded,
                  title: '没有匹配的漫画',
                  subtitle: '当前搜索或筛选条件没有结果，按 A 一键清除。',
                  ctaLabel: '清除筛选 / 搜索',
                  onTap: _consoleClearShelfFilters,
                  preferred: true,
                ),
              ),
            ),
          );
        } else if (books.isEmpty) {
          slivers.add(
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 12, pad, 20),
              sliver: SliverToBoxAdapter(
                child: _consoleEmptyCard(
                  icon: Icons.auto_stories_rounded,
                  eyebrow: '欢迎来到 YOMIHIME',
                  title: '浏览漫画',
                  subtitle: '书架还是空的，按 A 前往浏览图源。',
                  onTap: () => widget.onSelectTab?.call(3),
                  preferred: true,
                ),
              ),
            ),
          );
        } else if (groupBy != 'none') {
          final groups = lib.groupBooks(books, groupBy);
          var seenFirst = false;
          for (final g in groups) {
            if (g.key.isNotEmpty) {
              slivers.add(
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(pad, 6, pad, 6),
                    child: PadSectionHeader(
                      title: g.key,
                      subtitle: '${g.value.length} 本',
                    ),
                  ),
                ),
              );
            }
            if (isListView) {
              final startFirst = !seenFirst;
              if (g.value.isNotEmpty) seenFirst = true;
              slivers.add(
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 2, pad, 14),
                  sliver: SliverList.separated(
                    itemCount: g.value.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) => _consoleBookListRow(
                      g.value[i],
                      snap!,
                      preferred: startFirst && i == 0,
                    ),
                  ),
                ),
              );
            } else {
              final startFirst = !seenFirst;
              if (g.value.isNotEmpty) seenFirst = true;
              slivers.add(
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(pad, 2, pad, 18),
                  sliver: SliverGrid.builder(
                    gridDelegate: gridDelegate,
                    itemCount: g.value.length,
                    itemBuilder: (_, i) => _consoleBookCard(
                      g.value[i],
                      snap!,
                      preferred: startFirst && i == 0,
                    ),
                  ),
                ),
              );
            }
          }
        } else if (isListView) {
          slivers.add(
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, 24),
              sliver: SliverList.separated(
                itemCount: books.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (_, i) => _consoleBookListRow(
                  books[i],
                  snap!,
                  preferred: i == 0,
                ),
              ),
            ),
          );
        } else {
          slivers.add(
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, 24),
              sliver: SliverGrid.builder(
                gridDelegate: gridDelegate,
                itemCount: books.length,
                itemBuilder: (_, i) => _consoleBookCard(
                  books[i],
                  snap!,
                  preferred: i == 0,
                ),
              ),
            ),
          );
        }

        return CustomScrollView(
          key: const PageStorageKey('console-library'),
          controller: _consoleLibraryCtrl,
          primary: false,
          slivers: slivers,
        );
      },
    );
  }
}

extension _ConsolePages on _Shelf {
  void _consoleAction(WheelAction action) {
    switch (action) {
      case WheelAction.library:
        widget.onSelectTab?.call(0);
      case WheelAction.updates:
        widget.onSelectTab?.call(1);
      case WheelAction.history:
        widget.onSelectTab?.call(2);
      case WheelAction.browse:
        widget.onSelectTab?.call(3);
      case WheelAction.more:
        widget.onSelectTab?.call(4);
      case WheelAction.queue:
        _openDownloadQueuePage();
      case WheelAction.search:
        _openGlobalSearchPage();
      case WheelAction.settings:
        _openSettings();
      case WheelAction.downloads:
        _openDownloadedMangasPage();
      case WheelAction.stats:
        _openStatsPage();
      case WheelAction.calendar:
        _openUpdateCalendarPage();
      case WheelAction.backup:
        _openSyncBackupPage();
      case WheelAction.quick:
        _quickSwitcher();
      case WheelAction.sources:
        _manageSourcesDialog();
      case WheelAction.errors:
        _openUpdateErrorsPage();
      case WheelAction.keyboard:
        XboxGamepadService.instance.keyboardVisible.value = true;
      case WheelAction.mouse:
        XboxGamepadService.instance.chooseConsole(false);
    }
  }

  Future<void> _consoleChapterActions(JsonMap ch) async {
    final id = ch['id'] as int;
    final bookId = ch['book'] as int;
    if (lib.isBookHidden(bookId)) return;
    final book = lib.book(bookId);
    final marked = ch['bookmark'] == 1;
    final finished = ch['finished'] == 1;
    final offline = ch['offline'] != null;
    final visited = (ch['visited'] as int? ?? 0) > 0;
    final items = <PadMenuItem>[
      (
        label: '阅读章节',
        icon: Icons.play_arrow_rounded,
        run: () => unawaited(read(book, id)),
      ),
      (
        label: '作品详情',
        icon: Icons.info_outline_rounded,
        run: () => unawaited(detail(book)),
      ),
      if (ch['favorite'] != 1)
        (
          label: '加入书架',
          icon: Icons.bookmark_add_outlined,
          run: () {
            lib.favorite(bookId, true);
            _consoleNotice('已加入书架');
          },
        ),
      (
        label: marked ? '取消书签' : '添加书签',
        icon: marked ? Icons.bookmark_remove_outlined : Icons.bookmark_outline,
        run: () => lib.bookmark(id, !marked),
      ),
      (
        label: finished ? '标为未读' : '标为已读',
        icon: Icons.done_all_rounded,
        run: () => lib.markChaptersRead([id], !finished),
      ),
      if (!offline && book['source'] != 'local')
        (
          label: '下载章节',
          icon: Icons.download_outlined,
          run: () {
            lib.enqueueDownload(book, ch);
            _consoleNotice('已加入下载队列');
          },
        ),
      if (offline)
        (
          label: '删除离线文件',
          icon: Icons.delete_outline_rounded,
          run: () => unawaited(() async {
            final ok = await showPadConfirmDialog(
              context: context,
              title: '删除离线文件？',
              message: '保留本章节的阅读进度和书签。',
              confirmLabel: '删除',
              destructive: true,
            );
            if (ok && mounted) {
              await run(() => lib.deleteOffline(id));
            }
          }()),
        ),
      if (visited) ...[
        (
          label: '清除该作历史',
          icon: Icons.history_toggle_off_rounded,
          run: () {
            lib.clearBookHistories([bookId]);
            _consoleNotice('已清除该作历史');
          },
        ),
        (
          label: '清除此章历史',
          icon: Icons.history_rounded,
          run: () {
            lib.clearHistory(chapterId: id);
            _consoleNotice('已清除此章历史');
          },
        ),
      ],
      (
        label: '复制标题',
        icon: Icons.copy_outlined,
        run: () => unawaited(copyMangaTitle(context, book['title'])),
      ),
    ];
    final picked = await showPadMenu(
      context,
      items,
      active: '阅读章节',
    );
    if (mounted &&
        picked != null &&
        XboxGamepadService.instance.console.value &&
        !(prefs.appLockEnabled && !prefs.appUnlocked)) {
      picked.run();
    }
  }

  Future<void> _consoleClearCacheDialog() async {
    final choice = await showPadChoiceDialog<String>(
      context: context,
      title: '清理缓存',
      options: const [
        (
          value: 'chapter',
          label: '清除章节图片缓存',
          subtitle: '保留已下载章节与封面',
        ),
        (
          value: 'cover',
          label: '清除封面与缩略图缓存',
          subtitle: '重新打开书架时会重新加载封面',
        ),
        (
          value: 'all',
          label: '一键清理图片与封面缓存',
          subtitle: '同时清理章节图片与封面缩略图缓存',
        ),
        (
          value: 'jars',
          label: '清理残留插件文件',
          subtitle: '移除不再使用的插件 jar 缓存',
        ),
      ],
      current: 'chapter',
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'chapter':
        await _clearChapterCacheOnly();
      case 'cover':
        await _clearCoverCacheOnly();
      case 'all':
        await _clearImageAndCoverCache();
      case 'jars':
        await run(() async {
          final count = await lib.cleanupUnusedPluginJars();
          _consoleNotice(count > 0 ? '已清理 $count 个残留插件文件' : '没有残留插件文件');
        });
    }
  }

  Future<void> _pickConsoleCategory() async {
    final catData = _categoryBarData();
    final showCounts = _displayFlag('itemCount');
    String? catSubtitle(String? name) {
      final countText = showCounts ? '${catData.counts[name] ?? 0} 本' : null;
      final isHidden = name != null &&
          name.isNotEmpty &&
          lib.categoryMeta(name)['isHidden'] == true;
      if (countText != null && isHidden) return '$countText · 隐藏分类';
      if (isHidden) return '隐藏分类';
      return countText;
    }

    final options =
        <({({String? value}) value, String label, String? subtitle})>[
      (value: (value: null), label: '全部', subtitle: catSubtitle(null)),
      (value: (value: ''), label: '未分类', subtitle: catSubtitle('')),
      for (final name in catData.names)
        (value: (value: name), label: name, subtitle: catSubtitle(name)),
    ];
    final picked = await showPadChoiceDialog<({String? value})>(
      context: context,
      title: '切换分类',
      options: options,
      current: (value: category),
    );
    if (mounted && picked != null) {
      _selectCategory(picked.value);
    }
  }

  Future<void> _consoleMenu() async {
    if (!_canOpenWheel()) return;
    final catData = tab == 0 ? _categoryBarData() : null;
    final canSwitchCategory =
        catData != null && (catData.names.isNotEmpty || _hasHiddenCategories);
    final actions = InputControlConfig.instance.quickMenuItems;
    final hasSearchAction = actions.contains(WheelAction.search);
    final contextual = <PadMenuItem>[
      if (canSwitchCategory && !hasSearchAction)
        (
          label: '切换分类',
          icon: Icons.category_outlined,
          run: _pickConsoleCategory,
        ),
      if (tab == 0) ...[
        (
          label: '筛选与排序',
          icon: Icons.filter_list_rounded,
          run: _consoleOpenLibraryMenu,
        ),
        (
          label: '更新书架',
          icon: Icons.refresh_rounded,
          run: () => unawaited(_runLibraryUpdate()),
        ),
      ],
      if (tab == 1) ...[
        (
          label: '更新书架',
          icon: Icons.refresh_rounded,
          run: () => unawaited(_runLibraryUpdate()),
        ),
        (
          label: '更新日历',
          icon: Icons.calendar_month_rounded,
          run: () => unawaited(_openUpdateCalendarPage()),
        ),
        if (lib.updateErrors.isNotEmpty)
          (
            label: '更新错误',
            icon: Icons.error_outline_rounded,
            run: () => unawaited(_openUpdateErrorsPage()),
          ),
      ],
      if (tab == 2)
        (
          label: '清空历史',
          icon: Icons.delete_sweep_outlined,
          run: () => unawaited(() async {
            final ok = await showPadConfirmDialog(
              context: context,
              title: '清空阅读历史？',
              message: '将清除所有阅读记录，保留书架收藏和离线文件。',
              confirmLabel: '清空',
              destructive: true,
            );
            if (ok && mounted) {
              lib.clearHistory();
              _consoleNotice('已清空阅读历史');
            }
          }()),
        ),
      if (tab == 3) ...[
        (
          label: '管理图源',
          icon: Icons.tune_rounded,
          run: () => unawaited(_manageSourcesDialog()),
        ),
        (
          label: '图源仓库',
          icon: Icons.cloud_outlined,
          run: () => unawaited(repositories()),
        ),
        (
          label: lib.showNsfw ? '隐藏 18+' : '显示 18+',
          icon: Icons.no_adult_content_rounded,
          run: () => lib.setShowNsfw(!lib.showNsfw),
        ),
      ],
      if (tab == 4)
        (
          label: '清理缓存',
          icon: Icons.cleaning_services_outlined,
          run: () => unawaited(_consoleClearCacheDialog()),
        ),
    ];
    final items = <PadMenuItem>[
      for (final a in actions) ...[
        (label: a.label, icon: a.icon, run: () => _consoleAction(a)),
        if (canSwitchCategory && a == WheelAction.search)
          (
            label: '切换分类',
            icon: Icons.category_outlined,
            run: _pickConsoleCategory,
          ),
      ],
      ...contextual,
      (
        label: '自定义菜单',
        icon: Icons.tune_rounded,
        run: () => unawaited(
          showDialog<void>(
            context: context,
            builder: (_) => const PadQuickMenuEditor(),
          ),
        ),
      ),
    ];
    final action = await showPadMenu(
      context,
      items,
      active: WheelAction.values[tab].label,
    );
    if (mounted &&
        action != null &&
        XboxGamepadService.instance.console.value &&
        !(prefs.appLockEnabled && !prefs.appUnlocked)) {
      action.run();
    }
  }

  Widget _padCard(
    String label,
    IconData icon,
    VoidCallback tap, {
    String? subtitle,
    Widget? cover,
    Widget? leading,
    Widget? trailing,
    VoidCallback? hold,
    VoidCallback? onQuickPreview,
    bool preferred = false,
    bool coverTint = false,
    Object? focusId,
  }) {
    final c = Theme.of(context).colorScheme;
    return PadTile(
      focusId: focusId,
      preferred: preferred,
      borderRadius: 14,
      coverTint:
          coverTint && InputControlConfig.instance.coverTint ? _coverTint : null,
      onTap: tap,
      onHold: hold,
      onQuickPreview: onQuickPreview,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            if (cover != null)
              SizedBox(width: 82, height: double.infinity, child: cover)
            else if (leading != null)
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: leading,
              )
            else
              Padding(
                padding: const EdgeInsets.only(left: 18),
                child: Icon(icon, size: 30, color: c.primary),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.onSurface,
                        fontWeight: FontWeight.w600,
                        fontSize: 16.5,
                      ),
                    ),
                    if (subtitle != null && subtitle.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (trailing != null)
              Padding(
                padding: const EdgeInsets.only(right: 14),
                child: trailing,
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showConsoleUpdatesFilterDialog() async {
    const options = [
      (
        key: '未读',
        subtitle: '仅显示尚未读完的章节',
        icon: Icons.mark_chat_unread_outlined,
      ),
      (
        key: '已开始',
        subtitle: '仅显示已开始阅读的章节',
        icon: Icons.play_circle_outline_rounded,
      ),
      (
        key: '已下载',
        subtitle: '仅显示已离线下载的章节',
        icon: Icons.offline_pin_outlined,
      ),
      (
        key: '已加书签',
        subtitle: '仅显示已添加书签的章节',
        icon: Icons.bookmark_outline_rounded,
      ),
      (
        key: '排除屏蔽组',
        subtitle: '隐藏已屏蔽汉化组的更新',
        icon: Icons.block_rounded,
      ),
    ];
    final draft = Set<String>.from(_updatesFilter);
    final confirmed = await _showConsoleStagedFilterDialog(
      context: context,
      title: '更新筛选',
      subtitle: '可同时调整多项条件，按确定统一应用',
      buildRows: (dialogCtx, setDialogState) => [
        PadSwitchRow(
          icon: Icons.done_all_rounded,
          title: '全部',
          subtitle: '不限制更新筛选条件',
          value: draft.isEmpty,
          onChanged: (v) {
            if (v) setDialogState(() => draft.clear());
          },
        ),
        for (final opt in options)
          PadSwitchRow(
            icon: opt.icon,
            title: opt.key,
            subtitle: opt.subtitle,
            value: draft.contains(opt.key),
            onChanged: (v) => setDialogState(() {
              if (v) {
                draft.add(opt.key);
              } else {
                draft.remove(opt.key);
              }
            }),
          ),
      ],
      onReset: (setDialogState) => setDialogState(() => draft.clear()),
    );
    if (!confirmed || !mounted) return;
    _setConsoleState(() {
      _updatesFilter
        ..clear()
        ..addAll(draft);
      _updatesLimit = _Shelf._recentPageSize;
    });
  }

  Future<void> _showConsoleHistoryFilterDialog() async {
    const options = [
      (
        key: '未读完',
        subtitle: '仅显示当前章节尚未读完的记录',
        icon: Icons.timelapse_rounded,
      ),
      (
        key: '作品有未读',
        subtitle: '仅显示仍有未读章节的作品',
        icon: Icons.auto_stories_outlined,
      ),
      (
        key: '不在书架',
        subtitle: '仅显示尚未加入书架的作品',
        icon: Icons.bookmark_border_rounded,
      ),
    ];
    final draft = Set<String>.from(_historyFilter);
    final confirmed = await _showConsoleStagedFilterDialog(
      context: context,
      title: '历史筛选',
      subtitle: '可同时调整多项条件，按确定统一应用',
      buildRows: (dialogCtx, setDialogState) => [
        PadSwitchRow(
          icon: Icons.done_all_rounded,
          title: '全部',
          subtitle: '不限制历史筛选条件',
          value: draft.isEmpty,
          onChanged: (v) {
            if (v) setDialogState(() => draft.clear());
          },
        ),
        for (final opt in options)
          PadSwitchRow(
            icon: opt.icon,
            title: opt.key,
            subtitle: opt.subtitle,
            value: draft.contains(opt.key),
            onChanged: (v) => setDialogState(() {
              if (v) {
                draft.add(opt.key);
              } else {
                draft.remove(opt.key);
              }
            }),
          ),
      ],
      onReset: (setDialogState) => setDialogState(() => draft.clear()),
    );
    if (!confirmed || !mounted) return;
    _setConsoleState(() {
      _historyFilter
        ..clear()
        ..addAll(draft);
      _historyLimit = _Shelf._recentPageSize;
    });
  }

  Future<void> _showConsoleSourceFilterDialog() async {
    final allSources = lib.sources
        .where((s) =>
            !lib.hiddenSources.contains(s['id']) &&
            classicSourceEnabled(lib, s))
        .toList();
    final sourceLangCounts = <String, int>{};
    for (final s in allSources) {
      final norm = normalizeLangCode(s['lang']?.toString());
      sourceLangCounts[norm] = (sourceLangCounts[norm] ?? 0) + 1;
    }
    final availableLangs = sortLangCodes({
      ...sourceLangCounts.keys,
      ..._sourceLangFilter,
    });

    final draftLangs = Set<String>.from(_sourceLangFilter);
    var draftShowNsfw = lib.showNsfw;

    final confirmed = await _showConsoleStagedFilterDialog(
      context: context,
      title: '图源筛选',
      subtitle: '可同时调整多项条件，按确定统一应用',
      buildRows: (dialogCtx, setDialogState) {
        final langSummary = draftLangs.isEmpty
            ? '全部语言'
            : sortLangCodes(draftLangs).map(langShortLabel).join(' · ');
        return [
          PadActionRow(
            icon: Icons.translate_rounded,
            title: '按语言筛选',
            subtitle: langSummary,
            onTap: () => unawaited(() async {
              final result = await showMultiSelectLangDialog(
                context: dialogCtx,
                title: '图源语言筛选',
                availableLangs: availableLangs,
                initialSelected: draftLangs,
                counts: sourceLangCounts,
                emptyMeansAll: true,
                emptyLabel: '全部语言',
              );
              if (result != null && dialogCtx.mounted) {
                setDialogState(() {
                  draftLangs
                    ..clear()
                    ..addAll(result);
                });
              }
            }()),
          ),
          PadSwitchRow(
            icon: Icons.no_adult_content_rounded,
            title: '显示 18+',
            subtitle: draftShowNsfw ? '当前显示 18+ 图源' : '当前隐藏 18+ 图源',
            value: draftShowNsfw,
            onChanged: (v) => setDialogState(() => draftShowNsfw = v),
          ),
        ];
      },
      onReset: (setDialogState) => setDialogState(() {
        draftLangs.clear();
        draftShowNsfw = false;
      }),
    );
    if (!confirmed || !mounted) return;
    if (draftShowNsfw != lib.showNsfw) {
      lib.setShowNsfw(draftShowNsfw);
    }
    _setConsoleState(() {
      _sourceLangFilter
        ..clear()
        ..addAll(draftLangs);
    });
  }

  Future<void> _showConsolePluginFilterDialog({
    required List<JsonMap> unifiedPlugins,
    required Set<String> repoUrls,
    required Map<String, String> repoNames,
  }) async {
    final repoCounts = <String, int>{};
    for (final item in unifiedPlugins) {
      final r = (item['repo'] ?? '').toString().trim();
      if (r.isNotEmpty) repoCounts[r] = (repoCounts[r] ?? 0) + 1;
    }
    final sortedRepos = repoUrls.toList()
      ..sort((a, b) => (repoNames[a] ?? extractExtensionRepoName(a))
          .toLowerCase()
          .compareTo(
              (repoNames[b] ?? extractExtensionRepoName(b)).toLowerCase()));

    final extLangCounts = <String, int>{};
    for (final item in unifiedPlugins) {
      final itemLangs = _SourceControls._entryLanguages(item)
          .map(normalizeLangCode)
          .toSet();
      for (final code in itemLangs) {
        extLangCounts[code] = (extLangCounts[code] ?? 0) + 1;
      }
    }
    final extLanguages = sortLangCodes({
      ...extLangCounts.keys,
      ...prefs.selectedExtLangs,
    });

    final allCount = unifiedPlugins.length;
    final installedCount =
        unifiedPlugins.where((e) => e['_installed'] == true).length;
    final updatableCount =
        unifiedPlugins.where((e) => e['_upgrade'] == true).length;
    final availCount = allCount - installedCount;

    final initialRepo = (_consoleExtRepoFilter ?? '').trim();
    String? draftRepo = initialRepo.isEmpty ? null : initialRepo;
    final draftLangs = Set<String>.from(prefs.selectedExtLangs);
    var draftStatus = _extFilter;
    var draftShowNsfw = lib.showNsfw;

    final confirmed = await _showConsoleStagedFilterDialog(
      context: context,
      title: '插件筛选',
      subtitle: '可同时调整多项条件，按确定统一应用',
      buildRows: (dialogCtx, setDialogState) {
        final draftRepoLabel = draftRepo == null || draftRepo!.isEmpty
            ? '全部仓库'
            : ((repoNames[draftRepo!] ?? extractExtensionRepoName(draftRepo!))
                    .isNotEmpty
                ? (repoNames[draftRepo!] ?? extractExtensionRepoName(draftRepo!))
                : draftRepo!);
        final langSummary = draftLangs.isEmpty
            ? '全部语言'
            : sortLangCodes(draftLangs).map(langShortLabel).join(' · ');
        final statusLabel = switch (draftStatus) {
          'installed' => '已安装',
          'update' => '有更新',
          'available' => '未安装',
          _ => '全部',
        };
        return [
          PadActionRow(
            icon: Icons.cloud_outlined,
            title: '按仓库筛选',
            subtitle: draftRepoLabel,
            onTap: () => unawaited(() async {
              final options = <({
                ({String? value}) value,
                String label,
                String? subtitle,
              })>[
                (
                  value: (value: null),
                  label: '全部仓库',
                  subtitle: '${unifiedPlugins.length} 个插件',
                ),
                for (final url in sortedRepos)
                  (
                    value: (value: url),
                    label: (repoNames[url] ?? extractExtensionRepoName(url))
                            .isNotEmpty
                        ? (repoNames[url] ?? extractExtensionRepoName(url))
                        : url,
                    subtitle: repoCounts[url] != null
                        ? '${repoCounts[url]} 个插件'
                        : null,
                  ),
              ];
              final picked = await showPadChoiceDialog<({String? value})>(
                context: dialogCtx,
                title: '按仓库筛选',
                options: options,
                current: (value: draftRepo),
              );
              if (picked != null && dialogCtx.mounted) {
                setDialogState(() => draftRepo = picked.value);
              }
            }()),
          ),
          PadActionRow(
            icon: Icons.translate_rounded,
            title: '按语言筛选',
            subtitle: langSummary,
            onTap: () => unawaited(() async {
              final result = await showMultiSelectLangDialog(
                context: dialogCtx,
                title: '插件语言筛选',
                availableLangs: extLanguages,
                initialSelected: draftLangs,
                counts: extLangCounts,
                emptyMeansAll: true,
                emptyLabel: '全部语言',
              );
              if (result != null && dialogCtx.mounted) {
                setDialogState(() {
                  draftLangs
                    ..clear()
                    ..addAll(result);
                });
              }
            }()),
          ),
          PadActionRow(
            icon: Icons.filter_list_rounded,
            title: '安装状态',
            subtitle: statusLabel,
            onTap: () => unawaited(() async {
              final picked = await showPadChoiceDialog<String>(
                context: dialogCtx,
                title: '安装状态',
                options: [
                  (value: 'all', label: '全部 ($allCount)', subtitle: null),
                  (
                    value: 'installed',
                    label: '已安装 ($installedCount)',
                    subtitle: null,
                  ),
                  (
                    value: 'update',
                    label: '有更新 ($updatableCount)',
                    subtitle: null,
                  ),
                  (
                    value: 'available',
                    label: '未安装 ($availCount)',
                    subtitle: null,
                  ),
                ],
                current: draftStatus,
              );
              if (picked != null && dialogCtx.mounted) {
                setDialogState(() => draftStatus = picked);
              }
            }()),
          ),
          PadSwitchRow(
            icon: Icons.no_adult_content_rounded,
            title: '显示 18+',
            subtitle: draftShowNsfw ? '当前显示 18+ 插件' : '当前隐藏 18+ 插件',
            value: draftShowNsfw,
            onChanged: (v) => setDialogState(() => draftShowNsfw = v),
          ),
        ];
      },
      onReset: (setDialogState) => setDialogState(() {
        draftRepo = null;
        draftLangs.clear();
        draftStatus = 'all';
        draftShowNsfw = false;
      }),
    );
    if (!confirmed || !mounted) return;
    final langsChanged = draftLangs.length != prefs.selectedExtLangs.length ||
        !draftLangs.containsAll(prefs.selectedExtLangs);
    if (langsChanged) {
      unawaited(prefs.setSelectedExtLangs(draftLangs));
    }
    if (draftShowNsfw != lib.showNsfw) {
      lib.setShowNsfw(draftShowNsfw);
    }
    _setConsoleState(() {
      _consoleExtRepoFilter = draftRepo;
      _extFilter = draftStatus;
    });
  }

  // Preserved so bookshelf.dart compiles regardless of whether it calls
  // _consoleRecent(...) or _consoleUpdates()/_consoleHistory().
  Widget _consoleRecent(bool history) =>
      history ? _consoleHistory() : _consoleUpdates();

  Widget _consoleUpdates() {
    final c = Theme.of(context).colorScheme;
    final unreadOnly = _updatesFilter.contains('未读');
    final startedOnly = _updatesFilter.contains('已开始');
    final bookmarkedOnly = _updatesFilter.contains('已加书签');
    final offlineOnly = _updatesFilter.contains('已下载');
    final excludedScanlators = _updatesFilter.contains('排除屏蔽组')
        ? lib.filteredScanlators
        : const <String>{};
    final totalCount = lib.recentCount(
      unreadOnly: unreadOnly,
      startedOnly: startedOnly,
      bookmarkedOnly: bookmarkedOnly,
      offlineOnly: offlineOnly,
      excludedScanlators: excludedScanlators,
    );
    final filtered = lib.recent(
      unreadOnly: unreadOnly,
      startedOnly: startedOnly,
      bookmarkedOnly: bookmarkedOnly,
      offlineOnly: offlineOnly,
      excludedScanlators: excludedScanlators,
      limit: _updatesLimit,
    );
    final hasMore = filtered.length < totalCount;
    final errors = lib.updateErrors;
    final unreadIds = filtered
        .where((ch) => ch['finished'] != 1)
        .map((ch) => ch['id'] as int)
        .toList();
    final downloadable = filtered
        .where(
          (ch) =>
              ch['finished'] != 1 &&
              ch['offline'] == null &&
              ch['source'] != 'local',
        )
        .toList();

    final grouped = <({String label, List<JsonMap> items})>[];
    for (final ch in filtered) {
      final label = _updateDateGroupLabel(ch['added'] as int? ?? 0);
      if (grouped.isEmpty || grouped.last.label != label) {
        grouped.add((label: label, items: [ch]));
      } else {
        grouped.last.items.add(ch);
      }
    }

    return LayoutBuilder(
      builder: (ctx, bounds) {
        final width = bounds.maxWidth;
        final pad = _consolePadFor(width);
        const gridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 520,
          mainAxisExtent: 112,
          mainAxisSpacing: 14,
          crossAxisSpacing: 16,
        );
        final filterCount = _updatesFilter.length;

        void openUpdatesMoreMenu() {
          final items = <PadMenuItem>[
            if (_updatingLibrary)
              (
                label: '停止更新 ($_updateDone/$_updateTotal)',
                icon: Icons.stop_rounded,
                run: () {
                  if (!_cancelLibraryUpdate) {
                    _setConsoleState(() => _cancelLibraryUpdate = true);
                  }
                },
              )
            else
              (
                label: '更新书架',
                icon: Icons.refresh_rounded,
                run: () => unawaited(_runLibraryUpdate()),
              ),
            (
              label: '全部标记已读 (${unreadIds.length})',
              icon: Icons.done_all_rounded,
              run: () {
                if (unreadIds.isEmpty) {
                  _consoleNotice('当前列表没有未读章节');
                  return;
                }
                lib.markChaptersRead(unreadIds, true);
                _consoleNotice('已标记 ${unreadIds.length} 话为已读');
              },
            ),
            (
              label: '下载未下载 (${downloadable.length})',
              icon: Icons.download_rounded,
              run: () {
                if (downloadable.isEmpty) {
                  _consoleNotice('没有可下载的在线未读章节');
                  return;
                }
                for (final ch in downloadable) {
                  lib.enqueueDownload(_recentBook(ch), ch);
                }
                _consoleNotice('已加入下载队列 ${downloadable.length} 话');
              },
            ),
            (
              label: '日历',
              icon: Icons.calendar_month_rounded,
              run: () => unawaited(_openUpdateCalendarPage()),
            ),
            if (errors.isNotEmpty)
              (
                label: '更新错误 (${errors.length})',
                icon: Icons.error_outline_rounded,
                run: () => unawaited(_openUpdateErrorsPage()),
              ),
          ];
          _consoleRunMenu(items);
        }

        final slivers = <Widget>[
          SliverToBoxAdapter(
            child: _consoleCompactHeader(
              ctx,
              pad,
              title: filtered.isEmpty ? '最近更新 · 暂无记录' : '最近更新',
              bottom: _updatesFilter.isNotEmpty ? 8 : 12,
              actions: [
                PadFilterChip(
                  label: '筛选',
                  icon: Icons.filter_list_rounded,
                  count: filterCount > 0 ? filterCount : null,
                  selected: filterCount > 0,
                  onTap: () => unawaited(_showConsoleUpdatesFilterDialog()),
                ),
                PadFilterChip(
                  label: _updatingLibrary
                      ? '更多 · $_updateDone/$_updateTotal'
                      : '更多',
                  icon: Icons.more_horiz_rounded,
                  selected: _updatingLibrary,
                  onTap: openUpdatesMoreMenu,
                ),
              ],
            ),
          ),
          if (_updatesFilter.isNotEmpty)
            SliverToBoxAdapter(
              child: _consolePillStrip(
                pad,
                [
                  for (final f in _updatesFilter)
                    PadFilterChip(
                      label: f,
                      icon: Icons.close_rounded,
                      selected: true,
                      onTap: () => _setConsoleState(() {
                        _updatesFilter.remove(f);
                        _updatesLimit = _Shelf._recentPageSize;
                      }),
                    ),
                  PadFilterChip(
                    label: '清除筛选',
                    selected: false,
                    onTap: () => _setConsoleState(() {
                      _updatesFilter.clear();
                      _updatesLimit = _Shelf._recentPageSize;
                    }),
                  ),
                ],
                storageKey: const PageStorageKey('console-updates-active-filters'),
                bottom: 10,
              ),
            ),
          if (errors.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, 12),
                child: PadTile(
                  borderRadius: 14,
                  onTap: _openUpdateErrorsPage,
                  onHold: () => unawaited(() async {
                    final ok = await showPadConfirmDialog(
                      context: context,
                      title: '清除全部更新错误？',
                      message: '将清空 ${errors.length} 条更新失败记录。',
                      confirmLabel: '全部清除',
                      destructive: true,
                    );
                    if (ok && mounted) lib.clearUpdateErrors();
                  }()),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 58),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: c.errorContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.error_outline_rounded, color: c.error),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '${errors.length} 条更新错误 · ${errors.first['book']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.onErrorContainer,
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'A 查看 · X 清除',
                          style: TextStyle(
                            color: c.onErrorContainer.withValues(alpha: 0.8),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ];

        if (filtered.isEmpty) {
          slivers.add(
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 8, pad, 24),
              sliver: SliverToBoxAdapter(
                child: _updatesFilter.isNotEmpty
                    ? _consoleEmptyCard(
                        icon: Icons.filter_alt_off_rounded,
                        title: '当前筛选没有更新记录',
                        subtitle: '按 A 清除筛选条件。',
                        ctaLabel: '清除筛选',
                        onTap: () => _setConsoleState(() {
                          _updatesFilter.clear();
                          _updatesLimit = _Shelf._recentPageSize;
                        }),
                        preferred: true,
                      )
                    : _consoleEmptyCard(
                        icon: Icons.explore_rounded,
                        title: '浏览漫画',
                        subtitle: '阅读或更新章节后会显示在这里。',
                        ctaLabel: '前往浏览',
                        onTap: () => widget.onSelectTab?.call(3),
                        preferred: true,
                      ),
              ),
            ),
          );
        } else {
          var seenFirst = false;
          for (final g in grouped) {
            final startFirst = !seenFirst;
            seenFirst = true;
            slivers.add(
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(pad, 6, pad, 6),
                  child: PadSectionHeader(
                    title: g.label,
                    subtitle: '${g.items.length} 话',
                  ),
                ),
              ),
            );
            slivers.add(
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 2, pad, 12),
                sliver: SliverGrid.builder(
                  gridDelegate: gridDelegate,
                  itemCount: g.items.length,
                  itemBuilder: (itemCtx, i) {
                    final ch = g.items[i];
                    final id = ch['id'] as int;
                    final book = _recentBook(ch);
                    final finished = ch['finished'] == 1;
                    final offline = ch['offline'] != null;
                    final visited = (ch['visited'] as int? ?? 0) > 0;
                    final page = ch['page'] as int? ?? 0;
                    final total = ch['total'] as int? ?? 0;
                    final sub = visited && total > 0
                        ? '${ch['name']} · $page/$total'
                        : ch['name']?.toString();
                    return _padCard(
                      book['title']?.toString() ?? '',
                      Icons.book_rounded,
                      () => read(book, id),
                      hold: () => _consoleChapterActions(ch),
                      onQuickPreview: () => _openConsoleQuickPreview(
                        book,
                        onRead: () => read(book, id),
                      ),
                      preferred: startFirst && i == 0,
                      coverTint: true,
                      focusId: ValueKey('console-update-${book['id']}-$id'),
                      subtitle: sub,
                      cover: classicCoverThumb(
                        itemCtx,
                        lib,
                        book,
                        width: 82,
                        height: 112,
                        radius: 0,
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            finished
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            size: 20,
                            color: finished ? c.primary : c.onSurfaceVariant,
                          ),
                          if (offline) ...[
                            const SizedBox(height: 6),
                            const Icon(
                              Icons.offline_pin_rounded,
                              size: 18,
                              color: Color(0xFF4CAF50),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
            );
          }
          if (hasMore) {
            slivers.add(
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 4, pad, 24),
                sliver: SliverToBoxAdapter(
                  child: PadActionRow(
                    icon: Icons.expand_more_rounded,
                    title: '加载更多（已显示 ${filtered.length} / $totalCount）',
                    onTap: () => _setConsoleState(
                      () => _updatesLimit += _Shelf._recentPageSize,
                    ),
                  ),
                ),
              ),
            );
          } else {
            slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 20)));
          }
        }

        return CustomScrollView(
          key: const PageStorageKey('console-1'),
          controller: _consoleUpdatesCtrl,
          primary: false,
          slivers: slivers,
        );
      },
    );
  }

  Widget _consoleHistory() {
    final c = Theme.of(context).colorScheme;
    final queryText = _historyQuery.text.trim();
    final hasQuery = queryText.isNotEmpty;
    final unfinishedOnly = _historyFilter.contains('未读完');
    final unreadOnly = _historyFilter.contains('作品有未读');
    final notInLibraryOnly = _historyFilter.contains('不在书架');
    final totalCount = lib.recentCount(
      history: true,
      deduplicateBooks: true,
      query: queryText,
      unfinishedOnly: unfinishedOnly,
      unreadOnly: unreadOnly,
      notInLibraryOnly: notInLibraryOnly,
    );
    final filtered = lib.recent(
      history: true,
      deduplicateBooks: true,
      query: queryText,
      unfinishedOnly: unfinishedOnly,
      unreadOnly: unreadOnly,
      notInLibraryOnly: notInLibraryOnly,
      limit: _historyLimit,
    );
    final hasMore = filtered.length < totalCount;
    final hasActiveFilter = hasQuery || _historyFilter.isNotEmpty;

    return LayoutBuilder(
      builder: (ctx, bounds) {
        final pad = _consolePadFor(bounds.maxWidth);
        const gridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 540,
          mainAxisExtent: 116,
          mainAxisSpacing: 14,
          crossAxisSpacing: 16,
        );
        final filterCount = _historyFilter.length;

        void openHistoryMoreMenu() {
          final items = <PadMenuItem>[
            if (hasQuery)
              (
                label: '清除搜索',
                icon: Icons.close_rounded,
                run: () => _setConsoleState(() {
                  _historyQuery.clear();
                  _historyLimit = _Shelf._recentPageSize;
                }),
              ),
            if (hasActiveFilter)
              (
                label: '清除全部筛选',
                icon: Icons.filter_alt_off_rounded,
                run: () => _setConsoleState(() {
                  _historyQuery.clear();
                  _historyFilter.clear();
                  _historyLimit = _Shelf._recentPageSize;
                }),
              ),
            (
              label: '清空历史',
              icon: Icons.delete_sweep_outlined,
              run: () => unawaited(() async {
                final ok = await showPadConfirmDialog(
                  context: context,
                  title: '清空阅读历史？',
                  message: '将清除所有阅读记录，保留书架收藏和离线文件。',
                  confirmLabel: '清空',
                  destructive: true,
                );
                if (ok && mounted) {
                  lib.clearHistory();
                  _consoleNotice('已清空阅读历史');
                }
              }()),
            ),
          ];
          _consoleRunMenu(items);
        }

        final slivers = <Widget>[
          SliverToBoxAdapter(
            child: _consoleCompactHeader(
              ctx,
              pad,
              title: filtered.isEmpty ? '阅读历史 · 暂无记录' : '阅读历史',
              bottom: hasActiveFilter ? 8 : 12,
              actions: [
                PadFilterChip(
                  label: hasQuery ? '搜索: $queryText' : '搜索',
                  icon: Icons.search_rounded,
                  selected: hasQuery,
                  onTap: () => _consoleSearchPrompt(
                    title: '搜索历史',
                    controller: _historyQuery,
                    onUpdated: () => _historyLimit = _Shelf._recentPageSize,
                  ),
                ),
                PadFilterChip(
                  label: '筛选',
                  icon: Icons.filter_list_rounded,
                  count: filterCount > 0 ? filterCount : null,
                  selected: filterCount > 0,
                  onTap: () => unawaited(_showConsoleHistoryFilterDialog()),
                ),
                PadFilterChip(
                  label: '更多',
                  icon: Icons.more_horiz_rounded,
                  selected: false,
                  onTap: openHistoryMoreMenu,
                ),
              ],
            ),
          ),
          if (hasActiveFilter)
            SliverToBoxAdapter(
              child: _consolePillStrip(
                pad,
                [
                  if (hasQuery)
                    PadFilterChip(
                      label: '搜索: $queryText',
                      icon: Icons.close_rounded,
                      selected: true,
                      onTap: () => _setConsoleState(() {
                        _historyQuery.clear();
                        _historyLimit = _Shelf._recentPageSize;
                      }),
                    ),
                  for (final f in _historyFilter)
                    PadFilterChip(
                      label: f,
                      icon: Icons.close_rounded,
                      selected: true,
                      onTap: () => _setConsoleState(() {
                        _historyFilter.remove(f);
                        _historyLimit = _Shelf._recentPageSize;
                      }),
                    ),
                ],
                storageKey: const PageStorageKey('console-history-active-filters'),
                bottom: 10,
              ),
            ),
        ];

        if (filtered.isEmpty) {
          slivers.add(
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 8, pad, 24),
              sliver: SliverToBoxAdapter(
                child: hasActiveFilter
                    ? _consoleEmptyCard(
                        icon: Icons.search_off_rounded,
                        title: '没有匹配的历史记录',
                        subtitle: '按 A 清除搜索与筛选条件。',
                        ctaLabel: '清除筛选 / 搜索',
                        onTap: () => _setConsoleState(() {
                          _historyQuery.clear();
                          _historyFilter.clear();
                          _historyLimit = _Shelf._recentPageSize;
                        }),
                        preferred: true,
                      )
                    : _consoleEmptyCard(
                        icon: Icons.explore_rounded,
                        title: '浏览漫画',
                        subtitle: '阅读章节后会显示在这里。',
                        ctaLabel: '前往浏览',
                        onTap: () => widget.onSelectTab?.call(3),
                        preferred: true,
                      ),
              ),
            ),
          );
        } else {
          slivers.add(
            SliverPadding(
              padding: EdgeInsets.fromLTRB(pad, 2, pad, 12),
              sliver: SliverGrid.builder(
                gridDelegate: gridDelegate,
                itemCount: filtered.length,
                itemBuilder: (itemCtx, i) {
                  final ch = filtered[i];
                  final book = _recentBook(ch);
                  final visited = ch['visited'] as int? ?? 0;
                  final timeStr = _formatDateTime(visited);
                  final subtitle = timeStr.isNotEmpty
                      ? "${ch['name']} · $timeStr · 第 ${ch['page']} 页"
                      : "${ch['name']} · 第 ${ch['page']} 页";
                  final notFavorite = book['favorite'] != 1;
                  return _padCard(
                    book['title']?.toString() ?? '',
                    Icons.history_rounded,
                    () => read(book, ch['id'] as int),
                    hold: () => _consoleChapterActions(ch),
                    onQuickPreview: () => _openConsoleQuickPreview(
                      book,
                      onRead: () => read(book, ch['id'] as int),
                    ),
                    preferred: i == 0,
                    coverTint: true,
                    focusId: ValueKey('console-history-${book['id']}-${ch['id']}'),
                    subtitle: subtitle,
                    cover: classicCoverThumb(
                      itemCtx,
                      lib,
                      book,
                      width: 82,
                      height: 116,
                      radius: 0,
                    ),
                    trailing: notFavorite
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: c.secondaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '未收藏',
                              style: TextStyle(
                                color: c.onSecondaryContainer,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          )
                        : null,
                  );
                },
              ),
            ),
          );
          if (hasMore) {
            slivers.add(
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 4, pad, 24),
                sliver: SliverToBoxAdapter(
                  child: PadActionRow(
                    icon: Icons.expand_more_rounded,
                    title: '加载更多（已显示 ${filtered.length} / $totalCount）',
                    onTap: () => _setConsoleState(
                      () => _historyLimit += _Shelf._recentPageSize,
                    ),
                  ),
                ),
              ),
            );
          } else {
            slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 20)));
          }
        }

        return CustomScrollView(
          key: const PageStorageKey('console-2'),
          controller: _consoleHistoryCtrl,
          primary: false,
          slivers: slivers,
        );
      },
    );
  }

  List<JsonMap> _consoleUnifiedPlugins() {
    String pickNonEmpty(dynamic primary, dynamic fallback) {
      final a = (primary ?? '').toString().trim();
      if (a.isNotEmpty) return a;
      return (fallback ?? '').toString().trim();
    }

    final unified = <JsonMap>[];
    final seenPkgs = <String>{};
    for (final plugin in lib.plugins) {
      final pkg = (plugin['pkg'] ?? plugin['jar'] ?? '').toString();
      seenPkgs.add(pkg);
      JsonMap? repoMatch;
      for (final entry in _repoCatalogEntries) {
        if ((entry['pkg'] ?? '').toString() == pkg) {
          repoMatch = entry;
          break;
        }
      }
      unified.add({
        ...?repoMatch,
        ...plugin,
        'name': pickNonEmpty(plugin['name'], repoMatch?['name']),
        'pkg': pickNonEmpty(plugin['pkg'], repoMatch?['pkg']),
        'lang': pickNonEmpty(plugin['lang'], repoMatch?['lang']),
        'version': pickNonEmpty(plugin['version'], repoMatch?['version']),
        'repo': pickNonEmpty(plugin['repo'], repoMatch?['repo']),
        'iconPath': pickNonEmpty(plugin['iconPath'], repoMatch?['iconPath']),
        'iconUrl': pickNonEmpty(plugin['iconUrl'], repoMatch?['iconUrl']),
        'nsfw': _SourceControls._isNsfwEntry(plugin) ||
            (repoMatch != null && _SourceControls._isNsfwEntry(repoMatch)),
        '_installed': true,
        '_upgrade': repoMatch != null && lib.upgrade(repoMatch),
        '_repoEntry': repoMatch,
        '_localPlugin': plugin,
      });
    }
    for (final entry in _repoCatalogEntries) {
      final pkg = (entry['pkg'] ?? '').toString();
      if (seenPkgs.contains(pkg)) continue;
      if (!lib.showNsfw && _SourceControls._isNsfwEntry(entry)) continue;
      seenPkgs.add(pkg);
      unified.add({
        ...entry,
        '_installed': lib.package(entry) != null,
        '_upgrade': lib.upgrade(entry),
        '_repoEntry': entry,
      });
    }
    return unified;
  }

  Future<void> _consoleAddRepoPrompt() async {
    final raw = await showPadTextInputDialog(
      context: context,
      title: '添加插件仓库',
      subtitle: '输入 index.min.json 地址',
      hintText: 'https://example.com/extensions/index.min.json',
      confirmLabel: '添加',
    );
    if (!mounted || raw == null) return;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      _consoleNotice('请输入插件仓库地址');
      return;
    }
    await run(() async {
      final added = lib.addRepo(trimmed);
      await _loadRepoCatalogsInternal(showFeedback: false);
      if (mounted) _consoleNotice('已添加仓库：$added');
    });
  }

  Future<void> _consolePickPluginImportFormat() async {
    final mode = await showPadChoiceDialog<String>(
      context: context,
      title: '导入本地插件',
      options: const [
        (value: 'apk', label: '导入 APK', subtitle: 'Android 扩展安装包'),
        (value: 'jar', label: '导入 .jar', subtitle: '通用 JVM 扩展包'),
      ],
      current: _importMode,
    );
    if (!mounted || mode == null) return;
    _setConsoleState(() => _importMode = mode);
    await install(extensions: mode == 'apk' ? const ['apk'] : const ['jar']);
  }

  void _consoleUpdateAllPlugins(List<JsonMap> updatableItems) {
    if (updatableItems.isEmpty) {
      _consoleNotice('当前没有可更新的插件');
      return;
    }
    var count = 0;
    for (final item in updatableItems) {
      final repoEntry = item['_repoEntry'] as JsonMap?;
      if (repoEntry == null) continue;
      final name = (item['name'] ?? item['label'] ?? '未知插件').toString();
      count++;
      unawaited(
        lib.enqueueInstallEntry(repoEntry, isUpdate: true).then(
          (report) {
            if (mounted) {
              _consoleNotice(formatInstallResultNotice('已更新 $name', report));
            }
          },
          onError: (Object e) {
            if (mounted) _consoleNotice('更新 $name 失败：$e');
          },
        ),
      );
    }
    if (count > 0) _consoleNotice('已将 $count 个插件加入更新队列');
  }

  Widget _consoleBrowse() {
    final hidePins = prefs.browseHideFeedTab;
    final pinsFirst = prefs.browseFeedTabFirst && !hidePins;
    final subTabs = <({String key, String label, IconData icon})>[
      if (pinsFirst)
        (key: 'pins', label: '已置顶', icon: Icons.push_pin_rounded),
      (key: 'sources', label: '图源', icon: Icons.public_rounded),
      if (!hidePins && !pinsFirst)
        (key: 'pins', label: '已置顶', icon: Icons.push_pin_rounded),
      (key: 'plugins', label: '插件', icon: Icons.extension_rounded),
      (key: 'migrate', label: '迁移', icon: Icons.swap_horiz_rounded),
    ];
    final activeIdx = _consoleBrowseTab.clamp(0, subTabs.length - 1);
    final activeKey = subTabs[activeIdx].key;
    final isPlugins = activeKey == 'plugins';
    final isMigrate = activeKey == 'migrate';

    final unifiedPlugins = isPlugins ? _consoleUnifiedPlugins() : const <JsonMap>[];
    final repoFilterTrimmed = (_consoleExtRepoFilter ?? '').trim();
    final repoUrls = <String>{
      if (isPlugins) ...[
        for (final r in lib.repos)
          if ((r['url'] ?? '').toString().trim().isNotEmpty)
            r['url'].toString().trim(),
        for (final item in unifiedPlugins)
          if ((item['repo'] ?? '').toString().trim().isNotEmpty)
            item['repo'].toString().trim(),
        if (repoFilterTrimmed.isNotEmpty) repoFilterTrimmed,
      ],
    };
    final repoNames = buildExtensionRepoDisplayNames(repoUrls);
    final selectedExtLangs = prefs.selectedExtLangs;
    final selectedExtLangList = sortLangCodes(selectedExtLangs);
    final sourceSearchActive = _browseSearchController.text.trim().isNotEmpty;
    final pluginSearchActive = _extSearchCtrl.text.trim().isNotEmpty;

    final filterBadgeCount = isPlugins
        ? ((_extFilter != 'all' ? 1 : 0) +
            (repoFilterTrimmed.isNotEmpty ? 1 : 0) +
            (selectedExtLangList.isNotEmpty ? 1 : 0))
        : (isMigrate ? 0 : _sourceLangFilter.length);

    void openSourceMoreMenu() {
      _consoleRunMenu([
        (
          label: '全局搜索',
          icon: Icons.search_rounded,
          run: () => unawaited(_openGlobalSearchPage()),
        ),
        (
          label: '管理图源',
          icon: Icons.tune_rounded,
          run: () => unawaited(_manageSourcesDialog()),
        ),
        (
          label: '图源仓库',
          icon: Icons.cloud_outlined,
          run: () => unawaited(repositories()),
        ),
      ]);
    }

    void openPluginMoreMenu() {
      final updatableItems =
          unifiedPlugins.where((e) => e['_upgrade'] == true).toList();
      _consoleRunMenu([
        (
          label: '全局搜索',
          icon: Icons.search_rounded,
          run: () => unawaited(_openGlobalSearchPage()),
        ),
        (
          label: '添加仓库',
          icon: Icons.add_rounded,
          run: () => unawaited(_consoleAddRepoPrompt()),
        ),
        (
          label: '检测更新',
          icon: Icons.update_rounded,
          run: () {
            if (!busy) unawaited(_refreshAllRepoCatalogs());
          },
        ),
        (
          label: '全部更新 (${updatableItems.length})',
          icon: Icons.system_update_alt_rounded,
          run: () => _consoleUpdateAllPlugins(updatableItems),
        ),
        (
          label: '导入 APK/.jar',
          icon: Icons.file_open_outlined,
          run: () => unawaited(_consolePickPluginImportFormat()),
        ),
        (
          label: '管理仓库',
          icon: Icons.cloud_outlined,
          run: () => unawaited(repositories()),
        ),
        (
          label: '管理图源',
          icon: Icons.tune_rounded,
          run: () => unawaited(_manageSourcesDialog()),
        ),
      ]);
    }

    return LayoutBuilder(
      builder: (ctx, bounds) {
        final pad = _consolePadFor(bounds.maxWidth);
        final subTabWidgets = <Widget>[
          for (var i = 0; i < subTabs.length; i++)
            PadFilterChip(
              tileKey: ValueKey('console-browse-tab-${subTabs[i].key}'),
              label: subTabs[i].label,
              icon: subTabs[i].icon,
              selected: i == activeIdx,
              onTap: () => _setConsoleState(() => _consoleBrowseTab = i),
            ),
        ];
        final actionWidgets = <Widget>[
          if (isMigrate) ...[
            PadFilterChip(
              label: '搜索',
              icon: Icons.search_rounded,
              selected: false,
              onTap: _openGlobalSearchPage,
            ),
            PadFilterChip(
              label: '更多',
              icon: Icons.more_horiz_rounded,
              selected: false,
              onTap: () => _consoleRunMenu([
                (
                  label: '全局搜索',
                  icon: Icons.search_rounded,
                  run: () => unawaited(_openGlobalSearchPage()),
                ),
                (
                  label: '迁移中心',
                  icon: Icons.swap_horiz_rounded,
                  run: () {
                    if (!busy) unawaited(migrationCenter());
                  },
                ),
              ]),
            ),
          ] else ...[
            PadFilterChip(
              label: '搜索',
              icon: Icons.search_rounded,
              selected: isPlugins ? pluginSearchActive : sourceSearchActive,
              onTap: () => _consoleSearchPrompt(
                title: isPlugins ? '搜索插件' : '搜索图源',
                controller: isPlugins ? _extSearchCtrl : _browseSearchController,
              ),
            ),
            PadFilterChip(
              label: '筛选',
              icon: Icons.filter_list_rounded,
              count: filterBadgeCount > 0 ? filterBadgeCount : null,
              selected: filterBadgeCount > 0,
              onTap: isPlugins
                  ? () => unawaited(_showConsolePluginFilterDialog(
                        unifiedPlugins: unifiedPlugins,
                        repoUrls: repoUrls,
                        repoNames: repoNames,
                      ))
                  : () => unawaited(_showConsoleSourceFilterDialog()),
            ),
            PadFilterChip(
              label: '更多',
              icon: Icons.more_horiz_rounded,
              selected: false,
              onTap: isPlugins ? openPluginMoreMenu : openSourceMoreMenu,
            ),
          ],
        ];

        final headerSlivers = <Widget>[
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(pad, 14, pad, 10),
              child: bounds.maxWidth < 760
                  ? SizedBox(
                      height: 48,
                      child: ListView.separated(
                        key: const PageStorageKey('console-browse-subtabs'),
                        scrollDirection: Axis.horizontal,
                        itemCount: subTabWidgets.length + actionWidgets.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, i) => Center(
                          child: i < subTabWidgets.length
                              ? subTabWidgets[i]
                              : actionWidgets[i - subTabWidgets.length],
                        ),
                      ),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 48,
                            child: ListView.separated(
                              key: const PageStorageKey('console-browse-subtabs'),
                              scrollDirection: Axis.horizontal,
                              itemCount: subTabWidgets.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 8),
                              itemBuilder: (_, i) =>
                                  Center(child: subTabWidgets[i]),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        for (var i = 0; i < actionWidgets.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          actionWidgets[i],
                        ],
                      ],
                    ),
            ),
          ),
        ];

        final bodySlivers = switch (activeKey) {
          'pins' => _consoleBrowseSourcesSlivers(pad, pinsOnly: true),
          'plugins' => _consoleBrowsePluginsSlivers(
              pad,
              unified: unifiedPlugins,
              repoNames: repoNames,
            ),
          'migrate' => _consoleBrowseMigrationSlivers(pad),
          _ => _consoleBrowseSourcesSlivers(pad, pinsOnly: false),
        };

        return CustomScrollView(
          key: PageStorageKey('console-3-$activeKey'),
          controller: _consoleBrowseCtrl,
          primary: false,
          slivers: [...headerSlivers, ...bodySlivers],
        );
      },
    );
  }

  List<Widget> _consoleBrowseSourcesSlivers(
    double pad, {
    required bool pinsOnly,
  }) {
    final c = Theme.of(context).colorScheme;
    final pins = lib.pinnedSources;
    final hidden = lib.hiddenSources;
    final allSources = lib.sources
        .where(
          (s) => !hidden.contains(s['id']) && classicSourceEnabled(lib, s),
        )
        .toList()
      ..sort(
        (a, b) => (pins.contains(b['id']) ? 1 : 0)
            .compareTo(pins.contains(a['id']) ? 1 : 0),
      );
    final pluginsByJar = <String, JsonMap>{
      for (final plugin in lib.plugins)
        if (plugin['jar'] is String) plugin['jar'] as String: plugin,
    };
    final term = _browseSearchController.text.trim().toLowerCase();
    final hasQuery = term.isNotEmpty;
    final hasActiveFilters = hasQuery || _sourceLangFilter.isNotEmpty;

    final list = allSources
        .where(
          (s) =>
              (!pinsOnly || pins.contains(s['id'])) &&
              (_sourceLangFilter.isEmpty ||
                  _sourceLangFilter.contains(
                    normalizeLangCode(s['lang']?.toString()),
                  )) &&
              "${s['name']} ${s['lang']} ${s['id']}"
                  .toLowerCase()
                  .contains(term),
        )
        .toList();

    final slivers = <Widget>[];
    if (hasActiveFilters) {
      slivers.add(
        SliverToBoxAdapter(
          child: _consolePillStrip(
            pad,
            [
              if (hasQuery)
                PadFilterChip(
                  label: '搜索: ${_browseSearchController.text.trim()}',
                  icon: Icons.close_rounded,
                  selected: true,
                  onTap: () =>
                      _setConsoleState(() => _browseSearchController.clear()),
                ),
              for (final lang in sortLangCodes(_sourceLangFilter))
                PadFilterChip(
                  leading: LanguageFlagIcon(
                    lang: lang,
                    width: 18,
                    height: 12,
                  ),
                  label: langShortLabel(lang),
                  icon: Icons.close_rounded,
                  selected: true,
                  onTap: () =>
                      _setConsoleState(() => _sourceLangFilter.remove(lang)),
                ),
            ],
            storageKey: const PageStorageKey('console-source-active-filters'),
            bottom: 10,
          ),
        ),
      );
    }

    if (list.isEmpty) {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, 8, pad, 24),
          sliver: SliverToBoxAdapter(
            child: _consoleEmptyCard(
              icon: pinsOnly ? Icons.push_pin_outlined : Icons.public_rounded,
              title: pinsOnly ? '暂无置顶图源' : '没有可用图源',
              subtitle: pinsOnly
                  ? '在「图源」标签按 X 菜单即可置顶常用图源。'
                  : '请前往「插件」安装图源，或调整搜索/语言筛选。',
              ctaLabel: pinsOnly ? '查看全部图源' : '前往插件',
              onTap: () => _setConsoleState(() {
                final targetKey = pinsOnly ? 'sources' : 'plugins';
                final hidePins = prefs.browseHideFeedTab;
                final pinsFirst = prefs.browseFeedTabFirst && !hidePins;
                final keys = <String>[
                  if (pinsFirst) 'pins',
                  'sources',
                  if (!hidePins && !pinsFirst) 'pins',
                  'plugins',
                  'migrate',
                ];
                final idx = keys.indexOf(targetKey);
                if (idx >= 0) _consoleBrowseTab = idx;
              }),
              preferred: true,
            ),
          ),
        ),
      );
      return slivers;
    }

    slivers.add(
      SliverPadding(
        padding: EdgeInsets.fromLTRB(pad, 2, pad, 24),
        sliver: SliverGrid.builder(
          itemCount: list.length,
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 430,
            mainAxisExtent: 94,
            mainAxisSpacing: 14,
            crossAxisSpacing: 16,
          ),
          itemBuilder: (itemCtx, i) {
            final s = list[i];
            final id = s['id'] as String;
            final name = s['name'].toString();
            final lang = s['lang']?.toString() ?? '';
            final isPinned = pins.contains(id);
            final supportsLatest = lib.option('site.latest.$id') == '1';
            final ownerPlugin = pluginsByJar[s['jar']];
            final hasIcon = ownerPlugin != null &&
                (((ownerPlugin['iconPath'] ?? '').toString().trim().isNotEmpty) ||
                    ((ownerPlugin['iconUrl'] ?? '')
                        .toString()
                        .trim()
                        .isNotEmpty));

            Future<void> openSourceMenu() async {
              final items = <PadMenuItem>[
                (
                  label: '打开图源',
                  icon: Icons.open_in_new_rounded,
                  run: () => unawaited(
                    _openSourceBrowsePage(id, sourceName: name),
                  ),
                ),
                (
                  label: isPinned ? '取消置顶' : '置顶图源',
                  icon: isPinned
                      ? Icons.push_pin_outlined
                      : Icons.push_pin_rounded,
                  run: () {
                    lib.togglePinSource(id);
                    _consoleNotice(isPinned ? '已取消置顶 $name' : '已置顶 $name');
                  },
                ),
                (
                  label: '图源设置',
                  icon: Icons.settings_outlined,
                  run: () {
                    if (!busy) unawaited(_sourcePreferences(id));
                  },
                ),
                (
                  label: '隐藏图源',
                  icon: Icons.visibility_off_outlined,
                  run: () {
                    lib.toggleHideSource(id);
                    _consoleNotice('已隐藏 $name');
                  },
                ),
                (
                  label: '复制图源 ID',
                  icon: Icons.copy_outlined,
                  run: () {
                    unawaited(Clipboard.setData(ClipboardData(text: id)));
                    _consoleNotice('已复制图源 ID');
                  },
                ),
              ];
              final picked = await showPadMenu(
                context,
                items,
                active: '打开图源',
              );
              if (mounted &&
                  picked != null &&
                  XboxGamepadService.instance.console.value &&
                  !(prefs.appLockEnabled && !prefs.appUnlocked)) {
                picked.run();
              }
            }

            return PadTile(
              focusId: ValueKey('console-source-$id'),
              preferred: i == 0,
              borderRadius: 14,
              onTap: () => _openSourceBrowsePage(id, sourceName: name),
              onHold: openSourceMenu,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    hasIcon
                        ? _entryAvatar(ownerPlugin, size: 42)
                        : classicSourceIconFrame(itemCtx, size: 42),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.onSurface,
                              fontWeight: FontWeight.w600,
                              fontSize: 16.5,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              if (lang.isNotEmpty) ...[
                                LanguageFlagIcon(
                                  lang: lang,
                                  width: 18,
                                  height: 12,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  langShortLabel(lang),
                                  style: TextStyle(
                                    color: c.onSurfaceVariant,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                              if (supportsLatest) ...[
                                const SizedBox(width: 8),
                                classicMetaPill(itemCtx, '支持最新'),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (isPinned)
                      Icon(Icons.push_pin_rounded, size: 18, color: c.primary),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    return slivers;
  }

  List<Widget> _consoleBrowsePluginsSlivers(
    double pad, {
    required List<JsonMap> unified,
    required Map<String, String> repoNames,
  }) {
    if (!_repoCatalogAutoLoaded &&
        lib.repos.isNotEmpty &&
        _repoCatalogEntries.isEmpty &&
        !busy) {
      _repoCatalogAutoLoaded = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !busy &&
            lib.repos.isNotEmpty &&
            _repoCatalogEntries.isEmpty) {
          unawaited(_refreshAllRepoCatalogs(showFeedback: false));
        }
      });
    }

    final c = Theme.of(context).colorScheme;
    final selectedExtLangs = prefs.selectedExtLangs;
    final selectedExtLangList = sortLangCodes(selectedExtLangs);
    final repoFilterTrimmed = (_consoleExtRepoFilter ?? '').trim();
    final lowerTerm = _extSearchCtrl.text.trim().toLowerCase();
    final hasQuery = lowerTerm.isNotEmpty;

    final filtered = unified.where((item) {
      if (repoFilterTrimmed.isNotEmpty &&
          (item['repo'] ?? '').toString().trim() != repoFilterTrimmed) {
        return false;
      }
      if (selectedExtLangs.isNotEmpty &&
          !_SourceControls._entryLanguages(item)
              .map(normalizeLangCode)
              .any(selectedExtLangs.contains)) {
        return false;
      }
      final inst = item['_installed'] == true;
      final upg = item['_upgrade'] == true;
      final matchFilter = switch (_extFilter) {
        'installed' => inst,
        'update' => upg,
        'available' => !inst,
        _ => true,
      };
      if (!matchFilter) return false;
      if (!hasQuery) return true;
      final name = (item['name'] ?? item['label'] ?? '').toString();
      final pkg = (item['pkg'] ?? item['jar'] ?? '').toString();
      final lang = (item['lang'] ?? '').toString();
      final repoUrl = (item['repo'] ?? '').toString().trim();
      final repoName = repoUrl.isNotEmpty
          ? (repoNames[repoUrl] ?? extractExtensionRepoName(repoUrl))
          : '';
      return '$name $pkg $lang $repoName'.toLowerCase().contains(lowerTerm);
    }).toList();

    final hasActiveFilters = _extFilter != 'all' ||
        repoFilterTrimmed.isNotEmpty ||
        selectedExtLangList.isNotEmpty ||
        hasQuery;

    final statusFilterLabel = switch (_extFilter) {
      'installed' => '已安装',
      'update' => '有更新',
      'available' => '未安装',
      _ => '',
    };
    final activeRepoLabel = repoFilterTrimmed.isEmpty
        ? ''
        : ((repoNames[repoFilterTrimmed] ??
                    extractExtensionRepoName(repoFilterTrimmed))
                .isNotEmpty
            ? (repoNames[repoFilterTrimmed] ??
                extractExtensionRepoName(repoFilterTrimmed))
            : repoFilterTrimmed);

    final slivers = <Widget>[
      if (hasActiveFilters)
        SliverToBoxAdapter(
          child: _consolePillStrip(
            pad,
            [
              if (hasQuery)
                PadFilterChip(
                  label: '搜索: ${_extSearchCtrl.text.trim()}',
                  icon: Icons.close_rounded,
                  selected: true,
                  onTap: () => _setConsoleState(() => _extSearchCtrl.clear()),
                ),
              if (repoFilterTrimmed.isNotEmpty)
                PadFilterChip(
                  label: '仓库: $activeRepoLabel',
                  icon: Icons.close_rounded,
                  selected: true,
                  onTap: () =>
                      _setConsoleState(() => _consoleExtRepoFilter = null),
                ),
              if (_extFilter != 'all')
                PadFilterChip(
                  label: statusFilterLabel,
                  icon: Icons.close_rounded,
                  selected: true,
                  onTap: () => _setConsoleState(() => _extFilter = 'all'),
                ),
              for (final lang in selectedExtLangList)
                PadFilterChip(
                  leading: LanguageFlagIcon(
                    lang: lang,
                    width: 18,
                    height: 12,
                  ),
                  label: langShortLabel(lang),
                  icon: Icons.close_rounded,
                  selected: true,
                  onTap: () {
                    final next = Set<String>.from(selectedExtLangs)
                      ..remove(lang);
                    unawaited(prefs.setSelectedExtLangs(next));
                  },
                ),
            ],
            storageKey: const PageStorageKey('console-plugin-active-filters'),
            bottom: 10,
          ),
        ),
    ];

    if (_extNotice != null) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 10),
            child: PadTile(
              borderRadius: 12,
              onTap: () => _setConsoleState(() => _extNotice = null),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceContainerHighest.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _extNotice!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: c.primary),
                      ),
                    ),
                    Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: c.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (filtered.isEmpty) {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, 8, pad, 24),
          sliver: SliverToBoxAdapter(
            child: _consoleEmptyCard(
              icon: Icons.extension_outlined,
              title: unified.isEmpty ? '还没有插件' : '没有匹配的插件',
              subtitle: unified.isEmpty
                  ? '可添加插件仓库，或导入本地 APK / .jar 插件。'
                  : '尝试调整搜索词、语言或筛选条件。',
              ctaLabel: unified.isEmpty ? '添加仓库' : '显示全部插件',
              onTap: unified.isEmpty
                  ? () => unawaited(_consoleAddRepoPrompt())
                  : () {
                      _setConsoleState(() {
                        _extSearchCtrl.clear();
                        _extFilter = 'all';
                        _consoleExtRepoFilter = null;
                      });
                      unawaited(prefs.setSelectedExtLangs(const {}));
                    },
              preferred: true,
            ),
          ),
        ),
      );
      return slivers;
    }

    slivers.add(
      SliverPadding(
        padding: EdgeInsets.fromLTRB(pad, 2, pad, 24),
        sliver: SliverGrid.builder(
          itemCount: filtered.length,
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 460,
            mainAxisExtent: 108,
            mainAxisSpacing: 14,
            crossAxisSpacing: 16,
          ),
          itemBuilder: (itemCtx, i) {
            final item = filtered[i];
            final installed = item['_installed'] == true;
            final hasUpgrade = item['_upgrade'] == true;
            final localPlugin = item['_localPlugin'] as JsonMap?;
            final repoEntry = item['_repoEntry'] as JsonMap?;
            final name = (item['name'] ?? item['label'] ?? '未知插件').toString();
            final lang = (item['lang'] ?? '').toString().trim();
            final ver = (item['version'] ?? '').toString().trim();
            final repoUrl = (item['repo'] ?? '').toString().trim();
            final repoName = repoUrl.isNotEmpty
                ? (repoNames[repoUrl] ?? extractExtensionRepoName(repoUrl))
                : '';
            final isNsfw = _SourceControls._isNsfwEntry(item);
            final opKey = Library.pluginOpKey(
              pkg: item['pkg']?.toString(),
              jar: (localPlugin?['jar'] ?? repoEntry?['apk'])?.toString(),
            );
            final opState = lib.pluginOpState(opKey);

            void installOrUpdate({required bool isUpdate}) {
              if (repoEntry == null) return;
              unawaited(
                lib.enqueueInstallEntry(repoEntry, isUpdate: isUpdate).then(
                  (report) {
                    if (mounted) {
                      _consoleNotice(
                        formatInstallResultNotice(
                          '${isUpdate ? '已更新' : '已安装'} $name',
                          report,
                        ),
                      );
                    }
                  },
                  onError: (Object e) {
                    if (mounted) {
                      _consoleNotice('${isUpdate ? '更新' : '安装'} $name 失败：$e');
                    }
                  },
                ),
              );
            }

            void exportJar() {
              if (localPlugin == null || busy) return;
              unawaited(
                run(() async {
                  final file = await lib.exportPluginJar(
                    localPlugin['jar'] as String,
                    p.join(lib.home.path, 'exports'),
                    label: localPlugin['label'] as String?,
                  );
                  _consoleNotice('已导出到 ${file.path}');
                }),
              );
            }

            Future<void> uninstallPlugin() async {
              if (localPlugin == null) return;
              final ok = await showPadConfirmDialog(
                context: context,
                title: '卸载 $name？',
                message: '保留书架、文件和进度，卸载后在线章节不可用。',
                confirmLabel: '卸载',
                destructive: true,
              );
              if (!ok || !mounted) return;
              final jar = localPlugin['jar'] as String;
              unawaited(
                lib
                    .enqueueUninstall(
                      jar,
                      pkg: item['pkg']?.toString(),
                      name: name,
                    )
                    .then(
                  (_) {
                    if (mounted) _consoleNotice('已卸载 $name');
                  },
                  onError: (Object e) {
                    if (mounted) _consoleNotice('卸载 $name 失败：$e');
                  },
                ),
              );
            }

            Future<void> openPluginMenu() async {
              final items = <PadMenuItem>[
                if (hasUpgrade && repoEntry != null)
                  (
                    label: '更新插件',
                    icon: Icons.system_update_alt_rounded,
                    run: () => installOrUpdate(isUpdate: true),
                  )
                else if (!installed && repoEntry != null)
                  (
                    label: '安装插件',
                    icon: Icons.download_rounded,
                    run: () => installOrUpdate(isUpdate: false),
                  ),
                if (installed && localPlugin != null) ...[
                  (
                    label: '导出 .jar',
                    icon: Icons.file_download_outlined,
                    run: exportJar,
                  ),
                  (
                    label: '卸载插件',
                    icon: Icons.delete_outline_rounded,
                    run: () => unawaited(uninstallPlugin()),
                  ),
                ],
                (
                  label: '管理仓库',
                  icon: Icons.cloud_outlined,
                  run: () => unawaited(repositories()),
                ),
              ];
              final picked = await showPadMenu(
                context,
                items,
                active: items.first.label,
              );
              if (mounted &&
                  picked != null &&
                  XboxGamepadService.instance.console.value &&
                  !(prefs.appLockEnabled && !prefs.appUnlocked)) {
                picked.run();
              }
            }

            void primaryAction() {
              if (opState != null) {
                _consoleNotice('$name：${opState.label}');
                return;
              }
              if (hasUpgrade && repoEntry != null) {
                installOrUpdate(isUpdate: true);
              } else if (!installed && repoEntry != null) {
                installOrUpdate(isUpdate: false);
              } else {
                unawaited(openPluginMenu());
              }
            }

            Widget trailing;
            if (opState != null) {
              final isQueued = opState.phase == PluginOpPhase.queued;
              trailing = Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: c.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isQueued)
                      Icon(
                        Icons.schedule_rounded,
                        size: 14,
                        color: c.onSurfaceVariant,
                      )
                    else
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.primary,
                        ),
                      ),
                    const SizedBox(width: 6),
                    Text(
                      opState.label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              );
            } else if (hasUpgrade) {
              trailing = classicMetaPill(
                itemCtx,
                '更新',
                bg: c.tertiaryContainer,
                fg: c.onTertiaryContainer,
              );
            } else if (installed) {
              trailing = classicMetaPill(
                itemCtx,
                '已安装',
                bg: c.primaryContainer,
                fg: c.onPrimaryContainer,
              );
            } else {
              trailing = classicMetaPill(
                itemCtx,
                '安装',
                bg: c.primary,
                fg: c.onPrimary,
              );
            }

            return PadTile(
              preferred: i == 0,
              borderRadius: 14,
              onTap: primaryAction,
              onHold: openPluginMenu,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 40,
                          height: 40,
                          child: FittedBox(
                            fit: BoxFit.contain,
                            child: _entryAvatar(item, size: 40),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.onSurface,
                              fontWeight: FontWeight.w600,
                              fontSize: 15.5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        trailing,
                      ],
                    ),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          if (lang.isNotEmpty) ...[
                            LanguageFlagIcon(lang: lang, width: 18, height: 12),
                            const SizedBox(width: 6),
                            Text(
                              langShortLabel(lang),
                              style: TextStyle(
                                color: c.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          if (ver.isNotEmpty) ...[
                            classicMetaPill(itemCtx, 'v$ver'),
                            const SizedBox(width: 6),
                          ],
                          if (repoName.isNotEmpty) ...[
                            classicMetaPill(
                              itemCtx,
                              repoName,
                              bg: c.secondaryContainer.withValues(alpha: 0.65),
                              fg: c.onSecondaryContainer,
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (isNsfw)
                            classicMetaPill(
                              itemCtx,
                              '18+',
                              bg: c.errorContainer.withValues(alpha: 0.7),
                              fg: c.onErrorContainer,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    return slivers;
  }

  List<Widget> _consoleBrowseMigrationSlivers(double pad) {
    final groups = <String, List<JsonMap>>{};
    for (final b in lib.rows(
      'SELECT * FROM books WHERE favorite=1 AND id IN (${lib.visibleBookIdsSql}) ORDER BY title',
    )) {
      if (b['source'] == 'local') continue;
      (groups[b['source']] ??= []).add(b);
    }

    final slivers = <Widget>[
      SliverPadding(
        padding: EdgeInsets.fromLTRB(pad, 2, pad, 12),
        sliver: SliverToBoxAdapter(
          child: PadActionRow(
            preferred: true,
            icon: Icons.swap_horiz_rounded,
            title: '迁移中心',
            subtitle: '批量或逐本迁移收藏漫画到其他图源',
            onTap: busy ? null : migrationCenter,
          ),
        ),
      ),
    ];

    if (groups.isEmpty) {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, 4, pad, 24),
          sliver: SliverToBoxAdapter(
            child: _consoleEmptyCard(
              icon: Icons.swap_horiz_rounded,
              title: '暂无可迁移的在线漫画',
              subtitle: '收藏在线图源漫画后，可在此快速迁移至其他图源。',
              onTap: () {
                if (!busy) unawaited(migrationCenter());
              },
              preferred: false,
            ),
          ),
        ),
      );
      return slivers;
    }

    for (final g in groups.entries) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad, 6, pad, 6),
            child: PadSectionHeader(
              title: _sourceDisplayLabel(g.value.first),
              subtitle: '${g.value.length} 本',
            ),
          ),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(pad, 2, pad, 12),
          sliver: SliverGrid.builder(
            itemCount: g.value.length,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 430,
              mainAxisExtent: 100,
              mainAxisSpacing: 14,
              crossAxisSpacing: 16,
            ),
            itemBuilder: (itemCtx, i) {
              final b = g.value[i];
              return _padCard(
                b['title']?.toString() ?? '',
                Icons.swap_horiz_rounded,
                () => _openMigrateMangaPage(b),
                hold: () => detail(b),
                onQuickPreview: () => _openConsoleQuickPreview(
                  b,
                  onRead: () => _quickRead(b, lib.chapters(b['id'] as int)),
                ),
                subtitle: 'A 迁移 · X 详情',
                cover: classicCoverThumb(
                  itemCtx,
                  lib,
                  b,
                  width: 82,
                  height: 100,
                  radius: 0,
                ),
              );
            },
          ),
        ),
      );
    }
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 16)));
    return slivers;
  }

  Widget _consoleMore() {
    final downloadedStats = lib.rows(
      'SELECT count(DISTINCT book) books, count(*) chapters FROM chapters WHERE offline IS NOT NULL AND book IN (${lib.visibleBookIdsSql})',
    ).single;
    final downloadedBooksCount = downloadedStats['books'] as int;
    final downloadedChapters = downloadedStats['chapters'] as int;
    final catCount = lib.categories
        .where(
          (name) =>
              lib.hiddenCategoriesUnlocked ||
              lib.categoryMeta(name)['isHidden'] != true,
        )
        .length;
    final errCount = lib.updateErrors.length;
    final sourceCount = lib.sources
        .where(
          (s) =>
              !lib.hiddenSources.contains(s['id']) &&
              classicSourceEnabled(lib, s),
        )
        .length;

    void openDownloadSettings() {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const SettingsPage(
            initialSectionId: 'download_update',
          ),
        ),
      );
    }

    Widget sectionGrid(double pad, String title, List<Widget> items) {
      return SliverPadding(
        padding: EdgeInsets.fromLTRB(pad, 6, pad, 10),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PadSectionHeader(title: title),
              LayoutBuilder(
                builder: (_, rowBounds) {
                  if (rowBounds.maxWidth < 760) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: items,
                    );
                  }
                  final half = (items.length + 1) ~/ 2;
                  final left = items.sublist(0, half);
                  final right = items.sublist(half);
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: left,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: right,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (ctx, bounds) {
        final pad = _consolePadFor(bounds.maxWidth);
        return CustomScrollView(
          controller: _consoleMoreCtrl,
          primary: false,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(pad, 18, pad, 8),
                child: _consoleHeaderTitle(ctx, '更多'),
              ),
            ),
            sectionGrid(pad, '隐私与离线', [
              PadSwitchRow(
                preferred: true,
                icon: Icons.offline_pin_outlined,
                title: '仅限已下载内容',
                subtitle: '开启后仅在书架显示已下载章节的作品',
                value: lib.downloadedOnly,
                onChanged: lib.setDownloadedOnly,
              ),
              PadSwitchRow(
                icon: Icons.visibility_off_outlined,
                title: '无痕模式',
                subtitle: '开启后暂停记录阅读历史与进度',
                value: prefs.incognitoMode,
                onChanged: prefs.setIncognitoMode,
              ),
              if (prefs.appLockEnabled)
                PadActionRow(
                  icon: Icons.lock_outline_rounded,
                  title: '应用锁',
                  subtitle: '立即锁定应用',
                  onTap: prefs.lockAppNow,
                ),
            ]),
            sectionGrid(pad, '下载管理', [
              PadActionRow(
                icon: Icons.downloading_outlined,
                title: '下载队列',
                subtitle: lib.downloadQueue.isEmpty
                    ? '当前队列为空'
                    : '${lib.downloadsPaused ? '已暂停' : '下载中'} · 共 ${lib.downloadQueue.length} 项任务',
                onTap: _openDownloadQueuePage,
              ),
              PadActionRow(
                icon: Icons.download_done_rounded,
                title: '已下载漫画',
                subtitle: '$downloadedBooksCount 部作品 · $downloadedChapters 话',
                onTap: _openDownloadedMangasPage,
              ),
              PadActionRow(
                icon: Icons.tune_rounded,
                title: '下载与更新设置',
                subtitle: '并发、自动下载与更新策略',
                onTap: openDownloadSettings,
              ),
            ]),
            sectionGrid(pad, '书架工具', [
              PadActionRow(
                icon: Icons.label_outline_rounded,
                title: '分类管理',
                subtitle: '管理 $catCount 个书架分类',
                onTap: () => categories(),
              ),
              PadActionRow(
                icon: Icons.insights_rounded,
                title: '统计',
                subtitle: '藏书概览、阅读进度与分类分布',
                onTap: _openStatsPage,
              ),
              PadActionRow(
                icon: Icons.error_outline_rounded,
                title: '库更新错误',
                subtitle: errCount == 0
                    ? '暂无更新失败记录'
                    : '$errCount 条更新失败记录',
                onTap: _openUpdateErrorsPage,
              ),
              PadActionRow(
                icon: Icons.calendar_month_rounded,
                title: '更新日历',
                subtitle: '按日期查看更新预测',
                onTap: _openUpdateCalendarPage,
              ),
              PadActionRow(
                icon: Icons.copy_all_outlined,
                title: '重复漫画检测',
                subtitle: '查找并合并重复作品',
                onTap: duplicatesPanel,
              ),
            ]),
            sectionGrid(pad, '备份与同步', [
              PadActionRow(
                icon: Icons.cloud_sync_outlined,
                title: '备份与同步',
                subtitle: 'WebDAV、KOReader、追踪器与定时任务',
                onTap: _openSyncBackupPage,
              ),
              PadActionRow(
                icon: Icons.restore_rounded,
                title: '导入旧书架备份',
                subtitle: '从 Tachiyomi / Suwayomi 备份添加收藏、章节和进度',
                onTap: () => unawaited(_importLegacyBackup()),
              ),
              PadActionRow(
                icon: Icons.folder_zip_outlined,
                title: '导入本地 CBZ / ZIP',
                subtitle: '选择本地压缩包漫画文件导入书架',
                onTap: () => unawaited(importBooks(false)),
              ),
              PadActionRow(
                icon: Icons.create_new_folder_outlined,
                title: '导入本地文件夹',
                subtitle: '选择包含漫画图片的本地文件夹导入书架',
                onTap: () => unawaited(importBooks(true)),
              ),
              PadActionRow(
                icon: Icons.cloud_outlined,
                title: '图源仓库',
                subtitle: '已添加 ${lib.repos.length} 个仓库',
                onTap: repositories,
              ),
              PadActionRow(
                icon: Icons.public_rounded,
                title: '图源管理',
                subtitle: '当前可用 $sourceCount 个图源',
                onTap: _manageSourcesDialog,
              ),
            ]),
            sectionGrid(pad, '系统', [
              PadActionRow(
                icon: Icons.dashboard_customize_outlined,
                title: '自定义快捷菜单',
                subtitle: '调整手柄菜单项与顺序',
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => const PadQuickMenuEditor(),
                ),
              ),
              PadActionRow(
                icon: Icons.view_carousel_outlined,
                title: '自定义导航栏顺序',
                subtitle: formatNavTabOrder(prefs.navTabOrder),
                onTap: () => showNavTabOrderDialog(context),
              ),
              PadActionRow(
                icon: Icons.cleaning_services_outlined,
                title: '清理缓存',
                subtitle: '章节图片、封面缩略图与残留插件',
                onTap: _consoleClearCacheDialog,
              ),
              PadActionRow(
                icon: Icons.settings_rounded,
                title: '设置',
                subtitle: '主题、阅读器、手柄与隐私选项',
                onTap: _openSettings,
              ),
              PadActionRow(
                icon: Icons.mouse_rounded,
                title: '鼠标模式',
                subtitle: '切换回桌面键鼠界面',
                onTap: () => XboxGamepadService.instance.chooseConsole(false),
              ),
            ]),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        );
      },
    );
  }
}
