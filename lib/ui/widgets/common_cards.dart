import 'package:material_ui/material_ui.dart';

class SectionCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const SectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: Colors.white,
        elevation: 1,
        shadowColor: const Color(0x22000000),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

class StatusHeader extends StatelessWidget {
  final String title;
  final String statusText;
  final Color statusColor;

  const StatusHeader({
    super.key,
    required this.title,
    required this.statusText,
    required this.statusColor,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.bold,
              color: Colors.black,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '状态：$statusText',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: statusColor,
            ),
          ),
        ],
      ),
    );
  }
}

String formatStatsText({
  required dynamic stats,
  required int direction,
  required String extra,
}) {
  final now = stats.endTimeMs > 0 ? stats.endTimeMs : DateTime.now().millisecondsSinceEpoch;
  final isUp = direction == 1;
  final dirName = isUp ? '上行（设备→手机）' : '下行（手机→设备）';
  final logicalPackets = isUp ? stats.rxLogicalPackets : stats.txLogicalPackets;
  final payloadBytes = isUp ? stats.rxPayloadBytes : stats.txPayloadBytes;
  final primaryBytes = isUp ? stats.rxBytes : stats.txBytes;
  final curProgress = stats.currentPacketProgressPercent(payloadBytes);

  final buf = StringBuffer();
  buf.writeln('方向：$dirName');
  if (extra.isNotEmpty) buf.writeln(extra);
  buf.writeln(
    '耗时：总 ${(stats.elapsedMs(now) / 1000.0).toStringAsFixed(2)} s'
    '（纯传输 ${(stats.activeElapsedMs(now) / 1000.0).toStringAsFixed(2)} s，TTFB=${stats.ttfbMs()} ms）',
  );
  buf.writeln(
    '发送（链路）：${stats.txBytes} B（${(stats.txBytes / 1024 / 1024).toStringAsFixed(2)} MB）'
    ' / ${stats.txPackets} 帧，${stats.mbps(stats.txBytes, now).toStringAsFixed(2)} Mbps，'
    '${stats.kbs(stats.txBytes, now).toStringAsFixed(1)} KB/s',
  );
  buf.writeln(
    '接收（链路）：${stats.rxBytes} B（${(stats.rxBytes / 1024 / 1024).toStringAsFixed(2)} MB）'
    ' / ${stats.rxPackets} 帧，${stats.mbps(stats.rxBytes, now).toStringAsFixed(2)} Mbps，'
    '${stats.kbs(stats.rxBytes, now).toStringAsFixed(1)} KB/s',
  );
  buf.writeln(
    '速率明细：纯传输 ${stats.activeMbps(primaryBytes, now).toStringAsFixed(3)} Mbps | '
    '净载 ${stats.goodputMbps(payloadBytes, now).toStringAsFixed(3)} Mbps | '
    '瞬时/峰值 ${stats.instantMbps.toStringAsFixed(3)}/${stats.peakMbps.toStringAsFixed(3)} Mbps | '
    '最大卡顿 ${stats.maxGapMs} ms',
  );
  buf.writeln(
    '业务包：已完成 $logicalPackets 包（进度 $curProgress%，有效载荷 $payloadBytes B），'
    '${stats.packetsPerSec(logicalPackets, now).toStringAsFixed(2)} 包/s，'
    '单包 ${stats.avgPacketMs(logicalPackets, now).toStringAsFixed(2)} ms',
  );
  if (isUp) {
    buf.write(
      '传输质量：丢包率 ${stats.lossRatePercent().toStringAsFixed(2)}% '
      '（丢帧=${stats.lostFrames}，重复/乱序=${stats.dupOrOutOfOrderFrames}，'
      '重组错=${stats.reassemblyErrors}，载荷错=${stats.payloadErrors}）',
    );
  } else {
    buf.write(
      '传输质量：写入重试=${stats.txRetries} 次，未确认/中止帧=${stats.pendingOrDroppedTxFrames()} 帧',
    );
  }
  return buf.toString();
}