import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/suwayomi/gamepad_console.dart';
import 'package:pica_comic/suwayomi/gamepad_focus.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';
import 'package:pica_comic/utils/show_blurred_dialog.dart';

/// Metadata for one of the 5 logical top-level navigation tabs.
class NavTabMeta {
  const NavTabMeta({
    required this.id,
    required this.label,
    required this.icon,
    required this.activeIcon,
  });

  final int id;
  final String label;
  final IconData icon;
  final IconData activeIcon;
}

const List<int> kDefaultNavTabOrder = [0, 1, 2, 3, 4];

const List<NavTabMeta> kNavTabEntries = [
  NavTabMeta(
    id: 0,
    label: '书架',
    icon: Icons.collections_bookmark_outlined,
    activeIcon: Icons.collections_bookmark,
  ),
  NavTabMeta(
    id: 1,
    label: '更新',
    icon: Icons.new_releases_outlined,
    activeIcon: Icons.new_releases,
  ),
  NavTabMeta(
    id: 2,
    label: '历史',
    icon: Icons.history_outlined,
    activeIcon: Icons.history,
  ),
  NavTabMeta(
    id: 3,
    label: '浏览',
    icon: Icons.explore_outlined,
    activeIcon: Icons.explore,
  ),
  NavTabMeta(
    id: 4,
    label: '更多',
    icon: Icons.more_horiz_outlined,
    activeIcon: Icons.more_horiz,
  ),
];

/// Returns a human-readable summary such as `'书架 → 更新 → 历史 → 浏览 → 更多'`.
String formatNavTabOrder(List<int> order) {
  final labels = <String>[];
  for (final id in order) {
    if (id >= 0 && id < kNavTabEntries.length) {
      labels.add(kNavTabEntries[id].label);
    }
  }
  if (labels.length != kNavTabEntries.length) {
    return kNavTabEntries.map((e) => e.label).join(' → ');
  }
  return labels.join(' → ');
}

/// Opens a dialog that lets the user customize the order of the 5 navigation tabs.
Future<void> showNavTabOrderDialog(BuildContext context) {
  return showBlurredDialog<void>(
    context: context,
    builder: (_) => const _NavTabOrderDialog(),
  );
}

class _NavTabOrderDialog extends StatefulWidget {
  const _NavTabOrderDialog();

  @override
  State<_NavTabOrderDialog> createState() => _NavTabOrderDialogState();
}

class _NavTabOrderDialogState extends State<_NavTabOrderDialog> {
  final SuwayomiService _service = SuwayomiService.instance;
  late List<int> _order;

  @override
  void initState() {
    super.initState();
    final current = _service.navTabOrder;
    if (current.length == 5 &&
        current.toSet().containsAll(kDefaultNavTabOrder)) {
      _order = List<int>.from(current);
    } else {
      _order = List<int>.from(kDefaultNavTabOrder);
    }
  }

  void _onReorder(int oldIndex, int newIndex) {
    if (oldIndex == newIndex) return;
    setState(() {
      final moved = _order.removeAt(oldIndex);
      _order.insert(newIndex, moved);
    });
  }

