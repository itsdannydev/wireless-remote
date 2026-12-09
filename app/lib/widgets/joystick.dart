import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/remote_client.dart';

/// Small joystick that moves the PC cursor.
///
/// Push the knob: the cursor keeps moving in that direction, faster the
/// further you push (slow near the centre for precision). Quick tap = click.
class CursorJoystick extends StatefulWidget {
  const CursorJoystick({super.key, required this.client, this.size = 64});

  final RemoteClient client;
  final double size;

  @override
  State<CursorJoystick> createState() => _CursorJoystickState();
}

class _CursorJoystickState extends State<CursorJoystick> {
  static const _tick = Duration(milliseconds: 16);
  static const _deadZone = 0.12;

  /// Pixels per tick at full deflection with pointer speed 1.0 (~1000 px/s).
  static const _maxStep = 16.0;
  static const _tapMaxTravel = 6.0;
  static const _tapMaxDuration = Duration(milliseconds: 250);

  int? _pointer;
  Offset _start = Offset.zero;
  Offset _knob = Offset.zero; // knob offset from centre, clamped to radius
  double _travel = 0;
  DateTime _downAt = DateTime.now();
  Timer? _timer;
  double _accX = 0, _accY = 0;

  double get _radius => widget.size / 2;

  void _onDown(PointerDownEvent e) {
    if (_pointer != null) return;
    _pointer = e.pointer;
    _start = e.localPosition;
    _knob = Offset.zero;
    _travel = 0;
    _downAt = DateTime.now();
    _accX = _accY = 0;
    _timer = Timer.periodic(_tick, (_) => _step());
    setState(() {});
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    _travel += e.delta.distance;
    var offset = e.localPosition - _start;
    if (offset.distance > _radius) {
      offset = offset / offset.distance * _radius;
    }
    setState(() => _knob = offset);
  }

  void _onUp(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    _timer?.cancel();
    _timer = null;
    final isTap =
        e is PointerUpEvent &&
        _travel < _tapMaxTravel &&
        DateTime.now().difference(_downAt) < _tapMaxDuration;
    if (isTap) {
      HapticFeedback.lightImpact();
      widget.client.mouseButton('left');
    }
    setState(() => _knob = Offset.zero);
  }

  void _step() {
    final v = _knob / _radius; // -1..1 per axis
    final mag = v.distance;
    if (mag < _deadZone) return;
    // Rescale past the dead zone, then square for fine control near centre.
    final t = ((mag - _deadZone) / (1 - _deadZone)).clamp(0.0, 1.0);
    final speed = _maxStep * t * t * widget.client.settings.pointerSpeed;
    _accX += v.dx / mag * speed;
    _accY += v.dy / mag * speed;
    final dx = _accX.truncate(), dy = _accY.truncate();
    if (dx != 0 || dy != 0) {
      widget.client.move(dx, dy);
      _accX -= dx;
      _accY -= dy;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = _pointer != null;
    final knobSize = widget.size * 0.48;
    return RawGestureDetector(
      // Claim the touch immediately so the page doesn't scroll while steering.
      gestures: {
        EagerGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
              EagerGestureRecognizer.new,
              (_) {},
            ),
      },
      child: Listener(
        onPointerDown: _onDown,
        onPointerMove: _onMove,
        onPointerUp: _onUp,
        onPointerCancel: _onUp,
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scheme.surfaceContainerHighest,
            border: Border.all(
              color: active ? scheme.primary : scheme.outlineVariant,
              width: 1.5,
            ),
          ),
          child: Center(
            child: Transform.translate(
              offset: _knob * ((_radius - knobSize / 2) / _radius),
              child: AnimatedContainer(
                duration: Duration(milliseconds: active ? 0 : 120),
                width: knobSize,
                height: knobSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active ? scheme.primary : scheme.secondaryContainer,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.3),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: Icon(
                  Icons.mouse,
                  size: knobSize * 0.5,
                  color: active
                      ? scheme.onPrimary
                      : scheme.onSecondaryContainer,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
