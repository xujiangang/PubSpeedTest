import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'bst_protocol.dart';
import 'bst_stats.dart';

typedef SendControlFn = Future<void> Function(Uint8List frame);

class BstTestSession {
  final int transport;
  final int direction;
  final int packetSize;
  final int durationMs;
  final bool ackEnable;
  final int id;
  final int maxFrameSize;
  final bool confirmTxByController;

  final void Function(String msg) onLog;
  final void Function(BstStats stats) onStatsUpdated;
  final void Function(BstStats stats, String reason) onTestFinished;

  final FrameReassembler _reassembler = FrameReassembler();

  SendControlFn? _sendControl;
  bool _running = false;
  bool _finished = false;

  late BstStats _stats;
  int _nextSeq = 0;
  int _expectedRxSeq = 0;
  int _lastTrafficTimeMs = 0;
  int _windowStartMs = 0;
  int _windowBytes = 0;
  int _lastStatsNotifyMs = 0;

  late final int _wirePacketSize;
  late final int _logicalDataSize;
  late final int _maxFrameDataSize;

  int _packetDataRemaining = 0;
  int _txLogicalDataAccum = 0;
  int _rxLogicalDataAccum = 0;
  Timer? _deadlineTimer;

  BstTestSession({
    required this.transport,
    required this.direction,
    required this.packetSize,
    required this.durationMs,
    this.ackEnable = false,
    this.id = 0,
    this.maxFrameSize = BstProtocol.dataMaxSize,
    this.confirmTxByController = true,
    required this.onLog,
    required this.onStatsUpdated,
    required this.onTestFinished,
  }) {
    _wirePacketSize = max(9, min(packetSize, maxFrameSize));
    _logicalDataSize = max(1, packetSize - BstProtocol.frameHeaderSize - BstProtocol.dataSeqSize);
    _maxFrameDataSize = BstProtocol.maxDataFrameDataSize(maxFrameSize);
    _stats = BstStats(logicalDataSize: _logicalDataSize);
  }

  bool get isRunning => _running && !_finished;

  Future<void> start(SendControlFn sendControl, {void Function()? onTestStarted}) async {
    _sendControl = sendControl;
    final now = DateTime.now().millisecondsSinceEpoch;
    _stats = BstStats(startTimeMs: now, logicalDataSize: _logicalDataSize);
    _nextSeq = 0;
    _expectedRxSeq = 0;
    _lastTrafficTimeMs = 0;
    _windowStartMs = 0;
    _windowBytes = 0;
    _lastStatsNotifyMs = 0;
    _packetDataRemaining = 0;
    _txLogicalDataAccum = 0;
    _rxLogicalDataAccum = 0;
    _reassembler.reset();
    _finished = false;
    _running = true;

    // 设备端 packet_size 为纯数据长度（不含外层头 4B 与 seq 4B），最小为 4
    final wireDataSize = max(4, _wirePacketSize - BstProtocol.frameHeaderSize - BstProtocol.dataSeqSize);
    final configPayload = BstProtocol.buildConfigPayload(
      id: id,
      transport: transport,
      direction: direction,
      pattern: BstProtocol.defaultPattern,
      packetSize: wireDataSize,
      ackEnable: ackEnable,
      spCfg: BstProtocol.buildDurationSpCfg(durationMs),
    );

    final fragDesc = packetSize > maxFrameSize
        ? '逻辑包 $packetSize B（拆为 ${(_logicalDataSize + _maxFrameDataSize - 1) ~/ _maxFrameDataSize} 帧/包，单帧上限 $maxFrameSize）'
        : '单帧 $packetSize B（payload=$wireDataSize B）';
    final dirName = direction == BstProtocol.directionUpStream ? '上行(设备→手机)' : '下行(手机→设备)';
    onLog('发送 CONFIG(transport=$transport, $dirName, payload=$wireDataSize, $fragDesc, ack=$ackEnable)，时长 ${durationMs ~/ 1000}s');

    await sendControl(BstProtocol.encodeFrame(BstProtocol.codeConfig, configPayload));
    if (!_running || _finished) return;
    await sendControl(BstProtocol.encodeFrame(BstProtocol.codeConfigCfm));
    if (!_running || _finished) return;

    onTestStarted?.call();
    _deadlineTimer = Timer(Duration(milliseconds: durationMs), _finishByTimeout);
  }

