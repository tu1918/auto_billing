import '../derivation_config.dart';
import '../model/draft.dart';
import '../model/ledger_view.dart';
import '../model/time_window.dart';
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
  const MergeDecision({
    required this.txnIds,
    required this.merged,
    this.keepTxnId,
    this.overrideTime,
  });

  final List<String> txnIds;
  final bool merged;

  /// 人工指定保留哪一笔；为空时沿用自动合并的 survivor（最早一条）。
  final String? keepTxnId;

  /// 合并后用这条时间替换保留项的时间；导入匹配校准时间时由匹配层写入。
  final DateTime? overrideTime;
}

/// 合并多条流水的状态：退款最优先，其次是关闭；待对方确认只表示钱已扣、
/// 还没结清，遇到正常状态时仍保留。两条都待确认时结果待确认。
TxnStatus mergeStatusOf(Iterable<TxnStatus> statuses) {
  var result = TxnStatus.ok;
  for (final status in statuses) {
    if (status == TxnStatus.refunded) return TxnStatus.refunded;
    if (status == TxnStatus.closed) {
      result = TxnStatus.closed;
    } else if (status == TxnStatus.pending && result == TxnStatus.ok) {
      result = TxnStatus.pending;
    }
  }
  return result;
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
  final autoDecisions = [
    for (final decision in decisions)
      if (decision.keepTxnId?.trim().isEmpty ?? true) decision,
  ];

  for (final group in groupTxns(
    txns,
    window: config.mergeWindow,
    explicitTimeIds: {
      for (final entry in provenance.entries)
        if (entry.value.timeExplicit) entry.key,
    },
  )) {
    final decision = _decisionFor(group.members, autoDecisions);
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

  /// 自动合并之后再应用带保留目标的人工合并：这样人工选择的是
  /// 界面上真正可见的那两条，已经并进它们的原始流水不会被重新拆出来。
  final applied = _applyManualMerges(kept, pending, survivorOf, decisions);
  applied.txns.sort(_byTimeThenId);
  return MergeOutcome(
    txns: applied.txns,
    pending: applied.pending,
    survivorOf: applied.survivorOf,
  );
}

({List<Txn> txns, List<PendingItem> pending, Map<String, String> survivorOf})
_applyManualMerges(
  List<Txn> txns,
  List<PendingItem> pending,
  Map<String, String> survivorOf,
  List<MergeDecision> decisions,
) {
  final byId = {for (final txn in txns) txn.id: txn};
  final groups = _manualMergeGroups(decisions, byId);
  if (groups.isEmpty) {
    return (txns: txns, pending: pending, survivorOf: survivorOf);
  }

  final removed = <String>{};
  final mergedTxns = <Txn>[];
  for (final group in groups) {
    final merged = _mergeManualGroup(
      group.members,
      group.keepTxnId,
      group.overrideTime,
    );
    final memberIds = {for (final member in group.members) member.id};
    removed.addAll(memberIds);

    // 自动合并吸收进来的原始 id 也要指向最终的 survivor，
    // 否则字段锁和显式分类会丢。
    for (final entry in survivorOf.entries.toList()) {
      if (memberIds.contains(entry.value)) survivorOf[entry.key] = merged.id;
    }
    for (final id in memberIds) {
      survivorOf[id] = merged.id;
    }
    mergedTxns.add(merged);
  }

  final mergedPending = <PendingItem>[];
  for (final item in pending) {
    if (item.kind != PendingKind.mergeCandidate) {
      mergedPending.add(item);
      continue;
    }
    final unresolved = <String>{
      for (final id in item.candidateTxnIds)
        if (!removed.contains(id)) id,
    };
    if (unresolved.length < 2) continue;
    mergedPending.add(
      PendingItem(
        kind: item.kind,
        txnId: unresolved.first,
        message: item.message,
        candidateTxnIds: unresolved.toList(),
      ),
    );
  }

  return (
    txns: [
      for (final txn in txns)
        if (!removed.contains(txn.id)) txn,
      ...mergedTxns,
    ],
    pending: mergedPending,
    survivorOf: survivorOf,
  );
}

final class _ManualMergeGroup {
  const _ManualMergeGroup({
    required this.members,
    this.keepTxnId,
    this.overrideTime,
  });

  final List<Txn> members;
  final String? keepTxnId;
  final DateTime? overrideTime;
}

/// 带明确保留目标的人工合并按并查集归组。一个用户决定可以跨自动匹配键，
/// 后续决定还可以把已有组合并成更大的组。旧记录没有保留目标时仍走
/// 自动分组，避免改变历史记录的合并口径。
List<_ManualMergeGroup> _manualMergeGroups(
  List<MergeDecision> decisions,
  Map<String, Txn> byId,
) {
  List<String> existingIds(MergeDecision decision) => [
    for (final id in decision.txnIds)
      if (byId.containsKey(id)) id,
  ]..sort();

  /// 同一个 id 集合以最后一次决定为准，避免先确认后拒绝仍然合并。
  final latest = <String, MergeDecision>{};
  for (final decision in decisions) {
    final ids = existingIds(decision);
    if (ids.length < 2) continue;
    latest[ids.join('|')] = decision;
  }

  final parent = <String, String>{};
  String find(String id) {
    var root = id;
    while (parent[root] != null && parent[root] != root) {
      root = parent[root]!;
    }
    var current = id;
    while (parent[current] != null && parent[current] != current) {
      final next = parent[current]!;
      parent[current] = root;
      current = next;
    }
    return root;
  }

  void union(String left, String right) {
    final rootLeft = find(left);
    final rootRight = find(right);
    if (rootLeft == rootRight) return;
    if (rootLeft.compareTo(rootRight) <= 0) {
      parent[rootRight] = rootLeft;
    } else {
      parent[rootLeft] = rootRight;
    }
  }

  bool isEffective(MergeDecision decision) {
    final ids = existingIds(decision);
    return ids.length >= 2 && identical(latest[ids.join('|')], decision);
  }

  bool isManual(MergeDecision decision) {
    final keep = decision.keepTxnId?.trim();
    return decision.merged &&
        isEffective(decision) &&
        keep != null &&
        keep.isNotEmpty;
  }

  for (final decision in decisions) {
    if (!isManual(decision)) continue;
    final ids = existingIds(decision);
    for (final id in ids) {
      parent.putIfAbsent(id, () => id);
    }
    for (var index = 1; index < ids.length; index++) {
      union(ids.first, ids[index]);
    }
  }

  final components = <String, List<String>>{};
  for (final id in parent.keys) {
    components.putIfAbsent(find(id), () => []).add(id);
  }

  final keepByRoot = <String, String>{};
  final overrideByRoot = <String, DateTime>{};
  for (final decision in decisions) {
    if (!isManual(decision)) continue;
    final keep = decision.keepTxnId!.trim();
    if (!parent.containsKey(keep)) continue;
    final root = find(existingIds(decision).first);
    keepByRoot[root] = keep;
    final override = decision.overrideTime;
    if (override != null) overrideByRoot[root] = override;
  }

  final groups = <_ManualMergeGroup>[];
  for (final ids in components.values) {
    if (ids.length < 2) continue;
    final members = [for (final id in ids) byId[id]!]..sort(_byTimeThenId);
    final root = find(ids.first);
    final keep = keepByRoot[root];
    groups.add(
      _ManualMergeGroup(
        members: members,
        keepTxnId: keep != null && ids.contains(keep) ? keep : null,
        overrideTime: overrideByRoot[root],
      ),
    );
  }
  groups.sort((a, b) => _byTimeThenId(a.members.first, b.members.first));
  return groups;
}

/// 人工合并保留用户选中的那笔的金额、账户、时间与说明，
/// 只把来源和平台取并集，避免把两条不同金额的流水再算一遍。
Txn _mergeManualGroup(
  List<Txn> members,
  String? keepTxnId, [
  DateTime? overrideTime,
]) {
  final survivor = members.firstWhere(
    (member) => member.id == keepTxnId,
    orElse: () => members.first,
  );
  return Txn(
    id: survivor.id,
    accountId: survivor.accountId,
    occurredAt: overrideTime ?? survivor.occurredAt,
    timeWindow: overrideTime == null
        ? survivor.timeWindow
        : TimeWindow.point(overrideTime),
    amountCents: survivor.amountCents,
    amountCandidatesCents: survivor.amountCandidatesCents,
    direction: survivor.direction,
    counterparty: survivor.counterparty,
    description: survivor.description,
    externalId:
        survivor.externalId ??
        _firstNonNull(members.map((member) => member.externalId)),
    status: survivor.status,
    flow: survivor.flow,
    sources: <TxnSource>{for (final member in members) ...member.sources},
    platforms: <TxnPlatform>{for (final member in members) ...member.platforms},
    groupId: survivor.groupId,
    rawId: survivor.rawId,
    rowIndex: survivor.rowIndex,
    layer: survivor.layer,
    matchTime: survivor.matchTime,
    parentExternalId:
        survivor.parentExternalId ??
        _firstNonNull(members.map((member) => member.parentExternalId)),
    channel: survivor.channel,
    accountInferred: members.every((member) => member.accountInferred),
    accountLocked: members.any((member) => member.accountLocked),
    billCategoryHint:
        survivor.billCategoryHint ??
        _firstNonNull(members.map((member) => member.billCategoryHint)),
    needsReview: members.any((member) => member.needsReview),
  );
}

MergeDecision? _decisionFor(List<Txn> members, List<MergeDecision> decisions) {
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

  /// 推断账户（通知、页面没读到扣款账户时的默认值）不覆盖账单给出的显式
  /// 账户；两边都没有显式账户时才保留 survivor 的推断值。
  final accountOwner = members.firstWhere(
    (member) => !member.accountInferred,
    orElse: () => survivor,
  );

  /// 合并后保留组内最窄的时间区间：账单的点比成功页的单边区间更可信。
  /// 旧记录没有区间时退回「谁标了显式时间用谁」。
  final timed =
      [
        for (final member in members)
          if (member.timeWindow != null) member,
      ]..sort((a, b) {
        final byWidth = a.timeWindow!.width.compareTo(b.timeWindow!.width);
        return byWidth != 0 ? byWidth : a.occurredAt.compareTo(b.occurredAt);
      });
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
    accountId: accountOwner.accountId,
    occurredAt: timed.isNotEmpty
        ? timed.first.occurredAt
        : (explicitTimes.isEmpty ? members : explicitTimes).first.occurredAt,
    timeWindow: _mergedTimeWindow(members),
    amountCents: survivor.amountCents,
    amountCandidatesCents: [
      for (final cents in {
        for (final member in members) ...member.amountCandidatesCents,
      })
        cents,
    ]..sort(),
    direction: survivor.direction,
    counterparty: explicitCounterparties.isNotEmpty
        ? explicitCounterparties.first
        : _firstNonEmpty(members.map((member) => member.counterparty)),
    description: _mergedDescription(members, provenance),
    externalId: _mergedExternalId(members),
    status: mergeStatusOf(members.map((member) => member.status)),
    flow: survivor.flow,
    sources: <TxnSource>{for (final member in members) ...member.sources},
    platforms: <TxnPlatform>{for (final member in members) ...member.platforms},
    groupId: survivor.groupId,
    rawId: survivor.rawId,
    rowIndex: survivor.rowIndex,
    layer: survivor.layer,
    matchTime: survivor.matchTime,
    parentExternalId:
        survivor.parentExternalId ??
        _firstNonNull(members.map((member) => member.parentExternalId)),
    channel: survivor.channel,
    accountInferred: members.every((member) => member.accountInferred),
    accountLocked: members.any((member) => member.accountLocked),
    billCategoryHint:
        survivor.billCategoryHint ??
        _firstNonNull(members.map((member) => member.billCategoryHint)),
    needsReview: members.any((member) => member.needsReview),
  );
}

