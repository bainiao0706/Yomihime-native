import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../components/input_mode.dart';
import '../components/motion.dart';

import 'xbox_gamepad_service.dart';
import 'gamepad_focus.dart';
import 'gamepad_console.dart';

/// Sits above navigation, dialogs and the lock screen. The keyboard sends
/// ordinary keys to the focused field and never reads its contents.
class GamepadOverlay extends StatelessWidget {
  const GamepadOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final pad = XboxGamepadService.instance;
    return Stack(children: [
      ValueListenableBuilder<String>(
        valueListenable: pad.notice,
        builder: (context, message, _) => IgnorePointer(
          child: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 44),
                child: AnimatedSwitcher(
                  duration: AppMotion.quick(context),
                  switchInCurve: AppMotion.morphIn,
                  switchOutCurve: AppMotion.morphOut,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, -0.18),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  ),
                  child: message.isEmpty
                      ? const SizedBox.shrink(key: ValueKey('pad-notice-empty'))
                      : Material(
                          key: ValueKey(message),
                          elevation: 5,
                          color: Theme.of(context).colorScheme.inverseSurface,
                          borderRadius: BorderRadius.circular(16),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 10),
                            child: Text(
                              message,
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onInverseSurface,
                              ),
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
      ValueListenableBuilder<bool>(
        valueListenable: pad.keyboardVisible,
        builder: (context, show, _) => _AnimatedPadKeyboard(visible: show),
      ),
      ValueListenableBuilder<bool>(
        valueListenable: pad.navigating,
        builder: (_, active, child) => active
            ? const Positioned.fill(child: GamepadFocus())
            : const SizedBox.shrink(),
      ),
      const Positioned.fill(child: PadWelcome()),
      const Positioned.fill(child: PadWheelOverlay()),
    ]);
  }
}

class _AnimatedPadKeyboard extends StatefulWidget {
  const _AnimatedPadKeyboard({required this.visible});
  final bool visible;

  @override
  State<_AnimatedPadKeyboard> createState() => _AnimatedPadKeyboardState();
}

class _AnimatedPadKeyboardState extends State<_AnimatedPadKeyboard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    value: widget.visible ? 1.0 : 0.0,
    duration: const Duration(milliseconds: 220),
    reverseDuration: const Duration(milliseconds: 165),
  );
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _ctrl,
    curve: AppMotion.morphIn,
    reverseCurve: AppMotion.morphOut,
  );

  @override
  void initState() {
    super.initState();
    _ctrl.addStatusListener((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant _AnimatedPadKeyboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) {
      final reduced = InteractionTheme.reduced(context);
      if (reduced) {
        _ctrl.value = widget.visible ? 1.0 : 0.0;
      } else if (widget.visible) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible && _ctrl.isDismissed) {
      return const SizedBox.shrink();
    }
    final reduced = InteractionTheme.reduced(context);
    final body = RepaintBoundary(
      key: widget.visible ? padKeyboardRoot : null,
      child: const _PadKeyboard(),
    );
    return IgnorePointer(
      ignoring: !widget.visible,
      child: ExcludeFocus(
        excluding: !widget.visible,
        child: FadeTransition(
          opacity: _curved,
          child: reduced
              ? body
              : ScaleTransition(
                  alignment: Alignment.bottomCenter,
                  scale: Tween<double>(
                    begin: 0.965,
                    end: 1.0,
                  ).animate(_curved),
                  child: body,
                ),
        ),
      ),
    );
  }
}

class _PadKeyboard extends StatefulWidget {
  const _PadKeyboard();
  @override
  State<_PadKeyboard> createState() => _PadKeyboardState();
}