  void onBytesReceived(Uint8List data) {
    if (_finished || !_running) return;
    final frames = _reassembler.feed(data);
    if (_reassembler.reassemblyErrors > 0) {
      _stats.reassemblyErrors = _reassembler.reassemblyErrors;
    }
    for (final frame in frames) {
      if (_finished) break;
      switch (frame.code) {
        case BstProtocol.codeConfig:
          onLog('收到设备 CONFIG 回包（${frame.totalSize} B，已忽略）');
          break;
        case BstProtocol.codeData:
          _handleData(frame);
          break;
        case BstProtocol.codeDataAck:
          break;
        case BstProtocol.codeTestDone:
          onLog('收到设备 TEST_DONE');
          _finalizeTest('设备请求结束');
          break;
        case BstProtocol.codeConfigCfm:
          final status = frame.payload.isNotEmpty ? frame.payload[0] : 0;
          if (status == 0) {
            onLog('收到设备 CONFIG_CFM(status=0)');
          } else {
            onLog('设备拒绝配置 CONFIG_CFM(status=$status)');
            _finalizeTest('设备配置失败(status=$status)');
          }
          break;
        case BstProtocol.codeSetParamRsp:
          onLog('收到设备 SET_PARAM_RSP（${frame.payload.length} B）');
          break;  
        default:
          onLog('未知帧 code=0x${frame.code.toRadixString(16)} len=${frame.payload.length}');
      }
    }
  }

  void _handleData(BstFrame frame) {
    if (!_running || _finished) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final hasSeq = frame.payload.length >= BstProtocol.dataSeqSize;
    final dataLen = max(0, frame.payload.length - BstProtocol.dataSeqSize);
    final patternOk = BstProtocol.verifyDataPattern(frame.payload, BstProtocol.defaultPattern);

    _stats.rxBytes += frame.totalSize;
    _stats.rxPackets++;
    _stats.rxPayloadBytes += dataLen;
    if (!patternOk) _stats.payloadErrors++;

    _rxLogicalDataAccum += dataLen;
    while (_rxLogicalDataAccum >= _logicalDataSize) {
      _stats.rxLogicalPackets++;
      _rxLogicalDataAccum -= _logicalDataSize;
    }

    if (hasSeq) {
      final seq = BstProtocol.parseDataSeq(frame.payload);
      if (seq == _expectedRxSeq) {
        _expectedRxSeq = (seq + 1) & 0xFFFFFFFF;
      } else {
        final delta = (seq - _expectedRxSeq) & 0xFFFFFFFF;
        if (delta >= 1 && delta <= 0x7FFFFFFF) {
          _stats.lostFrames += delta;
          _stats.seqErrors++;
          _expectedRxSeq = (seq + 1) & 0xFFFFFFFF;
        } else {
          _stats.dupOrOutOfOrderFrames++;
          _stats.seqErrors++;
        }
      }
    }

    if (direction == BstProtocol.directionUpStream) {
      _recordDataProgress(frame.totalSize, now);
    }

    if (ackEnable && hasSeq) {
      final ackPayload = Uint8List.sublistView(frame.payload, 0, BstProtocol.dataSeqSize);
      _sendControl?.call(BstProtocol.encodeFrame(BstProtocol.codeDataAck, ackPayload));
    }
    _notifyStats(now);
  }

  Uint8List? nextDataFrame() {
    if (!_running || _finished) return null;
    if (_packetDataRemaining <= 0) {
      _packetDataRemaining = _logicalDataSize;
    }
    final dataLen = min(_maxFrameDataSize, _packetDataRemaining);
    final frame = BstProtocol.buildDataFrame(_nextSeq, dataLen, BstProtocol.defaultPattern);
    _nextSeq = (_nextSeq + 1) & 0xFFFFFFFF;
    _packetDataRemaining -= dataLen;
    _stats.txQueuedPackets++;

    if (!confirmTxByController) {
      onFrameTxConfirmed(frame.length);
    }
    return frame;
  }

  void onFrameTxConfirmed(int frameSize) {
    if (!_running || _finished) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final dataLen = max(0, frameSize - BstProtocol.frameHeaderSize - BstProtocol.dataSeqSize);
    _stats.txBytes += frameSize;
    _stats.txPackets++;
    _stats.txPayloadBytes += dataLen;

    _txLogicalDataAccum += dataLen;
    while (_txLogicalDataAccum >= _logicalDataSize) {
      _stats.txLogicalPackets++;
      _txLogicalDataAccum -= _logicalDataSize;
    }
    if (direction == BstProtocol.directionDownStream) {
      _recordDataProgress(frameSize, now);
    }
    _notifyStats(now);
  }

  void onTxRetry() {
    if (!_running || _finished) return;
    _stats.txRetries++;
  }

