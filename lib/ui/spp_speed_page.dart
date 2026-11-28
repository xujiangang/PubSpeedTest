import 'package:material_ui/material_ui.dart';
import '../controllers/spp_native_bridge.dart';
import '../controllers/spp_speed_controller.dart';
import '../core/bst_protocol.dart';
import '../theme/status_colors.dart';
import 'widgets/common_cards.dart';

class SppSpeedPage extends StatefulWidget {
  const SppSpeedPage({super.key});

  @override
  State<SppSpeedPage> createState() => _SppSpeedPageState();
}

class _SppSpeedPageState extends State<SppSpeedPage> with SingleTickerProviderStateMixin {
  late final SppSpeedController _controller;
  late final TabController _tabController;

  final _pktCtrl = TextEditingController(text: '${BstProtocol.sppDataMaxSize}');
  final _durCtrl = TextEditingController(text: '15');

  List<SppDeviceItem> _devices = [];
  SppDeviceItem? _selected;

  String _statusText = '未连接';
  Color _statusColor = StatusColors.disconnected;
  bool _connectedUi = false;
  bool _testRunning = false;

  int _direction = BstProtocol.directionDownStream;
  bool _ackEnable = false;
  String _statsText = '等待测试...';
  final List<String> _logs = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _controller = SppSpeedController(
      onLog: _appendLog,
      onConnectionStateChanged: (state) {
        if (!mounted) return;
        setState(() {
          _connectedUi = state == SppConnState.connected;
          switch (state) {
            case SppConnState.disconnected:
              _statusText = '未连接';
              _statusColor = StatusColors.disconnected;
              _testRunning = false;
              break;
            case SppConnState.connecting:
              _statusText = '连接中...';
              _statusColor = StatusColors.connecting;
              break;
            case SppConnState.connected:
              _statusText = '通道就绪，可开始测试';
              _statusColor = StatusColors.ready;
              break;
          }
        });
      },
      onDevicesUpdated: (list) {
        if (mounted) setState(() => _devices = list);
      },
      onScanFinished: () {
        if (!mounted) return;
        if (!_controller.isConnected) {
          setState(() {
            _statusText = '扫描已停止';
            _statusColor = StatusColors.disconnected;
          });
        }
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
        if (!mounted) return;
        setState(() => _testRunning = false);
        _toast('SPP 测试结束（$reason）');
      },
    );
    _appendLog('SPP 测速就绪：UUID=${BstProtocol.sppUuid} (SCN=1)');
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
            title: '速度测试 - SPP (RFCOMM)',
            statusText: _statusText,
            statusColor: _statusColor,
          ),
          if (!_controller.isSupported)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: SectionCard(
                child: Text(
                  '提示：iOS 系统不支持未通过 Apple MFi 认证的经典蓝牙 SPP 通道。请使用 BLE GATT 测速，或在设备端改用 BLE L2CAP CoC。',
                  style: TextStyle(color: StatusColors.disconnected, fontSize: 13),
                ),
              ),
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
                                onPressed: _controller.isSupported
                                    ? () async {
                                        setState(() {
                                          _selected = null;
                                          _statusText = '扫描中（Classic / Dual）...';
                                          _statusColor = StatusColors.connecting;
                                        });
                                        final ok = await _controller.startScan();
                                        if (!ok && mounted) {
                                          setState(() {
                                            _statusText = '扫描启动失败';
                                            _statusColor = StatusColors.disconnected;
                                          });
                                        }
                                      }
                                    : null,
                                child: const Text('扫描设备'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: SizedBox(
                              height: 42,
                              child: ElevatedButton(
                                onPressed: (_controller.isSupported && _selected != null)
                                    ? () => _controller.connect(_selected!)
                                    : null,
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
                          child: _devices.isEmpty
                              ? const Center(child: Text('点击扫描 Classic / Dual 设备', style: TextStyle(color: Colors.grey)))
                              : ListView.separated(
                                  itemCount: _devices.length,
                                  separatorBuilder: (_, __) => const Divider(height: 1),
                                  itemBuilder: (_, i) {
                                    final d = _devices[i];
                                    return ListTile(
                                      dense: true,
                                      selected: _selected?.address == d.address,
                                      selectedTileColor: const Color(0xFFE0ECFF),
                                      title: Text(d.displayName, style: const TextStyle(fontSize: 13)),
                                      onTap: () {
                                        setState(() => _selected = d);
                                        _appendLog('已选择设备：${d.displayName}');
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
              children: [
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
                          onPressed: _testRunning || !_controller.isConnected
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