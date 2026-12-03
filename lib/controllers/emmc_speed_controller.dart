import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../core/bst_protocol.dart';
import 'ble_channel_coordinator.dart';
import 'spp_native_bridge.dart';

class EmmcConnState {
  static const int disconnected = 0;
  static const int connecting = 1;
  static const int ready = 2;
}

class EmmcSpeedController {
  static const String _ownerId = 'emmc_page';

  final void Function(String msg) onLog;
  final void Function(int state) onConnectionStateChanged;
  final void Function(List<ScanResult> devices) onBleDevicesUpdated;
  final void Function(List<SppDeviceItem> devices) onSppDevicesUpdated;
  final void Function(bool scanning) onScanningChanged;
  final void Function(String resultText) onResultChanged;
  final void Function(bool running) onRunningChanged;

  EmmcSpeedController({
    required this.onLog,
    required this.onConnectionStateChanged,
    required this.onBleDevicesUpdated,
    required this.onSppDevicesUpdated,
    required this.onScanningChanged,
    required this.onResultChanged,
    required this.onRunningChanged,
  }) {
    if (Platform.isAndroid) {
      _sppEventSub = SppNativeBridge.stream.listen(_onSppEvent);
    }
  }

  bool useBle = true;
  int connState = EmmcConnState.disconnected;

  BluetoothDevice? _bleDev;
  BluetoothCharacteristic? _bleRx;
  BluetoothCharacteristic? _bleTx;
  StreamSubscription<List<ScanResult>>? _bleScanSub;
  StreamSubscription<bool>? _bleScanningSub;
  StreamSubscription<BluetoothConnectionState>? _bleConnSub;
  StreamSubscription<List<int>>? _bleNotifySub;
  Future<void> _bleWriteLock = Future.value();

  final Map<String, SppDeviceItem> _sppMap = {};
  StreamSubscription<dynamic>? _sppEventSub;

  final FrameReassembler _reassembler = FrameReassembler();
  Timer? _tickTimer;
  int _startTimeMs = 0;
  int _durationMs = 10000;
  int _direction = BstProtocol.emmcDirectionWrite;
  int _blockSize = 32768;
  bool _strict = false;
  bool _running = false;

  bool get isConnected => connState == EmmcConnState.ready;
  bool get isRunning => _running;

  Future<void> setTransportMode(bool ble) async {
    if (useBle == ble) return;
    await stopScan();
    useBle = ble;
    onScanningChanged(false);
  }

  Future<void> _releaseBleSelf() async {
    await stopScan();
    if (useBle) {
      await disconnect(silent: false);
    }
  }

  Future<void> _releaseSppSelf() async {
    await stopScan();
    if (!useBle) {
      await disconnect(silent: false);
    }
  }

  void _onSppEvent(dynamic raw) {
    if (raw is! Map) return;
    final type = raw['type'] as String?;

    if (type == 'state' && (raw['state'] as int?) == 0) {
      if (!useBle && connState != EmmcConnState.disconnected) {
        _stopLocalTimer('SPP 断开');
        _setConnState(EmmcConnState.disconnected);
      }
      return;
    }

    if (useBle || SppNativeBridge.activeOwner != _ownerId) return;

    switch (type) {
      case 'device':
        final item = SppDeviceItem(
          name: (raw['name'] as String?) ?? '未知',
          address: (raw['address'] as String?) ?? '',
          deviceType: (raw['deviceType'] as int?) ?? 0,
          bonded: (raw['bonded'] as bool?) ?? false,
        );
        if (item.address.isNotEmpty) {
          _sppMap[item.address] = item;
          onSppDevicesUpdated(_sppMap.values.toList());
        }
        break;
      case 'scanFinished':
        onScanningChanged(false);
        onLog('eMMC SPP 扫描结束，共 ${_sppMap.length} 台设备');
        break;
      case 'state':
        final st = (raw['state'] as int?) ?? 0;
        if (st == 2) {
          _setConnState(EmmcConnState.ready);
        } else if (st == 1) {
          _setConnState(EmmcConnState.connecting);
        } else {
          _stopLocalTimer('SPP 断开');
          _setConnState(EmmcConnState.disconnected);
        }
        break;
      case 'log':
        onLog((raw['msg'] as String?) ?? '');
        break;
      case 'data':
        final bytes = raw['bytes'];
        if (bytes is Uint8List) _handleRxBytes(bytes);
        break;
    }
  }

