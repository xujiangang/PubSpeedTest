import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../controllers/ble_speed_controller.dart';
import '../core/bst_protocol.dart';
import 'widgets/common_cards.dart';

class BleSpeedPage extends StatefulWidget {
  const BleSpeedPage({super.key});

  @override
  State<BleSpeedPage> createState() => _BleSpeedPageState();
}

class _BleSpeedPageState extends State<BleSpeedPage> with SingleTickerProviderStateMixin {
  static const _bgColor = Color(0xFF0A0E1E);
  static const _cardColor = Color(0xFF12172E);
  static const _borderColor = Color(0xFF263159);
  static const _inputColor = Color(0xFF18203D);
  static const _cyan = Color(0xFF22D3EE);
  static const _ctaCyan = Color(0xFF00E5FF);
  static const _purple = Color(0xFFA855F7);
  static const _green = Color(0xFF22C55E);
  static const _orange = Color(0xFFF97316);
  static const _amber = Color(0xFFF59E0B);
  static const _red = Color(0xFFEF4444);
  static const _muted = Color(0xFF94A3B8);

  late final BleSpeedController _controller;
  late final TabController _tabController;

  final _mtuCtrl = TextEditingController(text: '517');
  final _pktCtrl = TextEditingController(text: '${BstProtocol.bleDataMaxSize}');
  final _durCtrl = TextEditingController(text: '10');

  List<ScanResult> _scanResults = [];
  ScanResult? _selected;

  int _connState = BleConnState.disconnected;
  bool _connectedUi = false;
  bool _testRunning = false;
  bool _scanning = false;
  bool _testFinished = false;

  int _suggestedPacketSize = BstProtocol.bleDataMaxSize;
  ConnectionPriority _priority = ConnectionPriority.high;
  bool _use2mPhy = false;
  int _direction = BstProtocol.directionDownStream;
  bool _ackEnable = false;

  String _statsText = '等待测试...';
  final List<String> _logs = [];

  Timer? _progressTimer;
  DateTime? _testStartAt;
  int _targetDurationMs = 10000;
  int _elapsedMs = 0;

