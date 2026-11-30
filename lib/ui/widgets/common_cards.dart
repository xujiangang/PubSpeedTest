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

/// 统一的蓝牙设备单选列表：带勾选图标 + 整行浅蓝底/蓝框高亮 + 状态徽章
class DeviceSelectList<T> extends StatelessWidget {
  final List<T> items;
  final T? selectedItem;
  final bool Function(T a, T b) isSame;
  final String Function(T item) titleBuilder;
  final String Function(T item) subtitleBuilder;
  final String? Function(T item)? trailingBuilder;
  final Color Function(T item)? trailingColorBuilder;
  final void Function(T item) onSelect;
  final String emptyText;
  final double height;

  const DeviceSelectList({
    super.key,
    required this.items,
    required this.selectedItem,
    required this.isSame,
    required this.titleBuilder,
    required this.subtitleBuilder,
    this.trailingBuilder,
    this.trailingColorBuilder,
    required this.onSelect,
    required this.emptyText,
    this.height = 112,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFFF5F7FA),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      clipBehavior: Clip.antiAlias,
      child: items.isEmpty
          ? Center(
              child: Text(
                emptyText,
                style: const TextStyle(color: Color(0xFF9CA3AF), fontSize: 12.5),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(6),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 5),
              itemBuilder: (_, i) {
                final item = items[i];
                final selected = selectedItem != null && isSame(item, selectedItem as T);
                final trailing = trailingBuilder?.call(item);
                final trailingColor =
                    trailingColorBuilder?.call(item) ?? const Color(0xFF4B5563);

                return Material(
                  color: selected ? const Color(0xFFDBEAFE) : Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => onSelect(item),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: selected
                              ? const Color(0xFF2563EB)
                              : const Color(0xFFE5E7EB),
                          width: selected ? 1.5 : 1.0,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            selected
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked,
                            size: 20,
                            color: selected
                                ? const Color(0xFF2563EB)
                                : const Color(0xFF9CA3AF),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  titleBuilder(item),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight:
                                        selected ? FontWeight.bold : FontWeight.w500,
                                    color: selected
                                        ? const Color(0xFF1E3A8A)
                                        : const Color(0xFF111827),
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  subtitleBuilder(item),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                    color: selected
                                        ? const Color(0xFF1D4ED8)
                                        : const Color(0xFF6B7280),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (trailing != null && trailing.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: trailingColor.withAlpha(30),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                trailing,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: trailingColor,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

/// 兼容 iOS 软键盘的页面骨架：
/// 1. 始终保持 SingleChildScrollView 在外层，键盘弹出时 TextField 不会重建丢失焦点；
/// 2. 支持手指滑动收起键盘（onDrag）；
/// 3. 底部结果/日志卡片自动计算合理高度，键盘弹出时不溢出。
class KeyboardSafePage extends StatelessWidget {
  final Widget header;
  final List<Widget> children;
  final Widget bottomCard;

  const KeyboardSafePage({
    super.key,
    required this.header,
    required this.children,
    required this.bottomCard,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final bottomHeight = (constraints.maxHeight - 410).clamp(210.0, 380.0);
        return SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              ...children,
              SizedBox(
                height: bottomHeight,
                child: bottomCard,
              ),
            ],
          ),
        );
      },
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