  Future<bool> startScan() async {
    if (useBle) {
      await stopScan();
      await BleChannelCoordinator.acquire(_ownerId, _releaseBleSelf);

      final adapterState = await FlutterBluePlus.adapterState.first;
      if (adapterState != BluetoothAdapterState.on) {
        onLog('请先开启手机蓝牙');
        onScanningChanged(false);
        return false;
      }

      final found = <String, ScanResult>{};
      final targetGuid = Guid(BstProtocol.serviceUuid);
      onBleDevicesUpdated([]);
      _bleScanSub = FlutterBluePlus.scanResults.listen((list) {
        if (BleChannelCoordinator.activeOwner != _ownerId) return;
        bool chg = false;
        for (final r in list) {
          final adv = r.advertisementData.advName;
          final name = adv.isNotEmpty ? adv : r.device.platformName;
          final matchName = name == BstProtocol.deviceName;
          final matchSrv = r.advertisementData.serviceUuids.contains(targetGuid);
          if (matchName || matchSrv) {
            found[r.device.remoteId.str] = r;
            chg = true;
          }
        }
        if (chg) onBleDevicesUpdated(found.values.toList());
      });

      _bleScanningSub = FlutterBluePlus.isScanning.listen((scanning) {
        if (BleChannelCoordinator.activeOwner == _ownerId) {
          onScanningChanged(scanning);
        }
      });

      onLog('开始 eMMC BLE 扫描（${BstProtocol.deviceName}）...');
      try {
        await FlutterBluePlus.startScan(
          withServices: [Guid(BstProtocol.serviceUuid)],
          timeout: const Duration(seconds: 15),
          androidScanMode: AndroidScanMode.lowLatency,
        );
        return true;
      } catch (e) {
        onLog('eMMC BLE 扫描启动失败：$e');
        await stopScan();
        return false;
      }
    } else {
      if (!Platform.isAndroid) {
        onLog('iOS 不支持经典蓝牙 SPP，请切换为 BLE (GATT) 遥控 eMMC');
        return false;
      }
      await SppNativeBridge.acquire(_ownerId, _releaseSppSelf);
      _sppMap.clear();
      onSppDevicesUpdated([]);
      onScanningChanged(true);
      final ok = await SppNativeBridge.method.invokeMethod<bool>('startScan') ?? false;
      if (!ok) {
        onScanningChanged(false);
        onLog('启动 SPP 扫描失败');
      }
      return ok;
    }
  }

  Future<void> stopScan() async {
    await _bleScanSub?.cancel();
    _bleScanSub = null;
    await _bleScanningSub?.cancel();
    _bleScanningSub = null;
    if (FlutterBluePlus.isScanningNow) {
      await FlutterBluePlus.stopScan();
    }
    if (!useBle && Platform.isAndroid) {
      await SppNativeBridge.method.invokeMethod('stopScan');
    }
    onScanningChanged(false);
  }

  Future<void> connectBle(BluetoothDevice device) async {
    if (connState == EmmcConnState.connecting) return;

    await disconnect(silent: true);
    await stopScan();
    await BleChannelCoordinator.acquire(_ownerId, _releaseBleSelf);

    _bleDev = device;
    _setConnState(EmmcConnState.connecting);
    onLog('连接 eMMC BLE：${device.platformName.isNotEmpty ? device.platformName : device.remoteId.str}');

    bool hasConnected = false;
    _bleConnSub = device.connectionState.listen((st) async {
      if (_bleDev?.remoteId != device.remoteId) return;
      if (st == BluetoothConnectionState.connected) {
        hasConnected = true;
      } else if (st == BluetoothConnectionState.disconnected && hasConnected) {
        onLog('eMMC BLE 已断开');
        _stopLocalTimer('BLE 断开');
        await _cleanupBle(notifyUi: true);
      }
    });

    try {
      await device.connect(autoConnect: false, mtu: null, timeout: const Duration(seconds: 15));
      if (_bleDev?.remoteId != device.remoteId) return;
      hasConnected = true;

      if (Platform.isAndroid) {
        try {
          await device.requestMtu(247);
        } catch (_) {}
      }

      var services = await device.discoverServices();
      var srv = BleChannelCoordinator.findBstService(services, BstProtocol.serviceUuid);
      if (srv == null && Platform.isAndroid) {
        onLog('未匹配到 bst 服务，清理 GATT 缓存后重试...');
        try {
          await device.clearGattCache();
        } catch (_) {}
        services = await device.discoverServices();
        srv = BleChannelCoordinator.findBstService(services, BstProtocol.serviceUuid);
      }

      _bleTx = srv?.characteristics.where((c) => c.uuid == Guid(BstProtocol.txCharUuid)).firstOrNull;
      _bleRx = srv?.characteristics.where((c) => c.uuid == Guid(BstProtocol.rxCharUuid)).firstOrNull;

      if (_bleTx == null || _bleRx == null) {
        onLog('未找到 bst GATT 服务或特征');
        await disconnect(silent: false);
        return;
      }

      await _bleTx!.setNotifyValue(true);
      _bleNotifySub = _bleTx!.onValueReceived.listen((v) {
        if (v.isNotEmpty) _handleRxBytes(Uint8List.fromList(v));
      });
      onLog('eMMC BLE 通道就绪');
      _setConnState(EmmcConnState.ready);
    } catch (e) {
      onLog('eMMC BLE 连接失败：$e');
      await disconnect(silent: false);
    }
  }

