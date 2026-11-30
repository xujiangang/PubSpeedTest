import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import '../core/bst_protocol.dart';
import '../core/bst_stats.dart';
import '../core/bst_test_session.dart';
import 'spp_native_bridge.dart';

class SppConnState {
  static const int disconnected = 0;
  static const int connecting = 1;
  static const int connected = 2;
}

class SppSpeedController {
  static const String _ownerId = 'spp_page';

  final void Function(String msg) onLog;
  final void Function(int state) onConnectionStateChanged;
  final void Function(List<SppDeviceItem> devices) onDevicesUpdated;
  final void Function() onScanFinished;
  final void Function(BstStats stats) onStatsUpdated;
  final void Function(BstStats stats, String reason) onTestFinished;

  SppSpeedController({
    required this.onLog,
    required this.onConnectionStateChanged,
    required this.onDevicesUpdated,
    required this.onScanFinished,
    required this.onStatsUpdated,
    required this.onTestFinished,
  }) {
    if (Platform.isAndroid) {
      _eventSub = SppNativeBridge.stream.listen(_onNativeEvent);
    }
  }

  StreamSubscription<dynamic>? _eventSub;
  final Map<String, SppDeviceItem> _foundMap = {};
  int connState = SppConnState.disconnected;
  BstTestSession? _session;
  bool _downlinkActive = false;

  bool get isSupported => Platform.isAndroid;
  bool get isConnected => connState == SppConnState.connected;

  Future<void> _releaseSelf() async {
    await stopScan();
    await disconnect();
  }

  void _onNativeEvent(dynamic raw) {
    if (raw is! Map) return;
    final type = raw['type'] as String?;

    if (type == 'state' && (raw['state'] as int?) == SppConnState.disconnected) {
      if (connState != SppConnState.disconnected) {
        connState = SppConnState.disconnected;
        _downlinkActive = false;
        onConnectionStateChanged(SppConnState.disconnected);
      }
      return;
    }

    if (SppNativeBridge.activeOwner != _ownerId) return;

    switch (type) {
      case 'device':
        final item = SppDeviceItem(
          name: (raw['name'] as String?) ?? '未知',
          address: (raw['address'] as String?) ?? '',
          deviceType: (raw['deviceType'] as int?) ?? 0,
          bonded: (raw['bonded'] as bool?) ?? false,
        );
        if (item.address.isNotEmpty) {
          _foundMap[item.address] = item;
          onDevicesUpdated(_foundMap.values.toList());
        }
        break;
      case 'scanFinished':
        onScanFinished();
        break;
      case 'state':
        final state = (raw['state'] as int?) ?? 0;
        connState = state;
        if (state == SppConnState.disconnected) {
          _downlinkActive = false;
        }
        onConnectionStateChanged(state);
        break;
      case 'log':
        onLog((raw['msg'] as String?) ?? '');
        break;
      case 'data':
        final bytes = raw['bytes'];
        if (bytes is Uint8List) {
          _session?.onBytesReceived(bytes);
        }
        break;
    }
  }

  Future<bool> startScan() async {
    if (!isSupported) {
      onLog('iOS 系统未开放非 MFi 经典蓝牙 SPP，请在 Android 设备使用或改测 BLE L2CAP CoC');
      return false;
    }
    await SppNativeBridge.acquire(_ownerId, _releaseSelf);
    _foundMap.clear();
    onDevicesUpdated([]);
    final ok = await SppNativeBridge.method.invokeMethod<bool>('startScan') ?? false;
    if (!ok) {
      onLog('启动经典蓝牙扫描失败（请检查蓝牙开关与权限）');
    }
    return ok;
  }

  Future<void> stopScan() async {
    if (!isSupported) return;
    await SppNativeBridge.method.invokeMethod('stopScan');
  }

  Future<void> connect(SppDeviceItem device) async {
    if (!isSupported || connState == SppConnState.connecting) return;
    await stopScan();
    await SppNativeBridge.acquire(_ownerId, _releaseSelf);
    await SppNativeBridge.method.invokeMethod('connect', {'address': device.address});
  }

  Future<void> disconnect() async {
    _downlinkActive = false;
    await _session?.stop(reason: 'manual', sendDone: false);
    _session = null;
    SppNativeBridge.clearOwner(_ownerId);
    if (isSupported) {
      await SppNativeBridge.method.invokeMethod('disconnect');
    }
  }

  Future<bool> startTest({
    required int direction,
    required int packetSize,
    required int durationMs,
    bool ackEnable = false,
  }) async {
    if (!isSupported || !isConnected) {
      onLog('SPP 未连接');
      return false;
    }
    if (packetSize < 9 || packetSize > BstProtocol.logicalPacketSizeMax) {
      onLog('包大小不合法');
      return false;
    }
    SppNativeBridge.activeOwner = _ownerId;
    final session = BstTestSession(
      transport: BstProtocol.transportSpp,
      direction: direction,
      packetSize: packetSize,
      durationMs: durationMs,
      ackEnable: ackEnable,
      maxFrameSize: BstProtocol.sppDataMaxSize,
      confirmTxByController: true,
      onLog: onLog,
      onStatsUpdated: onStatsUpdated,
      onTestFinished: (stats, reason) {
        _downlinkActive = false;
        onTestFinished(stats, reason);
      },
    );
    _session = session;

    try {
      await session.start(
        (frame) async {
          await SppNativeBridge.method.invokeMethod('write', {'bytes': frame});
          await SppNativeBridge.method.invokeMethod('flush');
        },
        onTestStarted: () {
          if (direction == BstProtocol.directionDownStream) {
            _runDownlinkLoop(session);
          }
        },
      );
      return true;
    } catch (e) {
      onLog('启动 SPP 测试失败：$e');
      _downlinkActive = false;
      await session.stop(reason: '启动失败', sendDone: false);
      _session = null;
      return false;
    }
  }

  Future<void> _runDownlinkLoop(BstTestSession session) async {
    _downlinkActive = true;
    try {
      while (_downlinkActive && session.isRunning && isConnected) {
        final frame = session.nextDataFrame();
        if (frame == null) break;
        await SppNativeBridge.method.invokeMethod('write', {'bytes': frame});
        session.onFrameTxConfirmed(frame.length);
      }
      if (isConnected) {
        await SppNativeBridge.method.invokeMethod('flush');
      }
    } catch (e) {
      onLog('SPP 发送异常：$e');
      await session.stop(reason: '发送异常', sendDone: false);
    }
  }

  Future<void> stopTest() async {
    _downlinkActive = false;
    await _session?.stop(reason: '手动停止', sendDone: true);
    _session = null;
  }

  void dispose() {
    _eventSub?.cancel();
    disconnect();
  }
}