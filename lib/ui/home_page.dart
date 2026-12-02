import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'ble_speed_page.dart';
import 'emmc_speed_page.dart';
import 'spp_speed_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _bgColor = Color(0xFF0A0E1E);
  static const _navBgColor = Color(0xFF0E1328);
  static const _borderColor = Color(0xFF263159);
  static const _cyan = Color(0xFF22D3EE);
  static const _muted = Color(0xFF94A3B8);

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
    final baseTheme = Theme.of(context);
    return Theme(
      data: baseTheme.copyWith(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: _bgColor,
        colorScheme: baseTheme.colorScheme.copyWith(
          brightness: Brightness.dark,
          primary: _cyan,
          surface: _navBgColor,
        ),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: const Color(0xFF18203D),
          contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: _borderColor),
          ),
          behavior: SnackBarBehavior.floating,
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: _navBgColor,
          indicatorColor: const Color(0x2622D3EE),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          height: 66,
          iconTheme: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return IconThemeData(
              color: selected ? _cyan : _muted,
              size: 22,
            );
          }),
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return TextStyle(
              color: selected ? _cyan : _muted,
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            );
          }),
        ),
      ),
      child: Scaffold(
        backgroundColor: _bgColor,
        body: SafeArea(
          child: IndexedStack(
            index: _index,
            children: _pages,
          ),
        ),
        bottomNavigationBar: Container(
          decoration: const BoxDecoration(
            color: _navBgColor,
            border: Border(top: BorderSide(color: _borderColor, width: 1)),
          ),
          child: NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (i) {
              FocusManager.instance.primaryFocus?.unfocus();
              setState(() => _index = i);
            },
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.bluetooth),
                selectedIcon: Icon(Icons.bluetooth_connected),
                label: 'BLE 测速',
              ),
              NavigationDestination(
                icon: Icon(Icons.bluetooth_audio),
                label: 'SPP 测速',
              ),
              NavigationDestination(
                icon: Icon(Icons.sd_storage_outlined),
                selectedIcon: Icon(Icons.sd_storage),
                label: 'eMMC 遥控',
              ),
            ],
          ),
        ),
      ),
    );
  }
}