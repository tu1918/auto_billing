import '../../core/money.dart';
import '../derivation_config.dart';
import '../model/draft.dart';
import '../model/ledger_view.dart';

final class PairingResult {
  const PairingResult({required this.groups, required this.pending});

  final List<TransferGroup> groups;
  final List<PendingItem> pending;
}

const _keywords = [
  '提现',
  '转入',
  '转出',
  '还款',
  '充值',
  '申购',
  '赎回',
  '余额宝',
  '零钱通',
  '理财通',
];

bool _hasKeyword(Txn txn) => _keywords.any(
  (k) => txn.description.contains(k) || txn.counterparty.contains(k),
);

final class _Candidate {
  _Candidate({
    required this.outflow,
    required this.inflow,
    required this.keyword,
    required this.score,
  });

  final Txn outflow;
  final Txn inflow;
  final bool keyword;
  final double score;
}

PairingResult pairTransfers(List<Txn> txns, DerivationConfig config) {
  final groups = <TransferGroup>[];
  final pending = <PendingItem>[];
  final used = <String>{};

  /// 同一个非空单号、同额、方向相反、账户不同的两条流水是同一笔资金
  /// 流转的两侧（例如支付宝主账单的「小荷包-转入」与小荷包明细的入账），
  /// 单号就是证据，直接成组，不再按分数猜。
  final byKey = <String, List<Txn>>{};
  for (final txn in txns) {
    final key = txn.externalId;
    if (key == null || key.isEmpty) continue;
    byKey.putIfAbsent(key, () => []).add(txn);
  }
  for (final members in byKey.values) {
    if (members.length != 2) continue;
    final left = members.first;
    final right = members.last;
    if (left.amountCents != right.amountCents) continue;
    if (left.direction == right.direction) continue;
    if (left.accountId == right.accountId) continue;
    final ids = [left.id, right.id]..sort();
    final outgoing = left.direction == Direction.outflow ? left : right;
    final incoming = left.direction == Direction.outflow ? right : left;
    groups.add(
      TransferGroup(
        id: ids.first,
        txnIds: ids,
        confidence: 1,
        fromAccountId: outgoing.accountId,
        toAccountId: incoming.accountId,
      ),
    );
    used.addAll(ids);
  }

  final rest = [
    for (final txn in txns)
      if (!used.contains(txn.id)) txn,
  ];

  final buckets = <int, List<Txn>>{};
  for (final txn in rest) {
    buckets.putIfAbsent(txn.amountCents, () => []).add(txn);
  }

  final candidates = <_Candidate>[];
  for (final bucket in buckets.values) {
    final outs = bucket.where((t) => t.direction == Direction.outflow);
    final ins = bucket.where((t) => t.direction == Direction.inflow);
    if (outs.isEmpty || ins.isEmpty) continue;
    for (final out in outs) {
      for (final incoming in ins) {
        if (out.accountId == incoming.accountId) continue;
        final keyword = _hasKeyword(out) || _hasKeyword(incoming);
        final window = keyword ? config.repayWindow : config.pairWindow;
        final delta = incoming.occurredAt.difference(out.occurredAt).abs();
        if (delta > window) continue;
        final proximity =
            0.3 * (1 - delta.inMicroseconds / window.inMicroseconds);
        candidates.add(
          _Candidate(
            outflow: out,
            inflow: incoming,
            keyword: keyword,
            score: 0.6 + proximity,
          ),
        );
      }
    }
  }

  final outCount = <String, int>{};
  final inCount = <String, int>{};
  for (final candidate in candidates) {
    outCount.update(candidate.outflow.id, (v) => v + 1, ifAbsent: () => 1);
    inCount.update(candidate.inflow.id, (v) => v + 1, ifAbsent: () => 1);
  }

  candidates.sort((a, b) => b.score.compareTo(a.score));

  for (final candidate in candidates) {
    final unique =
        outCount[candidate.outflow.id] == 1 &&
        inCount[candidate.inflow.id] == 1;
    var score = candidate.score;
    if (!unique) {
      score = score < config.pendingThreshold ? score : config.pendingThreshold;
    } else if (candidate.keyword && score < 0.9) {
      score = 0.9;
    } else if (!candidate.keyword) {
      // 没有任何「自己转给自己」的动词，只是金额与时间巧合：一律待确认。
      score = score < config.pendingThreshold ? score : config.pendingThreshold;
    }

    if (used.contains(candidate.outflow.id) ||
        used.contains(candidate.inflow.id)) {
      continue;
    }

    if (!unique) {
      pending.add(
        PendingItem(
          kind: PendingKind.transferCandidate,
          txnId: candidate.outflow.id,
          message:
              '疑似转账：${Money(candidate.outflow.amountCents)} 的出账有多个对应入账，需要确认',
        ),
      );
      continue;
    }

    if (score >= config.autoThreshold) {
      used
        ..add(candidate.outflow.id)
        ..add(candidate.inflow.id);
      final ids = [candidate.outflow.id, candidate.inflow.id]..sort();
      groups.add(
        TransferGroup(
          id: ids.first,
          txnIds: ids,
          confidence: score,
          fromAccountId: candidate.outflow.accountId,
          toAccountId: candidate.inflow.accountId,
        ),
      );
    } else if (score >= config.pendingThreshold) {
      pending.add(
        PendingItem(
          kind: PendingKind.transferCandidate,
          txnId: candidate.outflow.id,
          message: '疑似转账：${Money(candidate.outflow.amountCents)} 的进出账，需要确认',
        ),
      );
    }
  }

  return PairingResult(groups: groups, pending: pending);
}
