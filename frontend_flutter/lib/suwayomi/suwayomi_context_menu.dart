import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

VoidCallback? _activeContextMenuDismiss;

class SuwayomiMenuItem<T> {
  const SuwayomiMenuItem({
    required this.value,
    required this.label,
    required this.icon,
    this.destructive = false,
    this.enabled = true,
    this.dividerBefore = false,
  });

  final T value;
  final String label;
  final IconData icon;
  final bool destructive;
  final bool enabled;
  final bool dividerBefore;
}

class _ContextMenuLayoutDelegate extends SingleChildLayoutDelegate {
  const _ContextMenuLayoutDelegate({
    required this.anchor,
  });

  static const double _margin = 8.0;

  final Offset anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxW =
        (constraints.maxWidth - _margin * 2).clamp(0.0, double.infinity);
    final maxH =
        (constraints.maxHeight - _margin * 2).clamp(0.0, double.infinity);
    return BoxConstraints.loose(Size(maxW, maxH));
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxX =
        (size.width - childSize.width - _margin).clamp(_margin, double.infinity);
    final maxY = (size.height - childSize.height - _margin)
        .clamp(_margin, double.infinity);
    final dx = anchor.dx.clamp(_margin, maxX);
    final dy = anchor.dy.clamp(_margin, maxY);
    return Offset(dx, dy);
  }

  @override
  bool shouldRelayout(_ContextMenuLayoutDelegate oldDelegate) {
    return anchor != oldDelegate.anchor;
  }
}

Future<T?> showSuwayomiContextMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<SuwayomiMenuItem<T>> items,
}) async {
  if (items.isEmpty) return null;

  final overlayState = Overlay.maybeOf(context, rootOverlay: true);
  if (overlayState == null) return null;

  _activeContextMenuDismiss?.call();

  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final isAmoled = colors.surface == Colors.black;

  final overlayBox = overlayState.context.findRenderObject() as RenderBox?;
  final localPos = overlayBox != null
      ? overlayBox.globalToLocal(globalPosition)
      : globalPosition;

  final completer = Completer<T?>();
  final menuKey = GlobalKey();

  var dismissed = false;
  var pointerRouteRegistered = false;
  late final void Function(PointerEvent) onGlobalPointer;
  late final bool Function(KeyEvent) onKeyEvent;
  late final OverlayEntry entry;
  late final VoidCallback selfDismiss;

  void dismiss([T? value]) {
    if (dismissed) return;
    dismissed = true;
    if (pointerRouteRegistered) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(onGlobalPointer);
      pointerRouteRegistered = false;
    }
    HardwareKeyboard.instance.removeHandler(onKeyEvent);
    if (entry.mounted) {
      entry.remove();
    }
    if (_activeContextMenuDismiss == selfDismiss) {
      _activeContextMenuDismiss = null;
    }
    if (!completer.isCompleted) {
      completer.complete(value);
    }
  }

  selfDismiss = () => dismiss();

  onGlobalPointer = (PointerEvent event) {
    if (event is! PointerDownEvent && event is! PointerScrollEvent) {
      return;
    }
    final box = menuKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) {
      dismiss();
      return;
    }
    final menuRect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    if (!menuRect.contains(event.position)) {
      dismiss();
    }
  };

  onKeyEvent = (KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      dismiss();
      return true;
    }
    return false;
  };

  final bg = isAmoled ? const Color(0xFF14141A) : colors.surfaceContainerHigh;
  final menuChildren = <Widget>[];
  for (final item in items) {
    if (item.dividerBefore && menuChildren.isNotEmpty) {
      menuChildren.add(const Divider(height: 8));
    }
    final Color fg;
    if (!item.enabled) {
      fg = colors.onSurface.withValues(alpha: .38);
    } else if (item.destructive) {
      fg = colors.error;
    } else {
      fg = colors.onSurface;
    }

    menuChildren.add(
      InkWell(
        onTap: item.enabled ? () => dismiss(item.value) : null,
        child: SizedBox(
          height: 38,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(item.icon, size: 18, color: fg),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: fg,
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

  entry = OverlayEntry(
    builder: (overlayContext) {
      return Theme(
        data: theme,
        child: CustomSingleChildLayout(
          delegate: _ContextMenuLayoutDelegate(anchor: localPos),
          child: Material(
            key: menuKey,
            type: MaterialType.card,
            color: bg,
            elevation: 6,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: colors.outlineVariant
                    .withValues(alpha: isAmoled ? .62 : .42),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 168, maxWidth: 260),
              child: IntrinsicWidth(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: menuChildren,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  _activeContextMenuDismiss = selfDismiss;
  HardwareKeyboard.instance.addHandler(onKeyEvent);
  overlayState.insert(entry);
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (dismissed) return;
    GestureBinding.instance.pointerRouter.addGlobalRoute(onGlobalPointer);
    pointerRouteRegistered = true;
  });

  return completer.future;
}

Future<void> copyMangaTitle(BuildContext context, String title) async {
  await Clipboard.setData(ClipboardData(text: title));
  if (!context.mounted) return;
  if (Scaffold.maybeOf(context) != null) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text('已复制标题：$title'),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
