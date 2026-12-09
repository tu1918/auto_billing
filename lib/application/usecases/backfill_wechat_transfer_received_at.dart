import '../../domain/model/draft.dart';
import '../../domain/model/op.dart';
import '../../domain/model/wechat_transfer.dart';
import '../../ports/billing_watcher.dart';
import '../capture/watcher_parsers.dart';
import '../session/ledger_session.dart';

/// 只补齐旧收款页事件缺失的实际收款时间；不重放用户决定，也不生成新流水。
final class BackfillWechatTransferReceivedAtUseCase {
  const BackfillWechatTransferReceivedAtUseCase({required this.session});

  final LedgerSession session;

  Future<int> call() async {
    final withReceivedAt = <String>{
      for (final decision in session.evidence.decisions)
        if (decision is WechatTransferEvent &&
            decision.eventKind == WechatTransferEventKind.confirmed &&
            decision.receivedAt != null)
          decision.sourceRawId,
    };
    final raws = session.evidence.raws.values.where((raw) {
      if (raw.purged || withReceivedAt.contains(raw.id)) return false;
      return raw.source == CaptureKind.wechatPage &&
          raw.meta['package'] == 'com.tencent.mm' &&
          (raw.meta['activity'] ?? '').contains('.remittance.');
    }).toList();
    if (raws.isEmpty) return 0;

    var appended = 0;
    await session.run((tx) async {
      for (final raw in raws) {
        final observation = parsePaymentPageEvent(
          CapturedEvent(
            id: raw.id,
            kind: raw.source,
            payload: raw.payload,
            occurredAt: raw.occurredAt ?? raw.recordedAt,
            meta: raw.meta,
          ),
        ).wechatTransfer;
        if (observation == null ||
            observation.kind != WechatTransferEventKind.confirmed ||
            observation.receivedAt == null) {
          continue;
        }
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
            parserVersion: 2,
          ),
        );
        appended++;
      }
    });
    if (appended > 0) await session.reload();
    return appended;
  }
}
