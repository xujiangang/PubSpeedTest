import 'dart:math';
import 'dart:typed_data';

class BstFrame {
  final int code;
  final Uint8List payload;
  BstFrame(this.code, this.payload);
  int get totalSize => BstProtocol.frameHeaderSize + payload.length;
}

class FrameReassembler {
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  int reassemblyErrors = 0;

  List<BstFrame> feed(Uint8List data) {
    final result = <BstFrame>[];
    _buffer.add(data);
    final bytes = _buffer.toBytes();
    int offset = 0;

    while (bytes.length - offset >= BstProtocol.frameHeaderSize) {
      final code = (bytes[offset] & 0xFF) | ((bytes[offset + 1] & 0xFF) << 8);
      final len = (bytes[offset + 2] & 0xFF) | ((bytes[offset + 3] & 0xFF) << 8);
      final total = BstProtocol.frameHeaderSize + len;

      if (total > BstProtocol.dataMaxSize || !_isKnownCode(code)) {
        reassemblyErrors++;
        offset = bytes.length;
        break;
      }
      if (bytes.length - offset < total) break;

      final payload = len > 0
          ? Uint8List.sublistView(bytes, offset + BstProtocol.frameHeaderSize, offset + total)
          : Uint8List(0);
      result.add(BstFrame(code, Uint8List.fromList(payload)));
      offset += total;
    }

    _buffer.clear();
    if (offset < bytes.length) {
      _buffer.add(Uint8List.sublistView(bytes, offset));
    }
    return result;
  }

  bool _isKnownCode(int code) =>
      code == BstProtocol.codeConfig ||
      code == BstProtocol.codeData ||
      code == BstProtocol.codeDataAck ||
      code == BstProtocol.codeTestDone ||
      code == BstProtocol.codeConfigCfm ||
      code == BstProtocol.codeSetParamReq ||
      code == BstProtocol.codeSetParamRsp;

  void reset() {
    _buffer.clear();
    reassemblyErrors = 0;
  }
}

class BstProtocol {
  static const int codeConfig = 0x8009;
  static const int codeData = 0x800A;
  static const int codeDataAck = 0x800B;
  static const int codeTestDone = 0x800C;
  static const int codeConfigCfm = 0x800D;
  static const int codeSetParamReq = 0x800E;
  static const int codeSetParamRsp = 0x800F;

  static const int tagDurationMs = 0x30;
  static const int tagTotalBytes = 0x31;

  static const int transportGatt = 0;
  static const int transportSpp = 1;
  static const int transportLeCoc = 2;
  static const int transportEmmc = 3;

  // BLE/SPP 协议方向（设备端 UP_STREAM=0 为手机->设备，DOWN_STREAM=1 为设备->手机）
  static const int directionDownStream = 0; // 手机 -> 设备
  static const int directionUpStream = 1;   // 设备 -> 手机

  // eMMC 方向与设备端 bst_emmc.c / bst_module.c 保持严格一致：
  // BST_PRT_UP_STREAM(0) = READ, BST_PRT_DOWN_STREAM(1) = WRITE
  static const int emmcDirectionRead = 0;
  static const int emmcDirectionWrite = 1;

  static const int patternRandom = 0;
  static const int patternF0 = 1;
  static const int patternAA = 2;
  static const int patternFF = 3;
  static const int pattern00 = 4;
  static const int pattern0F = 5;
  static const int pattern55 = 6;
  static const int defaultPattern = patternAA;

  static const String serviceUuid = '04030201-0c00-0003-0201-000144332211';
  static const String txCharUuid = '05030201-0c00-0003-0201-000244332222';
  static const String rxCharUuid = '06030201-0c00-0003-0201-000344332233';
  static const String sppUuid = '00008877-0000-1000-8000-00805f9b34fb';

  static const String deviceName = 'BST_DEMO';

  static const int frameHeaderSize = 4;
  static const int dataMaxSize = 2048; // 对齐设备端 BST_DATA_MAX_SIZE = 2048
  static const int bleDataMaxSize = 512;
  static const int sppDataMaxSize = 1021;
  static const int dataSeqSize = 4;
  static const int logicalPacketSizeMax = 16 * 1024 * 1024;

