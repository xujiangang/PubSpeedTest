import 'dart:io';
import 'package:flutter/services.dart';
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
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF22D3EE),
        scaffoldBackgroundColor: const Color(0xFF0A0E1E),
        useMaterial3: true,
        snackBarTheme: SnackBarThemeData(
          backgroundColor: const Color(0xFF18203D),
          contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: Color(0xFF263159)),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      ),
      builder: (context, child) {
        final bottomInset = MediaQuery.of(context).viewInsets.bottom;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: const SystemUiOverlayStyle(
            statusBarColor: Color(0xFF0A0E1E),
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: Color(0xFF0E1328),
            systemNavigationBarIconBrightness: Brightness.light,
          ),
          child: GestureDetector(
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
                      color: const Color(0xFF12172E),
                      elevation: 2,
                      child: Container(
                        height: 40,
                        decoration: const BoxDecoration(
                          border: Border(
                            top: BorderSide(color: Color(0xFF263159)),
                          ),
                        ),
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: TextButton(
                          onPressed: _hideKeyboard,
                          child: const Text(
                            '完成',
                            style: TextStyle(
                              color: Color(0xFF22D3EE),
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
          ),
        );
      },
      home: const HomePage(),
    );
  }
}