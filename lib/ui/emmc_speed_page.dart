import 'package:material_ui/material_ui.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import '../controllers/emmc_speed_controller.dart';
import '../controllers/spp_native_bridge.dart';
import '../core/bst_protocol.dart';
import '../theme/status_colors.dart';
import 'widgets/common_cards.dart';

class EmmcSpeedPage extends StatefulWidget {
  const EmmcSpeedPage({super.key});

  @override
  State<EmmcSpeedPage> createState() => _EmmcSpeedPageState();
}

class _EmmcSpeedPageState extends State<EmmcSpeedPage> {
  late final EmmcSpeedController _controller;

  final _blockCtrl = TextEditingController(text: '32768');
  final _durCtrl = TextEditingController(text: '10');

  bool _useBle = true;
  int _direction = BstProtocol.directionDownStream;
  int _pattern = BstProtocol.patternAA;
  bool _strict = false;

  String _statusText = '未连接';
  Color _statusColor = StatusColors.disconnected;
  bool _connected = false;
  bool _scanning = false;
  bool _running = false;
  String _resultText = '等待开始测试...';
  final List<String> _logs = [];

  List<ScanResult> _bleDevices = [];
  ScanResult? _selBle;

  List<SppDeviceItem> _sppDevices = [];
  SppDeviceItem? _selSpp;

