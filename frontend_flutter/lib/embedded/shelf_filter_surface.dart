part of 'bookshelf.dart';

/// Anchored on desktop; centered with room for directional focus on console.
extension _ShelfFilterSurface on _PanelState {
  Widget _shelfSurface(bool console) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final size = MediaQuery.sizeOf(context);
    final reduced = InteractionTheme.reduced(context);
    final duration = InteractionTheme.duration(context);
    final compact = size.width < 440 || size.height < 480;
    final inset = compact
        ? 14.0
        : console
            ? 26.0
            : 20.0;
    final anchor = widget.anchor?.currentContext?.findRenderObject();
    final anchored =
        !console && !compact && anchor is RenderBox && anchor.hasSize;
    final edge = anchored
        ? anchor.localToGlobal(anchor.size.bottomRight(Offset.zero))
        : Offset.zero;
    final radius = BorderRadius.circular(22);
    final rail =
        Color.alphaBlend(c.onSurface.withValues(alpha: .065), c.surface);
    final chips = theme.chipTheme.copyWith(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      side: BorderSide.none,
      backgroundColor: rail,
      selectedColor: c.primaryContainer,
      secondarySelectedColor: c.primaryContainer,
      checkmarkColor: c.onPrimaryContainer,
      labelStyle: theme.textTheme.labelLarge?.copyWith(
          fontSize: console ? 15 : 14,
          fontWeight: FontWeight.w500,
          color: c.onSurface),
      secondaryLabelStyle: theme.textTheme.labelLarge?.copyWith(
          fontSize: console ? 15 : 14,
          fontWeight: FontWeight.w600,
          color: c.onPrimaryContainer),
      padding: EdgeInsets.symmetric(vertical: console ? 10 : 7, horizontal: 6),
      labelPadding: const EdgeInsets.symmetric(horizontal: 7),
    );
    final blur = InteractionTheme.of(context).enableBlur &&
        !MediaQuery.highContrastOf(context);
    final body = Material(
        color: c.surface.withValues(alpha: blur ? .955 : 1),
        child: FocusTraversalGroup(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              Padding(
                  padding: EdgeInsets.fromLTRB(
                      inset, compact ? 6 : 14, inset - 4, compact ? 6 : 12),
                  child: Row(children: [
                    Expanded(
                        child: Text(widget.title,
                            style: theme.textTheme.titleLarge?.copyWith(
                                fontSize: console ? 23 : 20,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -.4))),
                    Tooltip(
                        message: '关闭',
                        child: AppInteractiveButton(
                            radius: 20,
                            onPressed: close,
                            child: Container(
                                width: console ? 44 : 34,
                                height: console ? 44 : 34,
                                decoration: BoxDecoration(
                                    color: rail, shape: BoxShape.circle),
                                child: Icon(Icons.close_rounded,
                                    size: 20, color: c.onSurfaceVariant))))
                  ])),
              Container(
                  margin: EdgeInsets.symmetric(horizontal: inset),
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                      color: rail, borderRadius: BorderRadius.circular(14)),
                  child: DefaultTabController(
                      length: widget.tabs.length,
                      animationDuration: duration,
                      initialIndex: tab,
                      child: TabBar(
                          indicatorSize: TabBarIndicatorSize.tab,
                          dividerHeight: 0,
                          dividerColor: Colors.transparent,
                          indicator: BoxDecoration(
                              color: c.brightness == Brightness.light
                                  ? Colors.white
                                  : c.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(11),
                              boxShadow: const [
                                BoxShadow(
                                    color: Color(0x13000000),
                                    blurRadius: 5,
                                    offset: Offset(0, 1))
                              ]),
                          labelColor: c.primary,
                          unselectedLabelColor: c.onSurfaceVariant,
                          labelStyle: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontSize: console ? 16 : 14),
                          unselectedLabelStyle: TextStyle(
                              fontWeight: FontWeight.w500,
                              fontSize: console ? 16 : 14),
                          splashBorderRadius: BorderRadius.circular(11),
                          labelPadding: EdgeInsets.zero,
                          onTap: _changeFilterTab,
                          tabs: [
                            for (final name in widget.tabs)
                              Tab(height: console ? 46 : 36, text: name)
                          ]))),
              Flexible(
                  child: AnimatedSize(
                      alignment: Alignment.topCenter,
                      curve: AppMotion.morphIn,
                      duration: reduced ? Duration.zero : AppMotion.standard(context),
                      reverseDuration: reduced ? Duration.zero : AppMotion.quick(context),
                      child: ListenableBuilder(
                          listenable: widget.library,
                          builder: (ctx, _) => TweenAnimationBuilder<double>(
                              key: ValueKey(tab),
                              tween: Tween(begin: 0, end: 1),
                              duration: AppMotion.standard(context),
                              curve: AppMotion.morphIn,
                              builder: (context, t, child) => Opacity(
                                  opacity: t,
                                  child: Transform.translate(
                                      offset:
                                          Offset(0, reduced ? 0 : (1 - t) * 6),
                                      child: child)),
                              child: Theme(
                                  data: theme.copyWith(
                                      chipTheme: chips,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap),
                                  child: SingleChildScrollView(
                                      primary: false,
                                      padding: EdgeInsets.fromLTRB(
                                          inset, 4, inset, 18),
                                      child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.stretch,
                                          mainAxisSize: MainAxisSize.min,
                                          children: widget.content(this)))))))),
              Divider(
                  height: 1, color: c.outlineVariant.withValues(alpha: .55)),
              Padding(
                  padding: EdgeInsets.symmetric(
                      horizontal: inset, vertical: compact ? 8 : 14),
                  child: widget.footer!(this)),
              if (console && !compact)
                Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          PadKeyHint('A', '确认', c.primary),
                          const PadKeyHint('B', '关闭', Color(0xffc14965)),
                          PadKeyHint('RS', '滚动', c.onSurface)
                        ])))
            ])));
    return Dialog(
        alignment: anchored ? Alignment.topRight : Alignment.center,
        insetPadding: anchored
            ? EdgeInsets.fromLTRB(
                12,
                (edge.dy + 8).clamp(12.0, size.height * .25),
                (size.width - edge.dx).clamp(14.0, size.width * .2),
                14)
            : EdgeInsets.all(compact ? 8 : 24),
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        child: Container(
            width: console ? 660 : 504,
            constraints: BoxConstraints(maxHeight: console ? 740 : 700),
            decoration: BoxDecoration(borderRadius: radius, boxShadow: const [
              BoxShadow(
                  color: Color(0x22000000),
                  blurRadius: 32,
                  offset: Offset(0, 12))
            ]),
            foregroundDecoration: BoxDecoration(
                borderRadius: radius,
                border:
                    Border.all(color: c.outlineVariant.withValues(alpha: .38))),
            child: ClipRRect(
                borderRadius: radius,
                child: blur
                    ? BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                        child: body)
                    : body)));
  }
}
