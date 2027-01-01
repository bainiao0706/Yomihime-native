import 'dart:async';

import 'package:material_ui/material_ui.dart';

class DelayedModalBarrier extends StatefulWidget {
  const DelayedModalBarrier({
    super.key,
    this.color,
    this.duration = const Duration(milliseconds: 500),
    this.barrierLabel,
    this.barrierDismissible = true,
    this.child,
  });

  final Color? color;
  final Duration duration;
  final String? barrierLabel;
  final bool barrierDismissible;
  final Widget? child;

  @override
  State<DelayedModalBarrier> createState() => _DelayedModalBarrierState();
}

class _DelayedModalBarrierState extends State<DelayedModalBarrier> {
  bool _dismissible = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.barrierDismissible) {
      _timer = Timer(widget.duration, () {
        if (mounted && widget.barrierDismissible) {
          setState(() {
            _dismissible = true;
          });
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant DelayedModalBarrier oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.barrierDismissible && _dismissible) {
      _timer?.cancel();
      _timer = null;
      _dismissible = false;
    } else if (widget.barrierDismissible &&
        !oldWidget.barrierDismissible &&
        !_dismissible &&
        _timer == null) {
      _timer = Timer(widget.duration, () {
        if (mounted && widget.barrierDismissible) {
          setState(() {
            _dismissible = true;
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        ModalBarrier(
          color: widget.color,
          dismissible: widget.barrierDismissible && _dismissible,
          semanticsLabel: (widget.barrierDismissible && _dismissible)
              ? widget.barrierLabel
              : null,
        ),
        if (widget.child != null)
          Center(
            child: widget.child,
          ),
      ],
    );
  }
}