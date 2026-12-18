import 'dart:async';

import 'package:flutter/material.dart';

/// Scrolls [controller] while a mouse button / finger is held down near the top or
/// bottom edge of this area. This makes dragging a command to a far-away spot in a
/// long list possible (the drag itself does not scroll anything by default).
class DragAutoScroll extends StatefulWidget {
  final ScrollController controller;
  final Widget child;
  final double edge;
  final double speed;

  const DragAutoScroll({
    super.key,
    required this.controller,
    required this.child,
    this.edge = 60,
    this.speed = 14,
  });

  @override
  State<DragAutoScroll> createState() => _DragAutoScrollState();
}

class _DragAutoScrollState extends State<DragAutoScroll> {
  Timer? _timer;
  double _direction = 0;

  void _update(PointerEvent e) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final y = box.globalToLocal(e.position).dy;
    if (y < widget.edge) {
      _direction = -1;
    } else if (y > box.size.height - widget.edge) {
      _direction = 1;
    } else {
      _direction = 0;
    }
    if (_direction != 0) {
      _timer ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
        final c = widget.controller;
        if (!c.hasClients || _direction == 0) return;
        final target = (c.offset + _direction * widget.speed)
            .clamp(c.position.minScrollExtent, c.position.maxScrollExtent);
        c.jumpTo(target);
      });
    } else {
      _stop();
    }
  }

  void _stop() {
    _direction = 0;
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerMove: (e) {
        if (e.down) _update(e);
      },
      onPointerUp: (_) => _stop(),
      onPointerCancel: (_) => _stop(),
      child: widget.child,
    );
  }
}
