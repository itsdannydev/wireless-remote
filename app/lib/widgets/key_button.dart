import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/remote_client.dart';

/// A PC key as a button.
///
/// - Tap: presses the key once (combined with any locked keys).
/// - Hold: presses the key down and keeps it locked after you let go.
/// - Tap while locked: releases it.
class KeyButton extends StatefulWidget {
  const KeyButton({
    super.key,
    required this.client,
    required this.label,
    required this.keyName,
    this.icon,
  });

  final RemoteClient client;
  final String label;

  /// evdev key name, e.g. leftmeta, tab, esc.
  final String keyName;
  final IconData? icon;

  @override
  State<KeyButton> createState() => _KeyButtonState();
}

class _KeyButtonState extends State<KeyButton> {
  static const _holdTime = Duration(milliseconds: 400);

  Timer? _holdTimer;
  bool _down = false;
  bool _lockedByThisPress = false;

  RemoteClient get _client => widget.client;

  void _onDown(PointerDownEvent _) {
    if (_down) return; // ignore a second finger
    _down = true;
    _lockedByThisPress = false;
    HapticFeedback.selectionClick();
    if (!_client.modifiers.isLocked(widget.keyName)) {
      _holdTimer = Timer(_holdTime, () {
        _lockedByThisPress = true;
        HapticFeedback.heavyImpact();
        _client.modifiers.lock(widget.keyName);
      });
    }
    setState(() {});
  }

  void _onUp(PointerEvent e) {
    if (!_down) return;
    _down = false;
    _holdTimer?.cancel();
    _holdTimer = null;
    final mods = _client.modifiers;
    if (_lockedByThisPress) {
      // Just locked by holding: stays down.
    } else if (mods.isLocked(widget.keyName)) {
      mods.unlock(widget.keyName);
    } else if (e is PointerUpEvent) {
      _client.key(widget.keyName);
    }
    setState(() {});
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: _client.modifiers,
      builder: (context, _) {
        final locked = _client.modifiers.isLocked(widget.keyName);
        final bg = locked
            ? scheme.primary
            : _down
            ? scheme.primaryContainer
            : scheme.surfaceContainerHighest;
        final fg = locked
            ? scheme.onPrimary
            : _down
            ? scheme.onPrimaryContainer
            : scheme.onSurface;
        return Listener(
          onPointerDown: _onDown,
          onPointerUp: _onUp,
          onPointerCancel: _onUp,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 80),
            height: 52,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (locked) ...[
                  Icon(Icons.lock, size: 14, color: fg),
                  const SizedBox(width: 4),
                ],
                if (widget.icon != null)
                  Icon(widget.icon, size: 20, color: fg)
                else
                  Text(
                    widget.label,
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