  bool get _connecting => _controller.connState == BleConnState.connecting;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _controller = BleSpeedController(
      onLog: _appendLog,
      onConnectionStateChanged: _onConnState,
      onMtuNegotiated: (mtu) {
        if (!mounted) return;
        final suggested = min(mtu - 3, BstProtocol.bleDataMaxSize).clamp(9, 512);
        setState(() {
          if (int.tryParse(_pktCtrl.text) == _suggestedPacketSize) {
            _pktCtrl.text = suggested.toString();
          }
          _suggestedPacketSize = suggested;
        });
        _appendLog('建议单帧包大小 min(MTU-3, 512)：$suggested（测极限吞吐推荐 495B）');
      },
      onScanResults: (results) {
        if (mounted) setState(() => _scanResults = results);
      },
      onScanningChanged: (scanning) {
        if (!mounted) return;
        setState(() => _scanning = scanning);
      },
      onStatsUpdated: (stats) {
        if (!mounted) return;
        setState(() {
          _statsText = formatStatsText(
            stats: stats,
            direction: _direction,
            extra: '通道：BLE GATT（MTU=${_controller.mtu}, 优先级=${BleSpeedController.priorityName(_priority)}, '
                '2M请求=${_use2mPhy ? "开" : "关"}, ack=$_ackEnable, 包=${_pktCtrl.text}B）',
          );
        });
      },
      onTestFinished: (stats, reason) {
        _stopProgressTimer(completed: true);
        if (!mounted) return;
        setState(() {
          _testRunning = false;
          _testFinished = true;
          _statsText = formatStatsText(
            stats: stats,
            direction: _direction,
            extra: '通道：BLE GATT（MTU=${_controller.mtu}, 优先级=${BleSpeedController.priorityName(_priority)}, '
                '2M请求=${_use2mPhy ? "开" : "关"}, ack=$_ackEnable, 包=${_pktCtrl.text}B）',
          );
        });
        _toast('测试结束（$reason）');
      },
    );
    _appendLog('BLE 速度测试：扫描广播名 "${BstProtocol.deviceName}" 的设备并连接');
    _appendLog('服务 ${BstProtocol.serviceUuid}');
  }

  void _onConnState(int state) {
    if (!mounted) return;
    setState(() {
      _connState = state;
      _connectedUi = state == BleConnState.connected || state == BleConnState.ready;
      if (state == BleConnState.disconnected) {
        _testRunning = false;
        _stopProgressTimer(completed: false);
      }
    });
  }

  void _startProgressTimer(int durationMs) {
    _progressTimer?.cancel();
    _testStartAt = DateTime.now();
    _targetDurationMs = durationMs;
    _elapsedMs = 0;
    _progressTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted || _testStartAt == null) return;
      final diff = DateTime.now().difference(_testStartAt!).inMilliseconds;
      setState(() => _elapsedMs = diff.clamp(0, _targetDurationMs));
    });
  }

  void _stopProgressTimer({required bool completed}) {
    _progressTimer?.cancel();
    _progressTimer = null;
    if (completed && mounted) {
      setState(() => _elapsedMs = _targetDurationMs);
    }
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _appendLog(String msg) {
    final now = DateTime.now();
    final ts = '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}.'
        '${now.millisecond.toString().padLeft(3, '0')}';
    if (!mounted) return;
    setState(() {
      _logs.add('$ts  $msg');
      if (_logs.length > 300) _logs.removeRange(0, _logs.length - 200);
    });
  }

  String _bleName(ScanResult r) {
    final adv = r.advertisementData.advName;
    if (adv.isNotEmpty) return adv;
    return r.device.platformName.isNotEmpty ? r.device.platformName : '未知设备';
  }

  String get _connLabel {
    switch (_connState) {
      case BleConnState.ready:
        return 'CONNECTED';
      case BleConnState.connected:
        return 'DISCOVERING';
      case BleConnState.connecting:
        return 'CONNECTING';
      default:
        return 'DISCONNECTED';
    }
  }

  Color get _connColor {
    switch (_connState) {
      case BleConnState.ready:
        return _green;
      case BleConnState.connected:
      case BleConnState.connecting:
        return _amber;
      default:
        return _red;
    }
  }

  String get _testStateLabel {
    if (_testRunning) return 'TESTING';
    if (_testFinished) return 'FINISHED';
    if (_controller.isReady) return 'READY';
    return 'IDLE';
  }

  Color get _testStateColor {
    if (_testRunning) return _cyan;
    if (_testFinished) return _purple;
    if (_controller.isReady) return _green;
    return _muted;
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _controller.dispose();
    _tabController.dispose();
    _mtuCtrl.dispose();
    _pktCtrl.dispose();
    _durCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final metrics = _BleTelemetryMetrics.parse(_statsText);
    final displayTargetMs = (int.tryParse(_durCtrl.text) ?? 10) * 1000;
    final activeTargetMs = (_testRunning || _testFinished) ? _targetDurationMs : displayTargetMs;
    final currentMs = metrics.elapsedMs ?? _elapsedMs;
    final progress = activeTargetMs > 0 ? (currentMs / activeTargetMs).clamp(0.0, 1.0) : 0.0;

    return Scaffold(
      backgroundColor: _bgColor,
      body: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildDeviceBanner(),
                const SizedBox(height: 10),
                _buildStatusPillRow(),
                const SizedBox(height: 12),
                _buildTelemetryCard(metrics, currentMs, activeTargetMs, progress),
                const SizedBox(height: 12),
                _buildPrimaryActionButton(),
                const SizedBox(height: 12),
                _buildParamsCard(),
                const SizedBox(height: 12),
                _buildBottomLogCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDeviceBanner() {
    final selectedName = _selected != null ? _bleName(_selected!) : BstProtocol.deviceName;
    final selectedMac = _selected?.device.remoteId.str ?? '--:--:--:--:--:--';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderColor, width: 1.2),
      ),
      child: _connectedUi
          ? Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'GATT  $selectedName  $selectedMac',
                        style: const TextStyle(
                          color: _cyan,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.3,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (Platform.isAndroid) ...[
                        const SizedBox(height: 4),
                        Text(
                          '优先级: ${BleSpeedController.priorityName(_priority)}  ·  2M PHY: ${_use2mPhy ? "已请求" : "默认"}',
                          style: const TextStyle(color: _muted, fontSize: 11.5),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () => _controller.disconnect(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _red,
                    side: const BorderSide(color: Color(0x66EF4444)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    minimumSize: Size.zero,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('断开', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.bluetooth_searching, color: _cyan, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _selected != null
                            ? 'GATT  $selectedName  $selectedMac'
                            : 'BLE (GATT)  ·  未连接设备',
                        style: const TextStyle(
                          color: _cyan,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: ElevatedButton.icon(
                          onPressed: (_scanning || _connecting)
                              ? null
                              : () async {
                                  setState(() {
                                    _scanResults = [];
                                    _selected = null;
                                  });
                                  await _controller.startScan();
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _inputColor,
                            foregroundColor: _cyan,
                            disabledBackgroundColor: const Color(0xFF14192E),
                            side: const BorderSide(color: _borderColor),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: Icon(_scanning ? Icons.hourglass_top : Icons.search, size: 17),
                          label: Text(_scanning ? '扫描中...' : '扫描设备', style: const TextStyle(fontSize: 13)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: ElevatedButton.icon(
                          onPressed: (_selected == null || _connecting)
                              ? null
                              : () {
                                  final reqMtu = int.tryParse(_mtuCtrl.text);
                                  if (reqMtu == null || reqMtu < 23 || reqMtu > 517) {
                                    _toast('请求 MTU 范围必须为 23 ~ 517');
                                    return;
                                  }
                                  _controller.connect(
                                    _selected!.device,
                                    reqMtu: reqMtu,
                                    priority: _priority,
                                    use2mPhy: _use2mPhy,
                                  );
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1D4ED8),
                            foregroundColor: Colors.white,
                            disabledBackgroundColor: const Color(0xFF1A223E),
                            disabledForegroundColor: _muted,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: const Icon(Icons.link, size: 17),
                          label: Text(_connecting ? '连接中...' : '连接', style: const TextStyle(fontSize: 13)),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  height: 112,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D1226),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _borderColor),
                  ),
                  child: _scanResults.isEmpty
                      ? Center(
                          child: Text(
                            _scanning ? '正在搜索 "${BstProtocol.deviceName}"...' : '点击「扫描设备」搜索 BLE 设备',
                            style: const TextStyle(color: _muted, fontSize: 12.5),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          itemCount: _scanResults.length,
                          separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFF1E2749)),
                          itemBuilder: (_, i) {
                            final r = _scanResults[i];
                            final selected = _selected?.device.remoteId == r.device.remoteId;
                            final rssiColor = r.rssi >= -65 ? _green : (r.rssi >= -82 ? _amber : _muted);
                            return InkWell(
                              onTap: () {
                                setState(() => _selected = r);
                                _appendLog('已选择设备：${_bleName(r)}（${r.device.remoteId.str}）');
                              },
                              child: Container(
                                color: selected ? const Color(0x2622D3EE) : Colors.transparent,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                child: Row(
                                  children: [
                                    Icon(
                                      selected ? Icons.radio_button_checked : Icons.bluetooth,
                                      size: 16,
                                      color: selected ? _cyan : _muted,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _bleName(r),
                                            style: TextStyle(
                                              color: selected ? _cyan : Colors.white,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          Text(
                                            r.device.remoteId.str,
                                            style: const TextStyle(color: _muted, fontSize: 11),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      '${r.rssi} dBm',
                                      style: TextStyle(color: rssiColor, fontSize: 12, fontWeight: FontWeight.w600),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }

  Widget _buildStatusPillRow() {
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: _cardColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _borderColor, width: 1.2),
            ),
            child: RichText(
              overflow: TextOverflow.ellipsis,
              text: TextSpan(
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                children: [
                  const TextSpan(text: 'State: ', style: TextStyle(color: Color(0xFFCBD5E1))),
                  TextSpan(
                    text: _connLabel,
                    style: TextStyle(color: _connColor, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: _cardColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _borderColor, width: 1.2),
            ),
            child: Text(
              'MTU: ${_controller.isConnected ? _controller.mtu : _mtuCtrl.text}',
              style: const TextStyle(
                color: Color(0xFFE2E8F0),
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTelemetryCard(_BleTelemetryMetrics m, int currentMs, int targetMs, double progress) {
    final kBpsText = m.kBps != null ? '${m.kBps!.toStringAsFixed(2)} kB/s' : '0.00 kB/s';
    final kbpsText = m.kbps != null ? '${m.kbps!.toStringAsFixed(2)} kbps' : '0.00 kbps';
    final mbpsText = m.mbps != null ? '${m.mbps!.toStringAsFixed(3)} MB/s' : '0.000 MB/s';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              RichText(
                text: TextSpan(
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  children: [
                    const TextSpan(text: 'State: ', style: TextStyle(color: _purple)),
                    TextSpan(text: _testStateLabel, style: TextStyle(color: _testStateColor)),
                  ],
                ),
              ),
              Text(
                _direction == BstProtocol.directionDownStream ? 'RX (Phone → Board)' : 'TX (Board → Phone)',
                style: const TextStyle(color: _muted, fontSize: 11.5),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            kBpsText,
            style: const TextStyle(
              color: _cyan,
              fontSize: 34,
              fontWeight: FontWeight.w700,
              height: 1.1,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            kbpsText,
            style: const TextStyle(
              color: _green,
              fontSize: 17,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            mbpsText,
            style: const TextStyle(
              color: _orange,
              fontSize: 17,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: _testRunning || _testFinished ? progress : 0,
              minHeight: 6,
              backgroundColor: const Color(0xFF1E293B),
              valueColor: AlwaysStoppedAnimation<Color>(_testRunning ? _cyan : _purple),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '${_formatComma(currentMs)} / ${_formatComma(targetMs)} MS',
            style: const TextStyle(
              color: Color(0xFFE2E8F0),
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 8),
          if (m.hasSummary)
            Text(
              '耗时: ${m.elapsedMs ?? currentMs} ms  Bytes: ${m.bytes ?? '-'}  Pkts: ${m.packets ?? '-'}  平均: $kBpsText',
              style: const TextStyle(color: _green, fontSize: 12.5, height: 1.4),
            )
          else
            Text(
              _statsText.replaceAll('\n', ' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _green, fontSize: 12.5, height: 1.4),
            ),
        ],
      ),
    );
  }

  Widget _buildPrimaryActionButton() {
    if (_testRunning) {
      return SizedBox(
        height: 50,
        child: ElevatedButton(
          onPressed: () => _controller.stopTest(),
          style: ElevatedButton.styleFrom(
            backgroundColor: _red,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            elevation: 0,
          ),
          child: const Text('停止测试', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ),
      );
    }

    final enabled = _controller.isReady;
    return SizedBox(
      height: 50,
      child: ElevatedButton(
        onPressed: !enabled
            ? null
            : () async {
                final pkt = int.tryParse(_pktCtrl.text);
                final durSec = int.tryParse(_durCtrl.text);
                if (pkt == null || pkt < 9) {
                  _toast('包大小必须 >= 9（帧头 4 + 序号 4 + 数据 1）');
                  return;
                }
                if (pkt > BstProtocol.logicalPacketSizeMax) {
                  _toast('逻辑包大小最大支持 ${BstProtocol.logicalPacketSizeMax} 字节');
                  return;
                }
                if (durSec == null || durSec <= 0) {
                  _toast('时长必须为正整数秒');
                  return;
                }
                setState(() {
                  _testRunning = true;
                  _testFinished = false;
                });
                _startProgressTimer(durSec * 1000);
                final ok = await _controller.startTest(
                  direction: _direction,
                  packetSize: pkt,
                  durationMs: durSec * 1000,
                  ackEnable: _ackEnable,
                );
                if (!ok && mounted) {
                  _stopProgressTimer(completed: false);
                  setState(() => _testRunning = false);
                }
              },
        style: ElevatedButton.styleFrom(
          backgroundColor: _ctaCyan,
          foregroundColor: const Color(0xFF07101F),
          disabledBackgroundColor: const Color(0xFF1A223E),
          disabledForegroundColor: _muted,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          elevation: 0,
        ),
        child: Text(
          enabled ? '开始测试' : '请先连接设备',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _buildParamsCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '测试参数',
            style: TextStyle(color: _purple, fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          _fieldLabel('方向'),
          _darkDropdown<int>(
            value: _direction,
            enabled: !_testRunning,
            items: const [
              DropdownMenuItem(
                value: BstProtocol.directionDownStream,
                child: Text('RX (Phone → Board) 下行'),
              ),
              DropdownMenuItem(
                value: BstProtocol.directionUpStream,
                child: Text('TX (Board → Phone) 上行'),
              ),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _direction = v);
            },
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _fieldLabel('包大小 (Bytes)'),
                    _darkTextField(
                      controller: _pktCtrl,
                      enabled: !_testRunning,
                      hint: '495',
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _fieldLabel('测试时长 (s)'),
                    _darkTextField(
                      controller: _durCtrl,
                      enabled: !_testRunning,
                      hint: '10',
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: ['244', '486', '495', '512'].map((preset) {
              final active = _pktCtrl.text == preset;
              return InkWell(
                onTap: _testRunning ? null : () => setState(() => _pktCtrl.text = preset),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: active ? const Color(0x2622D3EE) : _inputColor,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: active ? _cyan : _borderColor),
                  ),
                  child: Text(
                    '${preset}B',
                    style: TextStyle(
                      color: active ? _cyan : const Color(0xFFCBD5E1),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          if (Platform.isAndroid) ...[
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _fieldLabel('请求 MTU'),
                      _darkTextField(
                        controller: _mtuCtrl,
                        enabled: !_connectedUi && !_connecting,
                        hint: '517',
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 4,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _fieldLabel('连接优先级'),
                      _darkDropdown<ConnectionPriority>(
                        value: _priority,
                        enabled: true,
                        items: const [
                          DropdownMenuItem(
                            value: ConnectionPriority.high,
                            child: Text('HIGH (~11-15ms)'),
                          ),
                          DropdownMenuItem(
                            value: ConnectionPriority.balanced,
                            child: Text('BALANCED (~30-50ms)'),
                          ),
                          DropdownMenuItem(
                            value: ConnectionPriority.lowPower,
                            child: Text('LOW_POWER (~100ms)'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          setState(() => _priority = v);
                          if (_controller.isConnected) {
                            _controller.updateConnectionPriority(v);
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _darkSwitchTile(
              title: '启用 BLE 2M PHY',
              subtitle: 'Android 8.0+，需设备端支持',
              value: _use2mPhy,
              onChanged: (v) {
                setState(() => _use2mPhy = v);
                if (_controller.isConnected) {
                  _controller.updatePreferredPhy(v);
                }
              },
            ),
          ] else
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'iOS 端 MTU / 连接间隔 / 2M PHY 由系统与设备端自动协商',
                style: TextStyle(fontSize: 12, color: _muted),
              ),
            ),
          _darkSwitchTile(
            title: '每包 ACK 确认',
            subtitle: '测极限吞吐量建议关闭',
            value: _ackEnable,
            onChanged: _testRunning ? null : (v) => setState(() => _ackEnable = v),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomLogCard() {
    return Container(
      height: 220,
      decoration: BoxDecoration(
        color: _cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor, width: 1.2),
      ),
      child: Column(
        children: [
          TabBar(
            controller: _tabController,
            indicatorColor: _cyan,
            labelColor: _cyan,
            unselectedLabelColor: _muted,
            dividerColor: _borderColor,
            tabs: const [Tab(text: '统计详情'), Tab(text: '运行日志')],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _statsText,
                    style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 12.5, height: 1.5),
                  ),
                ),
                Container(
                  color: const Color(0xFF090D1A),
                  child: ListView.builder(
                    padding: const EdgeInsets.all(10),
                    itemCount: _logs.length,
                    itemBuilder: (_, i) => Text(
                      _logs[i],
                      style: const TextStyle(
                        color: Color(0xFF94A3B8),
                        fontFamily: 'monospace',
                        fontSize: 11,
                        height: 1.35,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _fieldLabel(String label) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(label, style: const TextStyle(color: _muted, fontSize: 12.5, fontWeight: FontWeight.w500)),
      );

  Widget _darkTextField({
    required TextEditingController controller,
    required bool enabled,
    required String hint,
  }) {
    return TextField(
      controller: controller,
      enabled: enabled,
      keyboardType: TextInputType.number,
      style: TextStyle(color: enabled ? Colors.white : _muted, fontSize: 14, fontWeight: FontWeight.w600),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: _muted),
        filled: true,
        fillColor: _inputColor,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _cyan),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0xFF1D2542)),
        ),
      ),
    );
  }

  Widget _darkDropdown<T>({
    required T value,
    required bool enabled,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: _inputColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _borderColor),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          dropdownColor: const Color(0xFF18203D),
          iconEnabledColor: _muted,
          style: TextStyle(color: enabled ? Colors.white : _muted, fontSize: 13.5, fontWeight: FontWeight.w500),
          items: items,
          onChanged: enabled ? onChanged : null,
        ),
      ),
    );
  }

  Widget _darkSwitchTile({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 13, fontWeight: FontWeight.w500)),
                Text(subtitle, style: const TextStyle(color: _muted, fontSize: 11)),
              ],
            ),
          ),
          Switch(
            value: value,
            thumbColor: WidgetStateProperty.resolveWith((states) =>
                states.contains(WidgetState.selected) ? _cyan : _muted),
            trackColor: WidgetStateProperty.resolveWith((states) =>
                states.contains(WidgetState.selected) ? const Color(0x4D22D3EE) : _inputColor),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  String _formatComma(int n) {
    final s = n.toString();
    return s.replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
}

class _BleTelemetryMetrics {
  final double? kBps;
  final double? kbps;
  final double? mbps;
  final int? elapsedMs;
  final int? bytes;
  final int? packets;

  const _BleTelemetryMetrics({
    this.kBps,
    this.kbps,
    this.mbps,
    this.elapsedMs,
    this.bytes,
    this.packets,
  });

  bool get hasSummary => elapsedMs != null || bytes != null || packets != null;

  static _BleTelemetryMetrics parse(String text) {
    final kBpsMatch = RegExp(r'([\d.]+)\s*[kK][iI]?[bB]/s').firstMatch(text);
    final kbpsMatch = RegExp(r'([\d.]+)\s*[kK]bps').firstMatch(text);
    final mbpsMatch = RegExp(r'([\d.]+)\s*M[iI]?B/s').firstMatch(text);
    final msMatch = RegExp(r'(?:耗时|时间|elapsed|duration)\s*[:：]?\s*(\d+)\s*ms', caseSensitive: false).firstMatch(text) ??
        RegExp(r'(\d+)\s*ms').firstMatch(text);
    final secMatch = RegExp(r'(?:耗时|时间|elapsed)\s*[:：]?\s*([\d.]+)\s*s\b', caseSensitive: false).firstMatch(text);
    final bytesMatch = RegExp(r'(?:Bytes|字节|数据量|total)\s*[:：]?\s*(\d+)', caseSensitive: false).firstMatch(text);
    final pktsMatch = RegExp(r'(?:Pkts|Packets|包数|帧数|块数)\s*[:：]?\s*(\d+)', caseSensitive: false).firstMatch(text);

    double? kBps = double.tryParse(kBpsMatch?.group(1) ?? '');
    double? kbps = double.tryParse(kbpsMatch?.group(1) ?? '');
    double? mbps = double.tryParse(mbpsMatch?.group(1) ?? '');

    if (kBps == null && mbps != null) kBps = mbps * 1024;
    if (kBps != null && kbps == null) kbps = kBps * 8.192;
    if (kBps != null && mbps == null) mbps = kBps / 1024;

    int? elapsedMs = int.tryParse(msMatch?.group(1) ?? '');
    if (elapsedMs == null && secMatch != null) {
      final sec = double.tryParse(secMatch.group(1) ?? '');
      if (sec != null) elapsedMs = (sec * 1000).round();
    }

    return _BleTelemetryMetrics(
      kBps: kBps,
      kbps: kbps,
      mbps: mbps,
      elapsedMs: elapsedMs,
      bytes: int.tryParse(bytesMatch?.group(1) ?? ''),
      packets: int.tryParse(pktsMatch?.group(1) ?? ''),
    );
  }
}