import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/remote_client.dart';
import '../widgets/joystick.dart';
import '../widgets/key_button.dart';

/// Phone keyboard → PC typing, plus buttons for keys a phone keyboard lacks.
///
/// The phone keyboard opens automatically when this tab is shown. Whatever you
/// type goes straight to the PC; there is no visible text field.
class KeyboardTab extends StatefulWidget {
  const KeyboardTab({super.key, required this.client, required this.active});

  final RemoteClient client;

  /// Whether this tab is the one on screen (opens / closes the phone keyboard).
  final bool active;

  @override
  State<KeyboardTab> createState() => _KeyboardTabState();
}

class _KeyboardTabState extends State<KeyboardTab> {
  /// The hidden field always holds this text. Every edit is compared with it
  /// and then reset, so backspace works even when "nothing" is typed.
  static const _sentinel = '  ';

  final _focus = FocusNode();
  final _controller = TextEditingController();

  RemoteClient get _client => widget.client;

  @override
  void initState() {
    super.initState();
    _resetField();
    if (widget.active) _openKeyboard();
  }

  @override
  void didUpdateWidget(KeyboardTab old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _openKeyboard();
    if (!widget.active && old.active) _focus.unfocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _resetField() {
    _controller.value = const TextEditingValue(
      text: _sentinel,
      selection: TextSelection.collapsed(offset: _sentinel.length),
    );
  }

  void _openKeyboard() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_focus.hasFocus) {
        // Focused but hidden (e.g. closed with the back button): show it again.
        SystemChannels.textInput.invokeMethod('TextInput.show');
      } else {
        _focus.requestFocus();
      }
    });
  }

  void _onChanged(String value) {
    var common = 0;
    final max = value.length < _sentinel.length
        ? value.length
        : _sentinel.length;
    while (common < max &&
        value.codeUnitAt(common) == _sentinel.codeUnitAt(common)) {
      common++;
    }
    final deleted = _sentinel.length - common;
    final typed = value.substring(common);
    _resetField();
    if (deleted == 0 && typed.isEmpty) return;

    for (var i = 0; i < deleted; i++) {
      _client.key('backspace');
    }
    if (typed.isNotEmpty) _client.typeText(typed);
    _afterTyping();
  }

  void _onEnter() {
    _client.key('enter');
    _afterTyping();
  }

  /// A combo is done: e.g. Super (locked) + R typed → release Super.
  void _afterTyping() => _client.modifiers.releaseAll();

  Widget _arrow(IconData icon, String key) => IconButton.filledTonal(
    iconSize: 28,
    icon: Icon(icon),
    onPressed: () {
      HapticFeedback.selectionClick();
      _client.key(key);
    },
  );

  Widget _shortcut(String label, String key, List<String> mods) => ActionChip(
    visualDensity: VisualDensity.compact,
    label: Text(label),
    onPressed: () {
      HapticFeedback.selectionClick();
      _client.key(key, mods);
    },
  );

  Widget _keyRow(List<(String, String)> keys) => Row(
    children: [
      for (final (i, (label, key)) in keys.indexed) ...[
        if (i > 0) const SizedBox(width: 8),
        Expanded(
          child: KeyButton(client: _client, label: label, keyName: key),
        ),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).textTheme.bodySmall;
    // The invisible input sits outside the ListView so scrolling never
    // disposes it (which would close the phone keyboard).
    return Column(
      children: [
        SizedBox(
          height: 1,
          child: Opacity(
            opacity: 0,
            child: TextField(
              focusNode: _focus,
              controller: _controller,
              keyboardType: TextInputType.visiblePassword, // no suggestions
              autocorrect: false,
              enableSuggestions: false,
              enableInteractiveSelection: false,
              showCursor: false,
              textInputAction: TextInputAction.newline,
              onChanged: _onChanged,
              onSubmitted: (_) => _onEnter(),
              onEditingComplete: () {}, // keep the keyboard open on Enter
              onTapOutside: (_) {}, // buttons must not close the keyboard
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              _keyRow(const [
                ('Esc', 'esc'),
                ('Tab', 'tab'),
                ('Caps', 'capslock'),
                ('Del', 'delete'),
              ]),
              const SizedBox(height: 8),
              _keyRow(const [
                ('Shift', 'leftshift'),
                ('Ctrl', 'leftctrl'),
                ('Super', 'leftmeta'),
                ('Alt', 'leftalt'),
              ]),
              const SizedBox(height: 8),
              Text(
                'Tap = press once. Hold = lock the key down. Then type on the phone '
                'keyboard: e.g. hold Super, type r → Super+R, and the lock is '
                'released. Tap a locked key to unlock it.',
                style: hint,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Column(
                    children: [
                      _arrow(Icons.keyboard_arrow_up, 'up'),
                      Row(
                        children: [
                          _arrow(Icons.keyboard_arrow_left, 'left'),
                          Padding(
                            padding: const EdgeInsets.all(4),
                            child: CursorJoystick(client: _client),
                          ),
                          _arrow(Icons.keyboard_arrow_right, 'right'),
                        ],
                      ),
                      _arrow(Icons.keyboard_arrow_down, 'down'),
                    ],
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.keyboard),
                      label: const Text('Show keyboard'),
                      onPressed: _openKeyboard,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _shortcut('Copy', 'c', ['ctrl']),
                  _shortcut('Paste', 'v', ['ctrl']),
                  _shortcut('Cut', 'x', ['ctrl']),
                  _shortcut('Undo', 'z', ['ctrl']),
                  _shortcut('Redo', 'z', ['ctrl', 'shift']),
                  _shortcut('Select all', 'a', ['ctrl']),
                  _shortcut('Super+R', 'r', ['super']),
                  _shortcut('Super+E', 'e', ['super']),
                  _shortcut('Super+F', 'f', ['super']),
                  _shortcut('Super+C', 'c', ['super']),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
