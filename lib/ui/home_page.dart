import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import '../theme/status_colors.dart';
import 'ble_speed_page.dart';
import 'emmc_speed_page.dart';
import 'spp_speed_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _index = 0;

  final List<Widget> _pages = const [
    BleSpeedPage(),
    SppSpeedPage(),
    EmmcSpeedPage(),
  ];

  @override
  void initState() {
    super.initState();
    _requestPermissions();
  }

  Future<void> _requestPermissions() async {
    if (!Platform.isAndroid) return;
    final statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();

    final scanOk = statuses[Permission.bluetoothScan]?.isGranted ?? true;
    final connOk = statuses[Permission.bluetoothConnect]?.isGranted ?? true;
    if ((!scanOk || !connOk) && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('蓝牙权限未授权，请到系统设置中开启“附近的设备”和定位权限')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: StatusColors.pageBg,
      body: SafeArea(
        child: IndexedStack(
          index: _index,
          children: _pages,
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) {
          FocusManager.instance.primaryFocus?.unfocus();
          setState(() => _index = i);
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.bluetooth), label: 'BLE 测速'),
          NavigationDestination(icon: Icon(Icons.bluetooth_audio), label: 'SPP 测速'),
          NavigationDestination(icon: Icon(Icons.sd_storage), label: 'eMMC 遥控'),
        ],
      ),
    );
  }
}