import 'package:pica_comic/components/input_mode.dart';
import 'package:pica_comic/components/motion.dart';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'xbox_gamepad_service.dart';
import 'gamepad_focus.dart';
import 'gamepad_cover_tint.dart';

import 'suwayomi_input_config.dart';

class PadWelcome extends StatelessWidget {
  const PadWelcome({super.key});
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final pad = XboxGamepadService.instance;
    return ListenableBuilder(
        listenable: Listenable.merge([pad.invitation, pad.entering]),
        builder: (context, _) {
          if (pad.entering.value) {
            return TweenAnimationBuilder<double>(
                duration: Duration(
                    milliseconds:
                        MediaQuery.disableAnimationsOf(context) ? 1 : 740),
                tween: Tween(begin: 0, end: 1),
                onEnd: () => pad.entering.value = false,
                builder: (_, v, child) {
                  final alpha = 1 -
                      Curves.easeIn.transform(((v - .56) / .44).clamp(0, 1));
                  return IgnorePointer(
                      child: DecoratedBox(
                          decoration: BoxDecoration(
                              gradient: RadialGradient(
                                  radius: .95,
                                  colors: [
                                    c.primaryContainer.withValues(alpha: alpha),
                                    c.surface.withValues(alpha: alpha),
                                  ])),
                          child: Center(
                              child: Transform.scale(
                                  scale: .84 +
                                      .16 * Curves.easeOutCubic.transform(v),
                                  child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.sports_esports_rounded,
                                            color: c.primary
                                                .withValues(alpha: alpha),
                                            size: 72),
                                        Text('YOMIHIME',
                                            style: TextStyle(
                                                inherit: false,
                                                fontSize: 23,
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: 6,
                                                color: c.onSurface
                                                    .withValues(alpha: alpha))),
                                        const SizedBox(height: 18),
                                        Container(
                                            height: 2,
                                            width: 190 *
                                                Curves.easeOut.transform(v),
                                            color: c.primary
                                                .withValues(alpha: alpha)),
                                      ])))));
                });
          }
          final yes = pad.invitation.value;
          if (yes == null) return const SizedBox.shrink();
          Widget choice(bool value, String label) {
            final active = yes == value;
            return Expanded(
                child: TextButton(
                    style: TextButton.styleFrom(
                        backgroundColor:
                            active ? c.primary : c.surfaceContainerHighest,
                        foregroundColor: active ? c.onPrimary : c.onSurface,
                        minimumSize: const Size(0, 52),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12))),
                    onPressed: () => pad.chooseConsole(value),
                    child: Text(label)));
          }

          return Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent) {
                  final key = event.logicalKey;
                  if (key == LogicalKeyboardKey.escape) {
                    pad.chooseConsole(false);
                  }
                  if (key == LogicalKeyboardKey.enter) pad.chooseConsole(yes);
                  if (key == LogicalKeyboardKey.arrowLeft) {
                    pad.invitation.value = true;
                  }
                  if (key == LogicalKeyboardKey.arrowRight) {
                    pad.invitation.value = false;
                  }
                }
                return KeyEventResult.handled;
              },
              child: Stack(children: [
                const ModalBarrier(
                    dismissible: false, color: Color(0xb2070b15)),
                Center(
                    child: SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 462),
                            child: Material(
                                color: c.surface,
                                shape: RoundedRectangleBorder(
                                    side: BorderSide(color: c.outlineVariant),
                                    borderRadius: BorderRadius.circular(24)),
                                child: Padding(
                                    padding: const EdgeInsets.all(28),
                                    child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.sports_esports_rounded,
                                              size: 56, color: c.primary),
                                          const SizedBox(height: 10),
                                          Text('已连接手柄',
                                              style: TextStyle(
                                                  color: c.primary,
                                                  fontWeight: FontWeight.w600)),
                                          const SizedBox(height: 6),
                                          Text('切换至手柄界面？',
                                              style: TextStyle(
                                                  color: c.onSurface,
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 24)),
                                          const SizedBox(height: 10),
                                          Text(
                                              '用方向键浏览封面，按 A 打开漫画。\n保留鼠标模式可继续用左摇杆移动光标。',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                  color: c.onSurfaceVariant,
                                                  height: 1.6)),
                                          const SizedBox(height: 24),
                                          Row(children: [
                                            choice(true, '是，进入手柄界面'),
                                            const SizedBox(width: 10),
                                            choice(false, '否，使用鼠标')
                                          ]),
                                          const SizedBox(height: 16),
                                          Text(
                                              '← →  选择       A  确认       B  使用鼠标',
                                              style: TextStyle(
                                                  color: c.onSurfaceVariant,
                                                  fontSize: 13))
                                        ]))))))
              ]));
        });
  }
}

class PadShell extends StatefulWidget {
  const PadShell({
    super.key,
    this.onMenu,
    this.tint,
    this.confirmHint,
    this.secondaryHint,
    this.extraHints,
    this.tabs,
    this.activeTab,
    this.onSelectTab,
    this.resetFocusOnTab,
    this.headerStatus,
    this.pageTitle,
    this.onBack,
    required this.child,
  });
  final VoidCallback? onMenu;
  final PadCoverTint? tint;
  final String? confirmHint;
  final String? secondaryHint;
  final List<({String key, String label, Color? color})>? extraHints;
  final List<({String label, IconData icon, int? badge})>? tabs;
  final int? activeTab;
  final ValueChanged<int>? onSelectTab;
  final bool Function(int newTab)? resetFocusOnTab;
  final List<Widget>? headerStatus;
  final String? pageTitle;
  final VoidCallback? onBack;
  final Widget child;

  @override
  State<PadShell> createState() => _PadShellState();
}