String _firstNonEmpty(Iterable<String> values) =>
    values.firstWhere((value) => value.isNotEmpty, orElse: () => '');

/// 合并后的时间区间取成员交集，没有成员的区间时为空。
TimeWindow? _mergedTimeWindow(List<Txn> members) {
  TimeWindow? result;
  for (final member in members) {
    final window = member.timeWindow;
    if (window == null) continue;
    result = result == null ? window : (result.intersect(window) ?? result);
  }
  return result;
}

/// 账单来源的单号才能回查原始账单；页面 / 通知的单号只是入口。
const _billSources = {TxnSource.csv, TxnSource.pouch, TxnSource.marketplace};

/// 合并后优先保留账单单号；没有账单来源时才退回第一个非空单号。
String? _mergedExternalId(List<Txn> members) {
  for (final member in members) {
    if (!member.sources.any(_billSources.contains)) continue;
    final id = member.externalId;
    if (id != null && id.isNotEmpty) return id;
  }
  return _firstNonNull(members.map((member) => member.externalId));
}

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

String? _firstNonNull(Iterable<String?> values) => values.firstWhere(
  (value) => value != null && value.isNotEmpty,
  orElse: () => null,
);

final class LateMergeOutcome {
  const LateMergeOutcome({required this.txns, required this.survivorOf});