  static final Random _rand = Random();

  static int maxDataFrameDataSize(int maxFrameSize) =>
      max(1, maxFrameSize - frameHeaderSize - dataSeqSize);

  static Uint8List encodeFrame(int code, [Uint8List? payload]) {
    final p = payload ?? Uint8List(0);
    final frame = Uint8List(frameHeaderSize + p.length);
    frame[0] = code & 0xFF;
    frame[1] = (code >> 8) & 0xFF;
    frame[2] = p.length & 0xFF;
    frame[3] = (p.length >> 8) & 0xFF;
    if (p.isNotEmpty) {
      frame.setRange(frameHeaderSize, frame.length, p);
    }
    return frame;
  }

  /// 按设备端 bst_protocol_get_config TLV 格式编码测试时长: [tag=0x30, len=4, ms_le32]
  static Uint8List buildDurationSpCfg(int durationMs) {
    final ms = durationMs.clamp(1000, 0xFFFFFFFF);
    return Uint8List.fromList([
      tagDurationMs,
      4,
      ms & 0xFF,
      (ms >> 8) & 0xFF,
      (ms >> 16) & 0xFF,
      (ms >> 24) & 0xFF,
    ]);
  }

  static Uint8List buildConfigPayload({
    required int id,
    required int transport,
    required int direction,
    required int pattern,
    required int packetSize,
    required bool ackEnable,
    Uint8List? spCfg,
  }) {
    final sp = spCfg ?? Uint8List(0);
    final payload = Uint8List(9 + sp.length);
    payload[0] = id & 0xFF;
    payload[1] = transport & 0xFF;
    payload[2] = direction & 0xFF;
    payload[3] = pattern & 0xFF;
    payload[4] = packetSize & 0xFF;
    payload[5] = (packetSize >> 8) & 0xFF;
    payload[6] = ackEnable ? 1 : 0;
    payload[7] = sp.length & 0xFF;
    payload[8] = (sp.length >> 8) & 0xFF;
    if (sp.isNotEmpty) {
      payload.setRange(9, 9 + sp.length, sp);
    }
    return payload;
  }

  static Uint8List buildDataFrame(int seq, int dataLen, int pattern) {
    final frame = Uint8List(frameHeaderSize + dataSeqSize + dataLen);
    final payloadLen = dataSeqSize + dataLen;
    frame[0] = codeData & 0xFF;
    frame[1] = (codeData >> 8) & 0xFF;
    frame[2] = payloadLen & 0xFF;
    frame[3] = (payloadLen >> 8) & 0xFF;

    final s = seq & 0xFFFFFFFF;
    frame[4] = s & 0xFF;
    frame[5] = (s >> 8) & 0xFF;
    frame[6] = (s >> 16) & 0xFF;
    frame[7] = (s >> 24) & 0xFF;

    if (pattern == patternRandom) {
      for (int i = 8; i < frame.length; i++) {
        frame[i] = _rand.nextInt(256);
      }
    } else {
      frame.fillRange(8, frame.length, _patternFillByte(pattern));
    }
    return frame;
  }

  static bool verifyDataPattern(Uint8List payload, int pattern) {
    if (pattern == patternRandom || payload.length <= dataSeqSize) return true;
    final expected = _patternFillByte(pattern);
    final first = dataSeqSize;
    final last = payload.length - 1;
    final mid = (first + last) >> 1;
    return payload[first] == expected && payload[mid] == expected && payload[last] == expected;
  }

  static int _patternFillByte(int pattern) {
    switch (pattern) {
      case patternF0: return 0xF0;
      case patternAA: return 0xAA;
      case patternFF: return 0xFF;
      case pattern00: return 0x00;
      case pattern0F: return 0x0F;
      case pattern55: return 0x55;
      default: return _rand.nextInt(256);
    }
  }

  static int parseDataSeq(Uint8List payload) {
    return (payload[0] & 0xFF) |
        ((payload[1] & 0xFF) << 8) |
        ((payload[2] & 0xFF) << 16) |
        ((payload[3] & 0xFF) << 24);
  }
}