  Future<void> connectSpp(SppDeviceItem device) async {
    if (!Platform.isAndroid || connState == EmmcConnState.connecting) return;
    await stopScan();
    await SppNativeBridge.acquire(_ownerId, _releaseSppSelf);
    _setConnState(EmmcConnState.connecting);
    await SppNativeBridge.method.invokeMethod('connect', {'address': device.address});
  }

  Future<void> disconnect({bool silent = false}) async {
    _stopLocalTimer('断开连接');
    final dev = _bleDev;
    await _cleanupBle(notifyUi: false);
    BleChannelCoordinator.clearOwner(_ownerId);
    try {
      await dev?.disconnect();
    } catch (_) {}

    if (!useBle && Platform.isAndroid) {
      SppNativeBridge.clearOwner(_ownerId);
      await SppNativeBridge.method.invokeMethod('disconnect');
    }

    if (!silent) {
      _setConnState(EmmcConnState.disconnected);
    } else {
      connState = EmmcConnState.disconnected;
    }
  }

  Future<void> _cleanupBle({required bool notifyUi}) async {
    await _bleNotifySub?.cancel();
    await _bleConnSub?.cancel();
    _bleNotifySub = null;
    _bleConnSub = null;
    _bleDev = null;
    _bleTx = null;
    _bleRx = null;
    _bleWriteLock = Future.value();
    if (notifyUi) {
      _setConnState(EmmcConnState.disconnected);
    }
  }

  Future<void> _sendFrame(Uint8List frame) {
    if (useBle) {
      if (_bleRx == null) return Future.error(StateError('BLE RX 未就绪'));
      final next = _bleWriteLock.then((_) async {
        final rx = _bleRx;
        if (rx == null) throw StateError('BLE RX 未就绪');
        await rx.write(frame, withoutResponse: true, allowLongWrite: false);
      });
      _bleWriteLock = next.catchError((_) {});
      return next;
    } else if (Platform.isAndroid) {
      return SppNativeBridge.method.invokeMethod('write', {'bytes': frame}).then(
        (_) => SppNativeBridge.method.invokeMethod('flush'),
      );
    }
    return Future.value();
  }

