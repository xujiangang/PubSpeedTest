import 'package:material_ui/material_ui.dart';

class StatusColors {
  static const Color disconnected = Color(0xFFDC2626); // 红：未连接 / 失败
  static const Color connecting = Color(0xFFD97706);   // 橙：连接中 / 扫描中 / 协商中
  static const Color ready = Color(0xFF16A34A);        // 绿：通道就绪
  static const Color pageBg = Color(0xFFF3F4F6);
}