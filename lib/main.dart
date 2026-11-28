import 'package:material_ui/material_ui.dart';
import 'ui/home_page.dart';

void main() {
  runApp(const BtSpeedTestApp());
}

class BtSpeedTestApp extends StatelessWidget {
  const BtSpeedTestApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BES 蓝牙测速工具',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF2563EB),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}