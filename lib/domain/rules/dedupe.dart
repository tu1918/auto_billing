import '../model/ledger_view.dart';

final class MergeOutcome {
  const MergeOutcome(this.txns);

  final List<Txn> txns;
}

int _priorityOfSource(TxnSource source) => switch (source) {
      TxnSource.csv => 3,
      TxnSource.sms => 2,
      TxnSource.pouch => 2,
      // 京东/美团的订单明细补上了支付渠道账单里看不到的消费；
      // 支付渠道账单（csv）优先，同一笔钱出现两次时吸收平台明细。
      TxnSource.marketplace => 2,
      TxnSource.notify => 1,
      TxnSource.manual => 0,
      // 暂时与短信同级，只为让 switch 穷尽；Task 5 会删掉来源优先级。
      TxnSource.page => 2,
    };

int priorityOf(Txn txn) => txn.sources
    .map(_priorityOfSource)
    .reduce((a, b) => a > b ? a : b);

Txn _merge(Txn primary, Txn other) => Txn(
      id: primary.id,
      accountId: primary.accountId,
      occurredAt: primary.occurredAt,
      amountCents: primary.amountCents,
      direction: primary.direction,
      counterparty:
          primary.counterparty.isNotEmpty ? primary.counterparty : other.counterparty,
      description:
          primary.description.isNotEmpty ? primary.description : other.description,
      externalId: primary.externalId ?? other.externalId,
      status: primary.status,
      flow: primary.flow,
      sources: {...primary.sources, ...other.sources},
      platforms: {...primary.platforms, ...other.platforms},
      groupId: primary.groupId ?? other.groupId,
      rawId: primary.rawId,
      rowIndex: primary.rowIndex,
    );

/// 同一笔钱可能先由通知到达、后由账单到达。只在**不同来源等级**之间合并：
/// 两条同等级的流水是两笔交易，不是一笔。
MergeOutcome mergeTxns(
  List<Txn> txns, {
  Duration window = const Duration(minutes: 10),
}) {
  final ordered = [...txns]..sort((a, b) {
      final byPriority = priorityOf(b).compareTo(priorityOf(a));
      if (byPriority != 0) return byPriority;
      final byTime = a.occurredAt.compareTo(b.occurredAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });

  final absorbed = <String>{};
  final kept = <Txn>[];

  for (var i = 0; i < ordered.length; i++) {
    if (absorbed.contains(ordered[i].id)) continue;
    var current = ordered[i];
    for (var j = i + 1; j < ordered.length; j++) {
      final candidate = ordered[j];
      if (absorbed.contains(candidate.id)) continue;
      if (candidate.accountId != current.accountId) continue;
      if (candidate.direction != current.direction) continue;
      if (candidate.amountCents != current.amountCents) continue;
      if (priorityOf(candidate) >= priorityOf(current)) continue;
      if (candidate.occurredAt.difference(current.occurredAt).abs() > window) {
        continue;
      }
      absorbed.add(candidate.id);
      current = _merge(current, candidate);
    }
    kept.add(current);
  }

  kept.sort((a, b) {
    final byTime = a.occurredAt.compareTo(b.occurredAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });
  return MergeOutcome(kept);
}