  void _recordDataProgress(int bytes, int now) {
    if (_stats.firstDataTimeMs == 0) {
      _stats.firstDataTimeMs = now;
      _windowStartMs = now;
    }
    if (_lastTrafficTimeMs > 0) {
      final gap = max(0, now - _lastTrafficTimeMs);
      if (gap > _stats.maxGapMs) _stats.maxGapMs = gap;
    }
    _lastTrafficTimeMs = now;
    _stats.lastDataTimeMs = now;

    _windowBytes += bytes;
    final winMs = now - _windowStartMs;
    if (winMs >= 1000) {
      final mbps = _windowBytes * 8.0 / (winMs / 1000.0) / 1000000.0;
      _stats.instantMbps = mbps;
      if (mbps > _stats.peakMbps) _stats.peakMbps = mbps;
      if (_stats.minMbps == 0.0 || mbps < _stats.minMbps) _stats.minMbps = mbps;
      _windowStartMs = now;
      _windowBytes = 0;
    }
  }

  void _finishByTimeout() {
    final wasRunning = _running;
    if (!_finalizeTest('normal')) return;
    if (wasRunning) {
      onLog('测试时间到，发送 TEST_DONE');
      _sendControl?.call(BstProtocol.encodeFrame(BstProtocol.codeTestDone));
    }
  }

  Future<void> stop({String reason = 'manual', bool sendDone = true}) async {
    final wasRunning = _running;
    if (!_finalizeTest(reason)) return;
    if (wasRunning && sendDone) {
      onLog('停止测试（$reason），发送 TEST_DONE');
      await _sendControl?.call(BstProtocol.encodeFrame(BstProtocol.codeTestDone));
    }
  }

  bool _finalizeTest(String reason) {
    if (_finished) return false;
    _finished = true;
    _running = false;
    _deadlineTimer?.cancel();
    _deadlineTimer = null;

    final now = DateTime.now().millisecondsSinceEpoch;
    _stats.endTimeMs = now;
    _stats.reassemblyErrors = _reassembler.reassemblyErrors;

    if (_windowStartMs > 0 && _windowBytes > 0) {
      final tailMs = now - _windowStartMs;
      if (tailMs >= 200) {
        final mbps = _windowBytes * 8.0 / (tailMs / 1000.0) / 1000000.0;
        _stats.instantMbps = mbps;
        if (mbps > _stats.peakMbps) _stats.peakMbps = mbps;
        if (_stats.minMbps == 0.0 || mbps < _stats.minMbps) _stats.minMbps = mbps;
      }
    }
    if (_stats.peakMbps == 0.0) {
      final primary = direction == BstProtocol.directionUpStream ? _stats.rxBytes : _stats.txBytes;
      final fallback = _stats.activeMbps(primary, now);
      _stats.peakMbps = fallback;
      _stats.minMbps = fallback;
      _stats.instantMbps = fallback;
    }

    final snapshot = _stats.copy();
    onStatsUpdated(snapshot);
    onTestFinished(snapshot, reason);

    final primaryBytes = direction == BstProtocol.directionUpStream ? snapshot.rxBytes : snapshot.txBytes;
    final primaryPayload = direction == BstProtocol.directionUpStream ? snapshot.rxPayloadBytes : snapshot.txPayloadBytes;
    final dirText = direction == BstProtocol.directionUpStream ? '上行' : '下行';
    onLog(
      '结束（$reason | $dirText）：总耗时 ${(snapshot.elapsedMs(now) / 1000).toStringAsFixed(2)}s'
      '（纯传输 ${(snapshot.activeElapsedMs(now) / 1000).toStringAsFixed(2)}s，TTFB=${snapshot.ttfbMs()}ms）\n'
      '  速率：全程 ${snapshot.mbps(primaryBytes, now).toStringAsFixed(3)} Mbps | '
      '纯传输 ${snapshot.activeMbps(primaryBytes, now).toStringAsFixed(3)} Mbps | '
      '净载 ${snapshot.goodputMbps(primaryPayload, now).toStringAsFixed(3)} Mbps | '
      '峰/谷 ${snapshot.peakMbps.toStringAsFixed(3)}/${snapshot.minMbps.toStringAsFixed(3)} Mbps | '
      '最大卡顿=${snapshot.maxGapMs}ms\n'
      '  上行收：${snapshot.rxBytes}B(${snapshot.rxPackets}帧)，丢帧=${snapshot.lostFrames}'
      '(${snapshot.lossRatePercent().toStringAsFixed(2)}%)，重复/乱序=${snapshot.dupOrOutOfOrderFrames}，'
      '重组错=${snapshot.reassemblyErrors}，载荷错=${snapshot.payloadErrors}\n'
      '  下行发：确认=${snapshot.txBytes}B(${snapshot.txPackets}帧)，未确认=${snapshot.pendingOrDroppedTxFrames()}，'
      '重试=${snapshot.txRetries}',
    );
    return true;
  }

  void _notifyStats(int now) {
    if (now - _lastStatsNotifyMs < 100) return;
    _lastStatsNotifyMs = now;
    if (!_finished) {
      onStatsUpdated(_stats.copy());
    }
  }
}