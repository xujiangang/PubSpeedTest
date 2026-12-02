import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../controllers/spp_native_bridge.dart';
import '../controllers/spp_speed_controller.dart';
import '../core/bst_protocol.dart';
import 'widgets/common_cards.dart';

class SppSpeedPage extends StatefulWidget {
  const SppSpeedPage({super.key});

  @override
  State<SppSpeedPage> createState() => _SppSpeedPageState();
}

class _SppSpeedPageState extends State<SppSpeedPage> with SingleTickerProviderStateMixin {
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

  late final SppSpeedController _controller;
  late final TabController _tabController;

  final _pktCtrl = TextEditingController(text: '${BstProtocol.sppDataMaxSize}');
  final _durCtrl = TextEditingController(text: '15');

  List<SppDeviceItem> _devices = [];
  SppDeviceItem? _selected;

  int _connState = SppConnState.disconnected;
  bool _connectedUi = false;
  bool _scanning = false;
  bool _testRunning = false;
  bool _testFinished = false;

  int _direction = BstProtocol.directionDownStream;
  bool _ackEnable = false;
  String _statsText = '等待测试...';
  final List<String> _logs = [];

  Timer? _progressTimer;
  DateTime? _testStartAt;
  int _targetDurationMs = 15000;
  int _elapsedMs = 0;

  bool get _connecting => _controller.connState == SppConnState.connecting;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _controller = SppSpeedController(
      onLog: _appendLog,
      onConnectionStateChanged: (state) {
        if (!mounted) return;
        setState(() {
          _connState = state;
          _connectedUi = state == SppConnState.connected;
          if (state != SppConnState.disconnected) {
            _scanning = false;
          }
          if (state == SppConnState.disconnected) {
            _testRunning = false;
            _stopProgressTimer(completed: false);
          }
        });
      },
      onDevicesUpdated: (list) {
        if (mounted) setState(() => _devices = list);
      },
      onScanFinished: () {
        if (!mounted) return;
        setState(() => _scanning = false);
        _appendLog('经典蓝牙扫描结束，共 ${_devices.length} 台设备');
      },
      onStatsUpdated: (stats) {
        if (!mounted) return;
        setState(() {
          _statsText = formatStatsText(
            stats: stats,
            direction: _direction,
            extra: '通道：SPP RFCOMM（UUID=${BstProtocol.sppUuid}, ack=$_ackEnable, 包=${_pktCtrl.text}B）',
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
            extra: '通道：SPP RFCOMM（UUID=${BstProtocol.sppUuid}, ack=$_ackEnable, 包=${_pktCtrl.text}B）',
          );
        });
        _toast('SPP 测试结束（$reason）');
      },
    );
    _appendLog('SPP 测速就绪：UUID=${BstProtocol.sppUuid} (SCN=1)');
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

  String _sppTag(SppDeviceItem d) {
    final t = d.deviceType == 1
        ? 'Classic'
        : (d.deviceType == 3 ? 'Dual' : (d.deviceType == 2 ? 'LE' : '未知'));
    return d.bonded ? '$t · 已配对' : t;
  }

  String get _connLabel {
    switch (_connState) {
      case SppConnState.connected:
        return 'CONNECTED';
      case SppConnState.connecting:
        return 'CONNECTING';
      default:
        return 'DISCONNECTED';
    }
  }

  Color get _connColor {
    switch (_connState) {
      case SppConnState.connected:
        return _green;
      case SppConnState.connecting:
        return _amber;
      default:
        return _red;
    }
  }

  String get _testStateLabel {
    if (_testRunning) return 'TESTING';
    if (_testFinished) return 'FINISHED';
    if (_controller.isConnected) return 'READY';
    return 'IDLE';
  }

