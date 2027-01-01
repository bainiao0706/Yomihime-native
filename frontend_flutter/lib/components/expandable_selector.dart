import 'dart:ui' show ImageFilter;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../suwayomi/gamepad_console.dart';
import '../suwayomi/gamepad_navigation.dart';
import '../suwayomi/xbox_gamepad_service.dart';
import 'input_mode.dart';
import 'interactive.dart';
import 'motion.dart';

typedef SearchOptions = Future<Map<String, String>> Function(String query);

class AppExpandableSelector extends StatefulWidget {
  const AppExpandableSelector(
      {super.key,
      required this.options,
      required this.value,
      required this.title,
      required this.onChanged,
      this.quickKeys,
      this.icon = Icons.language});
  final Map<String, String> options;
  final List<String>? quickKeys;
  final String value, title;
  final ValueChanged<String> onChanged;
  final IconData icon;
  @override
  State<AppExpandableSelector> createState() => _SelectorState();
}

class _SelectorState extends State<AppExpandableSelector> {
  final trigger = FocusNode();
  @override
  void dispose() {
    trigger.dispose();
    super.dispose();
  }

  Future<void> open() async {
    final options = widget.options;
    final quick = widget.quickKeys;
    final short = options.length <= 6;
    final subset = short || quick == null
        ? options
        : {
            for (final k
                in {widget.value, ...quick}.where(options.containsKey).take(5))
              k: options[k]!
          };
    final chosen = await showAppOptions(context,
        trigger: trigger,
        title: widget.title,
        options: subset,
        current: widget.value,
        expandedOptions: subset.length < options.length ? options : null,
        anchored: short || quick != null);
    if (mounted && chosen != null) widget.onChanged(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final console = XboxGamepadService.instance.console.value;
    return AppInteractiveButton(
        focusNode: trigger,
        onPressed: open,
        child: Container(
            constraints: BoxConstraints(minHeight: console ? 64 : 52),
            decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: scheme.surfaceContainerLow,
                border: Border.all(color: scheme.outlineVariant)),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(children: [
              Icon(widget.icon, color: scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(widget.title,
                        style: Theme.of(context).textTheme.labelMedium),
                    AnimatedSwitcher(
                        duration: InteractionTheme.duration(context),
                        child: Text(widget.options[widget.value] ?? '',
                            key: ValueKey(widget.value),
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyLarge))
                  ])),
              const Icon(Icons.expand_more)
            ])));
  }
}

Future<String?> showAppOptions(BuildContext context,
    {required FocusNode trigger,
    required String title,
    required Map<String, String> options,
    String? current,
    Map<String, String>? expandedOptions,
    bool anchored = false,
    SearchOptions? search,
    String searchHint = '搜索',
    String query = ''}) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final box = trigger.context!.findRenderObject()! as RenderBox;
  final rect = box.localToGlobal(Offset.zero,
          ancestor: nav.overlay!.context.findRenderObject()) &
      box.size;
  final duration = AppMotion.standard(context);
  final reverseDuration = AppMotion.quick(context);
  final panel = GlobalKey<_PanelState>();
  final pad = XboxGamepadService.instance;
  if (pad.modalCommands.value != null) return null;
  final route = _OptionsDialogRoute(
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: anchored ? Colors.black12 : Colors.black38,
      transitionDuration: duration,
      reverseDuration: reverseDuration,
      pageBuilder: (c, a, _) => _Panel(
          key: panel,
          anchor: anchored ? rect : null,
          options: options,
          current: current,
          title: title,
          expanded: expandedOptions,
          search: search,
          searchHint: searchHint,
          query: query));
  void dispatch(PadCommand cmd) {
    if (route.isCurrent) panel.currentState?.command(cmd);
  }

  pad.modalCommands.value = dispatch;
  try {
    final result = await nav.push(route);
    await route.completed;
    return result;
  } finally {
    if (pad.modalCommands.value == dispatch) {
      pad.keyboardVisible.value = false;
      pad.modalCommands.value = null;
    }
    if (context.mounted && trigger.context != null) trigger.requestFocus();
  }
}

