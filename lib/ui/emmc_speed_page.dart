import 'dart:async';
import 'dart:io';
import 'dart:ui' show FontFeature;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../controllers/emmc_speed_controller.dart';
import '../controllers/spp_native_bridge.dart';
import '../core/bst_protocol.dart';

class EmmcSpeedPage extends StatefulWidget {
  const EmmcSpeedPage({super.key});

  @override
  State<EmmcSpeedPage> createState() => _EmmcSpeedPageState();
}

class _EmmcSpeedPageState extends State<EmmcSpeedPage> with SingleTickerProviderStateMixin {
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

  late final EmmcSpeedController _controller;
  late final TabController _tabController;

  final _blockCtrl = TextEditingController(text: '32768');
  final _durCtrl = TextEditingController(text: '10');

  bool _useBle = true;
  int _direction = BstProtocol.emmcDirectionWrite;
  int _pattern = BstProtocol.patternAA;
  bool _strict = false;

  int _connState = EmmcConnState.disconnected;
  bool _connected = false;
  bool _scanning = false;
  bool _running = false;
  bool _finished = false;
  String _resultText = '等待开始测试...';
  final List<String> _logs = [];

  List<ScanResult> _bleDevices = [];
  ScanResult? _selBle;

  List<SppDeviceItem> _sppDevices = [];
  SppDeviceItem? _selSpp;

  Timer? _progressTimer;
  DateTime? _testStartAt;
  int _targetDurationMs = 10000;
  int _elapsedMs = 0;

  bool get _connecting => _controller.connState == EmmcConnState.connecting;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _controller = EmmcSpeedController(
      onLog: _appendLog,
      onConnectionStateChanged: (state) {
        if (!mounted) return;
        setState(() {
          _connState = state;
          _connected = state == EmmcConnState.ready;
          if (state != EmmcConnState.disconnected) {
            _scanning = false;
          }
          if (state == EmmcConnState.disconnected) {
            _running = false;
            _stopProgressTimer(completed: false);
          }
        });
      },
      onBleDevicesUpdated: (list) {
        if (mounted) setState(() => _bleDevices = list);
      },
      onSppDevicesUpdated: (list) {
        if (mounted) setState(() => _sppDevices = list);
      },
      onScanningChanged: (scanning) {
        if (!mounted) return;
        setState(() => _scanning = scanning);
      },
      onResultChanged: (res) {
        if (mounted) setState(() => _resultText = res);
      },
      onRunningChanged: (running) {
        if (!mounted) return;
        final wasRunning = _running;
        setState(() {
          _running = running;
          if (running) {
            _finished = false;
          } else if (wasRunning) {
            _finished = true;
          }
        });
        if (running) {
          final durSec = int.tryParse(_durCtrl.text) ?? 10;
          _startProgressTimer(durSec * 1000);
        } else if (wasRunning) {
          _stopProgressTimer(completed: false);
        }
      },
    );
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

  String _sppTag(SppDeviceItem d) {
    final t = d.deviceType == 1
        ? 'Classic'
        : (d.deviceType == 3 ? 'Dual' : (d.deviceType == 2 ? 'LE' : '未知'));
    return d.bonded ? '$t · 已配对' : t;
  }

  String _patternLabel(int pattern) {
    switch (pattern) {
      case BstProtocol.patternAA:
        return '0xAA (10101010)';
      case BstProtocol.pattern55:
        return '0x55 (01010101)';
      case BstProtocol.patternF0:
        return '0xF0 (11110000)';
      case BstProtocol.pattern0F:
        return '0x0F (00001111)';
      case BstProtocol.patternFF:
        return '0xFF (全1)';
      case BstProtocol.pattern00:
        return '0x00 (全0)';
      case BstProtocol.patternRandom:
        return 'RANDOM';
      default:
        return '0x${pattern.toRadixString(16)}';
    }
  }

  String get _connLabel {
    switch (_connState) {
      case EmmcConnState.ready:
        return 'CONNECTED';
      case EmmcConnState.connecting:
        return 'CONNECTING';
      default:
        return 'DISCONNECTED';
    }
  }