  Future<bool> startTest({
    required int direction,
    required int blockSize,
    required int durationMs,
    required int pattern,
    required bool strict,
  }) async {
    if (!isConnected) {
      onLog('请先连接蓝牙设备');
      return false;
    }
    _direction = direction;
    _blockSize = blockSize;
    _durationMs = durationMs;
    _strict = strict;
    _reassembler.reset();
    _running = true;
    _startTimeMs = DateTime.now().millisecondsSinceEpoch;
    onRunningChanged(true);

    final spCfg = BstProtocol.buildDurationSpCfg(durationMs);
    final cfg = BstProtocol.buildConfigPayload(
      id: 0,
      transport: BstProtocol.transportEmmc,
      direction: direction,
      pattern: pattern,
      packetSize: blockSize,
      ackEnable: strict,
      spCfg: spCfg,
    );

    final dirName = direction == BstProtocol.emmcDirectionWrite ? '写 eMMC (Write)' : '读 eMMC (Read)';
    onLog('下发 eMMC 测试：dir=$direction, block=$blockSize, dur=${durationMs ~/ 1000}s, pattern=$pattern, strict=$strict');
    onResultChanged('eMMC $dirName 测试进行中...\n块大小：$blockSize B | 时长：${durationMs ~/ 1000} s | 严格模式：$strict');

    try {
      await _sendFrame(BstProtocol.encodeFrame(BstProtocol.codeConfig, cfg));
      await _sendFrame(BstProtocol.encodeFrame(BstProtocol.codeConfigCfm));
    } catch (e) {
      onLog('下发 eMMC 测试指令失败：$e');
      _stopLocalTimer('发送失败');
      return false;
    }

    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!_running) return;
      final elapsed = (DateTime.now().millisecondsSinceEpoch - _startTimeMs) / 1000.0;
      onResultChanged(
        'eMMC $dirName 进行中...\n已耗时：${elapsed.toStringAsFixed(1)} / ${(_durationMs / 1000).toStringAsFixed(0)} s\n'
        '块大小：$_blockSize B | 严格模式：$_strict',
      );
      if (elapsed * 1000 >= _durationMs + 15000) {
        _stopLocalTimer('等待结束超时');
      }
    });
    return true;
  }

  Future<void> stopTest() async {
    if (!_running) return;
    onLog('手动发送 TEST_DONE 停止 eMMC 测试');
    try {
      await _sendFrame(BstProtocol.encodeFrame(BstProtocol.codeTestDone));
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (_running) _stopLocalTimer('手动停止(超时兜底)');
      });
    } catch (_) {
      _stopLocalTimer('手动停止');
    }
  }

  void _handleRxBytes(Uint8List data) {
    for (final f in _reassembler.feed(data)) {
      if (f.code == BstProtocol.codeTestDone) {
        onLog('收到设备 eMMC TEST_DONE (len=${f.payload.length})');
        if (f.payload.length >= 16) {
          final bd = ByteData.sublistView(f.payload);
          final totalBytes = bd.getUint64(0, Endian.little);
          final elapsedMs = bd.getUint32(8, Endian.little);
          final verifyErr = bd.getUint32(12, Endian.little);
          _stopLocalTimerWithBoardResult(
            reason: '设备完成',
            totalBytes: totalBytes,
            elapsedMs: elapsedMs,
            verifyErrors: verifyErr,
          );
        } else {
          _stopLocalTimer('设备完成');
        }
      } else if (f.code == BstProtocol.codeConfigCfm) {
        final st = f.payload.isNotEmpty ? f.payload[0] : 0;
        if (st == 0) {
          onLog('收到设备 eMMC CONFIG_CFM(status=0)');
        } else {
          onLog('设备拒绝 eMMC 配置(status=$st)');
          _stopLocalTimer('配置失败($st)');
        }
      } else if (f.code == BstProtocol.codeConfig) {
        onLog('收到设备 eMMC CONFIG 回包');
      }
    }
  }

  void _stopLocalTimerWithBoardResult({
    required String reason,
    required int totalBytes,
    required int elapsedMs,
    required int verifyErrors,
  }) {
    _tickTimer?.cancel();
    _tickTimer = null;
    if (!_running) return;
    _running = false;

    final sec = elapsedMs > 0 ? elapsedMs / 1000.0 : 0.001;
    final kBps = totalBytes / 1024.0 / sec;
    final mbps = kBps / 1024.0;
    final dirName = _direction == BstProtocol.emmcDirectionWrite ? '写 eMMC' : '读 eMMC';

    onLog('eMMC $dirName 结果：bytes=$totalBytes, elapsed=${elapsedMs}ms, '
        '${mbps.toStringAsFixed(3)} MB/s (${kBps.toStringAsFixed(2)} kB/s), verify_err=$verifyErrors');
    onResultChanged(
      'eMMC 测试结束（$reason）\n'
      '耗时：${sec.toStringAsFixed(2)} s | 方向：$dirName | 块大小：$_blockSize B | 校验错：$verifyErrors\n'
      '数据：$totalBytes B | 速率：${mbps.toStringAsFixed(3)} MB/s (${kBps.toStringAsFixed(2)} kB/s)',
    );
    onRunningChanged(false);
  }

  void _stopLocalTimer(String reason) {
    _tickTimer?.cancel();
    _tickTimer = null;
    if (!_running) return;
    _running = false;
    final elapsed = (DateTime.now().millisecondsSinceEpoch - _startTimeMs) / 1000.0;
    final dirName = _direction == BstProtocol.emmcDirectionWrite ? '写 eMMC' : '读 eMMC';
    onResultChanged(
      'eMMC 测试结束（$reason）\n耗时：${elapsed.toStringAsFixed(2)} s | 方向：$dirName | 块大小：$_blockSize B',
    );
    onRunningChanged(false);
  }

  void _setConnState(int state) {
    connState = state;
    onConnectionStateChanged(state);
  }

  void dispose() {
    _tickTimer?.cancel();
    _sppEventSub?.cancel();
    disconnect(silent: true);
  }
}