import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../services/remote_client.dart';

/// Laptop-style touchpad.
///
/// - 1 finger drag: move pointer
/// - tap: left click, 2-finger tap: right click, 3-finger tap: middle click
/// - tap then touch-and-drag: drag with left button held (also gives double-click)
/// - 2 finger drag: scroll (vertical + horizontal)
class Touchpad extends StatefulWidget {
  const Touchpad({super.key, required this.client});

  final RemoteClient client;

  @override
  State<Touchpad> createState() => _TouchpadState();
}

class _TouchpadState extends State<Touchpad> {
  static const _tapMaxTravel = 14.0; // logical px
  static const _tapMaxDuration = Duration(milliseconds: 220);
  static const _dragWindow = Duration(milliseconds: 260);
  static const _wheelUnitsPerPx = 3.0; // 120 units = 1 notch => 40 px per notch

  final Map<int, Offset> _pointers = {};
  int _maxPointers = 0;
  double _travel = 0;
  DateTime _gestureStart = DateTime.now();
  DateTime? _lastTapEnd;
  bool _dragging = false;

  double _moveX = 0, _moveY = 0, _scrollX = 0, _scrollY = 0;
  Timer? _flushTimer;

  RemoteClient get _client => widget.client;

  void _onDown(PointerDownEvent e) {
    final now = DateTime.now();
    if (_pointers.isEmpty) {
      _maxPointers = 0;
      _travel = 0;
      _gestureStart = now;
      final last = _lastTapEnd;
      if (last != null && now.difference(last) < _dragWindow) {
        _dragging = true;
        _client.mouseButton('left', 'down');
      }
      _lastTapEnd = null;
    }
    _pointers[e.pointer] = e.localPosition;
    _maxPointers = math.max(_maxPointers, _pointers.length);
    _flushTimer ??= Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _flush(),
    );
    setState(() {});
  }

  void _onMove(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.localPosition;
    final d = e.delta;
    _travel += d.distance;
    final settings = _client.settings;

    if (_pointers.length == 1) {
      // Simple acceleration: faster swipes cover more distance.
      final accel = (1 + 0.06 * d.distance).clamp(1.0, 3.5);
      _moveX += d.dx * settings.pointerSpeed * accel;
      _moveY += d.dy * settings.pointerSpeed * accel;
    } else {
      // Each finger reports its own delta; average them.
      final k = _wheelUnitsPerPx * settings.scrollSpeed / _pointers.length;
      final sign = settings.naturalScroll ? 1 : -1;
      _scrollY += sign * d.dy * k;
      _scrollX += -sign * d.dx * k;
    }
  }

  void _onUp(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.isNotEmpty) return;

    final now = DateTime.now();
    final isTap =
        _travel < _tapMaxTravel &&
        now.difference(_gestureStart) < _tapMaxDuration;

    if (_dragging) {
      _flush();
      _client.mouseButton('left', 'up');
      _dragging = false;
    } else if (isTap && e is! PointerCancelEvent) {
      switch (_maxPointers) {
        case 1:
          _client.mouseButton('left');
          _lastTapEnd = now;
        case 2:
          _client.mouseButton('right');
        default:
          _client.mouseButton('middle');
      }
      HapticFeedback.lightImpact();
    }
    _flush();
    _flushTimer?.cancel();
    _flushTimer = null;
    setState(() {});
  }

  /// Sends accumulated motion as integers, keeping the fractional remainder.
  void _flush() {
    final mx = _moveX.truncate(), my = _moveY.truncate();
    if (mx != 0 || my != 0) {
      _client.move(mx, my);
      _moveX -= mx;
      _moveY -= my;
    }
    final sx = _scrollX.truncate(), sy = _scrollY.truncate();
    if (sx != 0 || sy != 0) {
      _client.scroll(sx, sy);
      _scrollX -= sx;
      _scrollY -= sy;
    }
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: _pointers.isEmpty
              ? scheme.surfaceContainerHigh
              : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Center(
          child: IgnorePointer(
            child: Text(
              _dragging
                  ? 'Dragging'
                  : 'Tap: click  ·  2 fingers: right click / scroll\n'
                        'Tap, then touch and drag: drag',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A mouse button that stays pressed while your finger is on it (for drags).
class MouseButtonPad extends StatelessWidget {
  const MouseButtonPad({
    super.key,
    required this.client,
    required this.button,
    required this.label,
  });

  final RemoteClient client;
  final String button;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Listener(
      onPointerDown: (_) {
        HapticFeedback.lightImpact();
        client.mouseButton(button, 'down');
      },
      onPointerUp: (_) => client.mouseButton(button, 'up'),
      onPointerCancel: (_) => client.mouseButton(button, 'up'),
      child: Container(
        height: 64,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Text(label, style: TextStyle(color: scheme.onSurfaceVariant)),
      ),
    );
  }
}
