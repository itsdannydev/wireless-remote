import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'bt_channel.dart';
import 'modifier_keys.dart';
import 'settings.dart';

enum LinkState { disconnected, connecting, connected }

class PcScript {
  PcScript.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      name = (j['name'] ?? j['id']) as String,
      description = (j['description'] ?? '') as String,
      confirm = (j['confirm'] ?? false) as bool,
      group = (j['group'] ?? '') as String,
      custom = (j['custom'] ?? false) as bool,
      command = j['command'] as String?,
      detach = (j['detach'] ?? false) as bool;

  final String id;
  final String name;
  final String description;
  final bool confirm;

  /// Section heading; empty means the default "Scripts" section.
  final String group;

  bool get isPower => group.toLowerCase() == 'power';

  /// Power actions (lock, suspend, shutdown...) always ask first.
  bool get needsConfirm => confirm || isPower;

  /// Added from the phone (editable here). Config-file scripts are read-only.
  final bool custom;

  /// Only sent for custom scripts.
  final String? command;
  final bool detach;
}

class ScriptResult {
  ScriptResult.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      ok = (j['ok'] ?? false) as bool,
      code = j['code'] as int?,
      output = (j['output'] ?? '') as String;

  final String id;
  final bool ok;
  final int? code;
  final String output;
}

/// Connection to the PC agent and everything the UI can ask it to do.
///
/// Wire protocol: one JSON object per line, see README.md ("Protocol").
class RemoteClient extends ChangeNotifier {
  RemoteClient(this.settings, [BtChannel? channel])
    : _bt = channel ?? BtChannel() {
    _sub = _bt.events.listen(_onEvent);
    settings.addListener(_applyPhoneSettings);
    modifiers = ModifierKeys(
      (key, action) => _send({'type': 'key', 'key': key, 'action': action}),
    );
  }

  final AppSettings settings;
  final BtChannel _bt;
  late final StreamSubscription _sub;

  LinkState state = LinkState.disconnected;
  BtDevice? device;
  String? pcName;
  String? lastError;

  /// Ctrl/Shift/Alt/Super state for the on-screen keyboard.
  late final ModifierKeys modifiers;

  List<PcScript> scripts = const [];
  bool allowCustomScripts = false;
  final Set<String> runningScripts = {};
  final _scriptResults = StreamController<ScriptResult>.broadcast();
  Stream<ScriptResult> get scriptResults => _scriptResults.stream;

  /// Errors reported by the PC while connected (shown as snackbars).
  final _errors = StreamController<String>.broadcast();
  Stream<String> get errors => _errors.stream;

  /// PC master volume 0-100 (null until the agent reports it).
  int? volume;
  bool muted = false;

  /// PC screen brightness 0-100, null if the PC cannot control it.
  int? brightness;

  bool get isConnected => state == LinkState.connected;

  // ------------------------------------------------------------ connection

  Future<bool> prepareBluetooth() async {
    if (!await _bt.ensurePermissions()) {
      lastError = 'Bluetooth permission denied';
      notifyListeners();
      return false;
    }
    if (!await _bt.isEnabled()) {
      await _bt.requestEnable();
      return false;
    }
    return true;
  }

  Future<List<BtDevice>> pairedDevices() => _bt.bondedDevices();

  Future<void> openBluetoothSettings() => _bt.openBluetoothSettings();

  Future<void> connect(BtDevice target) async {
    if (state == LinkState.connecting) return;
    device = target;
    lastError = null;
    state = LinkState.connecting;
    notifyListeners();
    try {
      await _bt.connect(target.address);
      settings.lastDeviceAddress = target.address;
      // State flips to connected via the native "state" event; say hello now.
      _send({'type': 'hello', 'v': 1, 'pin': settings.pin});
    } on PlatformException catch (e) {
      state = LinkState.disconnected;
      lastError = _friendlyError(e.message);
      notifyListeners();
    }
  }

  Future<void> disconnect() => _bt.disconnect();

  String _friendlyError(String? raw) {
    final msg = raw ?? 'unknown error';
    if (msg.contains('read failed') || msg.contains('timeout')) {
      return 'Could not reach the PC agent. Is agent.py running on the PC and '
          'the PC paired with this phone? ($msg)';
    }
    return msg;
  }

