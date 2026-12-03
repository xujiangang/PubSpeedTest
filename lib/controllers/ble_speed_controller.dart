import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../core/bst_protocol.dart';
import '../core/bst_stats.dart';
import '../core/bst_test_session.dart';
import 'ble_channel_coordinator.dart';

class BleConnState {
  static const int disconnected = 0;
  static const int connecting = 1;
  static const int connected = 2;
  static const int ready = 3;
}

class BleSpeedController {
  static const String _ownerId = 'ble_page';

  final void Function(String msg) onLog;
  final void Function(int state) onConnectionStateChanged;
  final void Function(int mtu) onMtuNegotiated;
  final void Function(List<ScanResult> results) onScanResults;
  final void Function(bool scanning) onScanningChanged;
  final void Function(BstStats stats) onStatsUpdated;
  final void Function(BstStats stats, String reason) onTestFinished;

  BleSpeedController({
    required this.onLog,
    required this.onConnectionStateChanged,
    required this.onMtuNegotiated,
    required this.onScanResults,
    required this.onScanningChanged,
    required this.onStatsUpdated,
    required this.onTestFinished,
  });

  BluetoothDevice? _device;
  BluetoothCharacteristic? _txChar;
  BluetoothCharacteristic? _rxChar;

  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<bool>? _isScanningSub;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<int>? _mtuSub;
  StreamSubscription<List<int>>? _notifySub;

  int mtu = 23;
  int requestedMtu = 517;
  ConnectionPriority connectionPriority = ConnectionPriority.high;
  bool prefer2mPhy = false;
  int connState = BleConnState.disconnected;

  BstTestSession? _session;
  bool _downlinkLoopActive = false;
  Future<void> _writeLock = Future.value();

  bool get isConnected => _device != null && connState >= BleConnState.connected;

  bool get isReady =>
      _device != null &&
      _txChar != null &&
      _rxChar != null &&
      connState == BleConnState.ready;

  static String priorityName(ConnectionPriority p) {
    switch (p) {
      case ConnectionPriority.high: return 'HIGH';
      case ConnectionPriority.lowPower: return 'LOW_POWER';
      case ConnectionPriority.balanced: return 'BALANCED';
    }
  }

  Future<void> _releaseSelf() async {
    await stopScan();
    await disconnect(silent: false);
  }