  void _moveItem(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _order.length) return;
    setState(() {
      final moved = _order.removeAt(index);
      _order.insert(target, moved);
    });
  }

  void _moveTo(int index, int target) {
    if (index < 0 ||
        index >= _order.length ||
        target < 0 ||
        target >= _order.length ||
        index == target) {
      return;
    }
    setState(() {
      final moved = _order.removeAt(index);
      _order.insert(target, moved);
    });
  }

  Future<void> _openConsoleMoveMenu(int index) async {
    final entry = kNavTabEntries[_order[index]];
    final actions = <PadMenuItem>[
      if (index > 0)
        (
          label: '上移',
          icon: Icons.arrow_upward_rounded,
          run: () => _moveItem(index, -1),
        ),
      if (index < _order.length - 1)
        (
          label: '下移',
          icon: Icons.arrow_downward_rounded,
          run: () => _moveItem(index, 1),
        ),
      if (index > 0)
        (
          label: '移到顶部',
          icon: Icons.vertical_align_top_rounded,
          run: () => _moveTo(index, 0),
        ),
      if (index < _order.length - 1)
        (
          label: '移到底部',
          icon: Icons.vertical_align_bottom_rounded,
          run: () => _moveTo(index, _order.length - 1),
        ),
    ];
    if (actions.isEmpty) return;
    final chosen = await showPadMenu(
      context,
      actions,
      active: entry.label,
    );
    chosen?.run();
  }

  void _restoreDefault() {
    setState(() {
      _order = List<int>.from(kDefaultNavTabOrder);
    });
  }

  Future<void> _save() async {
    await _service.setNavTabOrder(_order);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Widget _buildConsoleDialog(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final screen = MediaQuery.sizeOf(context);
    final dialogWidth = (screen.width - 48).clamp(360.0, 640.0);

    Widget stepButton({
      required IconData icon,
      required String label,
      required VoidCallback? onTap,
    }) {
      final enabled = onTap != null;
      return PadTile(
        borderRadius: 12,
        onTap: onTap ?? () {},
        child: Opacity(
          opacity: enabled ? 1.0 : 0.35,
          child: Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: scheme.onSurface),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(24),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: dialogWidth,
          maxHeight: screen.height * 0.88,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '自定义导航栏顺序',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: scheme.onSurface,
                        ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    formatNavTabOrder(_order),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (int index = 0; index < _order.length; index++) ...[
                      Builder(
                        builder: (context) {
                          final tabId = _order[index];
                          final entry = kNavTabEntries[tabId];
                          return Padding(
                            key: ValueKey('nav_tab_$tabId'),
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 64),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: PadTile(
                                      borderRadius: 12,
                                      onTap: () => _openConsoleMoveMenu(index),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 6,
                                        ),
                                        child: Row(
                                          children: [
                                            Container(
                                              width: 28,
                                              height: 28,
                                              alignment: Alignment.center,
                                              decoration: BoxDecoration(
                                                color: scheme.primaryContainer,
                                                shape: BoxShape.circle,
                                              ),
                                              child: Text(
                                                '${index + 1}',
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w700,
                                                  color:
                                                      scheme.onPrimaryContainer,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Icon(
                                              entry.activeIcon,
                                              size: 22,
                                              color: scheme.primary,
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Text(
                                                entry.label,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 16.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: scheme.onSurface,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  stepButton(
                                    icon: Icons.arrow_upward_rounded,
                                    label: '上移',
                                    onTap: index > 0
                                        ? () => _moveItem(index, -1)
                                        : null,
                                  ),
                                  const SizedBox(width: 6),
                                  stepButton(
                                    icon: Icons.arrow_downward_rounded,
                                    label: '下移',
                                    onTap: index < _order.length - 1
                                        ? () => _moveItem(index, 1)
                                        : null,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
              child: Row(
                children: [
                  PadTile(
                    borderRadius: 12,
                    onTap: _restoreDefault,
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '恢复默认',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  PadTile(
                    borderRadius: 12,
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '取消',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  PadTile(
                    preferred: true,
                    borderRadius: 12,
                    onTap: _save,
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '保存',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: scheme.onPrimary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                border: Border(
                  top: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.35),
                  ),
                ),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    PadKeyHint('A', '移动 / 确认', scheme.primary),
                    const PadKeyHint('B', '取消', Color(0xffff9a99)),
                    PadKeyHint('↑ ↓', '切换标签', scheme.onSurface),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (XboxGamepadService.instance.console.value) {
      return _buildConsoleDialog(context);
    }
    final scheme = Theme.of(context).colorScheme;
    final screen = MediaQuery.sizeOf(context);
    final dialogWidth = (screen.width - 32).clamp(320.0, 440.0);

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: dialogWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '自定义导航栏顺序',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formatNavTabOrder(_order),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 340),
              child: ReorderableListView.builder(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                padding: const EdgeInsets.symmetric(vertical: 6),
                itemCount: _order.length,
                onReorderItem: _onReorder,
                itemBuilder: (context, index) {
                  final tabId = _order[index];
                  final entry = kNavTabEntries[tabId];
                  return Material(
                    key: ValueKey('nav_tab_$tabId'),
                    color: Colors.transparent,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: scheme.outlineVariant.withValues(alpha: 0.6),
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            ReorderableDragStartListener(
                              index: index,
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(
                                  Icons.drag_handle,
                                  size: 20,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Container(
                              width: 22,
                              height: 22,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: scheme.primaryContainer,
                                shape: BoxShape.circle,
                              ),
                              child: Text(
                                '${index + 1}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Icon(entry.activeIcon, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                entry.label,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.copyWith(fontWeight: FontWeight.w500),
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: '上移',
                              onPressed: index > 0
                                  ? () => _moveItem(index, -1)
                                  : null,
                              icon: const Icon(Icons.keyboard_arrow_up),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: '下移',
                              onPressed: index < _order.length - 1
                                  ? () => _moveItem(index, 1)
                                  : null,
                              icon: const Icon(Icons.keyboard_arrow_down),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 16, 12),
              child: Row(
                children: [
                  TextButton(
                    onPressed: _restoreDefault,
                    child: const Text('恢复默认'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _save,
                    child: const Text('保存'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
