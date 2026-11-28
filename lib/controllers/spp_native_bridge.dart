import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';

class SppDeviceItem {
  final String name;
  final String address;
  final int deviceType;
  final bool bonded;

  SppDeviceItem({
    required this.name,
    required this.address,
    required this.deviceType,
    required this.bonded,
  });

  String get displayName {
    final typeTag = deviceType == 1
        ? 'Classic'
        : (deviceType == 3 ? 'Dual' : (deviceType == 2 ? 'LE' : '未知'));
    final bondTag = bonded ? ', 已配对' : '';
    return '$name（$address） [$typeTag$bondTag]';
  }
}

/// 单例桥接原生 Android SPP MethodChannel 与 EventChannel，
/// 防止多页面同时调用 receiveBroadcastStream() 覆盖原生 eventSink，并协调通道占用权。
class SppNativeBridge {
  static const MethodChannel method = MethodChannel('com.kuaopu.btspeedtest/spp');
  static const EventChannel _eventChannel = EventChannel('com.kuaopu.btspeedtest/spp_events');

  static final StreamController<dynamic> _controller = StreamController<dynamic>.broadcast();
  static StreamSubscription<dynamic>? _rawSub;

  static String activeOwner = 'spp_page';
  static Future<void> Function()? _releaseCurrentOwner;

  static Stream<dynamic> get stream {
    if (Platform.isAndroid && _rawSub == null) {
      _rawSub = _eventChannel.receiveBroadcastStream().listen(
        (event) => _controller.add(event),
        onError: (err) => _controller.addError(err),
      );
    }
    return _controller.stream;
  }

  static Future<void> acquire(String owner, Future<void> Function() releaseFn) async {
    if (activeOwner != owner && _releaseCurrentOwner != null) {
      try {
        await _releaseCurrentOwner!.call();
      } catch (_) {}
    }
    activeOwner = owner;
    _releaseCurrentOwner = releaseFn;
  }

  static void clearOwner(String owner) {
    if (activeOwner == owner) {
      _releaseCurrentOwner = null;
    }
  }
}