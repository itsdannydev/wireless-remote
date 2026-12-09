import 'package:flutter/services.dart';

/// Service UUID the PC agent registers with BlueZ. Must match `pc_agent/agent.py`
/// (and any future ESP32 firmware that wants to be discoverable by this app).
const remoteServiceUuid = '7a3e1c52-6f0b-4b8e-9d21-5c4f0e8a9b13';

class BtDevice {
  const BtDevice(this.name, this.address);
  final String name;
  final String address;
}

/// Thin wrapper over the native Kotlin side (MainActivity.kt / RfcommLink.kt).
class BtChannel {
  static const _methods = MethodChannel('wireless_remote/bt');
  static const _events = EventChannel('wireless_remote/events');

  /// Native events: {type: state|line|key, ...}
  late final Stream<Map<Object?, Object?>> events = _events
      .receiveBroadcastStream()
      .map((e) => e as Map<Object?, Object?>);

  Future<bool> ensurePermissions() async =>
      await _methods.invokeMethod<bool>('ensurePermissions') ?? false;

  Future<bool> isEnabled() async =>
      await _methods.invokeMethod<bool>('isEnabled') ?? false;

  Future<void> requestEnable() => _methods.invokeMethod('requestEnable');

  Future<void> openBluetoothSettings() =>
      _methods.invokeMethod('openBluetoothSettings');

  Future<List<BtDevice>> bondedDevices() async {
    final list = await _methods.invokeListMethod<Map>('bondedDevices') ?? [];
    return [
      for (final d in list)
        BtDevice(d['name'] as String, d['address'] as String),
    ];
  }

  Future<void> connect(String address) => _methods.invokeMethod('connect', {
    'address': address,
    'uuid': remoteServiceUuid,
  });

  Future<void> disconnect() => _methods.invokeMethod('disconnect');

  Future<void> send(String line) => _methods.invokeMethod('send', line);

  Future<void> setInterceptVolumeKeys(bool on) =>
      _methods.invokeMethod('setInterceptVolumeKeys', on);

  Future<void> setKeepScreenOn(bool on) =>
      _methods.invokeMethod('setKeepScreenOn', on);
}