class _PadShellState extends State<PadShell> {
  @override
  void didUpdateWidget(covariant PadShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final prevTab = oldWidget.activeTab;
    final nextTab = widget.activeTab;
    if (nextTab != null && prevTab != nextTab) {
      GamepadFocus.notifyTabChanged(
        nextTab,
        previousTab: prevTab,
        resetScrollAndFocus: widget.resetFocusOnTab?.call(nextTab) ?? false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final menu = widget.onMenu;
    final tabs = widget.tabs;
    final activeTab = widget.activeTab;
    final onSelectTab = widget.onSelectTab;
    final headerStatus = widget.headerStatus;
    final pageTitle = widget.pageTitle;
    final onBack = widget.onBack;
    final confirmHint = widget.confirmHint;
    final secondaryHint = widget.secondaryHint;
    final extraHints = widget.extraHints;
    final tint = widget.tint;
    final child = widget.child;
    final hasTabs = tabs != null && tabs.isNotEmpty;
    Widget shoulderCap(String text) {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              c.surfaceContainerHighest.withValues(alpha: isDark ? 0.96 : 1.0),
              c.surfaceContainerHigh.withValues(alpha: isDark ? 0.88 : 0.95),
            ],
          ),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: Colors.white.withValues(alpha: isDark ? 0.14 : 0.55),
            width: 0.9,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.12),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
            color: c.onSurface,
          ),
        ),
      );
    }
    final isDarkShell = Theme.of(context).brightness == Brightness.dark;
    final content = SafeArea(
        child: Column(children: [
      if (hasTabs)
        PadFocusExclude(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
            child: LayoutBuilder(
            builder: (context, constraints) {
              final tabStrip = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  shoulderCap('LB'),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: c.surfaceContainerLow
                            .withValues(alpha: isDarkShell ? 0.72 : 0.88),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white
                              .withValues(alpha: isDarkShell ? 0.10 : 0.55),
                          width: 0.8,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black
                                .withValues(alpha: isDarkShell ? 0.28 : 0.08),
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (int i = 0; i < tabs.length; i++) ...[
                              if (i > 0) const SizedBox(width: 6),
                              _PadShellTabPill(
                                tabIndex: i,
                                label: tabs[i].label,
                                icon: tabs[i].icon,
                                badge: tabs[i].badge,
                                active: i == activeTab,
                                onTap: () => onSelectTab?.call(i),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  shoulderCap('RB'),
                ],
              );
              final statusList = headerStatus;
              if (statusList == null || statusList.isEmpty) {
                return Center(child: tabStrip);
              }
              final statusRow = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int i = 0; i < statusList.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    statusList[i],
                  ],
                ],
              );
              final canCenter = constraints.maxWidth >= 720;
              if (!canCenter) {
                return Row(
                  children: [
                    Flexible(child: tabStrip),
                    const SizedBox(width: 12),
                    statusRow,
                  ],
                );
              }
              final statusReserve = math.min(
                constraints.maxWidth * 0.22,
                math.max(120.0, statusList.length * 140.0),
              );
              return Stack(
                alignment: Alignment.center,
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: statusReserve),
                    child: Center(child: tabStrip),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: statusRow,
                  ),
                ],
              );
            },
          ),
        ),
        ),
      if (pageTitle != null)
        PadFocusExclude(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
            child: Row(
              children: [
                if (onBack != null) ...[
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onBack,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 42),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: c.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.arrow_back_rounded,
                                size: 18, color: c.onSurface),
                            const SizedBox(width: 6),
                            Text(
                              '返回',
                              style: TextStyle(
                                color: c.onSurface,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Text(
                    pageTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.onSurface,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (!hasTabs &&
                    headerStatus != null &&
                    headerStatus.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  for (final w in headerStatus) ...[
                    w,
                    const SizedBox(width: 8),
                  ],
                ],
              ],
            ),
          ),
        ),
      Expanded(child: child),
      PadFocusExclude(
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: Colors.white.withValues(alpha: isDarkShell ? 0.08 : 0.45),
                width: 1,
              ),
            ),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                c.surfaceContainerLow.withValues(alpha: isDarkShell ? 0.62 : 0.72),
                c.surface.withValues(alpha: isDarkShell ? 0.90 : 0.94),
              ],
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDarkShell ? 0.24 : 0.06),
                blurRadius: 12,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(children: [
                if (menu != null) ...[
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: menu,
                      child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Stack(alignment: Alignment.center, children: [
                            PadKeyHint('Xbox', '菜单', c.onSurface),
                            ValueListenableBuilder(valueListenable: inputMode,
                              builder: (context, mode, _) => AnimatedOpacity(
                                duration: InteractionTheme.duration(context),
                                opacity: mode == AppInputMode.gamepad ? 0 : 1,
                                child: const Icon(Icons.menu, size: 22, semanticLabel: '菜单'),
                              )),
                          ])),
                    ),
                  ),
                  ListenableBuilder(
                    listenable: InputControlConfig.instance,
                    builder: (_, __) => PadKeyHint(
                      'View',
                      InputControlConfig.instance.viewButtonAction.label,
                      c.onSurface,
                    ),
                  ),
                ],
                PadKeyHint('A', confirmHint ?? '确认', c.primary),
                const PadKeyHint('B', '返回', Color(0xffff9a99)),
                if (menu != null || secondaryHint != null)
                  PadKeyHint('X', secondaryHint ?? '长按', const Color(0xff92c3ff)),
                const PadKeyHint('Y', '键盘', Color(0xffffd78c)),
                if (menu != null) ...[
                  PadKeyHint('LT / RT', '轮盘', c.primary),
                  PadKeyHint('LB / RB', '切页', c.onSurface)
                ] else
                  PadKeyHint('RS', '滚动', c.onSurface),
                if (extraHints != null)
                  for (final hint in extraHints)
                    PadKeyHint(hint.key, hint.label, hint.color ?? c.onSurface),
              ])),
        ),
      ),
    ]));
    Widget background(Color? color, Widget? body) {
      final accent = color ?? c.primaryContainer;
      final isAmoled = c.surface.computeLuminance() < 0.01;
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final topAlpha = color == null
          ? (isAmoled ? .20 : .45)
          : (isAmoled ? .14 : (isDark ? .24 : .31));
      final midAlpha =
          color == null ? 0.0 : (isAmoled ? .03 : (isDark ? .06 : .08));
      final bottomAlpha =
          color == null ? 0.0 : (isAmoled ? .08 : (isDark ? .15 : .20));
      final glowAlpha = color == null
          ? (isAmoled ? 0.09 : (isDark ? 0.14 : 0.16))
          : (isAmoled ? 0.12 : (isDark ? 0.22 : 0.24));
      return AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 380),
          curve: AppMotion.morphIn,
          decoration: BoxDecoration(
              gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                Color.lerp(c.surface, accent, topAlpha)!,
                Color.lerp(c.surface, accent, midAlpha)!,
                Color.lerp(c.surfaceContainer, accent, bottomAlpha)!
              ])),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.62, -0.82),
                radius: 1.05,
                colors: [
                  accent.withValues(alpha: glowAlpha),
                  accent.withValues(alpha: glowAlpha * 0.28),
                  Colors.transparent,
                ],
                stops: const [0.0, 0.45, 1.0],
              ),
            ),
            child: body,
          ));
    }

    return Material(
        color: c.surface,
        child: tint == null
            ? background(null, content)
            : ValueListenableBuilder<Color?>(
                valueListenable: tint,
                builder: (_, color, body) => background(color, body),
                child: content));
  }
}