  Color get _testStateColor {
    if (_testRunning) return _cyan;
    if (_testFinished) return _purple;
    if (_controller.isConnected) return _green;
    return _muted;
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _controller.dispose();
    _tabController.dispose();
    _pktCtrl.dispose();
    _durCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final metrics = _SppTelemetryMetrics.parse(_statsText);
    final displayTargetMs = (int.tryParse(_durCtrl.text) ?? 15) * 1000;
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
                if (!_controller.isSupported) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0x26EF4444),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0x66EF4444)),
                    ),
                    child: const Text(
                      '提示：iOS 系统不支持未通过 Apple MFi 认证的经典蓝牙 SPP 通道。请使用 BLE GATT 测速，或在设备端改用 BLE L2CAP CoC。',
                      style: TextStyle(color: Color(0xFFFCA5A5), fontSize: 12.5, height: 1.4),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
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
    final selectedName = _selected?.name ?? 'SPP_DEVICE';
    final selectedMac = _selected?.address ?? '--:--:--:--:--:--';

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
                        'RFCOMM  $selectedName  $selectedMac',
                        style: const TextStyle(
                          color: _cyan,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.3,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'UUID: ${BstProtocol.sppUuid}',
                        style: const TextStyle(color: _muted, fontSize: 11),
                        overflow: TextOverflow.ellipsis,
                      ),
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
                    const Icon(Icons.settings_bluetooth, color: _cyan, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _selected != null
                            ? 'RFCOMM  $selectedName  $selectedMac'
                            : 'SPP (RFCOMM)  ·  未连接设备',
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
                          onPressed: (_controller.isSupported && !_scanning && !_connecting)
                              ? () async {
                                  setState(() {
                                    _selected = null;
                                    _scanning = true;
                                  });
                                  final ok = await _controller.startScan();
                                  if (!ok && mounted) {
                                    setState(() => _scanning = false);
                                  }
                                }
                              : null,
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
                          onPressed: (_controller.isSupported && _selected != null && !_connecting)
                              ? () => _controller.connect(_selected!)
                              : null,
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
                  child: _devices.isEmpty
                      ? Center(
                          child: Text(
                            _scanning ? '正在搜索 Classic / Dual 设备...' : '点击「扫描设备」搜索经典蓝牙',
                            style: const TextStyle(color: _muted, fontSize: 12.5),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          itemCount: _devices.length,
                          separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFF1E2749)),
                          itemBuilder: (_, i) {
                            final d = _devices[i];
                            final selected = _selected?.address == d.address;
                            return InkWell(
                              onTap: () {
                                setState(() => _selected = d);
                                _appendLog('已选择设备：${d.displayName}');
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
                                            d.name,
                                            style: TextStyle(
                                              color: selected ? _cyan : Colors.white,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          Text(
                                            d.address,
                                            style: const TextStyle(color: _muted, fontSize: 11),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: d.bonded ? const Color(0x262563EB) : const Color(0x1F94A3B8),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        _sppTag(d),
                                        style: TextStyle(
                                          color: d.bonded ? const Color(0xFF60A5FA) : _muted,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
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
            child: const Text(
              'RFCOMM  SCN: 1',
              style: TextStyle(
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

  Widget _buildTelemetryCard(_SppTelemetryMetrics m, int currentMs, int targetMs, double progress) {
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

    final enabled = _controller.isConnected;
    return SizedBox(
      height: 50,
      child: ElevatedButton(
        onPressed: !enabled
            ? null
            : () async {
                final pkt = int.tryParse(_pktCtrl.text);
                final durSec = int.tryParse(_durCtrl.text);
                if (pkt == null || pkt < 9) {
                  _toast('包大小必须 >= 9');
                  return;
                }
                if (pkt > BstProtocol.logicalPacketSizeMax) {
                  _toast('包大小超限');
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
                      hint: '${BstProtocol.sppDataMaxSize}',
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
                      hint: '15',
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('每包 ACK 确认', style: TextStyle(color: Color(0xFFE2E8F0), fontSize: 13, fontWeight: FontWeight.w500)),
                    Text('测纯吞吐量建议关闭', style: TextStyle(color: _muted, fontSize: 11)),
                  ],
                ),
              ),
              Switch(
                value: _ackEnable,
                thumbColor: WidgetStateProperty.resolveWith((states) =>
                    states.contains(WidgetState.selected) ? _cyan : _muted),
                trackColor: WidgetStateProperty.resolveWith((states) =>
                    states.contains(WidgetState.selected) ? const Color(0x4D22D3EE) : _inputColor),
                onChanged: _testRunning ? null : (v) => setState(() => _ackEnable = v),
              ),
            ],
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

  String _formatComma(int n) {
    final s = n.toString();
    return s.replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
}

class _SppTelemetryMetrics {
  final double? kBps;
  final double? kbps;
  final double? mbps;
  final int? elapsedMs;
  final int? bytes;
  final int? packets;

  const _SppTelemetryMetrics({
    this.kBps,
    this.kbps,
    this.mbps,
    this.elapsedMs,
    this.bytes,
    this.packets,
  });

  bool get hasSummary => elapsedMs != null || bytes != null || packets != null;

  static _SppTelemetryMetrics parse(String text) {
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

    return _SppTelemetryMetrics(
      kBps: kBps,
      kbps: kbps,
      mbps: mbps,
      elapsedMs: elapsedMs,
      bytes: int.tryParse(bytesMatch?.group(1) ?? ''),
      packets: int.tryParse(pktsMatch?.group(1) ?? ''),
    );
  }
}