  Future<bool> startScan() async {
    await stopScan();
    await BleChannelCoordinator.acquire(_ownerId, _releaseSelf);

    final state = await FlutterBluePlus.adapterState.first;
    if (state != BluetoothAdapterState.on) {
      onLog('请先开启手机蓝牙');
      onScanningChanged(false);
      return false;
    }

    final found = <String, ScanResult>{};
    final targetGuid = Guid(BstProtocol.serviceUuid);
    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      if (BleChannelCoordinator.activeOwner != _ownerId) return;
      bool changed = false;
      for (final r in results) {
        final advName = r.advertisementData.advName;
        final devName = r.device.platformName;
        final name = advName.isNotEmpty ? advName : devName;
        final matchName = name == BstProtocol.deviceName;
        final matchSrv = r.advertisementData.serviceUuids.contains(targetGuid);
        if (matchName || matchSrv) {
          found[r.device.remoteId.str] = r;
          changed = true;
        }
      }
      if (changed) {
        onScanResults(found.values.toList());
      }
    });

    _isScanningSub = FlutterBluePlus.isScanning.listen((scanning) {
      if (BleChannelCoordinator.activeOwner == _ownerId) {
        onScanningChanged(scanning);
      }
    });

    onLog('开始扫描（${BstProtocol.deviceName}）...');
    try {
      await FlutterBluePlus.startScan(
        withServices: [Guid(BstProtocol.serviceUuid)],
        timeout: const Duration(seconds: 15),
        androidScanMode: AndroidScanMode.lowLatency,
      );
      return true;
    } catch (e) {
      onLog('BLE 扫描启动失败：$e');
      await stopScan();
      return false;
    }
  }

  Future<void> stopScan() async {
    await _scanSub?.cancel();
    _scanSub = null;
    await _isScanningSub?.cancel();
    _isScanningSub = null;
    if (FlutterBluePlus.isScanningNow) {
      await FlutterBluePlus.stopScan();
    }
    onScanningChanged(false);
  }

  Future<void> connect(
    BluetoothDevice device, {
    int reqMtu = 517,
    ConnectionPriority priority = ConnectionPriority.high,
    bool use2mPhy = false,
  }) async {
    if (connState == BleConnState.connecting) return;

    await disconnect(silent: true);
    await stopScan();
    await BleChannelCoordinator.acquire(_ownerId, _releaseSelf);

    _device = device;
    requestedMtu = reqMtu.clamp(23, 517);
    connectionPriority = priority;
    prefer2mPhy = use2mPhy;
    mtu = 23;

    _setState(BleConnState.connecting);
    final name = device.platformName.isNotEmpty ? device.platformName : device.remoteId.str;
    onLog('连接 BLE 设备：$name（请求MTU=$requestedMtu, 优先级=${priorityName(priority)}, 2M PHY=$use2mPhy）');

    _mtuSub = device.mtu.listen((val) {
      if (val != mtu) {
        mtu = val;
        onMtuNegotiated(val);
      }
    });

    bool hasConnected = false;
    _connSub = device.connectionState.listen((state) async {
      if (_device?.remoteId != device.remoteId) return;
      if (state == BluetoothConnectionState.connected) {
        hasConnected = true;
      } else if (state == BluetoothConnectionState.disconnected && hasConnected) {
        onLog('GATT 已断开（${device.disconnectReason?.description ?? 'normal'}）');
        await _cleanupConnection(notifyUi: true);
      }
    });

    try {
      await device.connect(autoConnect: false, mtu: null, timeout: const Duration(seconds: 15));
      if (_device?.remoteId != device.remoteId) return;
      hasConnected = true;
      _setState(BleConnState.connected);
      onLog('GATT 已连接，请求 MTU $requestedMtu');

      if (Platform.isAndroid) {
        try {
          final negotiated = await device.requestMtu(requestedMtu);
          if (negotiated != mtu) {
            mtu = negotiated;
            onMtuNegotiated(mtu);
          }
          onLog('MTU 协商成功：$mtu');
        } catch (e) {
          onLog('MTU 请求异常：$e，沿用 $mtu');
        }
      }

      onLog('发现服务...');
      var services = await device.discoverServices();
      var targetSrv = BleChannelCoordinator.findBstService(services, BstProtocol.serviceUuid);

      if (targetSrv == null && Platform.isAndroid) {
        onLog('未匹配到 bst 服务，清理 GATT 缓存后重试发现服务...');
        try {
          await device.clearGattCache();
        } catch (_) {}
        services = await device.discoverServices();
        targetSrv = BleChannelCoordinator.findBstService(services, BstProtocol.serviceUuid);
      }

      if (targetSrv == null) {
        onLog('未找到 bst 服务 ${BstProtocol.serviceUuid}，请确认设备端已启用 CONFIG_BT_SPEED_TEST');
        await disconnect(silent: false);
        return;
      }

      _txChar = targetSrv.characteristics
          .where((c) => c.uuid == Guid(BstProtocol.txCharUuid))
          .firstOrNull;
      _rxChar = targetSrv.characteristics
          .where((c) => c.uuid == Guid(BstProtocol.rxCharUuid))
          .firstOrNull;

      if (_txChar == null || _rxChar == null) {
        onLog('bst 服务特征缺失：tx=${_txChar != null} rx=${_rxChar != null}');
        await disconnect(silent: false);
        return;
      }

      onLog('RX 特征属性：NoRsp=${_rxChar!.properties.writeWithoutResponse} '
          'Write=${_rxChar!.properties.write}；TX 特征属性：Notify=${_txChar!.properties.notify}');
      onLog('找到 bst 服务与特征（MTU=$mtu）');

      if (Platform.isAndroid) {
        await updateConnectionPriority(priority);
      } else {
        if (device.mtuNow != mtu) {
          mtu = device.mtuNow;
          onMtuNegotiated(mtu);
        }
      }

      try {
        await _txChar!.setNotifyValue(true);
        _notifySub = _txChar!.onValueReceived.listen((value) {
          if (value.isNotEmpty) {
            _session?.onBytesReceived(Uint8List.fromList(value));
          }
        });
        onLog('CCCD 订阅成功，通道就绪');
      } catch (e) {
        onLog('CCCD 订阅失败：$e（上行测试将收不到数据）');
      }

      _setState(BleConnState.ready);

      if (Platform.isAndroid && prefer2mPhy) {
        unawaited(updatePreferredPhy(true));
      }
    } catch (e) {
      onLog('BLE 连接流程失败：$e');
      await disconnect(silent: false);
    }
  }

  Future<void> updateConnectionPriority(ConnectionPriority priority) async {
    connectionPriority = priority;
    if (!Platform.isAndroid || _device == null) return;
    try {
      await _device!.requestConnectionPriority(connectionPriorityRequest: priority);
      onLog('设置连接优先级 ${priorityName(priority)} 成功');
    } catch (e) {
      onLog('切换连接优先级失败：$e');
    }
  }

  Future<void> updatePreferredPhy(bool use2m) async {
    prefer2mPhy = use2m;
    if (!Platform.isAndroid || _device == null) {
      if (!Platform.isAndroid) {
        onLog('iOS 不支持 App 主动设置 PHY（由设备端主动协商）');
      }
      return;
    }
    try {
      final mask = use2m ? Phy.le2m.mask : Phy.le1m.mask;
      onLog('请求切换 BLE PHY：${use2m ? "2M PHY" : "1M PHY"}');
      await _device!
          .setPreferredPhy(txPhy: mask, rxPhy: mask, option: PhyCoding.noPreferred)
          .timeout(const Duration(seconds: 5));
      onLog('BLE PHY 请求完成：${use2m ? "2M" : "1M"}（实际协商结果请核对设备端日志）');
    } catch (e) {
      onLog('切换 BLE PHY 异常或超时：$e');
    }
  }

  Future<bool> startTest({
    required int direction,
    required int packetSize,
    required int durationMs,
    bool ackEnable = false,
  }) async {
    if (!isReady || _rxChar == null) {
      onLog('请先连接设备并等待通道就绪');
      return false;
    }
    final maxFrame = max(9, min(mtu - 3, BstProtocol.bleDataMaxSize));
    if (packetSize < 9 || packetSize > BstProtocol.logicalPacketSizeMax) {
      onLog('包大小必须在 9 ~ ${BstProtocol.logicalPacketSizeMax} 之间');
      return false;
    }

    final session = BstTestSession(
      transport: BstProtocol.transportGatt,
      direction: direction,
      packetSize: packetSize,
      durationMs: durationMs,
      ackEnable: ackEnable,
      maxFrameSize: maxFrame,
      confirmTxByController: true,
      onLog: onLog,
      onStatsUpdated: onStatsUpdated,
      onTestFinished: (stats, reason) {
        _downlinkLoopActive = false;
        onTestFinished(stats, reason);
      },
    );
    _session = session;

    try {
      await session.start(
        (frame) async {
          await _writeRxNoRsp(frame);
        },
        onTestStarted: () {
          if (direction == BstProtocol.directionDownStream) {
            _runDownlinkLoop(session);
          }
        },
      );
      return true;
    } catch (e) {
      onLog('启动 BLE 测试失败：$e');
      _downlinkLoopActive = false;
      await session.stop(reason: '启动失败', sendDone: false);
      _session = null;
      return false;
    }
  }

  /// 串行化所有 rx.write，杜绝 TEST_DONE / DATA_ACK 与在途 DATA 帧冲突触发 GATT busy
  Future<void> _writeRxNoRsp(Uint8List frame) {
    if (_rxChar == null) {
      return Future.error(StateError('RX characteristic is null'));
    }
    final next = _writeLock.then((_) async {
      final rx = _rxChar;
      if (rx == null) {
        throw StateError('RX characteristic is null');
      }
      await rx.write(frame, withoutResponse: true, allowLongWrite: false);
    });
    _writeLock = next.catchError((_) {});
    return next;
  }

  Future<void> _runDownlinkLoop(BstTestSession session) async {
    _downlinkLoopActive = true;
    int retries = 0;
    while (_downlinkLoopActive && session.isRunning && isReady) {
      final frame = session.nextDataFrame();
      if (frame == null) break;

      bool sent = false;
      while (_downlinkLoopActive && session.isRunning && isReady && !sent) {
        try {
          await _writeRxNoRsp(frame);
          retries = 0;
          sent = true;
          session.onFrameTxConfirmed(frame.length);
        } catch (e) {
          session.onTxRetry();
          retries++;
          if (retries >= 50) {
            onLog('GATT 写入连续被拒（$e），停止发送');
            await session.stop(reason: 'GATT 写入连续被拒', sendDone: false);
            return;
          }
          await Future.delayed(const Duration(milliseconds: 2));
        }
      }
    }
  }

  Future<void> stopTest() async {
    _downlinkLoopActive = false;
    await _session?.stop(reason: '手动停止', sendDone: true);
    _session = null;
  }

  Future<void> disconnect({bool silent = false}) async {
    _downlinkLoopActive = false;
    await _session?.stop(reason: 'manual', sendDone: false);
    _session = null;
    final dev = _device;
    await _cleanupConnection(notifyUi: !silent);
    BleChannelCoordinator.clearOwner(_ownerId);
    try {
      await dev?.disconnect();
    } catch (_) {}
  }

  Future<void> _cleanupConnection({required bool notifyUi}) async {
    _downlinkLoopActive = false;
    await _session?.stop(reason: '连接断开', sendDone: false);
    _session = null;    
    await _notifySub?.cancel();
    await _mtuSub?.cancel();
    await _connSub?.cancel();
    _notifySub = null;
    _mtuSub = null;
    _connSub = null;
    _device = null;
    _txChar = null;
    _rxChar = null;
    _writeLock = Future.value();
    if (notifyUi) {
      _setState(BleConnState.disconnected);
    } else {
      connState = BleConnState.disconnected;
    }
  }

  void _setState(int state) {
    connState = state;
    onConnectionStateChanged(state);
  }

  void dispose() {
    disconnect(silent: true);
  }
}