class _PadShellTabPill extends StatelessWidget {
  const _PadShellTabPill({
    required this.tabIndex,
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
    this.badge,
  });

  final int tabIndex;
  final String label;
  final IconData icon;
  final int? badge;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final fg = active ? c.onPrimary : c.onSurfaceVariant;
    final bg = active
        ? c.primary
        : Colors.transparent;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
        duration: AppMotion.quick(context),
        curve: AppMotion.morphIn,
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: c.primary.withValues(alpha: 0.36),
                    blurRadius: 12,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: fg),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 14.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            if (badge != null && badge! > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: active
                      ? c.onPrimary.withValues(alpha: 0.22)
                      : c.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badge! > 99 ? '99+' : '$badge',
                  style: TextStyle(
                    color: active ? c.onPrimary : c.primary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      ),
    );
  }
}

/// Reusable pill filter chip for console UIs.
class PadFilterChip extends StatelessWidget {
  const PadFilterChip({
    super.key,
    this.tileKey,
    required this.label,
    required this.selected,
    required this.onTap,
    this.onHold,
    this.icon,
    this.leading,
    this.count,
    this.preferred = false,
  });

  final Key? tileKey;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onHold;
  final IconData? icon;
  final Widget? leading;
  final int? count;
  final bool preferred;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final bg = selected ? c.primary : c.surfaceContainerHigh;
    final fg = selected ? c.onPrimary : c.onSurface;
    return PadTile(
      key: tileKey,
      borderRadius: 999,
      focusScale: 1.02,
      onTap: onTap,
      onHold: onHold,
      preferred: preferred,
      child: AnimatedContainer(
        duration: AppMotion.quick(context),
        curve: AppMotion.morphIn,
        constraints: const BoxConstraints(minHeight: 42),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? c.primary.withValues(alpha: 0.45)
                : c.outlineVariant.withValues(alpha: 0.45),
            width: 0.8,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: c.primary.withValues(alpha: 0.28),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: 7),
            ] else if (icon != null) ...[
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 7),
            ],
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 14,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: fg.withValues(alpha: selected ? 0.22 : 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    color: fg,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Reusable console search bar with focusable clear button.
class PadSearchField extends StatelessWidget {
  const PadSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.focusNode,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(minHeight: 50),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(
        color: c.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(Icons.search_rounded, color: c.onSurfaceVariant, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              autofocus: autofocus,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              style: TextStyle(color: c.onSurface, fontSize: 15.5),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: TextStyle(color: c.onSurfaceVariant),
                border: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (_, value, __) {
              if (value.text.isEmpty) return const SizedBox.shrink();
              return PadTile(
                borderRadius: 999,
                onTap: () {
                  controller.clear();
                  onChanged?.call('');
                  onClear?.call();
                },
                child: Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.surfaceContainerHighest,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.close_rounded,
                      size: 18, color: c.onSurfaceVariant),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Reusable section header for console pages.
class PadSectionHeader extends StatelessWidget {
  const PadSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 3.5,
            height: 20,
            decoration: BoxDecoration(
              color: c.primary,
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          const SizedBox(width: 10),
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
                    fontSize: 17.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 2,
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
          if (trailing != null) ...[
            const SizedBox(width: 12),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// Centered PadWelcome-style confirm dialog with safe default focus on Cancel.
Future<bool> showPadConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool destructive = false,
}) async {
  final result = await showAppMotionDialog<bool>(
    context: context,
    builder: (ctx) {
      final c = Theme.of(ctx).colorScheme;
      final confirmBg = destructive ? c.error : c.primary;
      final confirmFg = destructive ? c.onError : c.onPrimary;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 462),
            child: Material(
              color: c.surface,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: c.outlineVariant),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      destructive
                          ? Icons.warning_amber_rounded
                          : Icons.help_outline_rounded,
                      size: 48,
                      color: destructive ? c.error : c.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c.onSurface,
                        fontWeight: FontWeight.bold,
                        fontSize: 22,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c.onSurfaceVariant,
                        fontSize: 15,
                        height: 1.55,
                      ),
                    ),
                    const SizedBox(height: 24),
                    Row(
                      children: [
                        Expanded(
                          child: PadTile(
                            preferred: true,
                            borderRadius: 12,
                            onTap: () => Navigator.of(ctx).pop(false),
                            child: Container(
                              height: 52,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: c.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                cancelLabel,
                                style: TextStyle(
                                  color: c.onSurface,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: PadTile(
                            borderRadius: 12,
                            onTap: () => Navigator.of(ctx).pop(true),
                            child: Container(
                              height: 52,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: confirmBg,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                confirmLabel,
                                style: TextStyle(
                                  color: confirmFg,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '← → 选择 · A 确认 · B 取消',
                      style: TextStyle(
                        color: c.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
  return result ?? false;
}

/// Centered PadWelcome-style text input dialog.
Future<String?> showPadTextInputDialog({
  required BuildContext context,
  required String title,
  String? subtitle,
  String initialValue = '',
  String hintText = '',
  String confirmLabel = '确定',
  String cancelLabel = '取消',
}) =>
    showAppMotionDialog<String>(
      context: context,
      builder: (_) => _PadTextInputDialog(
        title: title,
        subtitle: subtitle,
        initialValue: initialValue,
        hintText: hintText,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
      ),
    );

class _PadTextInputDialog extends StatefulWidget {
  const _PadTextInputDialog({
    required this.title,
    this.subtitle,
    required this.initialValue,
    required this.hintText,
    required this.confirmLabel,
    required this.cancelLabel,
  });

  final String title;
  final String? subtitle;
  final String initialValue;
  final String hintText;
  final String confirmLabel;
  final String cancelLabel;

  @override
  State<_PadTextInputDialog> createState() => _PadTextInputDialogState();
}

class _PadTextInputDialogState extends State<_PadTextInputDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Material(
            color: c.surface,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: c.outlineVariant),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: c.onSurface,
                      fontWeight: FontWeight.bold,
                      fontSize: 22,
                    ),
                  ),
                  if (widget.subtitle != null &&
                      widget.subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      widget.subtitle!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c.onSurfaceVariant,
                        fontSize: 14,
                        height: 1.5,
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  Container(
                    constraints: const BoxConstraints(minHeight: 52),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: c.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: c.outlineVariant.withValues(alpha: 0.7),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _controller,
                            autofocus: true,
                            onSubmitted: (v) => Navigator.of(context).pop(v),
                            style: TextStyle(color: c.onSurface, fontSize: 16),
                            decoration: InputDecoration(
                              hintText: widget.hintText,
                              hintStyle: TextStyle(color: c.onSurfaceVariant),
                              border: InputBorder.none,
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: PadTile(
                          borderRadius: 12,
                          onTap: () => Navigator.of(context).pop(),
                          child: Container(
                            height: 52,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: c.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              widget.cancelLabel,
                              style: TextStyle(
                                color: c.onSurface,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: PadTile(
                          preferred: true,
                          borderRadius: 12,
                          onTap: () =>
                              Navigator.of(context).pop(_controller.text),
                          child: Container(
                            height: 52,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: c.primary,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              widget.confirmLabel,
                              style: TextStyle(
                                color: c.onPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Y 键盘 · A 确认 · B 取消',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: c.onSurfaceVariant,
                      fontSize: 13,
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
}

class XboxLogoIcon extends StatelessWidget {
  const XboxLogoIcon({super.key, this.size = 16, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _XboxLogoPainter(color)),
    );
  }
}

class _XboxLogoPainter extends CustomPainter {
  const _XboxLogoPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide * 0.46;
    Offset pt(double x, double y) =>
        Offset(center.dx + x * r, center.dy + y * r);

    canvas.saveLayer(rect, Paint());
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: center, radius: r)),
    );
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = color
        ..isAntiAlias = true,
    );
    final cut = Paint()
      ..blendMode = BlendMode.clear
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final leftToRight = Path()
      ..moveTo(pt(-0.66, -0.74).dx, pt(-0.66, -0.74).dy)
      ..quadraticBezierTo(
        pt(0.18, -0.22).dx,
        pt(0.18, -0.22).dy,
        pt(0.84, 0.56).dx,
        pt(0.84, 0.56).dy,
      )
      ..lineTo(pt(0.62, 0.78).dx, pt(0.62, 0.78).dy)
      ..quadraticBezierTo(
        pt(-0.08, 0.04).dx,
        pt(-0.08, 0.04).dy,
        pt(-0.78, -0.54).dx,
        pt(-0.78, -0.54).dy,
      )
      ..close();
    final rightToLeft = Path()
      ..moveTo(pt(0.66, -0.74).dx, pt(0.66, -0.74).dy)
      ..quadraticBezierTo(
        pt(-0.18, -0.22).dx,
        pt(-0.18, -0.22).dy,
        pt(-0.84, 0.56).dx,
        pt(-0.84, 0.56).dy,
      )
      ..lineTo(pt(-0.62, 0.78).dx, pt(-0.62, 0.78).dy)
      ..quadraticBezierTo(
        pt(0.08, 0.04).dx,
        pt(0.08, 0.04).dy,
        pt(0.78, -0.54).dx,
        pt(0.78, -0.54).dy,
      )
      ..close();
    canvas.drawPath(leftToRight, cut);
    canvas.drawPath(rightToLeft, cut);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_XboxLogoPainter old) => old.color != color;
}

class PadKeyHint extends StatelessWidget {
  const PadKeyHint(this.keyName, this.text, this.color, {super.key});
  final String keyName, text;
  final Color color;
  @override
  Widget build(BuildContext context) => PadFade(child: _hint(context));
  Widget _hint(BuildContext context) {
    final isDarkColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark;
    final fg = isDarkColor ? Colors.white : Colors.black;
    final topColor =
        Color.lerp(color, Colors.white, isDarkColor ? 0.14 : 0.22)!;
    final bottomColor =
        Color.lerp(color, Colors.black, isDarkColor ? 0.16 : 0.08)!;
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
              alignment: Alignment.center,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [topColor, bottomColor],
                  ),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: isDarkColor ? 0.22 : 0.45),
                    width: 0.8,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.26),
                      blurRadius: 4,
                      offset: const Offset(0, 1.5),
                    ),
                  ]),
              child: keyName == 'Xbox'
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        XboxLogoIcon(size: 14, color: fg),
                        const SizedBox(width: 4),
                        Text('Xbox',
                            style: TextStyle(
                                fontSize: 12.5,
                                color: fg,
                                fontWeight: FontWeight.w800)),
                      ],
                    )
                  : Text(keyName,
                      style: TextStyle(
                          fontSize: 12.5,
                          color: fg,
                          fontWeight: FontWeight.w800))),
          const SizedBox(width: 7),
          Text(text,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500))
        ]));
  }
}

/// Reusable >= 64lp switch row for gamepad-friendly console UIs.
class PadSwitchRow extends StatelessWidget {
  const PadSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    required this.value,
    required this.onChanged,
    this.preferred = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool preferred;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final enabled = onChanged != null;
    final bg = value
        ? Color.lerp(c.surfaceContainerHigh, c.primaryContainer, 0.28)!
        : c.surfaceContainerHigh;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: PadTile(
        focusId: ValueKey('pad-switch-$title'),
        preferred: preferred,
        borderRadius: 14,
        focusScale: 1.014,
        onTap: enabled ? () => onChanged!(!value) : () {},
        child: Opacity(
          opacity: enabled ? 1.0 : 0.55,
          child: AnimatedContainer(
            duration: AppMotion.quick(context),
            curve: AppMotion.morphIn,
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: value
                    ? c.primary.withValues(alpha: 0.32)
                    : c.outlineVariant.withValues(alpha: 0.35),
                width: 0.8,
              ),
            ),
            child: Row(
              children: [
                if (icon != null) ...[
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: value
                          ? c.primary.withValues(alpha: 0.16)
                          : c.surfaceContainerHighest.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(icon,
                        color: value ? c.primary : c.onSurfaceVariant,
                        size: 22),
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: c.onSurface,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: c.onSurfaceVariant,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                AnimatedContainer(
                  duration: AppMotion.quick(context),
                  curve: AppMotion.morphIn,
                  width: 52,
                  height: 30,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: value ? c.primary : c.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(
                      color: value ? c.primary : c.outlineVariant,
                      width: 1.5,
                    ),
                  ),
                  child: AnimatedAlign(
                    duration: AppMotion.quick(context),
                    curve: AppMotion.morphIn,
                    alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: value ? c.onPrimary : c.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Reusable >= 64lp action row for gamepad-friendly console UIs.
class PadActionRow extends StatelessWidget {
  const PadActionRow({
    super.key,
    required this.title,
    this.subtitle,
    this.trailingText,
    this.trailingIcon = Icons.chevron_right_rounded,
    this.icon,
    required this.onTap,
    this.preferred = false,
    this.active = false,
    this.destructive = false,
  });

  final String title;
  final String? subtitle;
  final String? trailingText;
  final IconData? trailingIcon;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool preferred;
  final bool active;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final enabled = onTap != null;
    final accent = destructive ? c.error : c.primary;
    final bg = active
        ? c.primaryContainer.withValues(alpha: 0.55)
        : c.surfaceContainerHigh;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: PadTile(
        focusId: ValueKey('pad-action-$title'),
        preferred: preferred,
        borderRadius: 14,
        focusScale: 1.014,
        onTap: onTap ?? () {},
        child: Opacity(
          opacity: enabled ? 1.0 : 0.55,
          child: AnimatedContainer(
            duration: AppMotion.quick(context),
            curve: AppMotion.morphIn,
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: active
                    ? c.primary.withValues(alpha: 0.38)
                    : (destructive
                        ? c.error.withValues(alpha: 0.28)
                        : c.outlineVariant.withValues(alpha: 0.35)),
                width: 0.8,
              ),
            ),
            child: Row(
              children: [
                if (icon != null) ...[
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: destructive
                          ? accent.withValues(alpha: 0.14)
                          : c.primary.withValues(alpha: active ? 0.20 : 0.12),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(icon, color: accent, size: 22),
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: destructive ? accent : c.onSurface,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: c.onSurfaceVariant,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailingText != null && trailingText!.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: c.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        trailingText!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: active ? c.primary : c.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
                if (trailingIcon != null) ...[
                  const SizedBox(width: 8),
                  Icon(trailingIcon, color: c.onSurfaceVariant, size: 22),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Reusable >= 64lp stepper row with independent focusable - / + PadTiles.
class PadStepperRow extends StatelessWidget {
  const PadStepperRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.valueLabel,
    required this.progress,
    required this.onDecrement,
    required this.onIncrement,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final String valueLabel;
  final double progress;
  final VoidCallback? onDecrement;
  final VoidCallback? onIncrement;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    Widget stepButton(IconData icon, VoidCallback? callback) {
      final active = enabled && callback != null;
      return PadTile(
        onTap: active ? callback : () {},
        child: Opacity(
          opacity: active ? 1.0 : 0.4,
          child: Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: c.onSurface, size: 22),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Opacity(
        opacity: enabled ? 1.0 : 0.55,
        child: Container(
          constraints: const BoxConstraints(minHeight: 68),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: c.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: c.onSurface,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty)
                          Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: c.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: c.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      valueLabel,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: c.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  stepButton(Icons.remove_rounded, onDecrement),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: progress.clamp(0.0, 1.0),
                        minHeight: 8,
                        color: c.primary,
                        backgroundColor: c.surfaceContainerHighest,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  stepButton(Icons.add_rounded, onIncrement),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Reusable single-select dialog optimized for gamepad navigation.
Future<T?> showPadChoiceDialog<T>({
  required BuildContext context,
  required String title,
  required List<({T value, String label, String? subtitle})> options,
  required T current,
}) =>
    showAppMotionDialog<T>(
      context: context,
      builder: (ctx) {
        final c = Theme.of(ctx).colorScheme;
        return AlertDialog(
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final option in options)
                    PadActionRow(
                      title: option.label,
                      subtitle: option.subtitle,
                      active: option.value == current,
                      preferred: option.value == current,
                      trailingIcon: option.value == current
                          ? Icons.check_circle_rounded
                          : null,
                      icon: option.value == current
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      onTap: () => Navigator.of(ctx).pop(option.value),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            PadTile(
              onTap: () => Navigator.of(ctx).pop(),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text('取消', style: TextStyle(color: c.onSurfaceVariant)),
              ),
            ),
          ],
        );
      },
    );

extension WheelGlyph on WheelAction {
  IconData get icon => switch (this) {
        WheelAction.library => Icons.collections_bookmark_rounded,
        WheelAction.updates => Icons.new_releases_rounded,
        WheelAction.history => Icons.history_rounded,
        WheelAction.browse => Icons.explore_rounded,
        WheelAction.more => Icons.more_horiz_rounded,
        WheelAction.queue => Icons.download_rounded,
        WheelAction.search => Icons.search_rounded,
        WheelAction.settings => Icons.settings_rounded,
        WheelAction.downloads => Icons.offline_pin_rounded,
        WheelAction.stats => Icons.bar_chart_rounded,
        WheelAction.calendar => Icons.calendar_month_rounded,
        WheelAction.backup => Icons.cloud_sync_rounded,
        WheelAction.quick => Icons.manage_search_rounded,
        WheelAction.sources => Icons.public_rounded,
        WheelAction.errors => Icons.report_problem_rounded,
        WheelAction.keyboard => Icons.keyboard_rounded,
        WheelAction.mouse => Icons.mouse_rounded,
      };
}

class PadWheelOverlay extends StatefulWidget {
  const PadWheelOverlay({super.key});
  @override
  State<PadWheelOverlay> createState() => _PadWheelOverlayState();
}

class _PadWheelOverlayState extends State<PadWheelOverlay>
    with SingleTickerProviderStateMixin {
  final pad = XboxGamepadService.instance;
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 190),
    reverseDuration: const Duration(milliseconds: 140),
  );
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _ctrl,
    curve: AppMotion.morphIn,
    reverseCurve: AppMotion.morphOut,
  );
  int _lastIndex = -1;
  bool _lastRight = false;
  List<WheelAction> _lastItems = const [];

  @override
  void initState() {
    super.initState();
    _ctrl.addStatusListener((_) {
      if (mounted) setState(() {});
    });
    pad.wheelSector.addListener(_onSectorChanged);
    final initial = pad.wheelSector.value;
    if (initial != null && initial < pad.wheelItems.length) {
      _lastIndex = initial;
      _lastRight = pad.wheelRight;
      _lastItems = pad.wheelItems;
      _ctrl.value = 1.0;
    }
  }

  void _onSectorChanged() {
    if (!mounted) return;
    final idx = pad.wheelSector.value;
    final items = pad.wheelItems;
    final reduced = InteractionTheme.reduced(context);
    if (idx != null && idx < items.length) {
      _lastIndex = idx;
      _lastRight = pad.wheelRight;
      _lastItems = items;
      if (reduced) {
        _ctrl.value = 1.0;
      } else {
        _ctrl.forward();
      }
      setState(() {});
    } else {
      if (reduced) {
        _ctrl.value = 0.0;
        setState(() {});
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    pad.wheelSector.removeListener(_onSectorChanged);
    _curved.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeIdx = pad.wheelSector.value;
    final isVisible = activeIdx != null && activeIdx < pad.wheelItems.length;
    if (!isVisible && _ctrl.isDismissed) {
      return const SizedBox.shrink();
    }
    final items = isVisible ? pad.wheelItems : _lastItems;
    final index = isVisible ? activeIdx : _lastIndex;
    if (items.isEmpty) return const SizedBox.shrink();
    final c = Theme.of(context).colorScheme;
    final reduced = InteractionTheme.reduced(context);
    final trigger = (isVisible ? pad.wheelRight : _lastRight) ? 'RT' : 'LT';

    Widget segment(int i) {
      final color = i == index ? c.onPrimary : c.onSurface;
      return Transform.translate(
          offset: Offset.fromDirection(
              i * 2 * math.pi / items.length - math.pi / 2, 178),
          child: AnimatedScale(
              scale: i == index && !reduced ? 1.08 : 1,
              duration: reduced ? Duration.zero : const Duration(milliseconds: 110),
              curve: AppMotion.morphIn,
              child: SizedBox(
                  width: 88,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(items[i].icon, size: 32, color: color),
                    const SizedBox(height: 4),
                    FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(items[i].label,
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 17,
                                color: color)))
                  ]))));
    }

    final wheel = Material(
        color: Colors.transparent,
        child: SizedBox.square(
            dimension: 500,
            child: Stack(alignment: Alignment.center, children: [
              Positioned.fill(
                  child: CustomPaint(
                      painter: _WheelPainter(index, items.length, c))),
              for (int i = 0; i < items.length; i++) segment(i),
              SizedBox(
                  width: 168,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.gamepad_rounded, color: c.primary, size: 32),
                    const SizedBox(height: 8),
                    FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                            index < 0 ? '$trigger 轮盘' : items[index].label,
                            style: TextStyle(
                                color: c.onSurface,
                                fontSize: 24,
                                fontWeight: FontWeight.bold))),
                    const SizedBox(height: 6),
                    Text(index < 0 ? '推动左摇杆选择' : '松开 $trigger 前往',
                        style: TextStyle(color: c.primary)),
                    Text('B  取消', style: TextStyle(color: c.onSurfaceVariant))
                  ])),
            ])));

    return IgnorePointer(
      ignoring: !isVisible,
      child: Stack(children: [
        FadeTransition(
          opacity: _curved,
          child: ModalBarrier(
              dismissible: false, color: c.scrim.withValues(alpha: .6)),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: FadeTransition(
                opacity: _curved,
                child: reduced
                    ? wheel
                    : ScaleTransition(
                        scale: Tween<double>(begin: 0.88, end: 1.0)
                            .animate(_curved),
                        child: wheel,
                      ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

class _WheelPainter extends CustomPainter {
  const _WheelPainter(this.index, this.count, this.c);
  final int index, count;
  final ColorScheme c;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    canvas.drawCircle(center, 111, Paint()..color = c.surface);
    final paint = Paint()..style = PaintingStyle.stroke;
    final step = math.pi * 2 / count;
    for (int i = 0; i < count; i++) {
      final angle = (i - .5) * step - math.pi / 2 + .014;
      final active = i == index;
      canvas.drawArc(
          Rect.fromCircle(center: center, radius: active ? 181 : 175),
          angle,
          step - .028,
          false,
          paint
            ..strokeWidth = active ? 120 : 110
            ..color = active ? c.primary : c.surfaceContainerHigh);
      if (active) {
        canvas.drawArc(
            Rect.fromCircle(center: center, radius: 246),
            angle,
            step - .028,
            false,
            paint
              ..strokeWidth = 10
              ..color = c.primary.withValues(alpha: 0.26));
      }
      canvas.drawArc(
          Rect.fromCircle(center: center, radius: active ? 246 : 235),
          angle,
          step - .028,
          false,
          paint
            ..strokeWidth = active ? 3.5 : 1.2
            ..color = active ? Colors.white.withValues(alpha: 0.65) : c.outlineVariant);
    }
    canvas.drawCircle(
      center,
      111,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = c.primary.withValues(alpha: 0.28),
    );
  }

  @override
  bool shouldRepaint(_WheelPainter old) =>
      index != old.index || count != old.count || c != old.c;
}

class PadWheelEditor extends StatefulWidget {
  const PadWheelEditor({super.key, required this.right});
  final bool right;
  @override
  State<PadWheelEditor> createState() => _PadWheelEditorState();
}

class _PadWheelEditorState extends State<PadWheelEditor> {
  late final items = InputControlConfig.instance.wheel(widget.right).toList();
  void move(int from, int to) => setState(() {
        final item = items.removeAt(from);
        items.insert(to, item);
      });
  Future<void> pick([int? index]) async {
    final console = XboxGamepadService.instance.console.value;
    final choice = await showDialog<WheelAction>(
        context: context,
        builder: (ctx) => SimpleDialog(title: const Text('选择功能'), children: [
              for (final a in WheelAction.values)
                if (!items.contains(a))
                  console
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: PadActionRow(
                            title: a.label,
                            icon: a.icon,
                            onTap: () => Navigator.pop(ctx, a),
                          ),
                        )
                      : ListTile(
                          leading: Icon(a.icon),
                          title: Text(a.label),
                          onTap: () => Navigator.pop(ctx, a)),
            ]));
    if (!mounted || choice == null) return;
    setState(() {
      if (index == null) {
        items.add(choice);
      } else {
        items[index] = choice;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final console = XboxGamepadService.instance.console.value;
    final c = Theme.of(context).colorScheme;
    Widget consoleIconButton(IconData icon, VoidCallback? onTap) => PadTile(
          onTap: onTap ?? () {},
          child: Opacity(
            opacity: onTap == null ? 0.35 : 1.0,
            child: Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 22, color: c.onSurface),
            ),
          ),
        );

    return AlertDialog(
        title: Text(
            '${widget.right ? "RT 右轮盘" : "LT 左轮盘"}    ${items.length} / 10'),
        content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('从正上方开始顺时针排列，点击功能名称可替换。'),
              const SizedBox(height: 8),
              for (int i = 0; i < items.length; i++)
                if (console)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 64),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: c.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(children: [
                        Expanded(
                          child: PadTile(
                            onTap: () => pick(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 10),
                              child: Row(children: [
                                Icon(items[i].icon, color: c.primary),
                                const SizedBox(width: 12),
                                Flexible(
                                  child: Text(
                                    '${i + 1}  ${items[i].label}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: c.onSurface,
                                    ),
                                  ),
                                ),
                              ]),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        consoleIconButton(
                          Icons.arrow_upward,
                          i == 0 ? null : () => move(i, i - 1),
                        ),
                        const SizedBox(width: 6),
                        consoleIconButton(
                          Icons.arrow_downward,
                          i == items.length - 1 ? null : () => move(i, i + 1),
                        ),
                        const SizedBox(width: 6),
                        consoleIconButton(
                          Icons.remove_circle_outline,
                          items.length == 1
                              ? null
                              : () => setState(() => items.removeAt(i)),
                        ),
                      ]),
                    ),
                  )
                else
                  Row(children: [
                    Expanded(
                        child: TextButton.icon(
                            icon: Icon(items[i].icon),
                            label: Text('${i + 1}  ${items[i].label}'),
                            onPressed: () => pick(i))),
                    IconButton(
                        tooltip: '上移',
                        onPressed: i == 0 ? null : () => move(i, i - 1),
                        icon: const Icon(Icons.arrow_upward)),
                    IconButton(
                        tooltip: '下移',
                        onPressed:
                            i == items.length - 1 ? null : () => move(i, i + 1),
                        icon: const Icon(Icons.arrow_downward)),
                    IconButton(
                        tooltip: '移除',
                        onPressed: items.length == 1
                            ? null
                            : () => setState(() => items.removeAt(i)),
                        icon: const Icon(Icons.remove_circle_outline)),
                  ]),
              if (items.length < WheelAction.maxItems) ...[
                const SizedBox(height: 8),
                console
                    ? PadActionRow(
                        title: '添加功能',
                        icon: Icons.add_rounded,
                        onTap: () => pick(),
                      )
                    : OutlinedButton.icon(
                        onPressed: () => pick(),
                        icon: const Icon(Icons.add),
                        label: const Text('添加功能')),
              ],
            ]))),
        actions: [
          if (console) ...[
            PadTile(
              onTap: () => setState(() {
                items
                  ..clear()
                  ..addAll(widget.right ? WheelAction.right : WheelAction.left);
              }),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text('恢复默认', style: TextStyle(color: c.primary)),
              ),
            ),
            PadTile(
              onTap: () => Navigator.pop(context),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text('取消', style: TextStyle(color: c.onSurfaceVariant)),
              ),
            ),
            PadTile(
              preferred: true,
              onTap: () {
                InputControlConfig.instance.setWheel(widget.right, items);
                Navigator.pop(context);
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                decoration: BoxDecoration(
                  color: c.primary,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text('保存',
                    style: TextStyle(
                        color: c.onPrimary, fontWeight: FontWeight.w600)),
              ),
            ),
          ] else ...[
            TextButton(
                onPressed: () => setState(() {
                      items
                        ..clear()
                        ..addAll(widget.right
                            ? WheelAction.right
                            : WheelAction.left);
                    }),
                child: const Text('恢复默认')),
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消')),
            FilledButton(
                onPressed: () {
                  InputControlConfig.instance.setWheel(widget.right, items);
                  Navigator.pop(context);
                },
                child: const Text('保存')),
          ],
        ]);
  }
}

class PadQuickMenuEditor extends StatefulWidget {
  const PadQuickMenuEditor({super.key});
  @override
  State<PadQuickMenuEditor> createState() => _PadQuickMenuEditorState();
}

class _PadQuickMenuEditorState extends State<PadQuickMenuEditor> {
  final _config = InputControlConfig.instance;
  late List<WheelAction> items = _config.quickMenuItems.toList();

  void _commit() {
    _config.setQuickMenu(items);
  }

  void _move(int from, int to) {
    setState(() {
      final item = items.removeAt(from);
      items.insert(to, item);
      _commit();
    });
  }

  Future<void> _pick([int? index]) async {
    final console = XboxGamepadService.instance.console.value;
    final available = [
      for (final a in WheelAction.values)
        if (!items.contains(a)) a,
    ];
    if (available.isEmpty) return;
    final choice = await showDialog<WheelAction>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('选择功能'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final a in available)
                  console
                      ? PadActionRow(
                          title: a.label,
                          icon: a.icon,
                          onTap: () => Navigator.pop(ctx, a),
                        )
                      : ListTile(
                          leading: Icon(a.icon),
                          title: Text(a.label),
                          onTap: () => Navigator.pop(ctx, a),
                        ),
              ],
            ),
          ),
        ),
        actions: [
          console
              ? PadTile(
                  onTap: () => Navigator.pop(ctx),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    child: Text(
                      '取消',
                      style: TextStyle(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                    ),
                  ),
                )
              : TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('取消'),
                ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    setState(() {
      if (index == null) {
        if (items.length < WheelAction.maxQuickMenuItems) {
          items.add(choice);
        }
      } else {
        items[index] = choice;
      }
      _commit();
    });
  }

  void _remove(int index) {
    if (items.length <= 1) return;
    setState(() {
      items.removeAt(index);
      _commit();
    });
  }

  void _reset() {
    _config.resetQuickMenu();
    setState(() {
      items = _config.quickMenuItems.toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    final console = XboxGamepadService.instance.console.value;
    final c = Theme.of(context).colorScheme;
    final hasAvailable = items.length < WheelAction.maxQuickMenuItems &&
        items.length < WheelAction.values.length;

    Widget consoleIconButton(IconData icon, VoidCallback? onTap) => PadTile(
          onTap: onTap ?? () {},
          child: Opacity(
            opacity: onTap == null ? 0.35 : 1.0,
            child: Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 22, color: c.onSurface),
            ),
          ),
        );

    return AlertDialog(
      title: Text('快捷菜单配置    ${items.length} / ${WheelAction.maxQuickMenuItems}'),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('自定义快捷菜单中的功能与顺序，点击功能名称可替换。'),
              const SizedBox(height: 8),
              for (int i = 0; i < items.length; i++)
                if (console)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 64),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: c.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: PadTile(
                              onTap: () => _pick(i),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 10),
                                child: Row(
                                  children: [
                                    Icon(items[i].icon, color: c.primary),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        '${i + 1}  ${items[i].label}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                          color: c.onSurface,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          consoleIconButton(
                            Icons.arrow_upward,
                            i == 0 ? null : () => _move(i, i - 1),
                          ),
                          const SizedBox(width: 6),
                          consoleIconButton(
                            Icons.arrow_downward,
                            i == items.length - 1
                                ? null
                                : () => _move(i, i + 1),
                          ),
                          const SizedBox(width: 6),
                          consoleIconButton(
                            Icons.remove_circle_outline,
                            items.length == 1 ? null : () => _remove(i),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: TextButton.icon(
                          icon: Icon(items[i].icon),
                          label: Text(
                            '${i + 1}  ${items[i].label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: () => _pick(i),
                        ),
                      ),
                      IconButton(
                        tooltip: '上移',
                        onPressed: i == 0 ? null : () => _move(i, i - 1),
                        icon: const Icon(Icons.arrow_upward),
                      ),
                      IconButton(
                        tooltip: '下移',
                        onPressed: i == items.length - 1
                            ? null
                            : () => _move(i, i + 1),
                        icon: const Icon(Icons.arrow_downward),
                      ),
                      IconButton(
                        tooltip: '移除',
                        onPressed:
                            items.length == 1 ? null : () => _remove(i),
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                    ],
                  ),
              if (hasAvailable) ...[
                const SizedBox(height: 8),
                console
                    ? PadActionRow(
                        title: '添加功能',
                        icon: Icons.add_rounded,
                        onTap: () => _pick(),
                      )
                    : OutlinedButton.icon(
                        onPressed: () => _pick(),
                        icon: const Icon(Icons.add),
                        label: const Text('添加功能'),
                      ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (console) ...[
          PadTile(
            onTap: _reset,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text('恢复默认', style: TextStyle(color: c.primary)),
            ),
          ),
          PadTile(
            preferred: true,
            onTap: () => Navigator.pop(context),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              decoration: BoxDecoration(
                color: c.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '关闭',
                style: TextStyle(
                  color: c.onPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ] else ...[
          TextButton(onPressed: _reset, child: const Text('恢复默认')),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ],
    );
  }
}

typedef PadMenuItem = ({String label, IconData icon, VoidCallback run});

Future<PadMenuItem?> showPadMenu(
        BuildContext context, List<PadMenuItem> actions,
        {required String active}) =>
    _showPadMenuRoute(context, actions, active: active);

class _PadMenuRoute extends PopupRoute<PadMenuItem> {
  _PadMenuRoute({
    required this.actions,
    required this.active,
    required Duration duration,
    required Duration reverseDuration,
  })  : _duration = duration,
        _reverseDuration = reverseDuration;

  final List<PadMenuItem> actions;
  final String active;
  final Duration _duration;
  final Duration _reverseDuration;

  @override
  Color? get barrierColor => Colors.black54;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => '关闭快捷菜单';

  @override
  Duration get transitionDuration => _duration;

  @override
  Duration get reverseTransitionDuration => _reverseDuration;

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    return AppMotionDrawerTransition(
      animation: animation,
      fromLeft: true,
      child: child,
    );
  }

  @override
  Widget buildPage(BuildContext ctx, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    final c = Theme.of(ctx).colorScheme;
    final isDark = Theme.of(ctx).brightness == Brightness.dark;
    return Align(
        alignment: Alignment.centerLeft,
        child: Container(
            width: 356,
            height: double.infinity,
            decoration: BoxDecoration(
              color: c.surface.withValues(alpha: isDark ? .95 : .97),
              borderRadius:
                  const BorderRadius.horizontal(right: Radius.circular(24)),
              border: Border(
                right: BorderSide(
                  color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.5),
                  width: 1,
                ),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.52 : 0.22),
                  blurRadius: 32,
                  offset: const Offset(8, 0),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius:
                  const BorderRadius.horizontal(right: Radius.circular(24)),
              child: Material(
                  color: Colors.transparent,
                  child: SafeArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: ListView(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 18, vertical: 22),
                                    children: [
                              Row(children: [
                                Container(
                                  width: 46,
                                  height: 46,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: c.primary.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: c.primary.withValues(alpha: 0.28),
                                    ),
                                  ),
                                  child: Icon(Icons.sports_esports_rounded,
                                      color: c.primary, size: 28),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Text('快捷菜单',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(ctx)
                                          .textTheme
                                          .headlineSmall
                                          ?.copyWith(fontWeight: FontWeight.w700)),
                                )
                              ]),
                              const SizedBox(height: 18),
                              for (final a in actions) ...[
                                if (a.label == WheelAction.search.label)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 6),
                                    child: Divider(
                                        color: c.outlineVariant
                                            .withValues(alpha: 0.45)),
                                  ),
                                Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 4),
                                    child: PadTile(
                                        preferred: a.label == active,
                                        borderRadius: 14,
                                        focusScale: 1.015,
                                        onTap: () => Navigator.of(ctx).pop(a),
                                        child: AnimatedContainer(
                                            duration: AppMotion.quick(ctx),
                                            curve: AppMotion.morphIn,
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 16, vertical: 14),
                                            decoration: BoxDecoration(
                                                borderRadius:
                                                    BorderRadius.circular(14),
                                                color: a.label == active
                                                    ? c.primaryContainer
                                                        .withValues(alpha: 0.85)
                                                    : c.surfaceContainerHigh
                                                        .withValues(alpha: 0.72),
                                                border: Border.all(
                                                  color: a.label == active
                                                      ? c.primary
                                                          .withValues(alpha: 0.4)
                                                      : c.outlineVariant
                                                          .withValues(alpha: 0.25),
                                                  width: 0.8,
                                                )),
                                            child: Row(children: [
                                              if (a.label == active) ...[
                                                Container(
                                                  width: 3.5,
                                                  height: 20,
                                                  decoration: BoxDecoration(
                                                    color: c.primary,
                                                    borderRadius:
                                                        BorderRadius.circular(99),
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                              ],
                                              Icon(a.icon,
                                                  color: a.label == active
                                                      ? c.primary
                                                      : c.onSurfaceVariant),
                                              const SizedBox(width: 14),
                                              Expanded(
                                                child: Text(a.label,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                        fontSize: 17.5,
                                                        fontWeight: a.label == active
                                                            ? FontWeight.w700
                                                            : FontWeight.w500,
                                                        color: c.onSurface)),
                                              )
                                            ]))))
                              ],
                            ])),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 12),
                            decoration: BoxDecoration(
                              border: Border(
                                top: BorderSide(
                                  color: c.outlineVariant
                                      .withValues(alpha: 0.35),
                                ),
                              ),
                              color: c.surfaceContainerLow
                                  .withValues(alpha: isDark ? 0.55 : 0.75),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Row(children: [
                                PadKeyHint('A', '确认', c.primary),
                                const PadKeyHint('B', '返回', Color(0xffff9a99)),
                              ]),
                            ),
                          ),
                        ],
                      ))),
            )));
  }
}

Future<PadMenuItem?> _showPadMenuRoute(
    BuildContext context, List<PadMenuItem> actions,
    {required String active}) {
  return Navigator.of(context, rootNavigator: true).push<PadMenuItem>(
    _PadMenuRoute(
      actions: actions,
      active: active,
      duration: AppMotion.standard(context),
      reverseDuration: AppMotion.quick(context),
    ),
  );
}