  void _onEvent(Map<Object?, Object?> e) {
    switch (e['type']) {
      case 'state':
        if (e['state'] == 'connected') {
          state = LinkState.connected;
        } else {
          final wasConnected = state == LinkState.connected;
          state = LinkState.disconnected;
          runningScripts.clear();
          modifiers.reset(); // the agent releases held keys on disconnect
          if (wasConnected && e['message'] != null) {
            lastError = 'Disconnected: ${e['message']}';
          }
        }
        _applyPhoneSettings();
        notifyListeners();
      case 'line':
        _onLine(e['data'] as String);
      case 'key':
        if (!isConnected) return;
        if (e['key'] == 'volume_up') volumeAction('up');
        if (e['key'] == 'volume_down') volumeAction('down');
    }
  }

  void _onLine(String line) {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      debugPrint('Bad line from PC: $line');
      return;
    }
    switch (msg['type']) {
      case 'hello':
        pcName = msg['name'] as String?;
        _setScripts(msg['scripts']);
        allowCustomScripts = (msg['allow_custom'] ?? false) as bool;
        _setVolume(msg['volume']);
        brightness = (msg['brightness'] as Map?)?['level'] as int?;
      case 'scripts':
        _setScripts(msg['items']);
        allowCustomScripts = (msg['allow_custom'] ?? false) as bool;
      case 'volume':
        _setVolume(msg);
      case 'brightness':
        brightness = msg['level'] as int?;
      case 'script_result':
        final result = ScriptResult.fromJson(msg);
        runningScripts.remove(result.id);
        _scriptResults.add(result);
      case 'error':
        final message = (msg['message'] ?? 'Unknown error') as String;
        if (isConnected) {
          _errors.add(message);
        } else {
          lastError = message;
        }
    }
    notifyListeners();
  }

  void _setScripts(Object? items) {
    if (items is! List) return;
    scripts = [
      for (final s in items) PcScript.fromJson(s as Map<String, dynamic>),
    ];
  }

  void _setVolume(Object? v) {
    if (v is! Map) return;
    volume = (v['level'] as num?)?.round();
    muted = (v['muted'] ?? false) as bool;
  }

  void _applyPhoneSettings() {
    _bt.setInterceptVolumeKeys(isConnected && settings.volumeKeysControlPc);
    _bt.setKeepScreenOn(isConnected && settings.keepScreenOn);
  }

  void _send(Map<String, Object?> msg) {
    if (state == LinkState.disconnected) return;
    _bt.send(jsonEncode(msg));
  }

  // ------------------------------------------------------------ commands

  void move(int dx, int dy) => _send({'type': 'move', 'dx': dx, 'dy': dy});

  /// Hi-res wheel units: 120 = one notch. Positive dy scrolls up, dx right.
  void scroll(int dx, int dy) => _send({'type': 'scroll', 'dx': dx, 'dy': dy});

  /// [action] is click | down | up.
  void mouseButton(String button, [String action = 'click']) =>
      _send({'type': 'button', 'button': button, 'action': action});

  /// Taps [key] with [mods] held (press and release in one go).
  void key(String key, [List<String> mods = const []]) =>
      _send({'type': 'key', 'key': key, 'mods': mods});

  void typeText(String text) => _send({'type': 'text', 'text': text});

  /// [action] is up | down | mute.
  void volumeAction(String action) {
    HapticFeedback.selectionClick();
    _send({'type': 'volume', 'action': action});
  }

  /// [action] is up | down, or set with [level] 0-100.
  void brightnessAction(String action, [int? level]) {
    if (action == 'set') {
      brightness = level;
      notifyListeners();
    } else {
      HapticFeedback.selectionClick();
    }
    _send({'type': 'brightness', 'action': action, 'level': ?level});
  }

  /// [action] is play_pause | next | previous | stop.
  void media(String action) => _send({'type': 'media', 'action': action});

  void refreshScripts() => _send({'type': 'list_scripts'});

  void runScript(PcScript script) {
    runningScripts.add(script.id);
    notifyListeners();
    _send({'type': 'run_script', 'id': script.id});
  }

  /// Creates (no id) or updates a phone-made script on the PC.
  void saveScript({
    String? id,
    required String name,
    required String command,
    String description = '',
    bool confirm = false,
    bool detach = false,
  }) => _send({
    'type': 'save_script',
    'script': {
      'id': ?id,
      'name': name,
      'command': command,
      'description': description,
      'confirm': confirm,
      'detach': detach,
    },
  });

  void deleteScript(String id) => _send({'type': 'delete_script', 'id': id});

  @override
  void dispose() {
    _sub.cancel();
    _errors.close();
    modifiers.dispose();
    settings.removeListener(_applyPhoneSettings);
    _scriptResults.close();
    super.dispose();
  }
}