class _Panel extends StatefulWidget {
  const _Panel(
      {super.key,
      required this.anchor,
      required this.options,
      required this.current,
      required this.title,
      required this.expanded,
      required this.search,
      required this.searchHint,
      required this.query});
  final Rect? anchor;
  final Map<String, String> options;
  final String? current;
  final String title, query, searchHint;
  final Map<String, String>? expanded;
  final SearchOptions? search;
  @override
  State<_Panel> createState() => _PanelState();
}

class _PanelState extends State<_Panel> {
  final nodes = <String, FocusNode>{};
  final field = FocusNode(), more = FocusNode(), submit = FocusNode();
  late final text = TextEditingController(text: widget.query);
  late Map<String, String> items = widget.options;
  bool searched = false;
  bool expanded = false, busy = false, error = false;
  bool get dialog => widget.anchor == null || expanded;
  FocusNode node(String key) =>
      nodes.putIfAbsent(key, () => FocusNode(debugLabel: key));
  List<FocusNode> get order => [
        if (dialog) field,
        if (widget.search != null && !busy) submit,
        ...items.keys.map(node),
        if (!expanded && widget.expanded != null) more
      ];
  void initial() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = widget.current;
      (current != null && items.containsKey(current)
              ? node(current)
              : items.isEmpty
                  ? field
                  : node(items.keys.first))
          .requestFocus();
    });
  }

  @override
  void initState() {
    super.initState();
    initial();
  }

  @override
  void dispose() {
    for (final f in [...nodes.values, field, more, submit]) {
      f.dispose();
    }
    text.dispose();
    super.dispose();
  }

  void close([String? result]) {
    if (ModalRoute.isCurrentOf(context) == true) Navigator.pop(context, result);
  }

  void move(int delta) {
    final list = order;
    final index = list.indexWhere((n) => n.hasFocus);
    list[(index + delta) % list.length].requestFocus();
  }

  void command(PadCommand cmd) {
    switch (cmd) {
      case PadCommand.back:
        close();
      case PadCommand.up:
      case PadCommand.scrollUp:
      case PadCommand.left:
        move(-1);
      case PadCommand.down:
      case PadCommand.scrollDown:
      case PadCommand.right:
        move(1);
      case PadCommand.keyboard:
        if (!dialog) return;
        field.requestFocus();
        XboxGamepadService.instance.keyboardVisible.value = dialog;
      case PadCommand.confirm:
        if (field.hasFocus) {
          XboxGamepadService.instance.keyboardVisible.value = true;
        } else {
          final c = FocusManager.instance.primaryFocus?.context;
          if (c != null) Actions.maybeInvoke(c, const ActivateIntent());
        }
      default:
        break;
    }
  }

  Future<void> runSearch() async {
    if (busy || text.text.trim().isEmpty) return;
    setState(() {
      busy = true;
      searched = true;
      error = false;
      items = {};
    });
    field.requestFocus();
    try {
      final results = await widget.search!(text.text.trim());
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        setState(() => items = results);
        initial();
      }
    } catch (_) {
      if (mounted) setState(() => error = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  KeyEventResult key(FocusNode n, KeyEvent event) {
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) {
        final pad = XboxGamepadService.instance;
        if (pad.keyboardVisible.value) {
          pad.keyboardVisible.value = false;
        } else {
          close();
        }
      }
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.tab ||
        k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown ||
        (!field.hasFocus &&
            (k == LogicalKeyboardKey.arrowLeft ||
                k == LogicalKeyboardKey.arrowRight))) {
      move(k == LogicalKeyboardKey.arrowUp ||
              k == LogicalKeyboardKey.arrowLeft ||
              k == LogicalKeyboardKey.tab &&
                  HardwareKeyboard.instance.isShiftPressed
          ? -1
          : 1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget row(String label, FocusNode focus, VoidCallback tap,
          {bool selected = false}) =>
      AppInteractiveButton(
          focusNode: focus,
          selected: selected,
          onPressed: tap,
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              child: Row(children: [
                Expanded(
                    child: Text(label,
                        maxLines: 3, overflow: TextOverflow.ellipsis)),
                if (selected)
                  Icon(Icons.check,
                      color: Theme.of(context).colorScheme.primary)
              ])));
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = InteractionTheme.of(context);
    final reduced = InteractionTheme.reduced(context);
    final motion = InteractionTheme.duration(context);
    final rect = widget.anchor;
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final top = safe.top + 8,
        bottom = size.height -
            safe.bottom -
            MediaQuery.viewInsetsOf(context).bottom -
            8;
    final up = rect != null &&
        bottom - rect.top < 360 &&
        rect.bottom - top > bottom - rect.top;
    final maxHeight = dialog
        ? (bottom - top).clamp(0.0, 560.0)
        : (up ? rect.bottom - top : bottom - rect!.top).clamp(0.0, 440.0);
    final width = (dialog ? 480.0 : rect!.width)
        .clamp(0.0, (size.width - 24).clamp(0.0, double.infinity));
    final left = dialog
        ? (size.width - width) / 2
        : rect!.left.clamp(12.0, size.width - width - 12);
    final blur = theme.enableBlur &&
        theme.enableLiquidGlass &&
        !MediaQuery.highContrastOf(context);
    Widget body = Material(
        color: scheme.surfaceContainerHigh.withValues(alpha: blur ? .95 : 1),
        child: FocusTraversalGroup(
            child: Focus(
                canRequestFocus: false,
                onKeyEvent: key,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                      child: _FadingList(
                          padding: const EdgeInsets.all(8),
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (dialog) ...[
                                  Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Text(widget.title,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleLarge)),
                                  Row(children: [
                                    Expanded(
                                        child: TextField(
                                            focusNode: field,
                                            controller: text,
                                            decoration: InputDecoration(
                                                prefixIcon:
                                                    const Icon(Icons.search),
                                                hintText: widget.searchHint),
                                            onSubmitted: (_) =>
                                                widget.search == null
                                                    ? initial()
                                                    : runSearch(),
                                            onChanged: (q) {
                                              if (widget.search == null) {
                                                setState(() => items = Map.of(
                                                    widget.expanded ??
                                                        widget.options)
                                                  ..removeWhere((k, v) =>
                                                      !('$v $k')
                                                          .toLowerCase()
                                                          .contains(q
                                                              .trim()
                                                              .toLowerCase())));
                                              }
                                            })),
                                    if (widget.search != null)
                                      AppInteractiveButton(
                                          focusNode: submit,
                                          onPressed: runSearch,
                                          loading: busy,
                                          child: const Padding(
                                              padding: EdgeInsets.all(14),
                                              child: Text('搜索')))
                                  ]),
                                  const SizedBox(height: 6)
                                ],
                                if (items.isEmpty && !busy)
                                  Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: Text(error
                                          ? '暂时无法连接，请重试'
                                          : widget.search != null &&
                                                  !searched &&
                                                  !error
                                              ? '输入英文、日文、简中、繁中或韩文书名及关键词'
                                              : '没有匹配的条目')),
                                for (final e in items.entries)
                                  row(e.value, node(e.key), () => close(e.key),
                                      selected: e.key == widget.current),
                                if (!expanded && widget.expanded != null)
                                  row('全部语言…', more, () {
                                    setState(() {
                                      expanded = true;
                                      items = widget.expanded!;
                                    });
                                    initial();
                                  }),
                              ]))),
                  ValueListenableBuilder(
                      valueListenable: inputMode,
                      builder: (c, m, _) => AnimatedSwitcher(
                          duration: motion,
                          child: m == AppInputMode.gamepad
                              ? const Padding(
                                  padding: EdgeInsets.only(bottom: 8),
                                  child: FittedBox(
                                      child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                        PadKeyHint('A', '确认', Colors.green),
                                        PadKeyHint('B', '返回', Colors.red)
                                      ])))
                              : const SizedBox.shrink()))
                ]))));
    if (blur) {
      body = BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12), child: body);
    }
    final anim = ModalRoute.of(context)!.animation!;
    final curved = CurvedAnimation(
      parent: anim,
      curve: AppMotion.morphIn,
      reverseCurve: AppMotion.morphOut,
    );
    final border = BorderRadius.circular(16);
    final content = Container(
        decoration: BoxDecoration(
            borderRadius: border,
            border: Border.all(color: scheme.outlineVariant),
            boxShadow: const [
              BoxShadow(
                  color: Colors.black26, blurRadius: 22, offset: Offset(0, 6))
            ]),
        child: ClipRRect(
            borderRadius: border,
            child: FadeTransition(
                opacity: anim.drive(CurveTween(
                    curve: const Interval(.10, 1, curve: Curves.easeOutCubic))),
                child: body)));
    final animatedContent = reduced
        ? content
        : dialog
            ? ScaleTransition(
                alignment: Alignment.center,
                scale: Tween<double>(begin: .95, end: 1.0).animate(curved),
                child: FadeTransition(opacity: curved, child: content),
              )
            : ScaleTransition(
                alignment: up ? Alignment.bottomCenter : Alignment.topCenter,
                scale: Tween<double>(begin: .985, end: 1.0).animate(curved),
                child: SizeTransition(
                  sizeFactor: curved,
                  alignment: up ? Alignment.bottomCenter : Alignment.topCenter,
                  child: content,
                ),
              );
    return Stack(children: [
      Positioned(
          left: left,
          width: width,
          top: dialog
              ? top
              : up
                  ? null
                  : rect!.top,
          bottom: dialog
              ? size.height - bottom
              : up
                  ? size.height - rect.bottom
                  : null,
          child: Align(
              alignment: dialog
                  ? Alignment.center
                  : up
                      ? Alignment.bottomCenter
                      : Alignment.topCenter,
              heightFactor: 1,
              child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxHeight),
                  child: animatedContent)))
    ]);
  }
}