  final List<Txn> txns;
  final Map<String, String> survivorOf;
}

/// 把还没生效的人工合并补在最终流水列表上。
///
/// 手动记账、转账腿等流水是在自动合并之后才进账本的，`mergeTxns` 当时看不到
/// 它们，合并决定会被当成「成员不存在」跳过。导入匹配可能把账单行绑到这类
/// 流水上，所以等它们都进列表后再补一遍；已经合并掉的组只剩 survivor，
/// 成员数不足两条，会被自动跳过。
LateMergeOutcome applyLateConfirmedMerges(
  List<Txn> txns,
  List<MergeDecision> decisions, {
  Set<String> knownIds = const {},
}) {
  var list = [...txns]..sort(_byTimeThenId);
  final survivors = <String, String>{};
  for (final decision in decisions) {
    if (!decision.merged) continue;
    final byId = {for (final txn in list) txn.id: txn};
    final ids = [
      for (final id in decision.txnIds)
        if (byId.containsKey(id)) id,
    ]..sort();
    if (ids.length < 2) continue;
    // 这条决定在第一次合并时已经能看见全部成员，不归这里处理；
    // 否则会把当时刻意保留的两条（例如同单号金额冲突）再硬并一次。
    if (decision.txnIds.every(knownIds.contains) &&
        decision.txnIds.every(ids.contains)) {
      continue;
    }
    final members = [for (final id in ids) byId[id]!]..sort(_byTimeThenId);
    final keep = decision.keepTxnId != null && ids.contains(decision.keepTxnId)
        ? decision.keepTxnId
        : members.first.id;
    final merged = _mergeManualGroup(members, keep, decision.overrideTime);
    final memberIds = ids.toSet();
    list = [
      for (final txn in list)
        if (!memberIds.contains(txn.id)) txn,
      merged,
    ]..sort(_byTimeThenId);
    for (final id in ids) {
      survivors[id] = merged.id;
    }
  }
  return LateMergeOutcome(txns: list, survivorOf: survivors);
}
