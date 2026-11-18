import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../domain/model/op.dart';
import '../../ports/bill_inbox.dart';
import '../session/ledger_session.dart';

/// 保留期清理结果。启动时写进诊断，方便核对策略有没有真的执行。
final class RetentionReport {
  const RetentionReport({
    this.rawCapturesPurged = 0,
    this.billAttachmentsPurged = 0,
  });

  final int rawCapturesPurged;
  final int billAttachmentsPurged;

  bool get isEmpty => rawCapturesPurged == 0 && billAttachmentsPurged == 0;
}

/// 保留期：采集原文 30 天，账单附件解析后 7 天。到期只留哈希与解析结果。
///
/// op_log 是追加式的，所以清理分两步：先追加 `RawPurged` 墓碑，让折叠结果
/// 立刻脱敏；再在写入锁里重写日志，把原始 `RawCaptured` 行的正文与元数据
/// 换成哈希。重写保持 op 数量不变，版本号与历史批次边界不受影响。
final class RetentionUseCase {
  RetentionUseCase({
    required this.session,
    required this.inbox,
    this.clock,
  });

  static const rawCaptureRetention = Duration(days: 30);
  static const billAttachmentRetention = Duration(days: 7);

  final LedgerSession session;
  final BillInbox inbox;
  final DateTime Function()? clock;

  Future<RetentionReport> call() async {
    final now = clock?.call() ?? session.now;
    final purged = await _purgeRawCaptures(now);
    final bills = await inbox.purgeParsedAttachments(
      before: now.subtract(billAttachmentRetention),
    );
    return RetentionReport(
      rawCapturesPurged: purged,
      billAttachmentsPurged: bills,
    );
  }

  Future<int> _purgeRawCaptures(DateTime now) async {
    final cutoff = now.subtract(rawCaptureRetention);
    final targets = <String, String>{};
    for (final raw in session.evidence.raws.values) {
      if (raw.purged || !raw.recordedAt.isBefore(cutoff)) continue;
      targets[raw.id] = sha256.convert(utf8.encode(raw.payload)).toString();
    }
    if (targets.isEmpty) return 0;

    await session.run((tx) async {
      for (final entry in targets.entries) {
        tx.append(
          (id, at) => RawPurged(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: at,
            rawId: entry.key,
            payloadHash: entry.value,
          ),
        );
      }
    });

    await session.rewriteStore((ops) {
      return [
        for (final op in ops)
          if (op is RawCaptured && targets.containsKey(op.id))
            op.copyWith(
              payload: '',
              meta: const {},
              purged: true,
              payloadHash: targets[op.id],
            )
          else
            op,
      ];
    });

    return targets.length;
  }
}