  Color get _connColor {
    switch (_connState) {
      case EmmcConnState.ready:
        return _green;
      case EmmcConnState.connecting:
        return _amber;
      default:
        return _red;
    }
  }

  String get _testStateLabel {
    if (_running) return 'TESTING';
    if (_finished) return 'FINISHED';
    if (_connected) return 'READY';
    return 'IDLE';
  }

  Color get _testStateColor {
    if (_running) return _cyan;
    if (_finished) return _purple;
    if (_connected) return _green;
    return _muted;
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _controller.dispose();
    _tabController.dispose();
    _blockCtrl.dispose();
    _durCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final parsedMs = _parseElapsedMsFromResult(_resultText);
    final displayTargetMs = (int.tryParse(_durCtrl.text) ?? 10) * 1000;
    final activeTargetMs = (_running || _finished) ? _targetDurationMs : displayTargetMs;
    final currentMs = parsedMs ?? _elapsedMs;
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
                _buildTelemetryCard(currentMs, activeTargetMs, progress),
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
    final canSwitchTransport = !(_connected || _running || _scanning || _connecting);
    final deviceName = _useBle
        ? (_selBle != null ? _bleName(_selBle!) : BstProtocol.deviceName)
        : (_selSpp?.name ?? 'SPP_DEVICE');
    final deviceMac = _useBle
        ? (_selBle?.device.remoteId.str ?? '--:--:--:--:--:--')
        : (_selSpp?.address ?? '--:--:--:--:--:--');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderColor, width: 1.2),
      ),
      child: _connected
          ? Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'eMMC (${_useBle ? "BLE" : "SPP"})  $deviceName  $deviceMac',
                        style: const TextStyle(
                          color: _cyan,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.3,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '遥控通道：${_useBle ? "BLE GATT" : "SPP RFCOMM"}  ·  块大小：${_blockCtrl.text} B',
                        style: const TextStyle(color: _muted, fontSize: 11.5),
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
                    const Icon(Icons.sd_storage_outlined, color: _cyan, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        (_useBle ? _selBle != null : _selSpp != null)
                            ? 'eMMC (${_useBle ? "BLE" : "SPP"})  $deviceName  $deviceMac'
                            : 'eMMC 蓝牙遥控测速  ·  未连接设备',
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
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D1226),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _borderColor),
                  ),
                  child: Row(
                    children: [
                      _transportTab(
                        label: 'BLE (GATT)',
                        selected: _useBle,
                        enabled: canSwitchTransport,
                        onTap: () async {
                          if (_useBle || !canSwitchTransport) return;
                          setState(() => _useBle = true);
                          await _controller.setTransportMode(true);
                        },
                      ),
                      _transportTab(
                        label: Platform.isAndroid ? 'SPP (RFCOMM)' : 'SPP (iOS不支持)',
                        selected: !_useBle,
                        enabled: Platform.isAndroid && canSwitchTransport,
                        onTap: () async {
                          if (!_useBle || !Platform.isAndroid || !canSwitchTransport) return;
                          setState(() => _useBle = false);
                          await _controller.setTransportMode(false);
                        },
                      ),
                    ],
                  ),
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
                                    if (_useBle) {
                                      _selBle = null;
                                    } else {
                                      _selSpp = null;
                                    }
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
                          onPressed: ((_useBle ? _selBle != null : _selSpp != null) && !_connecting)
                              ? () {
                                  if (_useBle && _selBle != null) {
                                    _controller.connectBle(_selBle!.device);
                                  } else if (!_useBle && _selSpp != null) {
                                    _controller.connectSpp(_selSpp!);
                                  }
                                }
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
                  height: 108,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D1226),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _borderColor),
                  ),
                  child: _useBle ? _buildBleDeviceList() : _buildSppDeviceList(),
                ),
              ],
            ),
    );
  }

  Widget _transportTab({
    required String label,
    required bool selected,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? const Color(0x2622D3EE) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: selected ? Border.all(color: const Color(0x6622D3EE)) : null,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: !enabled ? const Color(0xFF475569) : (selected ? _cyan : _muted),
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBleDeviceList() {
    if (_bleDevices.isEmpty) {
      return Center(
        child: Text(
          _scanning ? '正在搜索 BLE 设备...' : '点击「扫描设备」搜索 BLE 设备',
          style: const TextStyle(color: _muted, fontSize: 12.5),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: _bleDevices.length,
      separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFF1E2749)),
      itemBuilder: (_, i) {
        final r = _bleDevices[i];
        final selected = _selBle?.device.remoteId == r.device.remoteId;
        final rssiColor = r.rssi >= -65 ? _green : (r.rssi >= -82 ? _amber : _muted);
        return InkWell(
          onTap: () {
            setState(() => _selBle = r);
            _appendLog('已选择 BLE 设备：${_bleName(r)}');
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
                      Text(r.device.remoteId.str, style: const TextStyle(color: _muted, fontSize: 11)),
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
    );
  }

  Widget _buildSppDeviceList() {
    if (_sppDevices.isEmpty) {
      return Center(
        child: Text(
          _scanning ? '正在搜索 SPP 设备...' : '点击「扫描设备」搜索 SPP 设备',
          style: const TextStyle(color: _muted, fontSize: 12.5),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: _sppDevices.length,
      separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFF1E2749)),
      itemBuilder: (_, i) {
        final d = _sppDevices[i];
        final selected = _selSpp?.address == d.address;
        return InkWell(
          onTap: () {
            setState(() => _selSpp = d);
            _appendLog('已选择 SPP 设备：${d.displayName}');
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
                      Text(d.address, style: const TextStyle(color: _muted, fontSize: 11)),
                    ],
                  ),
                ),
                Text(
                  _sppTag(d),
                  style: TextStyle(
                    color: d.bonded ? const Color(0xFF60A5FA) : _muted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        );
      },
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
              'CH: ${_useBle ? "BLE GATT" : "SPP RFCOMM"}',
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

  Widget _buildTelemetryCard(int currentMs, int targetMs, double progress) {
    final opLabel = _direction == BstProtocol.emmcDirectionWrite ? 'WRITE eMMC' : 'READ eMMC';
    final elapsedSecText = '${(currentMs / 1000.0).toStringAsFixed(2)} s';
    final mbpsMatch = RegExp(r'([\d.]+)\s*MB/s').firstMatch(_resultText);
    final kBpsMatch = RegExp(r'([\d.]+)\s*kB/s').firstMatch(_resultText);
    final headlineText = mbpsMatch != null
        ? '${mbpsMatch.group(1)} MB/s'
        : (_running || _finished ? elapsedSecText : opLabel);
    final subRateText = kBpsMatch != null
        ? '${kBpsMatch.group(1)} kB/s  ·  Block: ${_blockCtrl.text} B'
        : 'Block: ${_blockCtrl.text} B  ·  ${_strict ? "Strict (fsync/verify)" : "Fast Throughput"}';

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
                opLabel,
                style: const TextStyle(color: _muted, fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            headlineText,
            style: const TextStyle(
              color: _cyan,
              fontSize: 34,
              fontWeight: FontWeight.w700,
              height: 1.1,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subRateText,
            style: const TextStyle(
              color: _green,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Pattern: ${_patternLabel(_pattern)}',
            style: const TextStyle(
              color: _orange,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: _running || _finished ? progress : 0,
              minHeight: 6,
              backgroundColor: const Color(0xFF1E293B),
              valueColor: AlwaysStoppedAnimation<Color>(_running ? _cyan : _purple),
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
          Text(
            _resultText.replaceAll('\n', ' · '),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _green, fontSize: 12.5, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _buildPrimaryActionButton() {
    if (_running) {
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

    return SizedBox(
      height: 50,
      child: ElevatedButton(
        onPressed: !_connected
            ? null
            : () async {
                final blockSize = int.tryParse(_blockCtrl.text);
                final durSec = int.tryParse(_durCtrl.text);
                if (blockSize == null || blockSize < 8 || blockSize > 65535) {
                  _toast('块大小必须在 8 ~ 65535 之间');
                  return;
                }
                if (durSec == null || durSec <= 0) {
                  _toast('时长必须为正整数秒');
                  return;
                }
                await _controller.startTest(
                  direction: _direction,
                  blockSize: blockSize,
                  durationMs: durSec * 1000,
                  pattern: _pattern,
                  strict: _strict,
                );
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
          _connected ? '开始 eMMC 测试' : '请先连接设备',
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
          _fieldLabel('操作方向'),
          _darkDropdown<int>(
            value: _direction,
            enabled: !_running,
            items: const [
              DropdownMenuItem(
                value: BstProtocol.emmcDirectionWrite,
                child: Text('写 eMMC (Write)'),
              ),
              DropdownMenuItem(
                value: BstProtocol.emmcDirectionRead,
                child: Text('读 eMMC (Read)'),
              ),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _direction = v);
            },
          ),
          const SizedBox(height: 12),
          _fieldLabel('数据模式'),
          _darkDropdown<int>(
            value: _pattern,
            enabled: !_running,
            items: const [
              DropdownMenuItem(value: BstProtocol.patternAA, child: Text('0xAA (10101010)')),
              DropdownMenuItem(value: BstProtocol.pattern55, child: Text('0x55 (01010101)')),
              DropdownMenuItem(value: BstProtocol.patternF0, child: Text('0xF0 (11110000)')),
              DropdownMenuItem(value: BstProtocol.pattern0F, child: Text('0x0F (00001111)')),
              DropdownMenuItem(value: BstProtocol.patternFF, child: Text('0xFF (全1)')),
              DropdownMenuItem(value: BstProtocol.pattern00, child: Text('0x00 (全0)')),
              DropdownMenuItem(value: BstProtocol.patternRandom, child: Text('RANDOM (随机)')),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _pattern = v);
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
                    _fieldLabel('块大小 (Bytes)'),
                    _darkTextField(
                      controller: _blockCtrl,
                      enabled: !_running,
                      hint: '32768',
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
                      enabled: !_running,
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
            children: ['4096', '16384', '32768', '65535'].map((preset) {
              final active = _blockCtrl.text == preset;
              return InkWell(
                onTap: _running ? null : () => setState(() => _blockCtrl.text = preset),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: active ? const Color(0x2622D3EE) : _inputColor,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: active ? _cyan : _borderColor),
                  ),
                  child: Text(
                    preset,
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
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('严格模式', style: TextStyle(color: Color(0xFFE2E8F0), fontSize: 13, fontWeight: FontWeight.w500)),
                    Text('写每块 fsync / 读逐块校验模板', style: TextStyle(color: _muted, fontSize: 11)),
                  ],
                ),
              ),
              Switch(
                value: _strict,
                thumbColor: WidgetStateProperty.resolveWith((states) =>
                    states.contains(WidgetState.selected) ? _cyan : _muted),
                trackColor: WidgetStateProperty.resolveWith((states) =>
                    states.contains(WidgetState.selected) ? const Color(0x4D22D3EE) : _inputColor),
                onChanged: _running ? null : (v) => setState(() => _strict = v),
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
            tabs: const [Tab(text: '结果详情'), Tab(text: '运行日志')],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _resultText,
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
      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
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

  int? _parseElapsedMsFromResult(String text) {
    final secMatch = RegExp(r'(?:已耗时|耗时)\s*[:：]?\s*([\d.]+)\s*s\b').firstMatch(text);
    if (secMatch != null) {
      final sec = double.tryParse(secMatch.group(1) ?? '');
      if (sec != null) return (sec * 1000).round();
    }
    return null;
  }

  String _formatComma(int n) {
    final s = n.toString();
    return s.replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
}