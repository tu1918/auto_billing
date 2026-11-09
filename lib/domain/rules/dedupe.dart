import '../derivation_config.dart';
import '../model/draft.dart';
import '../model/ledger_view.dart';
import 'match.dart';

final class DraftProvenance {
  const DraftProvenance({
    this.timeExplicit = false,
    this.counterpartyExplicit = false,
  });

  final bool timeExplicit;
  final bool counterpartyExplicit;
}

final class MergeOutcome {
  const MergeOutcome({required this.txns, required this.pending});

  final List<Txn> txns;
  final List<PendingItem> pending;
}

int _byTimeThenId(Txn a, Txn b) {
  final byTime = a.occurredAt.compareTo(b.occurredAt);
  return byTime != 0 ? byTime : a.id.compareTo(b.id);
}

/// 同一笔钱可能先由通知、短信、页面到达，后由账单补齐。合并只按匹配键
/// 分组（见 [groupTxns]），再按字段的显式程度取值，来源之间没有优先级。
///
/// 无法自动合并的组原样保留，并产出一条
/// [PendingKind.mergeCandidate] 待确认项。
MergeOutcome mergeTxns(
  List<Txn> txns, {
  DerivationConfig config = const DerivationConfig(),
  Map<String, DraftProvenance> provenance = const {},
}) {
  final kept = <Txn>[];
  final pending = <PendingItem>[];

  for (final group in groupTxns(txns, window: config.mergeWindow)) {
    final ambiguous =
        group.ambiguous || _hasCounterpartyConflict(group.members, provenance);
    if (ambiguous) {
      pending.add(
        PendingItem(
          kind: PendingKind.mergeCandidate,
          txnId: group.members.first.id,
          candidateTxnIds: group.members.map((member) => member.id).toList(),
          message: '疑似同一笔：${group.members.length} 条同额流水',
        ),
      );
      kept.addAll(group.members);
      continue;
    }
    kept.add(_mergeGroup(group.members, provenance));
  }

  kept.sort(_byTimeThenId);
  return MergeOutcome(txns: kept, pending: pending);
}

/// 两个成员都显式给出商户且不同，说明它们不是同一笔。
bool _hasCounterpartyConflict(
  List<Txn> members,
  Map<String, DraftProvenance> provenance,
) {
  String? seen;
  for (final member in members) {
    if (!(provenance[member.id]?.counterpartyExplicit ?? false)) continue;
    final counterparty = member.counterparty.trim();
    if (seen == null) {
      seen = counterparty;
    } else if (seen != counterparty) {
      return true;
    }
  }
  return false;
}

/// 合并一个组。成员已按时间、id 排序，第一条就是 survivor。
Txn _mergeGroup(List<Txn> members, Map<String, DraftProvenance> provenance) {
  final survivor = members.first;

  final explicitTimes = [
    for (final member in members)
      if (provenance[member.id]?.timeExplicit ?? false) member,
  ];

  final explicitCounterparties = [
    for (final member in members)
      if (provenance[member.id]?.counterpartyExplicit ?? false)
        member.counterparty,
  ];

  return Txn(
    id: survivor.id,
    accountId: survivor.accountId,
    occurredAt: (explicitTimes.isEmpty ? members : explicitTimes)
        .first
        .occurredAt,
    amountCents: survivor.amountCents,
    direction: survivor.direction,
    counterparty: explicitCounterparties.isNotEmpty
        ? explicitCounterparties.first
        : _firstNonEmpty(members.map((member) => member.counterparty)),
    description: _firstNonEmpty(members.map((member) => member.description)),
    externalId: _firstNonNull(members.map((member) => member.externalId)),
    status: members.any((member) => member.status == TxnStatus.refunded)
        ? TxnStatus.refunded
        : members.any((member) => member.status == TxnStatus.closed)
            ? TxnStatus.closed
            : TxnStatus.ok,
    flow: survivor.flow,
    sources: <TxnSource>{for (final member in members) ...member.sources},
    platforms: <TxnPlatform>{for (final member in members) ...member.platforms},
    groupId: survivor.groupId,
    rawId: survivor.rawId,
    rowIndex: survivor.rowIndex,
  );
}

String _firstNonEmpty(Iterable<String> values) =>
    values.firstWhere((value) => value.isNotEmpty, orElse: () => '');

String? _firstNonNull(Iterable<String?> values) =>
    values.firstWhere((value) => value != null && value.isNotEmpty,
        orElse: () => null);
