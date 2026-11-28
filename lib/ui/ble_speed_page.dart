import 'dart:io';
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../controllers/ble_speed_controller.dart';
import '../core/bst_protocol.dart';
import '../theme/status_colors.dart';
import 'widgets/common_cards.dart';

class BleSpeedPage extends StatefulWidget {
  const BleSpeedPage({super.key});

  @override
  State<BleSpeedPage> createState() => _BleSpeedPageState();
}

class _BleSpeedPageState extends State<BleSpeedPage> with SingleTickerProviderStateMixin {
  late final BleSpeedController _controller;
  late final TabController _tabController;

  final _mtuCtrl = TextEditingController(text: '517');
  final _pktCtrl = TextEditingController(text: '${BstProtocol.bleDataMaxSize}');
  final _durCtrl = TextEditingController(text: '15');

  List<ScanResult> _scanResults = [];
  ScanResult? _selected;

  String _statusText = '未连接';
  Color _statusColor = StatusColors.disconnected;
  bool _connectedUi = false;
  bool _testRunning = false;
  bool _scanning = false;

  int _suggestedPacketSize = BstProtocol.bleDataMaxSize;
  ConnectionPriority _priority = ConnectionPriority.high;
  bool _use2mPhy = false;
  int _direction = BstProtocol.directionDownStream;
  bool _ackEnable = false;

