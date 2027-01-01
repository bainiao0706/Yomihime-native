part of 'comic_reading_page.dart';

extension ConsoleReaderOverlay on ComicReadingPage {
  Widget buildConsoleReaderPill(
    ComicReadingPageLogic logic,
    BuildContext context,
  ) {
    return Positioned(
      left: 14,
      right: 14,
      bottom: 14,
      child: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.bottomLeft,
          child: StateBuilder<ComicReadingPageLogic>(
            id: "ConsoleReader",
            builder: (logic) {
              Widget child;
              if (logic.consoleMenuOpen) {
                child = const SizedBox.shrink(key: ValueKey('console-pill-off'));
              } else {
                final c = Theme.of(context).colorScheme;
                final total = logic.urls.length;
                final pct = total > 0
                    ? ((logic.index / total) * 100).clamp(0, 100).round()
                    : 0;
                final chName = readingData.hasEp && readingData.eps != null
                    ? readingData.eps!.values.elementAtOrNull(logic.order - 1)
                    : null;
                final progress = logic.isLoading
                    ? '加载中'.tl
                    : total > 0
                        ? '${chName != null && chName.isNotEmpty ? "$chName · " : ""}${logic.index}/$total ($pct%)'
                        : 'P${logic.index}';
                child = GestureDetector(
                  key: const ValueKey('console-pill-on'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => logic.openConsoleMenu(tab: 0),
                  child: Material(
                    color: Colors.black.withValues(alpha: 0.62),
                    borderRadius: BorderRadius.circular(99),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              progress,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: c.primary,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                XboxLogoIcon(size: 13, color: c.onPrimary),
                                const SizedBox(width: 4),
                                Text(
                                  'Xbox',
                                  style: TextStyle(
                                    color: c.onPrimary,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 5),
                          const Flexible(
                            child: Text(
                              '菜单 · RS 缩放 · LS 平移',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }
              return AnimatedSwitcher(
                duration: AppMotion.quick(context),
                switchInCurve: AppMotion.morphIn,
                switchOutCurve: AppMotion.morphOut,
                child: child,
              );
            },
          ),
        ),
      ),
    );
  }

  Widget buildConsoleReaderOverlay(
    ComicReadingPageLogic logic,
    BuildContext context,
  ) {
    return Positioned.fill(
      child: StateBuilder<ComicReadingPageLogic>(
        id: "ConsoleReader",
        builder: (logic) => _AnimatedConsoleReaderOverlay(
          open: logic.consoleMenuOpen,
          page: this,
          logic: logic,
        ),
      ),
    );
  }
}

class _AnimatedConsoleReaderOverlay extends StatefulWidget {
  const _AnimatedConsoleReaderOverlay({
    required this.open,
    required this.page,
    required this.logic,
  });

  final bool open;
  final ComicReadingPage page;
  final ComicReadingPageLogic logic;

  @override
  State<_AnimatedConsoleReaderOverlay> createState() =>
      _AnimatedConsoleReaderOverlayState();
}

class _AnimatedConsoleReaderOverlayState
    extends State<_AnimatedConsoleReaderOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    value: widget.open ? 1.0 : 0.0,
    duration: const Duration(milliseconds: 250),
    reverseDuration: const Duration(milliseconds: 185),
  );

  @override
  void initState() {
    super.initState();
    _ctrl.addStatusListener((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant _AnimatedConsoleReaderOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open != widget.open) {
      final reduced = MediaQuery.disableAnimationsOf(context);
      if (reduced) {
        _ctrl.value = widget.open ? 1.0 : 0.0;
      } else if (widget.open) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.open && _ctrl.isDismissed) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      ignoring: !widget.open,
      child: ExcludeFocus(
        excluding: !widget.open,
        child: _ConsoleReaderOverlayView(
          page: widget.page,
          logic: widget.logic,
          animation: _ctrl,
        ),
      ),
    );
  }
}

class _ConsoleReaderOverlayView extends StatelessWidget {
  const _ConsoleReaderOverlayView({
    required this.page,
    required this.logic,
    required this.animation,
  });

  final ComicReadingPage page;
  final ComicReadingPageLogic logic;
  final Animation<double> animation;

  ReadingData get data => page.readingData;

  bool get _isReversed =>
      logic.readingMethod == ReadingMethod.rightToLeft ||
      logic.readingMethod == ReadingMethod.twoPageReversed;

  String _readingModeLabel(ReadingMethod method) => switch (method) {
        ReadingMethod.leftToRight => '从左至右'.tl,
        ReadingMethod.rightToLeft => '从右至左'.tl,
        ReadingMethod.topToBottom => '从上至下'.tl,
        ReadingMethod.topToBottomContinuously => '从上至下(连续)'.tl,
        ReadingMethod.twoPage => '双页'.tl,
        ReadingMethod.twoPageReversed => '双页(反向)'.tl,
      };

  String _currentChapterLabel() {
    if (!data.hasEp || data.eps == null || data.eps!.isEmpty) return '';
    return data.eps!.values.elementAtOrNull(logic.order - 1) ??
        'E${logic.order}';
  }

  String _progressText() {
    final total = logic.urls.length;
    if (logic.isLoading) return '加载中'.tl;
    if (total <= 0) return 'P${logic.index}';
    final pct = ((logic.index / total) * 100).clamp(0, 100).round();
    if (data.hasEp && logic.order > 0) {
      return 'E${logic.order} · ${logic.index}/$total · $pct%';
    }
    return '${logic.index}/$total · $pct%';
  }

  String _shortProgressText() {
    final total = logic.urls.length;
    if (logic.isLoading) return '加载中'.tl;
    if (total <= 0) return 'P${logic.index}';
    final pct = ((logic.index / total) * 100).clamp(0, 100).round();
    return '${logic.index} / $total ($pct%)';
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final enhanceEnabled = ImageEnhanceShader.instance.isEnabled ||
        (appdata.settings.length > ImageEnhanceShader.enabledSettingIndex &&
            appdata.settings[ImageEnhanceShader.enabledSettingIndex] == '1');

    final fade = CurvedAnimation(
      parent: animation,
      curve: AppMotion.morphIn,
      reverseCurve: AppMotion.morphOut,
    );
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: logic.closeConsoleMenu,
              child: FadeTransition(
                opacity: fade,
                child: ColoredBox(color: Colors.black.withValues(alpha: 0.35)),
              ),
            ),
          ),
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 820;
                final drawerWidth = wide
                    ? 460.0
                    : math
                        .min(constraints.maxWidth - 16, 460.0)
                        .clamp(240.0, 460.0);
                final leftWidth = wide ? constraints.maxWidth - drawerWidth : 0.0;

                return Stack(
                  children: [
                    if (wide) ...[
                      Positioned(
                        top: 16,
                        left: 16,
                        width: math.max(0, leftWidth - 32),
                        child: SafeArea(
                          right: false,
                          bottom: false,
                          child: FadeTransition(
                            opacity: fade,
                            child: _buildTopHud(context, c, enhanceEnabled),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 14,
                        left: 16,
                        width: math.max(0, leftWidth - 32),
                        child: SafeArea(
                          top: false,
                          right: false,
                          child: FadeTransition(
                            opacity: fade,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _buildScrubberBar(context, c),
                                const SizedBox(height: 10),
                                _buildKeyHintStrip(context, c),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                    Positioned(
                      top: 0,
                      bottom: 0,
                      right: 0,
                      width: drawerWidth,
                      child: AppMotionDrawerTransition(
                        animation: animation,
                        fromLeft: false,
                        child: _buildDrawer(context, c, wide: wide),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopHud(
    BuildContext context,
    ColorScheme c,
    bool enhanceEnabled,
  ) {
    final chapter = _currentChapterLabel();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: c.surface.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            data.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: c.onSurface,
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (chapter.isNotEmpty)
                Text(
                  chapter,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                ),
              _hudPill(
                c,
                _shortProgressText(),
                c.primaryContainer,
                c.onPrimaryContainer,
              ),
              _hudPill(
                c,
                _readingModeLabel(logic.readingMethod),
                c.surfaceContainerHighest,
                c.onSurface,
              ),
              _hudPill(
                c,
                enhanceEnabled
                    ? (logic.consoleCompareOriginal ? '增强 · 原图对比' : '图像增强开')
                    : '图像增强关',
                enhanceEnabled
                    ? c.secondaryContainer
                    : c.surfaceContainerHighest,
                enhanceEnabled ? c.onSecondaryContainer : c.onSurfaceVariant,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _hudPill(ColorScheme c, String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: fg,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildScrubberBar(BuildContext context, ColorScheme c) {
    final total = logic.urls.length;
    final progress = total > 0 ? (logic.index / total).clamp(0.0, 1.0) : 0.0;
    final reversed = _isReversed;

    Widget navBtn({
      required String label,
      IconData? icon,
      required VoidCallback onTap,
      bool enabled = true,
    }) {
      return PadTile(
        onTap: enabled ? onTap : () {},
        child: Opacity(
          opacity: enabled ? 1.0 : 0.4,
          child: Container(
            constraints: const BoxConstraints(minWidth: 40, minHeight: 42),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: icon != null
                ? Icon(icon, size: 20, color: c.onSurface)
                : Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      color: c.onSurface,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
        ),
      );
    }

    final hasPrevCh = data.hasEp && logic.order > 1;
    final hasNextCh = data.hasEp && logic.order < (data.eps?.length ?? 1);
    final hasPages = total > 0 && !logic.isLoading;

    void stepPages(int delta) {
      if (!hasPages) return;
      logic.jumpToPage((logic.index + delta).clamp(1, total), true);
      logic.update(["ConsoleReader"]);
    }

    void jumpFirst() {
      if (!hasPages) return;
      logic.jumpToPage(1, true);
      logic.update(["ConsoleReader"]);
    }

    void jumpLast() {
      if (!hasPages) return;
      logic.jumpToPage(total, true);
      logic.update(["ConsoleReader"]);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: c.surface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: logic.isLoading ? null : progress,
                    minHeight: 8,
                    color: c.primary,
                    backgroundColor: c.surfaceContainerHighest,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                _progressText(),
                style: TextStyle(
                  color: c.onSurface,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                navBtn(
                  label: reversed ? '末页' : '首页',
                  enabled: hasPages &&
                      (reversed ? logic.index < total : logic.index > 1),
                  onTap: reversed ? jumpLast : jumpFirst,
                ),
                const SizedBox(width: 6),
                if (data.hasEp) ...[
                  navBtn(
                    label: reversed ? '下一话' : '上一话',
                    enabled: reversed ? hasNextCh : hasPrevCh,
                    onTap: () {
                      if (reversed) {
                        logic.jumpToNextChapter();
                      } else {
                        logic.jumpToLastChapter();
                      }
                      logic.update(["ConsoleReader"]);
                    },
                  ),
                  const SizedBox(width: 6),
                ],
                navBtn(
                  label: reversed ? '+5' : '-5',
                  enabled: hasPages,
                  onTap: () => stepPages(reversed ? 5 : -5),
                ),
                const SizedBox(width: 6),
                navBtn(
                  label: '上一页',
                  icon: Icons.chevron_left_rounded,
                  enabled: hasPages,
                  onTap: () {
                    reversed ? logic.jumpToNextPage() : logic.jumpToLastPage();
                    logic.update(["ConsoleReader"]);
                  },
                ),
                const SizedBox(width: 6),
                navBtn(
                  label: '下一页',
                  icon: Icons.chevron_right_rounded,
                  enabled: hasPages,
                  onTap: () {
                    reversed ? logic.jumpToLastPage() : logic.jumpToNextPage();
                    logic.update(["ConsoleReader"]);
                  },
                ),
                const SizedBox(width: 6),
                navBtn(
                  label: reversed ? '-5' : '+5',
                  enabled: hasPages,
                  onTap: () => stepPages(reversed ? -5 : 5),
                ),
                if (data.hasEp) ...[
                  const SizedBox(width: 6),
                  navBtn(
                    label: reversed ? '上一话' : '下一话',
                    enabled: reversed ? hasPrevCh : hasNextCh,
                    onTap: () {
                      if (reversed) {
                        logic.jumpToLastChapter();
                      } else {
                        logic.jumpToNextChapter();
                      }
                      logic.update(["ConsoleReader"]);
                    },
                  ),
                ],
                const SizedBox(width: 6),
                navBtn(
                  label: reversed ? '首页' : '末页',
                  enabled: hasPages &&
                      (reversed ? logic.index > 1 : logic.index < total),
                  onTap: reversed ? jumpFirst : jumpLast,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKeyHintStrip(BuildContext context, ColorScheme c) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: c.surface.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(14),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PadKeyHint('LB / RB', '切栏', c.onSurface),
            PadKeyHint('A', '确认', c.primary),
            const PadKeyHint('B', '关闭', Color(0xffff9a99)),
            PadKeyHint('Xbox', '开关菜单', c.onSurface),
            PadKeyHint('RS', '缩放', c.onSurface),
            PadKeyHint('LS', '平移', c.onSurface),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawer(
    BuildContext context,
    ColorScheme c, {
    required bool wide,
  }) {
    const tabs = [
      (label: '阅读', icon: Icons.menu_book_rounded),
      (label: '画质', icon: Icons.auto_fix_high_rounded),
      (label: '章节', icon: Icons.format_list_bulleted_rounded),
      (label: '更多', icon: Icons.tune_rounded),
      (label: 'AI翻译', icon: Icons.translate_rounded),
    ];

    return Material(
      color: c.surface.withValues(alpha: 0.96),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.horizontal(left: Radius.circular(24)),
        side: BorderSide(color: c.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        left: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 14, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          wide ? '阅读菜单' : data.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    color: c.onSurface,
                                    fontWeight: FontWeight.w700,
                                  ),
                        ),
                        if (!wide)
                          Text(
                            _progressText(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: c.onSurfaceVariant,
                                    ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  PadTile(
                    onTap: logic.closeConsoleMenu,
                    child: Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: c.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.close_rounded, color: c.onSurface),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  for (var i = 0; i < tabs.length; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    Expanded(
                      child: PadTile(
                        preferred: logic.consoleMenuTab == i,
                        onTap: () {
                          logic.consoleMenuTab = i;
                          logic.update(["ConsoleReader"]);
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 46),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: logic.consoleMenuTab == i
                                ? c.primaryContainer
                                : c.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  tabs[i].icon,
                                  size: 16,
                                  color: logic.consoleMenuTab == i
                                      ? c.onPrimaryContainer
                                      : c.onSurfaceVariant,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  tabs[i].label,
                                  maxLines: 1,
                                  style: TextStyle(
                                    color: logic.consoleMenuTab == i
                                        ? c.onPrimaryContainer
                                        : c.onSurface,
                                    fontSize: 13.5,
                                    fontWeight: logic.consoleMenuTab == i
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: switch (logic.consoleMenuTab) {
                0 => _ConsoleReadingTab(page: page, logic: logic),
                1 => _ConsoleEnhanceTab(logic: logic),
                2 => _ConsoleChapterTab(page: page, logic: logic),
                3 => _ConsoleMoreTab(page: page, logic: logic),
                _ => _ConsoleTranslationTab(page: page, logic: logic),
              },
            ),
            if (!wide)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                child: _buildKeyHintStrip(context, c),
              ),
          ],
        ),
      ),
    );
  }
}

Widget _consoleSectionHeader(BuildContext context, String label) {
  final c = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: c.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
    ),
  );
}

class _ConsoleReadingTab extends StatelessWidget {
  const _ConsoleReadingTab({required this.page, required this.logic});

  final ComicReadingPage page;
  final ComicReadingPageLogic logic;

  ReadingData get data => page.readingData;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final s = appdata.appSettings;
    final currentMode =
        int.tryParse(logic._safeReaderSetting(9, fallback: '1')) ?? 1;
    final isTwoPage = currentMode == 5 || currentMode == 6;
    const modes = [
      (value: 1, label: '从左至右'),
      (value: 2, label: '从右至左'),
      (value: 3, label: '从上至下'),
      (value: 4, label: '从上至下(连续)'),
      (value: 5, label: '双页'),
      (value: 6, label: '双页(反向)'),
    ];
    final fitIndex =
        (int.tryParse(logic._safeReaderSetting(41, fallback: '0')) ?? 0)
            .clamp(0, 2);
    const fitLabels = ['容纳', '适应宽度', '适应高度'];
    final autoTurnSec =
        (int.tryParse(logic._safeReaderSetting(33, fallback: '3')) ?? 3)
            .clamp(1, 20);
    final singleFirst =
        appdata.implicitData.length > 1 && appdata.implicitData[1] == '1';
    final limitMaxWidth = logic._safeReaderSetting(43, fallback: '1') == '1';
    final sidePadding = s.readerWebtoonSidePadding.clamp(0, 75);
    final continuousGap = s.readerContinuousPageGap.clamp(0.0, 48.0).round();
    final dualGap = s.readerDualPageGap.clamp(0, 48);

    void notifyAppSettings() {
      logic._safeUpdateSettings();
      logic.update(["ConsoleReader"]);
      logic.update();
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
      children: [
        _consoleSectionHeader(context, '阅读模式'),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mode in modes)
              PadTile(
                onTap: () => logic.applyReadingMode(mode.value),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 46),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: currentMode == mode.value
                        ? c.primaryContainer
                        : c.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    mode.label,
                    style: TextStyle(
                      color: currentMode == mode.value
                          ? c.onPrimaryContainer
                          : c.onSurface,
                      fontWeight: currentMode == mode.value
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (isTwoPage)
          PadSwitchRow(
            title: '首页显示单张图片',
            icon: Icons.filter_1_rounded,
            value: singleFirst,
            onChanged: (v) {
              if (appdata.implicitData.length > 1) {
                appdata.implicitData[1] = v ? '1' : '0';
                logic._safeWriteData();
              }
              logic.applyReadingMode(currentMode);
            },
          ),
        if (logic.readingMethod != ReadingMethod.topToBottomContinuously)
          PadActionRow(
            title: '图片缩放',
            icon: Icons.fit_screen_rounded,
            trailingText: fitLabels[fitIndex],
            onTap: () async {
              final chosen = await showPadChoiceDialog<int>(
                context: context,
                title: '图片缩放',
                current: fitIndex,
                options: const [
                  (value: 0, label: '容纳', subtitle: '完整显示整页'),
                  (value: 1, label: '适应宽度', subtitle: '撑满水平宽度'),
                  (value: 2, label: '适应高度', subtitle: '撑满垂直高度'),
                ],
              );
              if (chosen == null) return;
              logic._safeSetReaderSetting(41, chosen.toString());
              logic._safeUpdateSettings();
              logic.maybePhotoViewController?.resetWithNewBoxFit(switch (chosen) {
                1 => BoxFit.fitWidth,
                2 => BoxFit.fitHeight,
                _ => BoxFit.contain,
              });
              logic.update(["ConsoleReader"]);
            },
          ),
        PadActionRow(
          title: '重置缩放',
          icon: Icons.zoom_out_map_rounded,
          onTap: () => logic._resetReaderZoom(),
        ),
        _consoleSectionHeader(context, '布局与宽图'),
        PadSwitchRow(
          title: '裁剪边缘',
          icon: Icons.crop_outlined,
          value: s.readerCropBorders,
          onChanged: (v) {
            s.readerCropBorders = v;
            notifyAppSettings();
          },
        ),
        PadStepperRow(
          title: '条漫左右边距',
          valueLabel: '$sidePadding%',
          progress: sidePadding / 75.0,
          onDecrement: sidePadding <= 0
              ? null
              : () {
                  s.readerWebtoonSidePadding = (sidePadding - 5).clamp(0, 75);
                  notifyAppSettings();
                },
          onIncrement: sidePadding >= 75
              ? null
              : () {
                  s.readerWebtoonSidePadding = (sidePadding + 5).clamp(0, 75);
                  notifyAppSettings();
                },
        ),
        PadStepperRow(
          title: '连续页间距',
          valueLabel: '${continuousGap}px',
          progress: continuousGap / 48.0,
          onDecrement: continuousGap <= 0
              ? null
              : () {
                  s.readerContinuousPageGap =
                      (continuousGap - 4).clamp(0, 48).toDouble();
                  notifyAppSettings();
                },
          onIncrement: continuousGap >= 48
              ? null
              : () {
                  s.readerContinuousPageGap =
                      (continuousGap + 4).clamp(0, 48).toDouble();
                  notifyAppSettings();
                },
        ),
        PadStepperRow(
          title: '双页间距',
          valueLabel: '${dualGap}px',
          progress: dualGap / 48.0,
          onDecrement: dualGap <= 0
              ? null
              : () {
                  s.readerDualPageGap = (dualGap - 4).clamp(0, 48);
                  notifyAppSettings();
                },
          onIncrement: dualGap >= 48
              ? null
              : () {
                  s.readerDualPageGap = (dualGap + 4).clamp(0, 48);
                  notifyAppSettings();
                },
        ),
        PadSwitchRow(
          title: '限制最大图片宽度',
          icon: Icons.width_normal_outlined,
          value: limitMaxWidth,
          onChanged: (v) {
            logic._safeSetReaderSetting(43, v ? '1' : '0');
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '拆分宽页',
          subtitle: '连续模式下将宽图拆分为两页纵向显示',
          icon: Icons.vertical_split_outlined,
          value: s.readerSplitWidePages,
          onChanged: (v) {
            s.readerSplitWidePages = v;
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '旋转宽页',
          subtitle: '将横向宽图自动旋转 90° 适应竖屏',
          icon: Icons.rotate_90_degrees_cw_outlined,
          value: s.readerRotateWidePages,
          onChanged: (v) {
            s.readerRotateWidePages = v;
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '自动条漫',
          subtitle: '检测到长条图时自动切换为连续条漫',
          icon: Icons.view_day_outlined,
          value: s.readerAutoWebtoonMode,
          onChanged: (v) {
            s.readerAutoWebtoonMode = v;
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '自动切换单双页',
          subtitle: '根据窗口宽高比自动切换单页与双页模式',
          icon: Icons.aspect_ratio_outlined,
          value: s.readerAutoSwitchTwoPage,
          onChanged: (v) {
            s.readerAutoSwitchTwoPage = v;
            notifyAppSettings();
          },
        ),
        _consoleSectionHeader(context, '自动翻页与导航'),
        PadSwitchRow(
          title: '自动翻页',
          icon: Icons.play_circle_outline_rounded,
          value: logic.runningAutoPageTurning,
          onChanged: (v) {
            logic.runningAutoPageTurning = v;
            if (v) {
              logic.autoPageTurning();
            } else {
              logic._autoTurnToken++;
            }
            logic.update(["ConsoleReader", "ToolBar"]);
          },
        ),
        PadStepperRow(
          title: '自动翻页间隔',
          valueLabel: '${autoTurnSec}s',
          progress: (autoTurnSec - 1) / 19.0,
          onDecrement: autoTurnSec <= 1
              ? null
              : () {
                  logic._safeSetReaderSetting(33, (autoTurnSec - 1).toString());
                  logic._safeUpdateSettings();
                  logic.update(["ConsoleReader"]);
                },
          onIncrement: autoTurnSec >= 20
              ? null
              : () {
                  logic._safeSetReaderSetting(33, (autoTurnSec + 1).toString());
                  logic._safeUpdateSettings();
                  logic.update(["ConsoleReader"]);
                },
        ),
        if (data.onRequestBookDetail != null)
          PadActionRow(
            title: '作品详情',
            icon: Icons.info_outline_rounded,
            onTap: () {
              final cb = data.onRequestBookDetail;
              logic.closeConsoleMenu();
              cb?.call();
            },
          ),
        const SizedBox(height: 8),
        PadActionRow(
          title: '切换鼠标模式',
          icon: Icons.mouse_rounded,
          onTap: () {
            logic.closeConsoleMenu();
            XboxGamepadService.instance.chooseConsole(false);
          },
        ),
        PadActionRow(
          title: '退出阅读',
          icon: Icons.exit_to_app_rounded,
          destructive: true,
          onTap: () {
            logic.closeConsoleMenu();
            App.globalBack();
          },
        ),
      ],
    );
  }
}

class _ConsoleEnhanceTab extends StatelessWidget {
  const _ConsoleEnhanceTab({required this.logic});

  final ComicReadingPageLogic logic;

  String _formatValue(int valueIndex, double value) {
    if (valueIndex == 0) return value.toStringAsFixed(2);
    if (valueIndex == 5) {
      final pct = (value * 100).round();
      return '${pct > 0 ? "+" : ""}$pct%';
    }
    return '${(value * 100).round()}%';
  }

  Future<void> _saveCustomPreset(
    BuildContext context,
    ImageEnhanceShader shader,
    List<double> values,
  ) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _SaveConsoleEnhancePresetDialog(),
    );
    if (logic._disposed || name == null || name.isEmpty) return;
    shader.saveCustomPreset(name, values);
    shader.revision.value++;
    logic._safeUpdateSettings();
    logic.update(["ConsoleReader"]);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final shader = ImageEnhanceShader.instance;
    final enabled =
        appdata.settings.length > ImageEnhanceShader.enabledSettingIndex &&
            appdata.settings[ImageEnhanceShader.enabledSettingIndex] == '1';
    final values = logic.consoleEnhanceValues;
    final builtInMatch = imageEnhancePresets.entries
        .where((e) => logic._doubleListEquals(e.value, values))
        .firstOrNull
        ?.key;
    final customPresets = shader.customPresets;
    final customMatch = customPresets
        .where((e) => logic._doubleListEquals(e.values, values))
        .firstOrNull
        ?.name;

    Widget bottomAction({
      required String label,
      required IconData icon,
      required VoidCallback? onTap,
    }) {
      final active = onTap != null;
      return Expanded(
        child: PadTile(
          onTap: active ? onTap : () {},
          child: Opacity(
            opacity: active ? 1.0 : 0.4,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              decoration: BoxDecoration(
                color: c.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 18, color: c.onSurface),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: TextStyle(
                        color: c.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
      children: [
        PadSwitchRow(
          title: '启用图像增强',
          subtitle: enabled
              ? '${builtInMatch ?? customMatch ?? "自定义"} · 实时 GPU 渲染'
              : '调整线条、降噪、明暗和色彩，保留原图',
          icon: Icons.auto_fix_high_rounded,
          value: enabled,
          onChanged: logic.setConsoleEnhanceEnabled,
        ),
        PadSwitchRow(
          title: '对比原图',
          subtitle: '临时跳过增强渲染，不修改已保存参数',
          icon: Icons.compare_rounded,
          value: logic.consoleCompareOriginal,
          onChanged: enabled ? logic.setConsoleCompareOriginal : null,
        ),
        if (enabled) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
            child: Text(
              '预设',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: c.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in imageEnhancePresets.entries)
                PadTile(
                  onTap: () => logic.applyConsoleEnhanceValues(entry.value),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 42),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: builtInMatch == entry.key
                          ? c.primaryContainer
                          : c.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      entry.key,
                      style: TextStyle(
                        color: builtInMatch == entry.key
                            ? c.onPrimaryContainer
                            : c.onSurface,
                        fontWeight: builtInMatch == entry.key
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              for (final preset in customPresets)
                PadTile(
                  onTap: () => logic.applyConsoleEnhanceValues(preset.values),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 42),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: customMatch == preset.name
                          ? c.primaryContainer
                          : c.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      preset.name,
                      style: TextStyle(
                        color: customMatch == preset.name
                            ? c.onPrimaryContainer
                            : c.onSurface,
                        fontWeight: customMatch == preset.name
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          PadActionRow(
            title: '保存为自定义预设',
            icon: Icons.bookmark_add_outlined,
            onTap: () => _saveCustomPreset(context, shader, values),
          ),
          if (customMatch != null)
            PadActionRow(
              title: '删除当前自定义预设',
              subtitle: customMatch,
              icon: Icons.delete_outline_rounded,
              destructive: true,
              onTap: () {
                shader.deleteCustomPreset(customMatch);
                shader.revision.value++;
                logic._safeUpdateSettings();
                logic.update(["ConsoleReader"]);
              },
            ),
          const SizedBox(height: 10),
          for (final spec in imageEnhanceControlSpecs)
            Builder(builder: (_) {
              final (name, _, valueIndex, min, baseMax, step, _) = spec;
              final raw = values[valueIndex];
              final max = valueIndex == 0
                  ? math.max(
                      baseMax,
                      raw.clamp(0.0, ImageEnhanceShader.maxStrength),
                    )
                  : baseMax;
              final value = raw.clamp(min, max);
              final progress = max > min ? (value - min) / (max - min) : 0.0;
              return PadStepperRow(
                title: name,
                valueLabel: _formatValue(valueIndex, value),
                progress: progress,
                onDecrement: value <= min
                    ? null
                    : () {
                        final updated = List<double>.of(values);
                        updated[valueIndex] = double.parse(
                          (value - step).clamp(min, max).toStringAsFixed(2),
                        );
                        logic.applyConsoleEnhanceValues(updated);
                      },
                onIncrement: value >= max
                    ? null
                    : () {
                        final updated = List<double>.of(values);
                        updated[valueIndex] = double.parse(
                          (value + step).clamp(min, max).toStringAsFixed(2),
                        );
                        logic.applyConsoleEnhanceValues(updated);
                      },
              );
            }),
          const SizedBox(height: 10),
          Row(
            children: [
              bottomAction(
                label: '撤销',
                icon: Icons.undo_rounded,
                onTap: logic._consoleEnhanceHistory.isEmpty
                    ? null
                    : logic.undoConsoleEnhance,
              ),
              const SizedBox(width: 8),
              bottomAction(
                label: '重做',
                icon: Icons.redo_rounded,
                onTap: logic._consoleEnhanceRedo.isEmpty
                    ? null
                    : logic.redoConsoleEnhance,
              ),
              const SizedBox(width: 8),
              bottomAction(
                label: '恢复默认',
                icon: Icons.restore_rounded,
                onTap: builtInMatch == '自然' ? null : logic.resetConsoleEnhance,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _SaveConsoleEnhancePresetDialog extends StatefulWidget {
  const _SaveConsoleEnhancePresetDialog();

  @override
  State<_SaveConsoleEnhancePresetDialog> createState() =>
      _SaveConsoleEnhancePresetDialogState();
}

class _SaveConsoleEnhancePresetDialogState
    extends State<_SaveConsoleEnhancePresetDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('保存为自定义预设'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 16,
        decoration: const InputDecoration(
          labelText: '预设名称',
          hintText: '例如：老漫精修',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _ConsoleChapterTab extends StatelessWidget {
  const _ConsoleChapterTab({required this.page, required this.logic});

  final ComicReadingPage page;
  final ComicReadingPageLogic logic;

  ReadingData get data => page.readingData;

  bool _canShowChapterComments() {
    if (data.eps == null || data.eps!.isEmpty) return false;
    final showChapterComments =
        appdata.settings.length > 92 && appdata.settings[92] == "1";
    if (!showChapterComments) return false;
    final source = ComicSource.find(data.sourceKey);
    return source?.chapterCommentsLoader != null;
  }

  void _openChapterComments(BuildContext context) {
    final source = ComicSource.find(data.sourceKey);
    if (source == null || data.eps == null) return;
    final epId = data.eps!.keys.elementAtOrNull(logic.order - 1);
    final chapterTitle = data.eps!.values.elementAtOrNull(logic.order - 1);
    if (epId == null || chapterTitle == null) return;
    logic.closeConsoleMenu();
    showSideBar(
      context,
      ChapterCommentsPage(
        comicId: data.id,
        epId: epId,
        source: source,
        comicTitle: data.title,
        chapterTitle: chapterTitle,
      ),
      title: "章节评论".tl,
    );
  }

  int _resolveActiveGroup(ComicChapters grouped) {
    if (logic._consoleChapterGroupIndex >= 0 &&
        logic._consoleChapterGroupIndex < grouped.groupCount) {
      return logic._consoleChapterGroupIndex;
    }
    var epIndex = logic.order - 1;
    var groupIdx = 0;
    while (epIndex >= 0 && groupIdx < grouped.groupCount) {
      epIndex -= grouped.getGroupByIndex(groupIdx).length;
      groupIdx++;
    }
    return (groupIdx - 1).clamp(0, grouped.groupCount - 1);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final eps = data.eps;
    if (!data.hasEp || eps == null || eps.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '没有其它章节'.tl,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: c.onSurfaceVariant,
                ),
          ),
        ),
      );
    }

    final grouped = data is CustomReadingData
        ? (data as CustomReadingData).comicChapters
        : null;
    final isGrouped = grouped != null && grouped.isGrouped;
    final groups = isGrouped ? grouped.groups.toList() : const <String>[];
    final selectedGroupIndex = isGrouped ? _resolveActiveGroup(grouped) : 0;
    final visibleNames = isGrouped
        ? grouped.getGroupByIndex(selectedGroupIndex).values.toList()
        : eps.values.toList();
    var groupOffset = 0;
    if (isGrouped) {
      for (var j = 0; j < selectedGroupIndex; j++) {
        groupOffset += grouped.getGroupByIndex(j).length;
      }
    }
    final desc = logic._consoleChapterDesc;
    final canComments = _canShowChapterComments();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  isGrouped
                      ? '本组 ${visibleNames.length} / 共 ${eps.length} 话'
                      : '共 ${eps.length} 话',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: c.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              PadTile(
                onTap: logic.toggleConsoleChapterSort,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: c.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        desc
                            ? Icons.arrow_downward_rounded
                            : Icons.arrow_upward_rounded,
                        size: 16,
                        color: c.onSurface,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        desc ? '倒序' : '升序',
                        style: TextStyle(
                          color: c.onSurface,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        if (canComments)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
            child: PadActionRow(
              title: '查看章节评论',
              icon: Icons.comment_outlined,
              onTap: () => _openChapterComments(context),
            ),
          ),
        if (isGrouped)
          SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              itemCount: groups.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, gIdx) {
                final selected = gIdx == selectedGroupIndex;
                return PadTile(
                  onTap: () => logic.setConsoleChapterGroup(gIdx),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected
                          ? c.primaryContainer
                          : c.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      groups[gIdx],
                      maxLines: 1,
                      style: TextStyle(
                        color: selected ? c.onPrimaryContainer : c.onSurface,
                        fontSize: 13,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 20),
            itemCount: visibleNames.length,
            itemBuilder: (context, idx) {
              final localIndex = desc ? visibleNames.length - 1 - idx : idx;
              final epIndex = groupOffset + localIndex;
              final ep = epIndex + 1;
              final isActive = logic.order == ep;
              final isRead = data.isEpRead(ep);
              final isDownloaded = data.downloadedEps.contains(epIndex);

              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: PadTile(
                  preferred: isActive,
                  onTap: () {
                    logic.closeConsoleMenu();
                    logic.jumpToChapter(ep);
                  },
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 60),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: isActive
                          ? c.primaryContainer.withValues(alpha: 0.72)
                          : c.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            visibleNames[localIndex],
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isActive
                                  ? c.onPrimaryContainer
                                  : isRead
                                      ? c.onSurfaceVariant
                                      : c.onSurface,
                              fontWeight:
                                  isActive ? FontWeight.w700 : FontWeight.w500,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        if (isDownloaded) ...[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.offline_pin_rounded,
                            size: 18,
                            color: isActive ? c.primary : c.secondary,
                          ),
                        ],
                        if (isRead) ...[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.check_circle_outline_rounded,
                            size: 18,
                            color: c.onSurfaceVariant,
                          ),
                        ],
                        if (isActive) ...[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.play_arrow_rounded,
                            size: 20,
                            color: c.primary,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ConsoleMoreTab extends StatelessWidget {
  const _ConsoleMoreTab({required this.page, required this.logic});

  final ComicReadingPage page;
  final ComicReadingPageLogic logic;

  ReadingData get data => page.readingData;

  @override
  Widget build(BuildContext context) {
    final s = appdata.appSettings;
    final specific =
        appdata.isComicSpecificSettingsEnabled(data.id, data.sourceKey);
    const bgLabels = ['跟随主题', '纯黑', '纯白', '深灰', '护眼米黄'];
    const filterLabels = ['无', '灰度', '护眼暖色', '怀旧', '反色'];
    final bgMode = s.readerBackgroundMode;
    final filterMode = s.readerColorFilter;
    final dimLevel = s.readerDimLevel.clamp(0, 80);
    final lowBrightness = logic._safeReaderSetting(18) == '1';
    final showPageInfo = logic._safeReaderSetting(57) == '1';
    final clickTurn = logic._safeReaderSetting(0) == '1';
    final tapRange =
        (int.tryParse(logic._safeReaderSetting(40, fallback: '25')) ?? 25)
            .clamp(5, 40);
    final invertClickTurn = logic._safeReaderSetting(70) == '1';
    final doubleTapZoom = logic._safeReaderSetting(49, fallback: '1') == '1';
    final longPressZoom = logic._safeReaderSetting(55, fallback: '1') == '1';

    void notifyAppSettings() {
      logic._safeUpdateSettings();
      logic.update(["ConsoleReader"]);
      logic.update();
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
      children: [
        PadSwitchRow(
          title: '启用此漫画特定设置',
          icon: Icons.bookmark_border_rounded,
          value: specific,
          onChanged: (v) {
            appdata.setEnabledComicSpecificSettings(
              data.id,
              data.sourceKey,
              v,
            );
            logic.update(["ConsoleReader"]);
            logic.update();
          },
        ),
        if (specific)
          PadActionRow(
            title: '清除此漫画特殊阅读设置',
            icon: Icons.layers_clear_outlined,
            destructive: true,
            onTap: () {
              appdata.setEnabledComicSpecificSettings(
                data.id,
                data.sourceKey,
                false,
              );
              logic.update(["ConsoleReader"]);
              logic.update();
            },
          ),
        _consoleSectionHeader(context, '显示与色彩'),
        PadActionRow(
          title: '阅读背景',
          icon: Icons.format_color_fill_rounded,
          trailingText: bgLabels[bgMode.clamp(0, bgLabels.length - 1)],
          onTap: () async {
            final chosen = await showPadChoiceDialog<int>(
              context: context,
              title: '阅读背景',
              current: bgMode,
              options: const [
                (value: 0, label: '跟随主题', subtitle: null),
                (value: 1, label: '纯黑', subtitle: null),
                (value: 2, label: '纯白', subtitle: null),
                (value: 3, label: '深灰', subtitle: null),
                (value: 4, label: '护眼米黄', subtitle: null),
              ],
            );
            if (chosen == null) return;
            s.readerBackgroundMode = chosen;
            notifyAppSettings();
          },
        ),
        PadActionRow(
          title: '画面滤镜',
          icon: Icons.filter_vintage_rounded,
          trailingText:
              filterLabels[filterMode.clamp(0, filterLabels.length - 1)],
          onTap: () async {
            final chosen = await showPadChoiceDialog<int>(
              context: context,
              title: '画面滤镜',
              current: filterMode,
              options: const [
                (value: 0, label: '无', subtitle: null),
                (value: 1, label: '灰度', subtitle: null),
                (value: 2, label: '护眼暖色', subtitle: null),
                (value: 3, label: '怀旧', subtitle: null),
                (value: 4, label: '反色', subtitle: null),
              ],
            );
            if (chosen == null) return;
            s.readerColorFilter = chosen;
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '深色模式下降低图片亮度',
          icon: Icons.dark_mode_outlined,
          value: lowBrightness,
          onChanged: (v) {
            logic._safeSetReaderSetting(18, v ? '1' : '0');
            logic._safeWriteData();
            logic.update(["ConsoleReader"]);
            logic.update();
          },
        ),
        PadStepperRow(
          title: '亮度遮罩',
          valueLabel: '$dimLevel%',
          progress: dimLevel / 80.0,
          onDecrement: dimLevel <= 0
              ? null
              : () {
                  s.readerDimLevel = (dimLevel - 5).clamp(0, 80);
                  notifyAppSettings();
                },
          onIncrement: dimLevel >= 80
              ? null
              : () {
                  s.readerDimLevel = (dimLevel + 5).clamp(0, 80);
                  notifyAppSettings();
                },
        ),
        PadSwitchRow(
          title: '显示页面信息',
          icon: Icons.pin_outlined,
          value: showPageInfo,
          onChanged: (v) {
            logic._safeSetReaderSetting(57, v ? '1' : '0');
            notifyAppSettings();
          },
        ),
        _consoleSectionHeader(context, '章节切换'),
        PadSwitchRow(
          title: '跳过已读章节',
          icon: Icons.done_all_outlined,
          value: s.readerSkipReadChapters,
          onChanged: (v) {
            s.readerSkipReadChapters = v;
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '跳过屏蔽章节',
          icon: Icons.filter_list_off_outlined,
          value: s.readerSkipFilteredChapters,
          onChanged: (v) {
            s.readerSkipFilteredChapters = v;
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '跳过重复章节',
          icon: Icons.content_copy_outlined,
          value: s.readerSkipDuplicateChapters,
          onChanged: (v) {
            s.readerSkipDuplicateChapters = v;
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '显示章节过渡页',
          icon: Icons.auto_stories_outlined,
          value: s.readerShowChapterTransition,
          onChanged: (v) {
            s.readerShowChapterTransition = v;
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '切话保留阅读位置',
          icon: Icons.bookmark_border_outlined,
          value: s.readerPreserveReadingPosition,
          onChanged: (v) {
            s.readerPreserveReadingPosition = v;
            notifyAppSettings();
          },
        ),
        _consoleSectionHeader(context, '手势与缩放'),
        PadSwitchRow(
          title: '翻页动画',
          icon: Icons.animation_outlined,
          value: s.readerPageTurnAnimation,
          onChanged: (v) {
            s.readerPageTurnAnimation = v;
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '双指/滚轮缩放',
          icon: Icons.pinch_outlined,
          value: s.readerPinchZoom,
          onChanged: (v) {
            s.readerPinchZoom = v;
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '禁止缩小',
          icon: Icons.zoom_in_map_outlined,
          value: s.readerDisableZoomOut,
          onChanged: (v) {
            s.readerDisableZoomOut = v;
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '双击缩放',
          icon: Icons.zoom_out_map_outlined,
          value: doubleTapZoom,
          onChanged: (v) {
            logic._safeSetReaderSetting(49, v ? '1' : '0');
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '长按缩放',
          icon: Icons.zoom_in_outlined,
          value: longPressZoom,
          onChanged: (v) {
            logic._safeSetReaderSetting(55, v ? '1' : '0');
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '点按翻页',
          icon: Icons.touch_app_outlined,
          value: clickTurn,
          onChanged: (v) {
            logic._safeSetReaderSetting(0, v ? '1' : '0');
            logic._safeWriteData();
            logic.update(["ConsoleReader"]);
          },
        ),
        PadStepperRow(
          title: '点击翻页范围',
          valueLabel: '$tapRange%',
          progress: (tapRange - 5) / 35.0,
          onDecrement: tapRange <= 5
              ? null
              : () {
                  logic._safeSetReaderSetting(
                    40,
                    (tapRange - 5).clamp(5, 40).toString(),
                  );
                  logic._safeUpdateSettings();
                  logic.update(["ConsoleReader"]);
                },
          onIncrement: tapRange >= 40
              ? null
              : () {
                  logic._safeSetReaderSetting(
                    40,
                    (tapRange + 5).clamp(5, 40).toString(),
                  );
                  logic._safeUpdateSettings();
                  logic.update(["ConsoleReader"]);
                },
        ),
        PadSwitchRow(
          title: '反转点击翻页',
          icon: Icons.swap_horiz_rounded,
          value: invertClickTurn,
          onChanged: (v) {
            logic._safeSetReaderSetting(70, v ? '1' : '0');
            logic._safeUpdateSettings();
            logic.update(["ConsoleReader"]);
          },
        ),
        _consoleSectionHeader(context, '加载与保存'),
        PadSwitchRow(
          title: '激进预加载',
          subtitle: '阅读时缓慢在后台预加载整章剩余页面',
          icon: Icons.cloud_download_outlined,
          value: s.readerAggressivePageLoading,
          onChanged: (v) {
            s.readerAggressivePageLoading = v;
            if (!v) logic.stopAggressivePreload();
            notifyAppSettings();
          },
        ),
        PadSwitchRow(
          title: '保存图片到子文件夹',
          icon: Icons.create_new_folder_outlined,
          value: s.readerSaveInSubfolder,
          onChanged: (v) {
            s.readerSaveInSubfolder = v;
            notifyAppSettings();
          },
        ),
        const SizedBox(height: 8),
        PadActionRow(
          title: '保存当前页',
          icon: Icons.save_alt_rounded,
          onTap: logic.urls.isEmpty
              ? null
              : () {
                  logic.closeConsoleMenu();
                  page.saveCurrentImage();
                },
        ),
        PadActionRow(
          title: '分享当前图片',
          icon: Icons.share_outlined,
          onTap: logic.urls.isEmpty || logic.shareCurrentImageCallback == null
              ? null
              : () {
                  final cb = logic.shareCurrentImageCallback;
                  logic.closeConsoleMenu();
                  cb?.call();
                },
        ),
        if (App.isDesktop && !App.isWindows)
          PadActionRow(
            title: logic.isFullScreen ? '退出全屏' : '全屏',
            icon: logic.isFullScreen
                ? Icons.fullscreen_exit_rounded
                : Icons.fullscreen_rounded,
            onTap: () {
              logic.fullscreen();
              logic.update(["ConsoleReader"]);
            },
          ),
      ],
    );
  }
}

class _ConsoleTranslationTab extends StatelessWidget {
  const _ConsoleTranslationTab({required this.page, required this.logic});

  final ComicReadingPage page;
  final ComicReadingPageLogic logic;

  ReadingData get data => page.readingData;

  String _activeProviderSubtitle() {
    if (McpTranslation.enabled) {
      return '${McpTranslation.direct ? 'CLI' : 'MCP'} · ${McpTranslation.providers[McpTranslation.selected]}';
    }
    final active = LlmProviderStore.active;
    if (active == null) return 'Not configured'.tl;
    var label = active.name.isNotEmpty
        ? active.name
        : active.isPublicFree
            ? 'Google Translate (no key)'.tl
            : active.url.isNotEmpty
                ? active.url
                : 'Unnamed provider'.tl;
    final count = LlmProviderStore.providers.length;
    if (count > 1) {
      label +=
          ' (${'@count configured'.tlParams({'count': count.toString()})})';
    }
    return label;
  }

  @override
  Widget build(BuildContext context) {
    final service = ImageTranslationService.instance;
    final translationEnabled =
        ImageTranslationService.isEnabledForComic(data.id, data.sourceKey);
    final hasPages = !logic.isLoading && logic.urls.isNotEmpty;
    final eid = data.hasEp
        ? data.eps?.keys.elementAtOrNull(logic.order - 1) ?? '0'
        : '0';
    final config = TranslationConfig.of(data.id, data.sourceKey);

    var primaryPageIndex = 0;
    int? secondaryPageIndex;
    if (hasPages) {
      if (logic.effectiveIsTwoPage) {
        final (leftIdx, rightIdx) = resolveDoublePageSpread(
          currentIndex: logic.index,
          totalPages: logic.urls.length,
          singlePageForFirstScreen: logic.singlePageForFirstScreen,
          reversed: logic.readingMethod == ReadingMethod.twoPageReversed,
        );
        primaryPageIndex = leftIdx ??
            rightIdx ??
            (logic.index - 1).clamp(0, logic.urls.length - 1);
        final other = primaryPageIndex == leftIdx ? rightIdx : leftIdx;
        if (other != null && other != primaryPageIndex) {
          secondaryPageIndex = other;
        }
      } else {
        primaryPageIndex = (logic.index - 1).clamp(0, logic.urls.length - 1);
      }
    }

    final primaryPageNumber = primaryPageIndex + 1;
    final primaryCacheKey = hasPages
        ? ImageTranslationService.cacheKeyFor(
            data.sourceKey,
            data.id,
            eid,
            primaryPageNumber,
          )
        : '';
    final primaryStatus = hasPages
        ? service.statusOf(primaryCacheKey, config.mode)
        : PageTranslationStatus.idle;
    final primaryTranslated = primaryStatus == PageTranslationStatus.translated;

    final secondaryPageNumber =
        secondaryPageIndex == null ? null : secondaryPageIndex + 1;
    final secondaryCacheKey = hasPages && secondaryPageNumber != null
        ? ImageTranslationService.cacheKeyFor(
            data.sourceKey,
            data.id,
            eid,
            secondaryPageNumber,
          )
        : null;
    final secondaryStatus = secondaryCacheKey != null
        ? service.statusOf(secondaryCacheKey, config.mode)
        : PageTranslationStatus.idle;
    final secondaryTranslated =
        secondaryStatus == PageTranslationStatus.translated;

    final failedKeys = <String>[
      if (hasPages && primaryStatus == PageTranslationStatus.failed)
        primaryCacheKey,
      if (secondaryCacheKey != null &&
          secondaryStatus == PageTranslationStatus.failed)
        secondaryCacheKey,
    ];
    final ready =
        ImageTranslationService.isReadyForComic(data.id, data.sourceKey);
    final missingOcr = McpTranslation.enabled &&
        McpTranslation.useLocalOcr &&
        !TranslationModels.isReadyFor(config.sourceLang);
    final notReadyReason = missingOcr
        ? '请先下载本机 OCR/嵌字模型'
        : McpTranslation.enabled
            ? (McpTranslation.installed ? '请配置 MCP 视觉模型' : '请安装 MCP 运行环境')
            : !LlmTranslator.isConfigured
                ? '请配置翻译服务'
                : '请检查文字检测和识别模型';

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
      children: [
        PadSwitchRow(
          title: '为此漫画启用 AI 翻译',
          subtitle: _activeProviderSubtitle(),
          icon: Icons.translate_rounded,
          value: translationEnabled,
          onChanged: (v) {
            ImageTranslationService.setEnabledForComic(
              data.id,
              data.sourceKey,
              v,
            );
            logic._safeWriteData();
            logic.refreshTranslatedImages();
            logic.update(["ConsoleReader"]);
          },
        ),
        if (translationEnabled && !ready)
          PadActionRow(
            title: notReadyReason,
            subtitle: missingOcr ? '前往下载 OCR/嵌字模型' : '前往 AI 翻译设置完成配置',
            icon: Icons.warning_amber_rounded,
            onTap: () async {
              if (missingOcr) {
                await context.to(
                  () => TranslationModelsPage(sourceLang: config.sourceLang),
                );
              } else {
                await _openTranslationSettingsForReader(context, logic);
              }
              if (!logic._disposed) logic.update(["ConsoleReader"]);
            },
          ),
        PadSwitchRow(
          title: logic.showOriginalPages ? '当前显示原图' : '当前显示译文',
          subtitle: '切换原图 / 译文对照',
          icon: Icons.compare_rounded,
          value: !logic.showOriginalPages,
          onChanged: (_) {
            logic.toggleShowOriginalPages();
            logic.update(["ConsoleReader"]);
          },
        ),
        if (failedKeys.isNotEmpty)
          PadActionRow(
            title: '重试失败的翻译',
            subtitle: service.errorOf(failedKeys.first, config.mode) ??
                'Translation failed'.tl,
            icon: Icons.error_outline_rounded,
            destructive: true,
            onTap: () {
              page._retryTranslation(logic, failedKeys, config.mode);
              logic.update(["ConsoleReader"]);
            },
          ),
        _consoleSectionHeader(context, '翻译操作'),
        PadActionRow(
          title: primaryTranslated
              ? '重新翻译本页（第 $primaryPageNumber 页）'
              : '翻译本页（第 $primaryPageNumber 页）',
          subtitle: primaryStatus == PageTranslationStatus.translating
              ? '正在翻译中…'
              : null,
          icon: Icons.g_translate_rounded,
          onTap: !hasPages
              ? null
              : () {
                  logic.closeConsoleMenu();
                  page.translateSpecificPage(primaryPageIndex);
                },
        ),
        if (logic.effectiveIsTwoPage &&
            secondaryPageIndex != null &&
            secondaryPageNumber != null)
          PadActionRow(
            title: secondaryTranslated
                ? '重新翻译另一页（第 $secondaryPageNumber 页）'
                : '翻译另一页（第 $secondaryPageNumber 页）',
            subtitle: secondaryStatus == PageTranslationStatus.translating
                ? '正在翻译中…'
                : null,
            icon: Icons.g_translate_outlined,
            onTap: !hasPages
                ? null
                : () {
                    final targetIdx = secondaryPageIndex!;
                    logic.closeConsoleMenu();
                    page.translateSpecificPage(targetIdx);
                  },
          ),
        PadActionRow(
          title: '翻译处理窗口',
          subtitle: '查看翻译队列、日志与进度',
          icon: Icons.monitor_heart_outlined,
          onTap: () => showTranslationActivityWindow(context),
        ),
        _consoleSectionHeader(context, '导出与设置'),
        PadActionRow(
          title: '保存译图',
          icon: Icons.download_outlined,
          onTap: !hasPages
              ? null
              : () {
                  final cb = logic.saveTranslatedCallback;
                  logic.closeConsoleMenu();
                  if (cb != null) {
                    cb();
                  } else {
                    page.saveCurrentImage(translatedOnly: true);
                  }
                },
        ),
        PadActionRow(
          title: '保存当前章节已翻译图片',
          icon: Icons.collections_outlined,
          onTap: !hasPages
              ? null
              : () {
                  final cb = logic.exportTranslatedCallback;
                  logic.closeConsoleMenu();
                  if (cb != null) {
                    cb();
                  } else {
                    page.exportTranslatedChapter();
                  }
                },
        ),
        PadActionRow(
          title: '完整 AI 翻译设置',
          icon: Icons.settings_suggest_rounded,
          onTap: () async {
            await _openTranslationSettingsForReader(context, logic);
            if (!logic._disposed) logic.update(["ConsoleReader"]);
          },
        ),
      ],
    );
  }
}
