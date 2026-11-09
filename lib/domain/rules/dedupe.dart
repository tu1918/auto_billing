import '../derivation_config.dart';
import '../model/draft.dart';
import '../model/ledger_view.dart';
import 'match.dart';

final class DraftProvenance {
  const DraftProvenance({
    this.timeExplicit = false,
    this.counterpartyExplicit = false,
    this.descriptionExplicit = false,
  });

  final bool timeExplicit;
  final bool counterpartyExplicit;

  /// 描述来自账单原文的商品/用途，而不是通知、短信、页面的模板文案。
  final bool descriptionExplicit;
}

final class MergeOutcome {
  const MergeOutcome({
    required this.txns,
    required this.pending,
    this.survivorOf = const {},
  });

  final List<Txn> txns;
  final List<PendingItem> pending;

  /// 组内每个流水 id → 合并后保留的流水 id。未进入合并组的流水不在表里。
  final Map<String, String> survivorOf;
}

/// 用户对一组流水是否为同一笔的判断。按到达顺序排列，后到的决定覆盖先到的。
final class MergeDecision {
  const MergeDecision({required this.txnIds, required this.merged});

  final List<String> txnIds;
  final bool merged;
}

int _byTimeThenId(Txn a, Txn b) {
  final byTime = a.occurredAt.compareTo(b.occurredAt);
  return byTime != 0 ? byTime : a.id.compareTo(b.id);
}

/// 同一笔钱可能先由通知、短信、页面到达，后由账单补齐。合并只按匹配键
/// 分组（见 [groupTxns]），再按字段的显式程度取值，来源之间没有优先级。
///
/// 无法自动合并的组原样保留，并产出一条
/// [PendingKind.mergeCandidate] 待确认项；账单同一行拆出的转账两条腿除外，
/// 它们原样保留但不报待确认。
///
/// [decisions] 是用户对疑似同一笔的判断：确认合并的组直接合并（成员必须
/// 账户、金额、方向一致），拒绝的组原样保留且不再提示。
MergeOutcome mergeTxns(
  List<Txn> txns, {
  DerivationConfig config = const DerivationConfig(),
  Map<String, DraftProvenance> provenance = const {},
  List<MergeDecision> decisions = const [],
}) {
  final kept = <Txn>[];
  final pending = <PendingItem>[];
  final survivorOf = <String, String>{};

  for (final group in groupTxns(txns, window: config.mergeWindow)) {
    final decision = _decisionFor(group.members, decisions);
    if (decision != null && !decision.merged) {
      kept.addAll(group.members);
      continue;
    }

    final ambiguous =
        group.ambiguous || _hasCounterpartyConflict(group.members, provenance);
    if (decision?.merged ?? false) {
      // 成员账户/金额/方向互相矛盾时合并会丢掉一条真实证据，退回原样；
      // 用户已经做过判断，不再重复提示。
      if (_sameMoney(group.members)) {
        final merged = _mergeGroup(group.members, provenance);
        for (final member in group.members) {
          survivorOf[member.id] = merged.id;
        }
        kept.add(merged);
      } else {
        kept.addAll(group.members);
      }
      continue;
    }
    if (ambiguous) {
      // 账单里同一行的转账两条腿共用单号与原文，是刻意的两条记录；
      // 支付宝主账单与小荷包明细也会用同一个单号各记一侧。它们等着
      // 转账配对处理，不该每次派生都报一条待确认。
      if (!_isSingleRowLegs(group.members) && !_isTransferLegs(group.members)) {
        pending.add(
          PendingItem(
            kind: PendingKind.mergeCandidate,
            txnId: group.members.first.id,
            candidateTxnIds: group.members.map((member) => member.id).toList(),
            message: '疑似同一笔：${group.members.length} 条同额流水',
          ),
        );
      }
      kept.addAll(group.members);
      continue;
    }
    final merged = _mergeGroup(group.members, provenance);
    for (final member in group.members) {
      survivorOf[member.id] = merged.id;
    }
    kept.add(merged);
  }

  kept.sort(_byTimeThenId);
  return MergeOutcome(txns: kept, pending: pending, survivorOf: survivorOf);
}

MergeDecision? _decisionFor(
  List<Txn> members,
  List<MergeDecision> decisions,
) {
  for (final decision in decisions.reversed) {
    if (members.any((member) => decision.txnIds.contains(member.id))) {
      return decision;
    }
  }
  return null;
}

/// 合并要求成员确实可能是同一笔钱：同账户、同金额、同方向。
bool _sameMoney(List<Txn> members) {
  final first = members.first;
  return members.every(
    (member) =>
        member.accountId == first.accountId &&
        member.amountCents == first.amountCents &&
        member.direction == first.direction,
  );
}

/// 同一个非空单号、同额、方向相反、账户不同的两条流水，是同一笔转账的
/// 两侧（例如支付宝主账单记「小荷包-转入」、小荷包明细记入账）。一条流入
/// 一条流出不可能是同一笔被读了两遍，原样保留，交给转账配对。
bool _isTransferLegs(List<Txn> members) {
  if (members.length != 2) return false;
  final left = members.first;
  final right = members.last;
  final key = left.externalId;
  if (key == null || key.isEmpty || key != right.externalId) return false;
  return left.amountCents == right.amountCents &&
      left.direction != right.direction &&
      left.accountId != right.accountId;
}

/// 同一条原文记录里带同一个单号的两条流水，是账单刻意拆出的转账两条腿。
/// 同一个原始记录下不同单号、或同单号来自不同记录的组合仍要人工确认。
bool _isSingleRowLegs(List<Txn> members) {
  if (members.length < 2) return false;
  final rawId = members.first.rawId;
  final externalId = members.first.externalId;
  if (rawId.isEmpty || externalId == null || externalId.isEmpty) return false;
  return members.every(
    (member) => member.rawId == rawId && member.externalId == externalId,
  );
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
    description: _mergedDescription(members, provenance),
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

/// 账单原文的描述比通知模板更具体；显式描述都为空时才退回其他来源。
String _mergedDescription(
  List<Txn> members,
  Map<String, DraftProvenance> provenance,
) {
  final explicit = _firstNonEmpty([
    for (final member in members)
      if (provenance[member.id]?.descriptionExplicit ?? false)
        member.description,
  ]);
  if (explicit.isNotEmpty) return explicit;
  return _firstNonEmpty(members.map((member) => member.description));
}

String? _firstNonNull(Iterable<String?> values) =>
    values.firstWhere((value) => value != null && value.isNotEmpty,
        orElse: () => null);
