import '../../domain/model/draft.dart';
import '../../domain/model/op.dart';
import '../../ports/billing_watcher.dart';
import '../capture/watcher_parsers.dart';
import '../session/ledger_session.dart';

/// 微信转账状态机解析器版本。同一 raw 只保留最高版本的事件。
const wechatTransferParserVersion = 1;

/// 显式重放历史微信转账 raw：默认不自动执行，因为旧 JSON 已经把转出记在
/// 零钱上，重放后账户未知的转账会暂时离开流水，需要用户在收件箱补账户。
final class ReplayWechatTransfersUseCase {
  const ReplayWechatTransfersUseCase({required this.session});

  final LedgerSession session;

  Future<int> call() async {
    final latestVersion = <String, int>{};
    for (final decision in session.evidence.decisions) {
      if (decision is! WechatTransferEvent) continue;
      latestVersion.update(
        decision.sourceRawId,
        (value) =>
            decision.parserVersion > value ? decision.parserVersion : value,
        ifAbsent: () => decision.parserVersion,
      );
    }

    final raws = session.evidence.raws.values.where((raw) {
      if (raw.purged) return false;
      if (raw.source != CaptureKind.wechatPage) return false;
      if (raw.meta['package'] != 'com.tencent.mm') return false;
      if (!(raw.meta['activity'] ?? '').contains('.remittance.')) return false;
      return (latestVersion[raw.id] ?? 0) < wechatTransferParserVersion;
    }).toList();
    if (raws.isEmpty) return 0;

    var replayed = 0;
    await session.run((tx) async {
      for (final raw in raws) {
        final event = CapturedEvent(
          id: raw.id,
          kind: raw.source,
          payload: raw.payload,
          occurredAt: raw.occurredAt ?? raw.recordedAt,
          meta: raw.meta,
        );
        final observation = parsePaymentPageEvent(event).wechatTransfer;
        if (observation == null) continue;
        tx.append(
          (id, now) => WechatTransferEvent(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            eventKind: observation.kind,
            direction: observation.direction,
            amountCents: observation.amountCents,
            counterparty: observation.counterparty,
            occurredAt: observation.occurredAt,
            accountHint: observation.accountHint,
            accountInferred: observation.accountInferred,
            timeInferred: observation.timeInferred,
            receivedAt: observation.receivedAt,
            sourceRawId: raw.id,
            parserVersion: wechatTransferParserVersion,
          ),
        );
        replayed++;
      }
    });
    if (replayed > 0) await session.reload();
    return replayed;
  }
}