  @override
  void initState() {
    super.initState();
    _controller = EmmcSpeedController(
      onLog: _appendLog,
      onConnectionStateChanged: (state) {
        if (!mounted) return;
        setState(() {
          _connected = state == EmmcConnState.ready;
          switch (state) {
            case EmmcConnState.disconnected:
              _statusText = '未连接';
              _statusColor = StatusColors.disconnected;
              _running = false;
              break;
            case EmmcConnState.connecting:
              _statusText = '连接中...';
              _statusColor = StatusColors.connecting;
              break;
            case EmmcConnState.ready:
              _statusText = '${_useBle ? "BLE" : "SPP"} 就绪，可开始 eMMC 测试';
              _statusColor = StatusColors.ready;
              break;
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
        setState(() {
          _scanning = scanning;
          if (!scanning && !_connected && _controller.connState == EmmcConnState.disconnected) {
            _statusText = '扫描已停止';
            _statusColor = StatusColors.disconnected;
          }
        });
      },
      onResultChanged: (res) {
        if (mounted) setState(() => _resultText = res);
      },
      onRunningChanged: (running) {
        if (mounted) setState(() => _running = running);
      },
    );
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
    _blockCtrl.dispose();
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
            title: 'eMMC 蓝牙遥控测速',
            statusText: _statusText,
            statusColor: _statusColor,
          ),
          SectionCard(
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: RadioListTile<bool>(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        title: const Text('BLE (GATT)', style: TextStyle(fontSize: 13)),
                        value: true,
                        groupValue: _useBle,
                        onChanged: (_connected || _running || _scanning)
                            ? null
                            : (v) async {
                                setState(() => _useBle = v!);
                                await _controller.setTransportMode(v!);
                              },
                      ),
                    ),
                    Expanded(
                      child: RadioListTile<bool>(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        title: const Text('SPP (RFCOMM)', style: TextStyle(fontSize: 13)),
                        value: false,
                        groupValue: _useBle,
                        onChanged: (_connected || _running || _scanning)
                            ? null
                            : (v) async {
                                setState(() => _useBle = v!);
                                await _controller.setTransportMode(v!);
                              },
                      ),
                    ),
                  ],
                ),
                const Divider(height: 8),
                if (_connected)
                  SizedBox(
                    width: double.infinity,
                    height: 42,
                    child: ElevatedButton(
                      onPressed: () => _controller.disconnect(),
                      child: const Text('断开蓝牙连接'),
                    ),
                  )
                else ...[
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 42,
                          child: ElevatedButton(
                            onPressed: _scanning
                                ? null
                                : () async {
                                    setState(() {
                                      if (_useBle) {
                                        _selBle = null;
                                      } else {
                                        _selSpp = null;
                                      }
                                      _statusText = '${_useBle ? "BLE" : "SPP"} 扫描中...';
                                      _statusColor = StatusColors.connecting;
                                    });
                                    final ok = await _controller.startScan();
                                    if (!ok && mounted) {
                                      setState(() {
                                        _statusText = '扫描启动失败';
                                        _statusColor = StatusColors.disconnected;
                                      });
                                    }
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
                            onPressed: (_useBle ? _selBle != null : _selSpp != null)
                                ? () {
                                    if (_useBle && _selBle != null) {
                                      _controller.connectBle(_selBle!.device);
                                    } else if (!_useBle && _selSpp != null) {
                                      _controller.connectSpp(_selSpp!);
                                    }
                                  }
                                : null,
                            child: const Text('连接'),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 96,
                    width: double.infinity,
                    child: Material(
                      color: const Color(0xFFF5F7FA),
                      borderRadius: BorderRadius.circular(8),
                      clipBehavior: Clip.antiAlias,
                      child: _useBle
                          ? (_bleDevices.isEmpty
                              ? const Center(child: Text('点击扫描 BLE 设备', style: TextStyle(color: Colors.grey)))
                              : ListView.separated(
                                  itemCount: _bleDevices.length,
                                  separatorBuilder: (_, __) => const Divider(height: 1),
                                  itemBuilder: (_, i) {
                                    final r = _bleDevices[i];
                                    final adv = r.advertisementData.advName;
                                    final name = adv.isNotEmpty
                                        ? adv
                                        : (r.device.platformName.isNotEmpty ? r.device.platformName : '未知');
                                    return ListTile(
                                      dense: true,
                                      selected: _selBle?.device.remoteId == r.device.remoteId,
                                      selectedTileColor: const Color(0xFFE0ECFF),
                                      title: Text('$name（${r.device.remoteId.str}）', style: const TextStyle(fontSize: 13)),
                                      trailing: Text('${r.rssi} dBm', style: const TextStyle(fontSize: 12)),
                                      onTap: () => setState(() => _selBle = r),
                                    );
                                  },
                                ))
                          : (_sppDevices.isEmpty
                              ? const Center(child: Text('点击扫描 SPP 设备', style: TextStyle(color: Colors.grey)))
                              : ListView.separated(
                                  itemCount: _sppDevices.length,
                                  separatorBuilder: (_, __) => const Divider(height: 1),
                                  itemBuilder: (_, i) {
                                    final d = _sppDevices[i];
                                    return ListTile(
                                      dense: true,
                                      selected: _selSpp?.address == d.address,
                                      selectedTileColor: const Color(0xFFE0ECFF),
                                      title: Text(d.displayName, style: const TextStyle(fontSize: 13)),
                                      onTap: () => setState(() => _selSpp = d),
                                    );
                                  },
                                )),
                    ),
                  ),
                ],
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
                        title: const Text('写 eMMC (Write)', style: TextStyle(fontSize: 13)),
                        value: BstProtocol.directionDownStream,
                        groupValue: _direction,
                        onChanged: _running ? null : (v) => setState(() => _direction = v!),
                      ),
                    ),
                    Expanded(
                      child: RadioListTile<int>(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        title: const Text('读 eMMC (Read)', style: TextStyle(fontSize: 13)),
                        value: BstProtocol.directionUpStream,
                        groupValue: _direction,
                        onChanged: _running ? null : (v) => setState(() => _direction = v!),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const Text('块大小(B)：', style: TextStyle(fontSize: 13)),
                    Expanded(
                      child: TextField(
                        controller: _blockCtrl,
                        enabled: !_running,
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
                        enabled: !_running,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        decoration: const InputDecoration(isDense: true),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const Text('数据模板：', style: TextStyle(fontSize: 13)),
                    Expanded(
                      child: DropdownButton<int>(
                        isExpanded: true,
                        isDense: true,
                        value: _pattern,
                        items: const [
                          DropdownMenuItem(value: BstProtocol.patternAA, child: Text('0xAA (10101010)', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: BstProtocol.pattern55, child: Text('0x55 (01010101)', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: BstProtocol.patternF0, child: Text('0xF0 (11110000)', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: BstProtocol.pattern0F, child: Text('0x0F (00001111)', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: BstProtocol.patternFF, child: Text('0xFF (全1)', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: BstProtocol.pattern00, child: Text('0x00 (全0)', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: BstProtocol.patternRandom, child: Text('随机 (Random)', style: TextStyle(fontSize: 13))),
                        ],
                        onChanged: _running ? null : (v) => setState(() => _pattern = v ?? BstProtocol.patternAA),
                      ),
                    ),
                  ],
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('严格模式（写每块 fsync / 读逐块校验模板）', style: TextStyle(fontSize: 12)),
                  value: _strict,
                  onChanged: _running ? null : (v) => setState(() => _strict = v ?? false),
                ),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: ElevatedButton(
                          onPressed: (!_connected || _running)
                              ? null
                              : () {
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
                                  _controller.startTest(
                                    direction: _direction,
                                    blockSize: blockSize,
                                    durationMs: durSec * 1000,
                                    pattern: _pattern,
                                    strict: _strict,
                                  );
                                },
                          child: const Text('开始 eMMC 测试'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: ElevatedButton(
                          onPressed: _running ? () => _controller.stopTest() : null,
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: const BoxDecoration(
                      color: Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                    ),
                    child: Text(_resultText, style: const TextStyle(fontSize: 12.5, height: 1.4)),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.all(10),
                      itemCount: _logs.length,
                      itemBuilder: (_, i) => Text(
                        _logs[i],
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
                      ),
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