  String _statsText = '等待测试...';
  final List<String> _logs = [];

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
          if (_controller.isReady) {
            _statusText = _readyStatusText();
          }
        });
        _appendLog('建议单帧包大小 min(MTU-3, 512)：$suggested（测极限吞吐推荐 495B）');
      },
      onScanResults: (results) {
        if (mounted) setState(() => _scanResults = results);
      },
      onScanningChanged: (scanning) {
        if (!mounted) return;
        setState(() {
          _scanning = scanning;
          if (!scanning && !_connectedUi && _controller.connState == BleConnState.disconnected) {
            _statusText = '扫描已停止';
            _statusColor = StatusColors.disconnected;
          }
        });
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
        if (!mounted) return;
        setState(() => _testRunning = false);
        _toast('测试结束（$reason），详见统计与日志');
      },
    );
    _appendLog('BLE 速度测试：扫描广播名 "${BstProtocol.deviceName}" 的设备并连接');
    _appendLog('服务 ${BstProtocol.serviceUuid}');
  }

  String _readyStatusText() =>
      '通道就绪（MTU=${_controller.mtu}, ${BleSpeedController.priorityName(_priority)}, '
      '2M请求=${_use2mPhy ? "开" : "关"}），可开始测试';

  void _onConnState(int state) {
    if (!mounted) return;
    setState(() {
      _connectedUi = state == BleConnState.connected || state == BleConnState.ready;
      switch (state) {
        case BleConnState.disconnected:
          _statusText = '未连接';
          _statusColor = StatusColors.disconnected;
          _testRunning = false;
          break;
        case BleConnState.connecting:
          _statusText = '连接中...';
          _statusColor = StatusColors.connecting;
          break;
        case BleConnState.connected:
          _statusText = '已连接，协商 MTU / 发现服务中...';
          _statusColor = StatusColors.connecting;
          break;
        case BleConnState.ready:
          _statusText = _readyStatusText();
          _statusColor = StatusColors.ready;
          break;
      }
    });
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

  @override
  void dispose() {
    _controller.dispose();
    _tabController.dispose();
    _mtuCtrl.dispose();
    _pktCtrl.dispose();
    _durCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusHeader(
            title: '速度测试 - BLE (GATT)',
            statusText: _statusText,
            statusColor: _statusColor,
          ),
          SectionCard(
            child: _connectedUi
                ? SizedBox(
                    width: double.infinity,
                    height: 42,
                    child: ElevatedButton(
                      onPressed: () => _controller.disconnect(),
                      child: const Text('断开连接'),
                    ),
                  )
                : Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 42,
                              child: ElevatedButton(
                                onPressed: _scanning
                                    ? null
                                    : () {
                                        setState(() {
                                          _scanResults = [];
                                          _selected = null;
                                          _statusText = '扫描中（${BstProtocol.deviceName}）...';
                                          _statusColor = StatusColors.connecting;
                                        });
                                        _controller.startScan();
                                      },
                                child: Text(_scanning ? '扫描中...' : '扫描设备'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: SizedBox(
                              height: 42,
                              child: ElevatedButton(
                                onPressed: _selected == null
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
                                child: const Text('连接'),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 100,
                        width: double.infinity,
                        child: Material(
                          color: const Color(0xFFF5F7FA),
                          borderRadius: BorderRadius.circular(8),
                          clipBehavior: Clip.antiAlias,
                          child: _scanResults.isEmpty
                              ? const Center(child: Text('点击扫描设备', style: TextStyle(color: Colors.grey)))
                              : ListView.separated(
                                  itemCount: _scanResults.length,
                                  separatorBuilder: (_, __) => const Divider(height: 1),
                                  itemBuilder: (_, i) {
                                    final r = _scanResults[i];
                                    final adv = r.advertisementData.advName;
                                    final name = adv.isNotEmpty
                                        ? adv
                                        : (r.device.platformName.isNotEmpty ? r.device.platformName : '未知');
                                    final isSel = _selected?.device.remoteId == r.device.remoteId;
                                    return ListTile(
                                      dense: true,
                                      selected: isSel,
                                      selectedTileColor: const Color(0xFFE0ECFF),
                                      title: Text('$name（${r.device.remoteId.str}）', style: const TextStyle(fontSize: 13)),
                                      trailing: Text('${r.rssi} dBm', style: const TextStyle(fontSize: 12)),
                                      onTap: () {
                                        setState(() => _selected = r);
                                        _appendLog('已选择设备：$name（${r.device.remoteId.str}）');
                                      },
                                    );
                                  },
                                ),
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 8),
          SectionCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (Platform.isAndroid) ...[
                  Row(
                    children: [
                      const Text('MTU：', style: TextStyle(fontSize: 13)),
                      SizedBox(
                        width: 60,
                        child: TextField(
                          controller: _mtuCtrl,
                          enabled: !_connectedUi,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          decoration: const InputDecoration(isDense: true),
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Text('优先级：', style: TextStyle(fontSize: 13)),
                      Expanded(
                        child: DropdownButton<ConnectionPriority>(
                          isExpanded: true,
                          isDense: true,
                          value: _priority,
                          items: const [
                            DropdownMenuItem(value: ConnectionPriority.high, child: Text('HIGH (~11-15ms)', style: TextStyle(fontSize: 13))),
                            DropdownMenuItem(value: ConnectionPriority.balanced, child: Text('BALANCED (~30-50ms)', style: TextStyle(fontSize: 13))),
                            DropdownMenuItem(value: ConnectionPriority.lowPower, child: Text('LOW_POWER (~100ms)', style: TextStyle(fontSize: 13))),
                          ],
                          onChanged: (v) {
                            if (v == null) return;
                            setState(() {
                              _priority = v;
                              if (_controller.isReady) _statusText = _readyStatusText();
                            });
                            if (_controller.isConnected) {
                              _controller.updateConnectionPriority(v);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('启用 BLE 2M PHY（Android 8.0+，需设备支持）', style: TextStyle(fontSize: 13)),
                    value: _use2mPhy,
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() {
                        _use2mPhy = v;
                        if (_controller.isReady) _statusText = _readyStatusText();
                      });
                      if (_controller.isConnected) {
                        _controller.updatePreferredPhy(v);
                      }
                    },
                  ),
                ] else
                  const Padding(
                    padding: EdgeInsets.only(bottom: 4),
                    child: Text(
                      'iOS 端 MTU / 连接间隔 / 2M PHY 由系统与设备端自动协商',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: RadioListTile<int>(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        title: const Text('下行(手机→设备)', style: TextStyle(fontSize: 12.5)),
                        value: BstProtocol.directionDownStream,
                        groupValue: _direction,
                        onChanged: _testRunning ? null : (v) => setState(() => _direction = v!),
                      ),
                    ),
                    Expanded(
                      child: RadioListTile<int>(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        title: const Text('上行(设备→手机)', style: TextStyle(fontSize: 12.5)),
                        value: BstProtocol.directionUpStream,
                        groupValue: _direction,
                        onChanged: _testRunning ? null : (v) => setState(() => _direction = v!),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const Text('包大小(B)：', style: TextStyle(fontSize: 13)),
                    Expanded(
                      child: TextField(
                        controller: _pktCtrl,
                        enabled: !_testRunning,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        decoration: const InputDecoration(isDense: true),
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Text('时长(s)：', style: TextStyle(fontSize: 13)),
                    SizedBox(
                      width: 54,
                      child: TextField(
                        controller: _durCtrl,
                        enabled: !_testRunning,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        decoration: const InputDecoration(isDense: true),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  children: ['244', '495', '512'].map((preset) {
                    return ActionChip(
                      label: Text('${preset}B', style: const TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                      onPressed: _testRunning ? null : () => setState(() => _pktCtrl.text = preset),
                    );
                  }).toList(),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('开启每包 ACK 确认（测纯吞吐建议关闭）', style: TextStyle(fontSize: 12.5)),
                  value: _ackEnable,
                  onChanged: _testRunning ? null : (v) => setState(() => _ackEnable = v ?? false),
                ),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: ElevatedButton(
                          onPressed: _testRunning || !_controller.isReady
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
                                  setState(() => _testRunning = true);
                                  final ok = await _controller.startTest(
                                    direction: _direction,
                                    packetSize: pkt,
                                    durationMs: durSec * 1000,
                                    ackEnable: _ackEnable,
                                  );
                                  if (!ok && mounted) setState(() => _testRunning = false);
                                },
                          child: const Text('开始测试'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: ElevatedButton(
                          onPressed: _testRunning ? () => _controller.stopTest() : null,
                          child: const Text('停止测试'),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: SectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  TabBar(
                    controller: _tabController,
                    tabs: const [Tab(text: '统计信息'), Tab(text: '日志')],
                  ),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        SingleChildScrollView(
                          padding: const EdgeInsets.all(12),
                          child: Text(_statsText, style: const TextStyle(fontSize: 13, height: 1.45)),
                        ),
                        ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: _logs.length,
                          itemBuilder: (_, i) => Text(
                            _logs[i],
                            style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}