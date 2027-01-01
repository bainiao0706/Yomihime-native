part of "components.dart";

void showDesktopMenu(
    BuildContext context, Offset location, List<DesktopMenuEntry> entries) {
  if (entries.isEmpty) return;
  Navigator.of(context).push(DesktopMenuRoute(entries, location));
}

class DesktopMenuRoute<T> extends PopupRoute<T> {
  final List<DesktopMenuEntry> entries;

  final Offset location;

  DesktopMenuRoute(this.entries, this.location);

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => "menu";

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    const width = 196.0;
    final size = MediaQuery.of(context).size;
    final maxHeight = math.max(64.0, size.height - 25.0);
    var left = location.dx;
    if (left + width > size.width - 10) {
      left = size.width - width - 10;
    }
    left = math.max(10.0, left);
    var top = location.dy;
    var height = math.min(maxHeight, 16.0 + 32 * entries.length);
    if (top + height > size.height - 15) {
      top = size.height - height - 15;
    }
    top = math.max(10.0, top);
    
    if (App.isFluent) {
      final origin = Alignment(
        ((location.dx - left) / width * 2 - 1).clamp(-1.0, 1.0),
        ((location.dy - top) / math.max(1.0, height) * 2 - 1).clamp(-1.0, 1.0),
      );
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            child: AppMotionPopoverTransition(
              animation: animation,
              alignment: origin,
              beginScale: 0.92,
              beginOffset: Offset.zero,
              child: fluent.Mica(
                borderRadius: BorderRadius.circular(8),
                elevation: 4,
                child: Container(
                  width: width,
                  constraints: BoxConstraints(maxHeight: maxHeight),
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: entries.map((e) => fluent.HoverButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                          e.onClick();
                        },
                        builder: (p0, state) {
                          return Container(
                            height: 32,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            color: state.isHovered
                                ? fluent.FluentTheme.of(context).menuColor.withValues(alpha: 0.1)
                                : Colors.transparent,
                            child: Row(
                              children: [
                                if (e.icon != null) ...[
                                  Icon(e.icon, size: 16),
                                  const SizedBox(width: 12),
                                ],
                                Expanded(
                                  child: Text(
                                    e.text,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      )).toList(),
                    ),
                  ),
                ),
              ),
            ),
          )
        ],
      );
    }

    final origin = Alignment(
      ((location.dx - left) / width * 2 - 1).clamp(-1.0, 1.0),
      ((location.dy - top) / math.max(1.0, height) * 2 - 1).clamp(-1.0, 1.0),
    );
    return Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          child: AppMotionPopoverTransition(
            animation: animation,
            alignment: origin,
            beginScale: 0.92,
            beginOffset: Offset.zero,
            child: Container(
              width: width,
              constraints: BoxConstraints(maxHeight: maxHeight),
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
              decoration: BoxDecoration(
                  color: App.colors(context).surface,
                  borderRadius: BorderRadius.circular(4),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.2),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ]),
              child: Material(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: entries.map((e) => buildEntry(e, context)).toList(),
                  ),
                ),
              ),
            ),
          ),
        )
      ],
    );
  }

  Widget buildEntry(DesktopMenuEntry entry, BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () {
        Navigator.of(context).pop();
        entry.onClick();
      },
      child: SizedBox(
        height: 32,
        child: Row(
          children: [
            const SizedBox(
              width: 4,
            ),
            if (entry.icon != null)
              Icon(
                entry.icon,
                size: 18,
              ),
            const SizedBox(
              width: 4,
            ),
            Expanded(
              child: Text(
                entry.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Duration get transitionDuration => const Duration(milliseconds: 200);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 140);

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    return child;
  }
}

class DesktopMenuEntry {
  final String text;
  final IconData? icon;
  final void Function() onClick;

  DesktopMenuEntry({required this.text, this.icon, required this.onClick});
}

void showMenuX(BuildContext context, Offset location, List<MenuEntry> entries, {Widget? title}) {
  if (entries.isEmpty) return;
  Navigator.of(context, rootNavigator: true).push(_MenuRoute(entries, location, title: title));
}

class _MenuRoute<T> extends PopupRoute<T> {
  final List<MenuEntry> entries;

  final Offset location;
  
  final Widget? title;

  _MenuRoute(this.entries, this.location, {this.title});

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => "menu";

  double get entryHeight => App.isMobile ? 42 : 36;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    if (entries.isEmpty) {
      return const SizedBox.shrink();
    }
    var width = entries.first.icon == null ? 216.0 : 242.0;
    final size = MediaQuery.of(context).size;
    final maxHeight = math.max(64.0, size.height - 25.0);
    var left = location.dx;
    if (left + width > size.width - 10) {
      left = size.width - width - 10;
    }
    left = math.max(10.0, left);
    var top = location.dy;
    var height = math.min(
      maxHeight,
      16.0 + entryHeight * entries.length + (title != null ? 60 : 0),
    );
    if (top + height > size.height - 15) {
      top = size.height - height - 15;
    }
    top = math.max(10.0, top);

    final origin = Alignment(
      ((location.dx - left) / width * 2 - 1).clamp(-1.0, 1.0),
      ((location.dy - top) / math.max(1.0, height) * 2 - 1).clamp(-1.0, 1.0),
    );
    if (enableLiquidGlassUi) {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final scheme = Theme.of(context).colorScheme;
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            child: AppMotionPopoverTransition(
              animation: animation,
              alignment: origin,
              beginScale: 0.92,
              beginOffset: Offset.zero,
              child: GlassContainer(
                width: width,
                useOwnLayer: true,
                shape: const LiquidRoundedSuperellipse(borderRadius: 20),
                settings: LiquidGlassSettings(
                  blur: 18,
                  glassColor: isDark
                      ? scheme.surfaceContainerHighest
                          .withValues(alpha: 0.24)
                      : Colors.white.withValues(alpha: 0.16),
                  ambientStrength: isDark ? 0.34 : 0.48,
                  saturation: 1.14,
                  thickness: 18,
                ),
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    width: width,
                    constraints: BoxConstraints(maxHeight: maxHeight),
                    padding:
                        const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (title != null) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                              child: title!,
                            ),
                            const Divider(height: 1),
                            const SizedBox(height: 8),
                          ],
                          ...entries.map((e) => buildEntry(e, context)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          )
        ],
      );
    }

    return Stack(
      children: [
        Positioned(
          left: left,
          top: top,
          child: AppMotionPopoverTransition(
            animation: animation,
            alignment: origin,
            beginScale: 0.92,
            beginOffset: Offset.zero,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                border: context.brightness == Brightness.dark
                    ? Border.all(color: context.colorScheme.outlineVariant)
                    : null,
                boxShadow: [
                  BoxShadow(
                    color: context.colorScheme.shadow.withValues(alpha: 0.2),
                    blurRadius: 8,
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Material(
                  color: context.colorScheme.surface,
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    width: width,
                    constraints: BoxConstraints(maxHeight: maxHeight),
                    padding:
                        const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (title != null) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                              child: title!,
                            ),
                            const Divider(height: 1),
                            const SizedBox(height: 8),
                          ],
                          ...entries.map((e) => buildEntry(e, context)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        )
      ],
    );
  }

  Widget buildEntry(MenuEntry entry, BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () {
        Navigator.of(context).pop();
        entry.onClick();
      },
      child: SizedBox(
        height: entryHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              if (entry.icon != null)
                Icon(
                  entry.icon,
                  size: 18,
                  color: entry.color,
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  entry.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: entry.color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Duration get transitionDuration => const Duration(milliseconds: 200);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 140);

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    return child;
  }
}
