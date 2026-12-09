import 'package:flutter/foundation.dart';

/// Keys locked down on the PC from the on-screen key buttons.
///
/// - Hold a key button: the key is pressed on the PC and stays pressed (locked).
/// - Type something on the phone keyboard: it combines with the locked keys
///   (e.g. Super locked + "r" = Super+R), then every lock is released.
/// - Tap a locked key: unlocks it.
class ModifierKeys extends ChangeNotifier {
  ModifierKeys(this._sendKey);

  /// Sends {key, action: down|up} to the PC.
  final void Function(String key, String action) _sendKey;

  final Set<String> _locked = {};

  bool isLocked(String key) => _locked.contains(key);

  bool get anyLocked => _locked.isNotEmpty;

  void lock(String key) {
    if (!_locked.add(key)) return;
    _sendKey(key, 'down');
    notifyListeners();
  }

  void unlock(String key) {
    if (!_locked.remove(key)) return;
    _sendKey(key, 'up');
    notifyListeners();
  }

  /// Releases every locked key on the PC (after a combo was typed).
  void releaseAll() {
    if (_locked.isEmpty) return;
    for (final key in _locked) {
      _sendKey(key, 'up');
    }
    _locked.clear();
    notifyListeners();
  }

  /// Forgets all locks without telling the PC (it already released them).
  void reset() {
    if (_locked.isEmpty) return;
    _locked.clear();
    notifyListeners();
  }
}