class _OptionsDialogRoute extends RawDialogRoute<String> {
  _OptionsDialogRoute({
    required super.barrierLabel,
    required super.barrierColor,
    required super.transitionDuration,
    required Duration reverseDuration,
    required super.pageBuilder,
  })  : _reverseDuration = reverseDuration,
        super(
          requestFocus: true,
          transitionBuilder: (c, a, _, child) => FadeTransition(
            opacity: CurvedAnimation(
              parent: a,
              curve: AppMotion.morphIn,
              reverseCurve: AppMotion.morphOut,
            ),
            child: child,
          ),
        );

  final Duration _reverseDuration;

  @override
  Duration get reverseTransitionDuration => _reverseDuration;
}

class _FadingList extends StatefulWidget {
  const _FadingList({required this.padding, required this.child});
  final EdgeInsets padding;
  final Widget child;
  @override
  State<_FadingList> createState() => _FadingListState();
}

class _FadingListState extends State<_FadingList> {
  final controller = ScrollController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surfaceContainerHigh;
    Widget edge(bool top) => Positioned(
        left: 0,
        right: 0,
        top: top ? 0 : null,
        bottom: top ? null : 0,
        child: IgnorePointer(
            child: Container(
                height: 14,
                decoration: BoxDecoration(
                    gradient: LinearGradient(
                        begin:
                            top ? Alignment.topCenter : Alignment.bottomCenter,
                        end: top ? Alignment.bottomCenter : Alignment.topCenter,
                        colors: [surface, surface.withAlpha(0)])))));
    return NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) {
          if (n.depth == 0) setState(() {});
          return false;
        },
        child: ListenableBuilder(
            listenable: controller,
            child: SingleChildScrollView(
                controller: controller,
                primary: false,
                padding: widget.padding,
                child: widget.child),
            builder: (context, child) {
              final pos = controller.hasClients &&
                      controller.position.hasContentDimensions
                  ? controller.position
                  : null;
              return Stack(children: [
                child!,
                if ((pos?.extentBefore ?? 0) > 1) edge(true),
                if ((pos?.extentAfter ?? 0) > 1) edge(false)
              ]);
            }));
  }
}
