import 'package:flutter_blue_plus/flutter_blue_plus.dart';

/// 协调 BLE 全局扫描状态与单设备连接所有权，
/// 避免 BleSpeedPage 与 EmmcSpeedPage 同时操作 FlutterBluePlus 导致状态串台或连接冲突。
class BleChannelCoordinator {
  static String activeOwner = 'ble_page'; // 'ble_page' | 'emmc_page'
  static Future<void> Function()? _releaseCurrentOwner;

  static Future<void> acquire(
    String owner,
    Future<void> Function() releaseFn,
  ) async {
    if (activeOwner != owner && _releaseCurrentOwner != null) {
      try {
        await _releaseCurrentOwner!.call();
      } catch (_) {}
    }
    activeOwner = owner;
    _releaseCurrentOwner = releaseFn;
  }

  static void clearOwner(String owner) {
    if (activeOwner == owner) {
      _releaseCurrentOwner = null;
    }
  }

  static BluetoothService? findBstService(List<BluetoothService> services, String uuidStr) {
    final target = Guid(uuidStr);
    for (final s in services) {
      if (s.uuid == target) return s;
    }
    return null;
  }
}