class _PadKeyboardState extends State<_PadKeyboard> {
  bool top = false, shift = false, ctrl = false;
  final pad = XboxGamepadService.instance;
  void send(int code) {
    pad.sendKey(code,
        modifier: ctrl
            ? 0x11
            : shift
                ? 0x10
                : null);
    if (ctrl || shift) {
      setState(() {
        ctrl = false;
        shift = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget key(String label, VoidCallback action,
        {int flex = 2, bool active = false}) {
      return Expanded(
          flex: flex,
          child: Padding(
              padding: const EdgeInsets.all(2),
              child: Material(
                  color:
                      active ? colors.primary : colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                      onTap: action,
                      canRequestFocus: false,
                      borderRadius: BorderRadius.circular(8),
                      child: Center(
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(label,
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w500,
                                      color: active
                                          ? colors.onPrimary
                                          : colors.onSurface))))))));
    }

    Widget line(List<Widget> keys) => Expanded(
        child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: keys));
    List<Widget> letters(String row) => [
          for (final c in row.split(''))
            key(shift ? c.toUpperCase() : c,
                () => send(c.toUpperCase().codeUnitAt(0)))
        ];
    Widget symbol(String normal, String upper, int vk) =>
        key(shift ? upper : normal, () => send(vk));
    return SafeArea(
        child: Align(
            alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
            child: TextFieldTapRegion(
                child: ExcludeFocus(
                    child: Directionality(
                        textDirection: TextDirection.ltr,
                        child: LayoutBuilder(builder: (context, box) {
                          final width = math.min(820.0, box.maxWidth);
                          return SizedBox(
                              width: width,
                              height: math.min(box.maxHeight * 0.67, 310.0),
                              child: Material(
                                  elevation: 12,
                                  color: colors.surfaceContainer,
                                  borderRadius: BorderRadius.circular(14),
                                  child: Padding(
                                      padding: const EdgeInsets.all(6),
                                      child: Column(children: [
                                        line([
                                          key('Tab', () => send(9)),
                                          key(
                                              '全选',
                                              () => pad.sendKey(65,
                                                  modifier: 17)),
                                          key('清空', () {
                                            pad.sendKey(65, modifier: 17);
                                            pad.sendKey(8);
                                          }),
                                          key(
                                              '复制',
                                              () => pad.sendKey(67,
                                                  modifier: 17)),
                                          key(
                                              '粘贴',
                                              () => pad.sendKey(86,
                                                  modifier: 17)),
                                          key(
                                              '剪切',
                                              () => pad.sendKey(88,
                                                  modifier: 17)),
                                          key(
                                              '撤销',
                                              () => pad.sendKey(90,
                                                  modifier: 17)),
                                          key('中/英', () => pad.sendKey(16)),
                                          key(top ? '移到底部' : '移到顶部',
                                              () => setState(() => top = !top),
                                              flex: 3),
                                          key(
                                              '关闭',
                                              () => pad.keyboardVisible.value =
                                                  false),
                                        ]),
                                        line([
                                          for (var i = 0; i < 10; i++)
                                            key(
                                                shift
                                                    ? r'!@#$%^&*()'[i]
                                                    : '1234567890'[i],
                                                () => send('1234567890'
                                                    .codeUnitAt(i))),
                                          symbol('-', '_', 189),
                                          symbol('=', '+', 187),
                                          key('退格', () => send(8), flex: 3)
                                        ]),
                                        line([
                                          ...letters('qwertyuiop'),
                                          symbol('[', '{', 219),
                                          symbol(']', '}', 221),
                                          symbol('\\', '|', 220)
                                        ]),
                                        line([
                                          ...letters('asdfghjkl'),
                                          symbol(';', ':', 186),
                                          symbol("'", '"', 222),
                                          key('回车', () {
                                            send(13);
                                            pad.keyboardVisible.value = false;
                                          }, flex: 4)
                                        ]),
                                        line([
                                          key(
                                              'Shift',
                                              () => setState(() {
                                                    shift = !shift;
                                                    ctrl = false;
                                                  }),
                                              active: shift,
                                              flex: 3),
                                          ...letters('zxcvbnm'),
                                          symbol(',', '<', 188),
                                          symbol('.', '>', 190),
                                          symbol('/', '?', 191),
                                          symbol('`', '~', 192)
                                        ]),
                                        line([
                                          key(
                                              'Ctrl',
                                              () => setState(() {
                                                    ctrl = !ctrl;
                                                    shift = false;
                                                  }),
                                              active: ctrl),
                                          key('Home', () => send(36)),
                                          key('空格', () => send(32), flex: 6),
                                          key('End', () => send(35)),
                                          key('←', () => send(37)),
                                          key('↑', () => send(38)),
                                          key('↓', () => send(40)),
                                          key('→', () => send(39)),
                                          key('Del', () => send(46))
                                        ]),
                                      ]))));
                        }))))));
  }
}
