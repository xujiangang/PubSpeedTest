import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'ui/home_page.dart';

void main() {
  runApp(const BtSpeedTestApp());
}

class BtSpeedTestApp extends StatelessWidget {
  const BtSpeedTestApp({super.key});

  void _hideKeyboard() {
    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BES 蓝牙测速工具',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF2563EB),
        useMaterial3: true,
      ),
      builder: (context, child) {
        final bottomInset = MediaQuery.of(context).viewInsets.bottom;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _hideKeyboard,
          child: Stack(
            children: [
              if (child != null) child,
              if (Platform.isIOS && bottomInset > 0)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: bottomInset,
                  child: Material(
                    color: const Color(0xFFF1F5F9),
                    elevation: 2,
                    child: Container(
                      height: 40,
                      decoration: const BoxDecoration(
                        border: Border(
                          top: BorderSide(color: Color(0xFFD1D5DB)),
                        ),
                      ),
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: TextButton(
                        onPressed: _hideKeyboard,
                        child: const Text(
                          '完成',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
      home: const HomePage(),
    );
  }
}