class BstStats {
  final int startTimeMs;
  final int logicalDataSize;
  int endTimeMs;
  int txBytes;
  int txPackets;
  int txPayloadBytes;
  int txLogicalPackets;
  int rxBytes;
  int rxPackets;
  int rxPayloadBytes;
  int rxLogicalPackets;
  int seqErrors;

  int lostFrames;
  int dupOrOutOfOrderFrames;
  int reassemblyErrors;
  int payloadErrors;
  int txQueuedPackets;
  int txRetries;
  int firstDataTimeMs;
  int lastDataTimeMs;
  int maxGapMs;
  double instantMbps;
  double peakMbps;
  double minMbps;

  BstStats({
    this.startTimeMs = 0,
    this.logicalDataSize = 0,
    this.endTimeMs = 0,
    this.txBytes = 0,
    this.txPackets = 0,
    this.txPayloadBytes = 0,
    this.txLogicalPackets = 0,
    this.rxBytes = 0,
    this.rxPackets = 0,
    this.rxPayloadBytes = 0,
    this.rxLogicalPackets = 0,
    this.seqErrors = 0,
    this.lostFrames = 0,
    this.dupOrOutOfOrderFrames = 0,
    this.reassemblyErrors = 0,
    this.payloadErrors = 0,
    this.txQueuedPackets = 0,
    this.txRetries = 0,
    this.firstDataTimeMs = 0,
    this.lastDataTimeMs = 0,
    this.maxGapMs = 0,
    this.instantMbps = 0.0,
    this.peakMbps = 0.0,
    this.minMbps = 0.0,
  });

  BstStats copy() => BstStats(
        startTimeMs: startTimeMs,
        logicalDataSize: logicalDataSize,
        endTimeMs: endTimeMs,
        txBytes: txBytes,
        txPackets: txPackets,
        txPayloadBytes: txPayloadBytes,
        txLogicalPackets: txLogicalPackets,
        rxBytes: rxBytes,
        rxPackets: rxPackets,
        rxPayloadBytes: rxPayloadBytes,
        rxLogicalPackets: rxLogicalPackets,
        seqErrors: seqErrors,
        lostFrames: lostFrames,
        dupOrOutOfOrderFrames: dupOrOutOfOrderFrames,
        reassemblyErrors: reassemblyErrors,
        payloadErrors: payloadErrors,
        txQueuedPackets: txQueuedPackets,
        txRetries: txRetries,
        firstDataTimeMs: firstDataTimeMs,
        lastDataTimeMs: lastDataTimeMs,
        maxGapMs: maxGapMs,
        instantMbps: instantMbps,
        peakMbps: peakMbps,
        minMbps: minMbps,
      );

  int elapsedMs(int nowMs) {
    final end = endTimeMs > 0 ? endTimeMs : nowMs;
    final diff = end - startTimeMs;
    return diff > 0 ? diff : 0;
  }

  int activeElapsedMs(int nowMs) {
    if (firstDataTimeMs <= 0) return 0;
    final end = lastDataTimeMs > firstDataTimeMs
        ? lastDataTimeMs
        : (endTimeMs > 0 ? endTimeMs : nowMs);
    final diff = end - firstDataTimeMs;
    return diff > 0 ? diff : 0;
  }

  int ttfbMs() =>
      (firstDataTimeMs > startTimeMs && startTimeMs > 0) ? firstDataTimeMs - startTimeMs : 0;

  double mbps(int bytes, int nowMs) {
    final sec = elapsedMs(nowMs) / 1000.0;
    return sec <= 0.0 ? 0.0 : bytes * 8.0 / sec / 1000000.0;
  }

  double activeMbps(int bytes, int nowMs) {
    final ms = activeElapsedMs(nowMs);
    if (ms <= 0) return mbps(bytes, nowMs);
    return bytes * 8.0 / (ms / 1000.0) / 1000000.0;
  }

  double goodputMbps(int payloadBytes, int nowMs) => mbps(payloadBytes, nowMs);

  double kbs(int bytes, int nowMs) {
    final sec = elapsedMs(nowMs) / 1000.0;
    return sec <= 0.0 ? 0.0 : bytes / 1024.0 / sec;
  }

  double packetsPerSec(int logicalPackets, int nowMs) {
    final sec = elapsedMs(nowMs) / 1000.0;
    return sec <= 0.0 ? 0.0 : logicalPackets / sec;
  }

  double avgPacketMs(int logicalPackets, int nowMs) =>
      logicalPackets <= 0 ? 0.0 : elapsedMs(nowMs) / logicalPackets;

  double lossRatePercent() {
    final uniqueRx = (rxPackets - dupOrOutOfOrderFrames).clamp(0, rxPackets);
    final totalExpected = uniqueRx + lostFrames;
    if (totalExpected <= 0) return 0.0;
    return lostFrames * 100.0 / totalExpected;
  }

  int pendingOrDroppedTxFrames() {
    final diff = txQueuedPackets - txPackets;
    return diff > 0 ? diff : 0;
  }

  int currentPacketProgressPercent(int payloadBytes) {
    if (logicalDataSize <= 0) return 0;
    return ((payloadBytes % logicalDataSize) * 100) ~/ logicalDataSize;
  }
}