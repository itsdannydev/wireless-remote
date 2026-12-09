import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User preferences, persisted with shared_preferences.
class AppSettings extends ChangeNotifier {
  AppSettings._(this._prefs);

  static Future<AppSettings> load() async =>
      AppSettings._(await SharedPreferences.getInstance());

  final SharedPreferences _prefs;

  double get pointerSpeed => _prefs.getDouble('pointerSpeed') ?? 1.5;
  set pointerSpeed(double v) => _set(() => _prefs.setDouble('pointerSpeed', v));

  double get scrollSpeed => _prefs.getDouble('scrollSpeed') ?? 1.0;
  set scrollSpeed(double v) => _set(() => _prefs.setDouble('scrollSpeed', v));

  bool get naturalScroll => _prefs.getBool('naturalScroll') ?? true;
  set naturalScroll(bool v) => _set(() => _prefs.setBool('naturalScroll', v));

  bool get volumeKeysControlPc => _prefs.getBool('volumeKeysControlPc') ?? true;
  set volumeKeysControlPc(bool v) =>
      _set(() => _prefs.setBool('volumeKeysControlPc', v));

  bool get keepScreenOn => _prefs.getBool('keepScreenOn') ?? true;
  set keepScreenOn(bool v) => _set(() => _prefs.setBool('keepScreenOn', v));

  /// Optional PIN; must match `pin` in the PC agent's config when that is set.
  String get pin => _prefs.getString('pin') ?? '';
  set pin(String v) => _set(() => _prefs.setString('pin', v));

  String? get lastDeviceAddress => _prefs.getString('lastDeviceAddress');
  set lastDeviceAddress(String? v) => _set(
    () => v == null
        ? _prefs.remove('lastDeviceAddress')
        : _prefs.setString('lastDeviceAddress', v),
  );

  void _set(Future<bool> Function() write) {
    write();
    notifyListeners();
  }
}
