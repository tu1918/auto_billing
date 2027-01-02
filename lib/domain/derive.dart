import '../core/money.dart';
import 'accounts.dart';
import 'derivation_config.dart';
import 'model/account_attribution.dart';
import 'model/category.dart';
import 'model/draft.dart';
import 'model/evidence.dart';
import 'model/ledger_view.dart';
import 'model/income_leverage.dart';
import 'model/op.dart';
import 'model/payment_path.dart';
import 'model/time_window.dart';
import 'model/wechat_transfer.dart';
import 'parser/registry.dart' show alipayParserVersion;
import 'rules/category_classify.dart';
import 'rules/classify.dart';
import 'rules/dedupe.dart';
import 'rules/gap.dart';
import 'rules/own_account.dart';
import 'rules/pairing.dart';
import 'rules/path_matching.dart';
import 'rules/party_book.dart';
import 'rules/transfer_chain.dart';
import 'rules/wechat_transfer_state.dart';

export 'accounts.dart';
export 'derivation_config.dart';

/// 注册之后算作自己资产的账户类型。花呗、信用卡是欠款，不在此列。
const _assetTypes = {
  AccountType.wechatWallet,
  AccountType.alipayWallet,
  AccountType.bankCard,
  AccountType.investment,
  AccountType.savingsPouch,
  AccountType.cash,
  AccountType.jdWallet,
  AccountType.meituanWallet,
  AccountType.douyinWallet,
};

/// 派生流水 id 的唯一口径：原始证据 id + 行号。
/// 导入时算出的 id 必须与这里一致，导入历史才能回指账本里的同一笔。
String txnIdOf(String rawId, int rowIndex) => 'txn:$rawId:$rowIndex';

TxnSource sourceOf(CaptureKind kind) => switch (kind) {
  CaptureKind.csvWechat || CaptureKind.csvAlipay => TxnSource.csv,
  CaptureKind.csvPouch => TxnSource.pouch,
  CaptureKind.csvJd ||
  CaptureKind.csvMeituan ||
  CaptureKind.csvDouyin => TxnSource.marketplace,
  CaptureKind.bankSms => TxnSource.sms,
  CaptureKind.wechatNotify || CaptureKind.alipayNotify => TxnSource.notify,
  CaptureKind.wechatPage || CaptureKind.alipayPage => TxnSource.page,
  CaptureKind.page || CaptureKind.paymentMethod => TxnSource.page,
};

/// 账单原文写的是真实商品/用途；通知、短信、页面只有模板文案。
bool _descriptionExplicitOf(TxnSource source) => switch (source) {
  TxnSource.csv || TxnSource.pouch || TxnSource.marketplace => true,
  TxnSource.notify ||
  TxnSource.sms ||
  TxnSource.page ||
  TxnSource.manual => false,
};

typedef _DraftEntry = ({
  String rawId,
  RawCaptured? raw,
  TxnDraft draft,
  TxnSource source,
  int parserVersion,
});

TxnPlatform? platformOf(CaptureKind? kind, {String? channel}) => switch (kind) {
  CaptureKind.csvWechat || CaptureKind.wechatNotify => TxnPlatform.wechat,
  CaptureKind.csvAlipay ||
  CaptureKind.csvPouch ||
  CaptureKind.alipayNotify => TxnPlatform.alipay,
  CaptureKind.csvJd => TxnPlatform.jd,
  CaptureKind.csvMeituan => TxnPlatform.meituan,
  CaptureKind.csvDouyin => TxnPlatform.douyin,
  CaptureKind.bankSms => TxnPlatform.bank,
  CaptureKind.wechatPage => TxnPlatform.wechat,
  CaptureKind.alipayPage => TxnPlatform.alipay,
  // 通用页面没有平台信息，改看页面解析出的渠道：iOS 截图与快捷指令
  // 都走这里，来源判断出支付宝/微信后流水下方的平台标签才显示得出来。
  CaptureKind.page => _platformOfChannel(channel),
  CaptureKind.paymentMethod => null,
  null => null,
};

TxnPlatform? _platformOfChannel(String? channel) =>
    switch (channel?.trim().toLowerCase()) {
      'wechat' => TxnPlatform.wechat,
      'alipay' => TxnPlatform.alipay,
      'jd' => TxnPlatform.jd,
      'meituan' => TxnPlatform.meituan,
      'douyin' => TxnPlatform.douyin,
      'bank' => TxnPlatform.bank,
      _ => null,
    };

/// 应用默认账户按渠道记；页面扩展没写渠道时退回包名。
String? appKeyOf(String? channel, CaptureKind? kind, Map<String, String> meta) {
  final named = channel?.trim();
  if (named != null && named.isNotEmpty) return named;
  final fromKind = switch (kind) {
    CaptureKind.wechatNotify ||
    CaptureKind.wechatPage ||
    CaptureKind.csvWechat => 'wechat',
    CaptureKind.alipayNotify ||
    CaptureKind.alipayPage ||
    CaptureKind.csvAlipay ||
    CaptureKind.csvPouch => 'alipay',
    CaptureKind.csvJd => 'jd',
    CaptureKind.csvMeituan => 'meituan',
    CaptureKind.csvDouyin => 'douyin',
    _ => null,
  };
  if (fromKind != null) return fromKind;
  final package = meta['package']?.trim();
  return package == null || package.isEmpty ? null : package;
}

FlowKind flowKindOfHint(FlowHint hint, Direction direction) => switch (hint) {
  FlowHint.transfer => FlowKind.transfer,
  FlowHint.yieldIncome => FlowKind.yieldIncome,
  FlowHint.investmentIn => FlowKind.investmentIn,
  FlowHint.investmentOut => FlowKind.investmentOut,
  FlowHint.none =>
    direction == Direction.outflow ? FlowKind.expense : FlowKind.income,
};

FlowKind flowKindOf(TxnDraft draft) =>
    flowKindOfHint(draft.flowHint, draft.direction);

/// 旧版支付宝解析器把所有「不计收支」都当成转账，小荷包付款的商户消费
/// 因此在界面上没有正负号。重新导入要密码、拿不到原文，所以对旧证据
/// 在派生时补一次纠正：没有流转动作词的按支出算。
/// 解析器版本升到 2 之后导入的数据已有分类信息，不再走这条兼容路径。
const _legacyAlipayTransferWords = [
  '充值',
  '提现',
  '转入',
  '转出',
  '还款',
  '转账',
  '退款',
  '申购',
  '赎回',
  '收益',
  '分红',
  '基金',
  '余额宝',
  '小荷包',
];

FlowHint _effectiveFlowHint(
  TxnDraft draft,
  CaptureKind? kind,
  int parserVersion,
) {
  if (kind != CaptureKind.csvAlipay) return draft.flowHint;
  if (parserVersion >= alipayParserVersion) return draft.flowHint;
  if (draft.flowHint != FlowHint.transfer) return draft.flowHint;
  final text = '${draft.description} ${draft.counterparty}';
  if (_legacyAlipayTransferWords.any(text.contains)) return FlowHint.transfer;
  return FlowHint.none;
}

/// 在对方的账户上找一条能对上这笔流水的腿。同单号最可靠；没有单号时
/// 看金额、方向与时间窗。多条候选时不算找到，也不补镜像，交给配对去判断。
({Txn? leg, bool ambiguous}) _counterpartLegOf(
  List<Txn> txns,
  Txn source,
  String accountId,
  Duration window,
  Set<String> deletedIds,
) {
  final onAccount = txns.where(
    (txn) =>
        txn.id != source.id &&
        txn.accountId == accountId &&
        !deletedIds.contains(txn.id),
  );
  final key = source.externalId;
  if (key != null && key.isNotEmpty) {
    final sameKey = onAccount.where((txn) => txn.externalId == key).toList();
    if (sameKey.length == 1) {
      final leg = sameKey.single;
      if (leg.amountCents == source.amountCents &&
          leg.direction != source.direction &&
          leg.isEffective) {
        return (leg: leg, ambiguous: false);
      }
      return (leg: null, ambiguous: true);
    }
    if (sameKey.length > 1) return (leg: null, ambiguous: true);
  }
  final nearby = onAccount
      .where(
        (txn) =>
            txn.amountCents == source.amountCents &&
            txn.direction != source.direction &&
            txn.isEffective &&
            txn.occurredAt.difference(source.occurredAt).abs() <= window,
      )
      .toList();
  if (nearby.length == 1) return (leg: nearby.single, ambiguous: false);
  return (leg: null, ambiguous: nearby.length > 1);
}

/// 手动确认的组没有显式两端，按组内第一条出账 / 入账腿补上。
TransferGroup _groupOf(List<String> ids, List<Txn> txns) {
  final byId = {for (final txn in txns) txn.id: txn};
  final members = [
    for (final id in ids)
      if (byId[id] != null) byId[id]!,
  ];
  final outgoing = members
      .where((txn) => txn.direction == Direction.outflow)
      .firstOrNull;
  final incoming = members
      .where((txn) => txn.direction == Direction.inflow)
      .firstOrNull;
  return TransferGroup(
    id: ids.first,
    txnIds: ids,
    confidence: 1,
    fromAccountId: outgoing?.accountId,
    toAccountId: incoming?.accountId,
  );
}

const _enrichmentWindow = Duration(minutes: 10);

bool _isDefaultPageAccount(String hint) => hint == '零钱' || hint == '支付宝余额';

bool _isTemplateDescription(String description) =>
    description == '支付页面' || description.endsWith('页面');

bool _weakEnrichmentMatch(TxnDraft base, TxnDraft enrichment) {
  if (enrichment.amountCents <= 0) return false;
  if (base.amountCents != enrichment.amountCents) return false;
  if (base.direction != enrichment.direction) return false;
  if (enrichment.channel != null &&
      base.channel != null &&
      enrichment.channel != base.channel) {
    return false;
  }
  // 两边都有置信时间区间时必须重叠：账单是点、成功页是单边区间，同一笔
  // 自然落在窗口里；不重叠就不补，避免把同额的另一笔订单号贴错。
  // 任一方没有区间（旧记录、补录兜底）时只走宽窗口。
  final baseWindow = base.effectiveTimeWindow;
  final enrichWindow = enrichment.effectiveTimeWindow;
  if (baseWindow != null && enrichWindow != null) {
    if (!baseWindow.compatible(enrichWindow)) return false;
  } else if (base.occurredAt.difference(enrichment.occurredAt).abs() >
      _enrichmentWindow) {
    return false;
  }
  if (base.accountHint != enrichment.accountHint &&
      !_isDefaultPageAccount(base.accountHint)) {
    return false;
  }
  return true;
}

/// 补充证据只找唯一的目标：同一 visit、同一单号，或金额/方向/渠道/时间窗
/// 都唯一对得上的那一笔。找不到或有歧义就不动，绝不猜。
int? _enrichmentTargetIndex(List<_DraftEntry> bases, TxnDraft enrichment) {
  final visitId = enrichment.visitId;
  if (visitId != null && visitId.isNotEmpty) {
    final sameVisit = [
      for (var index = 0; index < bases.length; index++)
        if (bases[index].draft.visitId == visitId) index,
    ];
    if (sameVisit.length == 1) return sameVisit.single;
    if (sameVisit.length > 1) {
      final orderId = enrichment.externalId;
      if (orderId == null || orderId.isEmpty) return null;
      final sameOrder = [
        for (final index in sameVisit)
          if (bases[index].draft.externalId == orderId) index,
      ];
      return sameOrder.length == 1 ? sameOrder.single : null;
    }
    // 基准记录来自旧版本、没有 visitId 时，继续按单号找。
  }

  final orderId = enrichment.externalId;
  if (orderId != null && orderId.isNotEmpty) {
    final sameOrder = [
      for (var index = 0; index < bases.length; index++)
        if (bases[index].draft.externalId == orderId) index,
    ];
    if (sameOrder.length == 1) return sameOrder.single;
    if (sameOrder.isNotEmpty) return null;
    if (visitId != null && visitId.isNotEmpty) return null;
  } else if (visitId != null && visitId.isNotEmpty) {
    return null;
  }

  final candidates = [
    for (var index = 0; index < bases.length; index++)
      if (_weakEnrichmentMatch(bases[index].draft, enrichment)) index,
  ];
  return candidates.length == 1 ? candidates.single : null;
}

/// 只补缺的字段：单号、显式时间、更具体的账户/对方/说明。
/// 金额、方向、状态永远以原流水为准。
TxnDraft _applyEnrichment(TxnDraft base, TxnDraft enrichment) {
  final useTime =
      base.effectiveTimeWindow == null &&
      enrichment.effectiveTimeWindow != null;
  final useCounterparty =
      (base.counterparty.isEmpty || !base.counterpartyExplicit) &&
      enrichment.counterparty.isNotEmpty;
  final useAccount =
      base.flowHint == FlowHint.none &&
      enrichment.accountHint.isNotEmpty &&
      enrichment.accountHint != base.accountHint &&
      (base.accountHint.isEmpty || _isDefaultPageAccount(base.accountHint));
  final useDescription =
      _isTemplateDescription(base.description) &&
      enrichment.description.isNotEmpty &&
      !_isTemplateDescription(enrichment.description);
  final baseExternalId = base.externalId;
  return TxnDraft(
    accountHint: useAccount ? enrichment.accountHint : base.accountHint,
    occurredAt: useTime ? enrichment.occurredAt : base.occurredAt,
    timeWindow: useTime ? enrichment.timeWindow : base.timeWindow,
    amountCents: base.amountCents,
    direction: base.direction,
    counterparty: useCounterparty ? enrichment.counterparty : base.counterparty,
    description: useDescription ? enrichment.description : base.description,
    externalId: baseExternalId == null || baseExternalId.isEmpty
        ? enrichment.externalId
        : baseExternalId,
    status: base.status,
    flowHint: base.flowHint,
    rowIndex: base.rowIndex,
    timeExplicit: base.timeExplicit || useTime,
    counterpartyExplicit:
        base.counterpartyExplicit ||
        (useCounterparty && enrichment.counterpartyExplicit),
    layer: base.layer,
    matchTime: base.matchTime ?? enrichment.matchTime,
    parentExternalId: base.parentExternalId ?? enrichment.parentExternalId,
    channel: base.channel ?? enrichment.channel,
    visitId: base.visitId ?? enrichment.visitId,
    categoryHint: base.categoryHint ?? enrichment.categoryHint,
  );
}

LedgerView derive(
  Evidence evidence, [
  DerivationConfig config = const DerivationConfig(),
]) {
  final rawClaims = <String, AccountClaimed>{};
  final deletedAccounts = <String>{};
  final merges = <String, String>{};
  final deleted = <String>{};
  final reviewedAt = <String, DateTime>{};
  final deletedAt = <String, DateTime>{};
  final fieldLocks = <FieldLocked>[];
  final confirmedGroups = <List<String>>[];
  final rejectedId = <String>{};
  final adjustments = <AdjustmentAdded>[];
  TotalFundsBaselineSet? fundsBaseline;
  IncomeLeverageLimitSet? leverageLimit;
  final borrowedOps = <Borrowed>[];
  final repayOps = <BorrowRepaid>[];
  final manualTxns = <TxnAdded>[];
  final transferOps = <TransferAdded>[];
  final transferMarks = <TxnTransferMarked>[];
  final mergeDecisions = <MergeDecision>[];
  String mergeKeyOf(Iterable<String> ids) =>
      (ids.toList()..sort()).join('\u0000');
  final confirmedPaths = <PathLinked>[];
  final rejectedPathIds = <String>{};
  final claimedBorrowIds = <String>{};
  final estimatedLossByBorrowId = <String, int>{};
  final writtenOffBorrows = <BorrowWrittenOff>[];
  final cancelledBorrowIds = <String>{};

  /// 智能还款计划占用的负债账户；消费归入计划后流水的核算账户就在这里面。
  final repaymentPlanAccounts = <String>{};
  final transferEventRaws = <String>{
    for (final decision in evidence.decisions)
      if (decision is WechatTransferEvent) decision.sourceRawId,
  };

  for (final decision in evidence.decisions) {
    switch (decision) {
      case AccountClaimed():
        rawClaims[decision.accountId] = decision;
        deletedAccounts.remove(decision.accountId);
      case AccountMerged():
        merges[decision.fromAccountId] = decision.intoAccountId;
      case AccountDeleted():
        // 保留注册记录，好让账户名继续出现在流水上；最后统一标记为已删除。
        deletedAccounts.add(decision.accountId);
      case TxnDeleted():
        deleted.add(decision.txnId);
        deletedAt[decision.txnId] = decision.recordedAt;
      case TxnRestored():
        deleted.remove(decision.txnId);
        deletedAt.remove(decision.txnId);
      case TxnReviewCompleted():
        final previous = reviewedAt[decision.txnId];
        if (previous == null || decision.recordedAt.isAfter(previous)) {
          reviewedAt[decision.txnId] = decision.recordedAt;
        }
      case FieldLocked():
        fieldLocks.add(decision);
      case TransferConfirmed():
        confirmedGroups.add(decision.txnIds);
      case TransferRejected():
        rejectedId.addAll(decision.txnIds);
      case AdjustmentAdded():
        adjustments.add(decision);
      case TotalFundsBaselineSet():
        fundsBaseline = decision;
      case IncomeLeverageLimitSet():
        leverageLimit = decision;
      case Borrowed():
        borrowedOps.add(decision);
      case BorrowRepaid():
        repayOps.add(decision);
      case TxnAdded():
        manualTxns.add(decision);
      case TransferAdded():
        transferOps.add(decision);
      case TxnTransferMarked():
        transferMarks.add(decision);
      case TxnMergeConfirmed():
        final key = mergeKeyOf(decision.txnIds);
        mergeDecisions.removeWhere((item) => mergeKeyOf(item.txnIds) == key);
        mergeDecisions.add(
          MergeDecision(
            txnIds: decision.txnIds,
            merged: true,
            keepTxnId: decision.keepTxnId,
            overrideTime: decision.overrideTime,
          ),
        );
      case TxnMergeRejected():
        final key = mergeKeyOf(decision.txnIds);
        mergeDecisions.removeWhere((item) => mergeKeyOf(item.txnIds) == key);
        mergeDecisions.add(
          MergeDecision(txnIds: decision.txnIds, merged: false),
        );
      case TxnMergeSplit():
        final key = mergeKeyOf(decision.txnIds);
        mergeDecisions.removeWhere((item) => mergeKeyOf(item.txnIds) == key);
      case PathLinked():
        confirmedPaths.add(decision);
      case PathRejected():
        rejectedPathIds.addAll(decision.txnIds);
      case BorrowClaimed():
        claimedBorrowIds.add(decision.borrowId);
      case BorrowLossEstimated():
        estimatedLossByBorrowId[decision.borrowId] =
            decision.estimatedLossCents;
      case BorrowWrittenOff():
        writtenOffBorrows.add(decision);
      case BorrowCancelled():
        cancelledBorrowIds.add(decision.borrowId);
      case SmartRepaymentPlanConfigured():
        repaymentPlanAccounts.add(decision.accountId);
      default:
        break;
    }
  }

  /// 隐式别名：同一资金位置在账单里的不同写法。显式 AccountMerged
  /// 优先于隐式别名，最终都落到同一个逻辑账户 id。
  final aliases = <String, String>{};
  for (final entry in evidence.parsedByRaw.entries) {
    final source = evidence.raws[entry.key]?.source;
    for (final draft in entry.value.drafts) {
      if (draft.enrichmentOnly) continue;
      final rawId = accountIdOf(draft.accountHint);
      final canonicalId = accountIdOf(
        canonicalAccountHint(draft.accountHint, source: source),
      );
      if (rawId != canonicalId) aliases[rawId] = canonicalId;
    }
  }

  String resolve(String accountId) {
    var current = accountId;
    final seen = <String>{current};
    while (true) {
      final next = merges[current] ?? aliases[current];
      if (next == null || next == current || !seen.add(next)) break;
      current = next;
    }
    return current;
  }

  /// 注册跟着逻辑实体走：合并之后仍然认得出来。
  /// 目标账户自己有注册记录时优先于被合并账户，避免合并方向不同导致
  /// 名称与期初余额随机变化。
  final claims = <String, AccountClaimed>{};
  for (final entry in rawClaims.entries) {
    final accountId = resolve(entry.key);
    if (entry.key == accountId || !claims.containsKey(accountId)) {
      claims[accountId] = entry.value;
    }
  }

  final repaidById = <String, int>{};
  final repayEventsById = <String, List<BorrowRepaid>>{};
  for (final op in repayOps) {
    repaidById[op.borrowId] = (repaidById[op.borrowId] ?? 0) + op.amountCents;
    repayEventsById.putIfAbsent(op.borrowId, () => []).add(op);
  }

  final writtenOffById = <String, int>{};
  for (final op in writtenOffBorrows) {
    writtenOffById[op.borrowId] =
        (writtenOffById[op.borrowId] ?? 0) + op.amountCents;
  }

  final settlementsById = <String, List<BorrowSettlement>>{};
  for (final entry in repayEventsById.entries) {
    settlementsById[entry.key] = [
      for (final op in entry.value)
        BorrowSettlement(
          amountCents: op.amountCents,
          settledAt: op.settledAt ?? op.recordedAt,
          txnId: op.txnId == null || op.txnId!.isEmpty ? null : op.txnId,
        ),
    ];
  }

  final categoryTree = categoryTreeOf(evidence.decisions);
  final partyBook = partyBookOf(evidence.decisions);

  /// 一笔资金转移是一条逻辑记录：删掉任意一侧，两侧一起消失。
  bool transferDeleted(TransferAdded op) =>
      deleted.contains('transfer:${op.id}:out') ||
      deleted.contains('transfer:${op.id}:in');

  int compareBorrows(Borrow a, Borrow b) {
    final aDue = a.dueAt;
    final bDue = b.dueAt;
    if (aDue == null || bDue == null) {
      if (aDue != null) return -1;
      if (bDue != null) return 1;
      return a.id.compareTo(b.id);
    }
    final byDue = aDue.compareTo(bDue);
    return byDue != 0 ? byDue : a.id.compareTo(b.id);
  }

  final borrows = <Borrow>[
    for (final op in borrowedOps)
      Borrow(
        id: op.id,
        fromAccountId: op.fromAccountId == null
            ? null
            : resolve(op.fromAccountId!),
        toAccountId: op.toAccountId == null ? null : resolve(op.toAccountId!),
        amountCents: op.amountCents,
        borrowedAt: op.borrowedAt ?? op.recordedAt,
        dueAt: op.dueAt,
        reason: op.reason,
        repaidCents: repaidById[op.id] ?? 0,
        advanceKind: op.advanceKind,
        originTxnId: op.originTxnId,
        externalParty: op.externalParty,
        claimStatus:
            claimedBorrowIds.contains(op.id) ||
                op.claimStatus == AdvanceClaimStatus.pending
            ? AdvanceClaimStatus.pending
            : AdvanceClaimStatus.none,
        settleToOrigin: op.settleToOrigin,
        writtenOffCents: writtenOffById[op.id] ?? 0,
        estimatedLossCents: estimatedLossByBorrowId[op.id] ?? 0,
        settlements: settlementsById[op.id] ?? const [],
        cancelled: cancelledBorrowIds.contains(op.id),
        budgetId: op.budgetId,
      ),

    /// 资金转移勾选「需要补回」后，转出侧待补入、转入侧待补出。
    /// 转移本身已经动了余额，欠条只负责记这笔钱还没补回去。
    for (final op in transferOps)
      if (op.needsRepay && !transferDeleted(op))
        Borrow(
          id: 'transfer:${op.id}',
          fromAccountId: resolve(
            accountIdOf(canonicalAccountHint(op.fromAccountHint)),
          ),
          toAccountId: resolve(
            accountIdOf(canonicalAccountHint(op.toAccountHint)),
          ),
          amountCents: op.amountCents,
          borrowedAt: op.occurredAt,
          dueAt: null,
          reason: '资金转移',
          repaidCents: repaidById['transfer:${op.id}'] ?? 0,
          advanceKind: AdvanceKind.internalTransfer,
          originTxnId: 'transfer:${op.id}:out',
          settleToOrigin: true,
          writtenOffCents: writtenOffById['transfer:${op.id}'] ?? 0,
          settlements: settlementsById['transfer:${op.id}'] ?? const [],
          cancelled: cancelledBorrowIds.contains('transfer:${op.id}'),
        ),
  ]..sort(compareBorrows);

  final accounts = <String, Account>{};
  final rawTxns = <Txn>[];
  final provenance = <String, DraftProvenance>{};
  final accountTracking = config.accountTrackingEnabled;

  /// 账单里的显式标记（如支付宝「不计收支」）优先于关键词推断。
  final explicitFlows = <String, FlowKind>{};

  /// 页面补充证据（展开后的结果页、详情页）只贴字段，不自己成流水。
  /// 先按 visitId、单号、金额+时间窗找唯一的目标；找不到或有歧义就不动。
  final parsedEntries = <_DraftEntry>[
    for (final entry in evidence.parsedByRaw.entries)
      if (!transferEventRaws.contains(entry.key))
        for (final draft in entry.value.drafts)
          (
            rawId: entry.key,
            raw: evidence.raws[entry.key],
            draft: draft,
            source: evidence.raws[entry.key] == null
                ? TxnSource.csv
                : sourceOf(evidence.raws[entry.key]!.source),
            parserVersion: entry.value.parserVersion,
          ),
  ];
  final enrichments =
      [
        for (final item in parsedEntries)
          if (item.draft.enrichmentOnly) item,
      ]..sort((left, right) {
        final leftAt = left.raw?.recordedAt ?? left.draft.occurredAt;
        final rightAt = right.raw?.recordedAt ?? right.draft.occurredAt;
        final byTime = leftAt.compareTo(rightAt);
        if (byTime != 0) return byTime;
        final byRaw = left.rawId.compareTo(right.rawId);
        return byRaw != 0
            ? byRaw
            : left.draft.rowIndex.compareTo(right.draft.rowIndex);
      });
  final baseEntries = [
    for (final item in parsedEntries)
      if (!item.draft.enrichmentOnly) item,
  ];
  for (final enrichment in enrichments) {
    final index = _enrichmentTargetIndex(baseEntries, enrichment.draft);
    if (index == null) continue;
    baseEntries[index] = (
      rawId: baseEntries[index].rawId,
      raw: baseEntries[index].raw,
      draft: _applyEnrichment(baseEntries[index].draft, enrichment.draft),
      source: baseEntries[index].source,
      parserVersion: baseEntries[index].parserVersion,
    );
  }

  for (final entry in baseEntries) {
    final raw = entry.raw;
    final source = entry.source;
    final draft = entry.draft;
    {
      final appKey = appKeyOf(
        draft.channel,
        raw?.source,
        raw?.meta ?? const {},
      );
      final configured = appKey == null
          ? null
          : config.appDefaultAccounts[appKey]?.trim();
      final useConfigured =
          draft.accountInferred && configured != null && configured.isNotEmpty;
      final String? accountId = accountTracking
          ? useConfigured
                ? resolve(configured)
                : resolve(accountIdOf(draft.accountHint))
          : null;
      final String? hint = accountId == null
          ? null
          : useConfigured
          ? (claims[accountId]?.name ?? accountId.replaceFirst('acct:', ''))
          : canonicalAccountHint(draft.accountHint, source: raw?.source);
      final platform = platformOf(raw?.source, channel: draft.channel);
      if (accountId != null && hint != null) {
        accounts.putIfAbsent(accountId, () {
          final claim = claims[accountId];
          return Account(
            id: accountId,
            displayName: claim?.name ?? hint,
            type: claim?.type ?? accountTypeOf(hint),
            claimed: claim != null,
            openingBalanceCents: claim?.openingBalanceCents ?? 0,
            openingBalanceAt: claim?.recordedAt,
            countsAsAsset: claim != null && _assetTypes.contains(claim.type),
          );
        });
      }
      final txnId = txnIdOf(entry.rawId, draft.rowIndex);
      provenance[txnId] = DraftProvenance(
        timeExplicit: draft.timeExplicit,
        counterpartyExplicit: draft.counterpartyExplicit,
        descriptionExplicit: _descriptionExplicitOf(source),
      );
      final draftFlow = _effectiveFlowHint(
        draft,
        raw?.source,
        entry.parserVersion,
      );
      if (draftFlow != FlowHint.none) {
        explicitFlows[txnId] = flowKindOfHint(draftFlow, draft.direction);
      }
      rawTxns.add(
        Txn(
          id: txnId,
          accountId: accountId,
          occurredAt: draft.occurredAt,
          timeWindow: draft.effectiveTimeWindow,
          amountCents: draft.amountCents,
          amountCandidatesCents: draft.amountCandidatesCents,
          direction: draft.direction,
          counterparty: draft.counterparty,
          description: draft.description,
          externalId: draft.externalId,
          status: draft.status,
          flow: flowKindOfHint(draftFlow, draft.direction),
          sources: {source},
          platforms: platform == null ? const {} : {platform},
          groupId: null,
          rawId: entry.rawId,
          rowIndex: draft.rowIndex,
          layer: draft.layer,
          matchTime: draft.matchTime,
          parentExternalId: draft.parentExternalId,
          channel: draft.channel,
          accountInferred: accountTracking && draft.accountInferred,
          billCategoryHint: draft.categoryHint,
          needsReview: raw?.meta['manual'] == 'true' || draft.needsAmountChoice,
        ),
      );
    }
  }

  /// 注册过的账户即使没有任何流水也要存在：用户可能只录入余额
  /// （例如只有余额、没有流水的零钱通）。
  if (accountTracking) {
    for (final entry in claims.entries) {
      final claim = entry.value;
      accounts.putIfAbsent(
        entry.key,
        () => Account(
          id: entry.key,
          displayName: claim.name,
          type: claim.type,
          claimed: true,
          openingBalanceCents: claim.openingBalanceCents,
          openingBalanceAt: claim.recordedAt,
          countsAsAsset: _assetTypes.contains(claim.type),
        ),
      );
    }
  }

  final wechatTransfers = resolveWechatTransfers(evidence.decisions);

  String ensureTransferAccount(String hint) {
    final canonical = canonicalAccountHint(hint);
    final accountId = resolve(accountIdOf(canonical));
    accounts.putIfAbsent(
      accountId,
      () => Account(
        id: accountId,
        displayName: canonical,
        type: accountTypeOf(canonical),
        claimed: false,
        openingBalanceCents: 0,
        countsAsAsset: false,
      ),
    );
    return accountId;
  }

  /// 转账前确认页观察到的账户也是账户来源：没有对应账户时先建为未注册，
  /// 注册后才计入资产。
  if (accountTracking) {
    for (final intent in wechatTransfers.intents) {
      final hint = intent.accountHint;
      if (hint == null || hint.trim().isEmpty) continue;
      ensureTransferAccount(hint);
    }
  }

  TxnStatus transferStatusOf(WechatTransferEventKind state) => switch (state) {
    WechatTransferEventKind.initiated => TxnStatus.pending,
    WechatTransferEventKind.confirmed ||
    WechatTransferEventKind.intent => TxnStatus.ok,
    WechatTransferEventKind.refunded ||
    WechatTransferEventKind.expired => TxnStatus.refunded,
  };

  /// 微信转账在合并之前生成自己的流水：待确认支出照常计入支出与余额，
  /// 退还/过期再补一条反向流入，两条都标 refunded，净额为零。
  /// 账户或金额缺省的转账只留在收件箱，不入账。
  for (final transfer in wechatTransfers.transfers) {
    final hint = transfer.accountHint;
    final amountCents = transfer.amountCents;
    if (hint == null || hint.trim().isEmpty || amountCents == null) continue;

    final accountId = accountTracking ? ensureTransferAccount(hint) : null;
    final status = transferStatusOf(transfer.state);
    final originalId = wechatTransferTxnId(transfer.transferId);
    explicitFlows[originalId] = FlowKind.expense;
    rawTxns.add(
      Txn(
        id: originalId,
        accountId: accountId,
        occurredAt: transfer.occurredAt,
        amountCents: amountCents,
        direction: Direction.outflow,
        counterparty: transfer.counterparty,
        description: '微信转账',
        externalId: null,
        status: status,
        flow: FlowKind.expense,
        sources: const {TxnSource.page},
        platforms: const {TxnPlatform.wechat},
        groupId: null,
        rawId: transfer.sourceRawId,
        rowIndex: 0,
        layer: PaymentLayer.payment,
        channel: 'wechat',
      ),
    );

    if (status != TxnStatus.refunded) continue;
    final refundId = wechatTransferTxnId(transfer.transferId, refund: true);
    final refundHint = transfer.refundAccountHint;
    final refundAccountId = !accountTracking
        ? null
        : refundHint == null || refundHint.trim().isEmpty
        ? accountId
        : ensureTransferAccount(refundHint);
    explicitFlows[refundId] = FlowKind.expense;
    rawTxns.add(
      Txn(
        id: refundId,
        accountId: refundAccountId,
        occurredAt: transfer.refundedAt ?? transfer.occurredAt,
        amountCents: amountCents,
        direction: Direction.inflow,
        counterparty: transfer.counterparty,
        description: '微信转账退还',
        externalId: null,
        status: TxnStatus.refunded,
        flow: FlowKind.expense,
        sources: const {TxnSource.page},
        platforms: const {TxnPlatform.wechat},
        groupId: null,
        rawId: transfer.sourceRawId,
        rowIndex: 0,
        layer: PaymentLayer.payment,
        channel: 'wechat',
      ),
    );
  }

  final mergeOutcome = mergeTxns(
    rawTxns,
    config: config,
    provenance: provenance,
    decisions: mergeDecisions,
  );
  // 显式标记跟着 survivor 走：被吸收那行的「转账/不计收支」不能丢，
  // 否则分类只能靠关键词猜。
  for (final entry in mergeOutcome.survivorOf.entries) {
    final flow = explicitFlows[entry.key];
    if (flow != null) explicitFlows.putIfAbsent(entry.value, () => flow);
  }

  final survivorMap = <String, String>{...mergeOutcome.survivorOf};
  String survivorId(String txnId) => survivorMap[txnId] ?? txnId;

  /// 删除过的组以最后一次删除的时间为界：删除前写下的复核和字段锁属于
  /// 上一个周期，删除后仍有效的决定才属于当前周期。
  final deletedAtBySurvivor = <String, DateTime>{};
  for (final entry in deletedAt.entries) {
    final survivor = survivorId(entry.key);
    final previous = deletedAtBySurvivor[survivor];
    if (previous == null || entry.value.isAfter(previous)) {
      deletedAtBySurvivor[survivor] = entry.value;
    }
  }

  /// 删除的是当时可见的合并结果。删除后若又有另一份原文并入同一组，
  /// 说明用户重新识别了这笔；同一 raw 的解析重放不算新证据。
  final deletedIds = <String>{};
  for (final entry in deletedAt.entries) {
    final survivor = survivorId(entry.key);
    final deletedTxn = rawTxns.where((txn) => txn.id == entry.key).firstOrNull;
    final revived =
        deletedTxn != null &&
        rawTxns.any((txn) {
          if (txn.rawId == deletedTxn.rawId || survivorId(txn.id) != survivor) {
            return false;
          }
          final raw = evidence.raws[txn.rawId];
          return raw != null && !raw.recordedAt.isBefore(entry.value);
        });
    if (!revived) deletedIds.add(survivor);
  }

  /// 隐藏的删除组不采纳任何决定；由新证据复活的组只丢弃删除前的旧决定。
  bool clearedByDeletion(String txnId, DateTime at) {
    final survivor = survivorId(txnId);
    if (deletedIds.contains(survivor)) return true;
    final cutoff = deletedAtBySurvivor[survivor];
    return cutoff != null && !at.isAfter(cutoff);
  }

  /// 字段锁跟着 survivor 走，按用户决定的先后顺序覆盖：后写的那次生效。
  final corrections = <String, Map<String, Object?>>{};
  for (final lock in fieldLocks) {
    if (clearedByDeletion(lock.txnId, lock.recordedAt)) continue;
    corrections.putIfAbsent(survivorId(lock.txnId), () => {})[lock.field] =
        lock.value;
  }

  /// 同一笔付款被反复截图识别时，这几条记录会并成一组，界面上只剩一条。
  /// 组里只要有一份已经被人工复核过，整组就算复核过：否则那些合进来的
  /// 重复记录会把待入账卡片一直钉住，而它们在界面上又看不到，用户按
  /// 多少次「入账」都清不掉。
  final reviewedSurvivors = <String>{
    for (final entry in reviewedAt.entries)
      if (!clearedByDeletion(entry.key, entry.value)) survivorId(entry.key),
  };

  final merged = mergeOutcome.txns;
  final classified = merged
      .where((txn) => !deletedIds.contains(txn.id))
      .map(
        (txn) => txn.copyWith(
          flow: explicitFlows[txn.id] ?? classify(txn),
          needsReview: reviewedSurvivors.contains(txn.id)
              ? false
              : txn.needsReview,
        ),
      )
      .toList();

  Txn withCorrections(Txn txn) {
    final patch = corrections[txn.id];
    if (patch == null) return txn;
    final lockedFlow = switch (patch['flow']) {
      final String name => FlowKind.values.asNameMap()[name],
      _ => null,
    };
    // 手动把流水改成收入 / 支出时，方向跟着翻，金额符号与账户余额才一致。
    // 「不计入」只影响统计口径，钱的方向仍保留原样。
    final direction = switch (lockedFlow) {
      FlowKind.income => Direction.inflow,
      FlowKind.expense => Direction.outflow,
      _ => txn.direction,
    };
    final lockedAccountId = switch (patch['accountId']) {
      final String id => resolve(id),
      _ => null,
    };
    final lockedAmountCents = switch (patch['amountCents']) {
      final int cents => cents,
      _ => txn.amountCents,
    };
    final lockedOccurredAt = switch (patch['occurredAt']) {
      final String raw => DateTime.tryParse(raw),
      final DateTime at => at,
      _ => null,
    };
    final accountId = lockedAccountId ?? txn.accountId;
    if (accountId != null && accountId != txn.accountId) {
      accounts.putIfAbsent(
        accountId,
        () => Account(
          id: accountId,
          displayName: accountId.replaceFirst('acct:', ''),
          type: accountTypeOf(accountId),
          claimed: false,
          openingBalanceCents: 0,
          countsAsAsset: false,
        ),
      );
    }
    return Txn(
      id: txn.id,
      accountId: accountId,
      occurredAt: lockedOccurredAt ?? txn.occurredAt,
      timeWindow: lockedOccurredAt == null
          ? txn.timeWindow
          : TimeWindow.point(lockedOccurredAt),
      amountCents: lockedAmountCents,
      amountCandidatesCents: txn.amountCandidatesCents,
      direction: direction,
      counterparty: patch['counterparty'] as String? ?? txn.counterparty,
      description: patch['description'] as String? ?? txn.description,
      title: patch['title'] as String? ?? txn.title,
      externalId: txn.externalId,
      status: txn.status,
      flow: lockedFlow ?? txn.flow,
      sources: txn.sources,
      platforms: txn.platforms,
      groupId: txn.groupId,
      rawId: txn.rawId,
      rowIndex: txn.rowIndex,
      layer: txn.layer,
      matchTime: txn.matchTime,
      parentExternalId: txn.parentExternalId,
      channel: txn.channel,
      statFlow: txn.statFlow,
      accountInferred: txn.accountInferred,
      accountLocked: lockedAccountId != null || txn.accountLocked,
      billCategoryHint: txn.billCategoryHint,
      categoryId: txn.categoryId,
      categoryPath: txn.categoryPath,
      categorySource: txn.categorySource,
      advanceId: txn.advanceId,
      advanceRole: txn.advanceRole,
      advanceKind: txn.advanceKind,
      advanceState: txn.advanceState,
      // 手动「不计入」原本不动余额；用户把它改成支出 / 收入后要恢复影响余额。
      affectsBalance: lockedFlow != null && lockedFlow != FlowKind.excluded
          ? true
          : txn.affectsBalance,
      needsReview: txn.needsReview,
    );
  }

  final txns = classified.map(withCorrections).toList();

  /// 用户已经明确指定过转账两端（手动标记或确认成组）的流水，不再按
  /// 对方账户自动补镜像，避免自动判断与用户决定打架。
  final userDecidedTransferIds = <String>{
    for (final mark in transferMarks) survivorId(mark.txnId),
    for (final ids in confirmedGroups) ...ids.map(survivorId),
  };

  /// 识别成资金转移、对侧还没有真实流水时补的镜像腿：两条腿由派生层
  /// 一起生成，直接成一组，不再交给配对按金额与关键词去猜。
  final mirrorGroups = <TransferGroup>[];

  /// 对方能对上自己的账户时，这笔钱就是账户之间挪动。已有对侧真实流水
  /// （例如小荷包自己导出的明细）就直接交给配对成组；没有就补一条镜像腿，
  /// 让小荷包、银行卡等账户的余额同时成立。
  if (accountTracking) {
    for (final txn in List<Txn>.of(txns)) {
      if (!txn.isEffective) continue;
      if (userDecidedTransferIds.contains(txn.id)) continue;
      final lockedFlow = corrections[txn.id]?['flow'];
      if (lockedFlow != null && lockedFlow != FlowKind.transfer.name) continue;

      final own = ownAccountOf(txn, accounts, resolve);
      if (own == null) continue;

      final index = txns.indexWhere((item) => item.id == txn.id);
      if (index < 0) continue;
      if (txn.flow != FlowKind.transfer) {
        txns[index] = txns[index].copyWith(flow: FlowKind.transfer);
      }

      final counterpart = _counterpartLegOf(
        txns,
        txn,
        own.accountId,
        config.mergeWindow,
        deletedIds,
      );
      if (counterpart.leg != null || counterpart.ambiguous) continue;

      final mirrorId = own.type == AccountType.savingsPouch
          ? 'pouch:${txn.id}'
          : 'auto:${txn.id}';
      final groupId = own.type == AccountType.savingsPouch
          ? 'pouch-group:${txn.id}'
          : 'auto-group:${txn.id}';
      if (deletedIds.contains(mirrorId)) continue;
      if (txns.any((item) => item.id == mirrorId)) continue;
      // 用户拒绝过这对自动配对，就不要每次重算再合上。
      if (rejectedId.contains(txn.id) || rejectedId.contains(mirrorId))
        continue;

      accounts.putIfAbsent(
        own.accountId,
        () => Account(
          id: own.accountId,
          displayName: own.displayName,
          type: own.type,
          claimed: false,
          openingBalanceCents: 0,
          countsAsAsset: false,
        ),
      );

      txns[index] = txns[index].copyWith(groupId: groupId);
      txns.add(
        Txn(
          id: mirrorId,
          accountId: own.accountId,
          occurredAt: txn.occurredAt,
          timeWindow: txn.timeWindow,
          amountCents: txn.amountCents,
          direction: txn.direction == Direction.outflow
              ? Direction.inflow
              : Direction.outflow,
          counterparty: accounts[txn.accountId]?.displayName ?? '',
          description: txn.description,
          externalId: txn.externalId,
          status: txn.status,
          flow: FlowKind.transfer,
          sources: txn.sources,
          platforms: txn.platforms,
          groupId: groupId,
          rawId: txn.rawId,
          rowIndex: txn.rowIndex,
          layer: PaymentLayer.leg,
          matchTime: txn.matchTime,
          parentExternalId: txn.parentExternalId,
          channel: txn.channel,
        ),
      );
      mirrorGroups.add(
        TransferGroup(
          id: groupId,
          txnIds: [txn.id, mirrorId],
          confidence: 1,
          fromAccountId: txn.direction == Direction.outflow
              ? txn.accountId
              : own.accountId,
          toAccountId: txn.direction == Direction.outflow
              ? own.accountId
              : txn.accountId,
        ),
      );
    }
  }

  /// 配对必须放在补齐小荷包对侧之后：否则「小荷包-转出到余额」的余额侧
  /// 会跟同一时段、同金额的银行卡微信转账配成一对，真正的两侧反而落单。
  /// 已经成组的镜像腿不再参与配对，避免同一对腿被重复分组。
  final pairing = accountTracking
      ? pairTransfers(
          txns
              .where(
                (txn) => txn.groupId == null && !rejectedId.contains(txn.id),
              )
              .toList(),
          config,
        )
      : const PairingResult(groups: [], pending: []);

  final groups = <TransferGroup>[...mirrorGroups, ...pairing.groups];
  final protectedGroupIds = <String>{};
  final protectedTxnIds = <String>{};
  for (final ids in confirmedGroups) {
    final sorted = [...ids]..sort();
    final group = _groupOf(sorted, txns);
    groups.add(group);
    protectedGroupIds.add(group.id);
    protectedTxnIds.addAll(sorted);
  }

  final groupByTxn = <String, TransferGroup>{};
  for (final group in groups) {
    for (final id in group.txnIds) {
      groupByTxn[id] = group;
    }
  }
  for (var i = 0; i < txns.length; i++) {
    final group = groupByTxn[txns[i].id];
    if (group == null) continue;
    txns[i] = txns[i].copyWith(groupId: group.id, flow: FlowKind.transfer);
  }

  /// 字段锁最后生效：自动配对判成「转账」的流水，用户也能改回支出 / 收入。
  for (var i = 0; i < txns.length; i++) {
    txns[i] = withCorrections(txns[i]);
  }

  for (final adjustment in adjustments) {
    if (deletedIds.contains('adj:${adjustment.id}')) continue;
    final accountId = accountTracking ? resolve(adjustment.accountId) : null;
    if (accountId != null) {
      accounts.putIfAbsent(
        accountId,
        () => Account(
          id: accountId,
          displayName: adjustment.accountId.replaceFirst('acct:', ''),
          type: accountTypeOf(adjustment.accountId),
          claimed: true,
          openingBalanceCents: 0,
          countsAsAsset: _assetTypes.contains(
            accountTypeOf(adjustment.accountId),
          ),
        ),
      );
    }
    txns.add(
      Txn(
        id: 'adj:${adjustment.id}',
        accountId: accountId,
        occurredAt: adjustment.occurredAt,
        amountCents: adjustment.amountCents.abs(),
        direction: adjustment.amountCents >= 0
            ? Direction.inflow
            : Direction.outflow,
        counterparty: '',
        description: adjustment.note,
        externalId: null,
        status: TxnStatus.ok,
        flow: FlowKind.adjustment,
        sources: const {TxnSource.manual},
        platforms: const {TxnPlatform.manual},
        groupId: null,
        rawId: '',
        rowIndex: 0,
      ),
    );
  }

  for (final manual in manualTxns) {
    if (deletedIds.contains('manual:${manual.id}')) continue;
    final rawHint = manual.accountHint?.trim() ?? '';
    final hint = rawHint.isEmpty ? null : canonicalAccountHint(rawHint);
    final accountId = accountTracking && hint != null
        ? resolve(accountIdOf(hint))
        : null;
    if (accountId != null && hint != null) {
      accounts.putIfAbsent(
        accountId,
        () => Account(
          id: accountId,
          displayName: hint,
          type: accountTypeOf(hint),
          claimed: false,
          openingBalanceCents: 0,
          countsAsAsset: false,
        ),
      );
    }
    final direction = switch (manual.flow) {
      FlowKind.income => Direction.inflow,
      FlowKind.expense => Direction.outflow,
      _ => manual.direction,
    };
    txns.add(
      withCorrections(
        Txn(
          id: 'manual:${manual.id}',
          accountId: accountId,
          occurredAt: manual.occurredAt,
          amountCents: manual.amountCents.abs(),
          direction: direction,
          counterparty: manual.counterparty,
          description: manual.description,
          externalId: null,
          status: TxnStatus.ok,
          flow: manual.flow,
          sources: const {TxnSource.manual},
          platforms: const {TxnPlatform.manual},
          groupId: null,
          rawId: '',
          rowIndex: 0,
          affectsBalance: manual.affectsBalance,
        ),
      ),
    );
  }

  /// 资金转移是一笔逻辑记录：两条腿 + 一个转账组。它不参与自动配对，
  /// 避免和金额相近的其他流水配错；账户不存在时以未注册状态出现。
  for (final op in transferOps) {
    if (!accountTracking) continue;
    if (transferDeleted(op)) continue;
    final fromHint = canonicalAccountHint(op.fromAccountHint);
    final toHint = canonicalAccountHint(op.toAccountHint);
    final fromId = resolve(accountIdOf(fromHint));
    final toId = resolve(accountIdOf(toHint));
    if (fromId == toId) continue;

    Account ensureAccount(String accountId, String hint) =>
        accounts.putIfAbsent(
          accountId,
          () => Account(
            id: accountId,
            displayName: hint,
            type: accountTypeOf(hint),
            claimed: false,
            openingBalanceCents: 0,
            countsAsAsset: false,
          ),
        );

    final from = ensureAccount(fromId, fromHint);
    final to = ensureAccount(toId, toHint);
    final groupId = 'transfer:${op.id}';
    final outId = '$groupId:out';
    final inId = '$groupId:in';

    Txn leg({
      required String id,
      required String accountId,
      required Direction direction,
      required String counterparty,
    }) => withCorrections(
      Txn(
        id: id,
        accountId: accountId,
        occurredAt: op.occurredAt,
        amountCents: op.amountCents.abs(),
        direction: direction,
        counterparty: counterparty,
        description: '资金转移',
        externalId: null,
        status: TxnStatus.ok,
        flow: FlowKind.transfer,
        sources: const {TxnSource.manual},
        platforms: const {TxnPlatform.manual},
        groupId: groupId,
        rawId: '',
        rowIndex: 0,
      ),
    );

    txns.add(
      leg(
        id: outId,
        accountId: fromId,
        direction: Direction.outflow,
        counterparty: to.displayName,
      ),
    );
    txns.add(
      leg(
        id: inId,
        accountId: toId,
        direction: Direction.inflow,
        counterparty: from.displayName,
      ),
    );
    groups.add(
      TransferGroup(
        id: groupId,
        txnIds: [outId, inId],
        confidence: 1,
        fromAccountId: fromId,
        toAccountId: toId,
      ),
    );
    protectedGroupIds.add(groupId);
    protectedTxnIds.addAll([outId, inId]);
  }

  /// 手动记账与资金转移腿是在自动合并之后才进列表的，人工合并决定要等它们
  /// 齐了再补一遍；否则导入匹配把账单行绑到手记流水时会静默失效。
  final lateMerge = applyLateConfirmedMerges(
    txns,
    mergeDecisions,
    knownIds: {for (final txn in mergeOutcome.txns) txn.id},
  );
  txns
    ..clear()
    ..addAll(lateMerge.txns);
  survivorMap.addAll(lateMerge.survivorOf);

  /// 已有的某一笔流水被标成资金转移：这条流水本身就算一侧，
  /// 用户指定另一侧。只有最后一次标记生效；需要补回时生成欠条。
  /// 流水后来被改成别的状态时，旧的补回义务也跟着失效。
  final latestTransferMark = <String, TxnTransferMarked>{};
  for (final mark in transferMarks) {
    latestTransferMark[survivorId(mark.txnId)] = mark;
  }
  protectedTxnIds.addAll(latestTransferMark.keys);
  for (final entry in latestTransferMark.entries) {
    final mark = entry.value;
    if (!mark.needsRepay) continue;
    final fromHint = mark.fromAccountId;
    final toHint = mark.toAccountId;
    if (fromHint == null || toHint == null) continue;
    final txn = txns
        .where((item) => item.id == entry.key && item.flow == FlowKind.transfer)
        .firstOrNull;
    if (txn == null) continue;
    final fromId = resolve(fromHint);
    final toId = resolve(toHint);
    if (fromId == toId) continue;
    final borrowId = 'transferMark:${entry.key}';
    borrows.add(
      Borrow(
        id: borrowId,
        fromAccountId: fromId,
        toAccountId: toId,
        amountCents: txn.amountCents,
        borrowedAt: txn.occurredAt,
        dueAt: null,
        reason: '资金转移',
        repaidCents: repaidById[borrowId] ?? 0,
        advanceKind: AdvanceKind.internalTransfer,
        originTxnId: entry.key,
        settleToOrigin: true,
        writtenOffCents: writtenOffById[borrowId] ?? 0,
        settlements: settlementsById[borrowId] ?? const [],
        cancelled: cancelledBorrowIds.contains(borrowId),
      ),
    );
  }
  borrows.sort(compareBorrows);

  /// 被标成资金转移的流水只代表一侧。对侧还没有流水时补一条镜像腿，
  /// 让两端余额同时成立；对侧已经导入过真实流水时直接合成一组，不重复
  /// 造腿。镜像保留原流水的单号、说明与来源，后续再导入对侧账单时可按
  /// 这些信息识别为同一笔，不再重复入库。
  for (final entry in latestTransferMark.entries) {
    if (entry.key.startsWith('transferMark:')) continue;
    final mark = entry.value;
    final fromHint = mark.fromAccountId;
    final toHint = mark.toAccountId;
    if (fromHint == null || toHint == null) continue;
    final txnIndex = txns.indexWhere(
      (item) => item.id == entry.key && item.flow == FlowKind.transfer,
    );
    if (txnIndex < 0) continue;
    var txn = txns[txnIndex];
    if (txn.groupId != null) continue;
    final fromId = resolve(fromHint);
    final toId = resolve(toHint);
    if (fromId == toId) continue;
    final String counterpartId;
    final Direction sideDirection;
    if (txn.accountId == fromId) {
      counterpartId = toId;
      sideDirection = Direction.outflow;
    } else if (txn.accountId == toId) {
      counterpartId = fromId;
      sideDirection = Direction.inflow;
    } else {
      // 这笔流水不在用户选的两端里，无法判断它是哪一侧。
      continue;
    }

    /// 用户明确指定了转出 / 转入：这笔流水在转出端必须是出账、在转入端
    /// 必须是入账。导入时的方向与声明相反时以用户声明为准，保证两端
    /// 一 + 一 -，余额与收支口径也一致。
    if (txn.direction != sideDirection) {
      txn = txn.copyWith(direction: sideDirection);
      txns[txnIndex] = txn;
    }

    final groupId = 'transferMark:${entry.key}';
    final otherId = '$groupId:other';
    if (deletedIds.contains(otherId)) continue;

    final candidates = txns.where(
      (item) =>
          item.id != txn.id &&
          item.accountId == counterpartId &&
          item.direction != txn.direction &&
          item.amountCents == txn.amountCents &&
          item.isEffective &&
          !deletedIds.contains(item.id),
    );
    Txn? existing;
    final key = txn.externalId;
    if (key != null && key.isNotEmpty) {
      existing = candidates.where((item) => item.externalId == key).firstOrNull;
    }
    if (existing == null) {
      final nearby =
          candidates
              .where(
                (item) =>
                    item.occurredAt.difference(txn.occurredAt).abs() <=
                    config.mergeWindow,
              )
              .toList()
            ..sort(
              (a, b) => a.occurredAt
                  .difference(txn.occurredAt)
                  .abs()
                  .compareTo(b.occurredAt.difference(txn.occurredAt).abs()),
            );
      existing = nearby.firstOrNull;
    }

    if (existing != null) {
      if (existing.groupId != null) continue;
      final lockedFlow = corrections[existing.id]?['flow'];
      if (lockedFlow != null && lockedFlow != FlowKind.transfer.name) {
        continue;
      }
      final existingIndex = txns.indexWhere((item) => item.id == existing!.id);
      txns[txnIndex] = txn.copyWith(groupId: groupId, flow: FlowKind.transfer);
      txns[existingIndex] = existing.copyWith(
        groupId: groupId,
        flow: FlowKind.transfer,
      );
      groups.add(
        TransferGroup(
          id: groupId,
          txnIds: [txn.id, existing.id],
          confidence: 1,
          fromAccountId: fromId,
          toAccountId: toId,
        ),
      );
      protectedGroupIds.add(groupId);
      protectedTxnIds.addAll([txn.id, existing.id]);
      continue;
    }

    final counterpartHint = counterpartId.replaceFirst('acct:', '');
    accounts.putIfAbsent(
      counterpartId,
      () => Account(
        id: counterpartId,
        displayName: counterpartHint,
        type: accountTypeOf(counterpartHint),
        claimed: false,
        openingBalanceCents: 0,
        countsAsAsset: false,
      ),
    );

    final mirror = withCorrections(
      Txn(
        id: otherId,
        accountId: counterpartId,
        occurredAt: txn.occurredAt,
        timeWindow: txn.timeWindow,
        amountCents: txn.amountCents,
        direction: txn.direction == Direction.outflow
            ? Direction.inflow
            : Direction.outflow,
        counterparty: accounts[txn.accountId]?.displayName ?? '',
        description: txn.description,
        externalId: txn.externalId,
        status: txn.status,
        flow: FlowKind.transfer,
        sources: txn.sources,
        platforms: txn.platforms,
        groupId: groupId,
        rawId: txn.rawId,
        rowIndex: txn.rowIndex,
        layer: PaymentLayer.leg,
        matchTime: txn.matchTime,
        parentExternalId: txn.parentExternalId,
        channel: txn.channel,
      ),
    );

    txns[txnIndex] = txn.copyWith(groupId: groupId, flow: FlowKind.transfer);
    txns.add(mirror);
    groups.add(
      TransferGroup(
        id: groupId,
        txnIds: [txn.id, otherId],
        confidence: 1,
        fromAccountId: fromId,
        toAccountId: toId,
      ),
    );
    protectedGroupIds.add(groupId);
    protectedTxnIds.addAll([txn.id, otherId]);
  }

  /// 同一账户上同额、反向、时间接近的两条转移腿是一次过路时，把前后
  /// 两个自动转账组合并成一组：折叠行显示真正的两端，展开仍能看到全部腿，
  /// 过路账户上的两条保留为路径证据。
  final chainGroups = mergeTransferChains(
    groups: groups,
    txns: txns,
    protectedGroupIds: protectedGroupIds,
    protectedTxnIds: protectedTxnIds,
    window: config.pairWindow,
  );
  groups
    ..clear()
    ..addAll(chainGroups);

  final finalGroupByTxn = <String, TransferGroup>{};
  for (final group in groups) {
    for (final id in group.txnIds) {
      finalGroupByTxn[id] = group;
    }
  }
  for (var i = 0; i < txns.length; i++) {
    final group = finalGroupByTxn[txns[i].id];
    if (group == null) continue;
    if (txns[i].groupId == group.id && txns[i].flow == FlowKind.transfer) {
      continue;
    }
    txns[i] = txns[i].copyWith(groupId: group.id, flow: FlowKind.transfer);
  }

  /// 两端腿互相填对方；中间过路腿保留原文，作为路径证据。
  for (final group in groups) {
    final fromId = group.fromAccountId;
    final toId = group.toAccountId;
    if (fromId == null || toId == null || fromId == toId) continue;
    final fromName =
        accounts[fromId]?.displayName ?? fromId.replaceFirst('acct:', '');
    final toName =
        accounts[toId]?.displayName ?? toId.replaceFirst('acct:', '');
    for (var i = 0; i < txns.length; i++) {
      final txn = txns[i];
      if (!group.txnIds.contains(txn.id)) continue;
      final String? counterparty;
      if (txn.accountId == fromId) {
        counterparty = toName;
      } else if (txn.accountId == toId) {
        counterparty = fromName;
      } else {
        counterparty = null;
      }
      if (counterparty == null || counterparty == txn.counterparty) continue;
      txns[i] = txn.copyWith(counterparty: counterparty);
    }
  }

  /// 对方回填之后字段锁最后生效：手改的对方与收支状态仍然优先。
  for (var i = 0; i < txns.length; i++) {
    txns[i] = withCorrections(txns[i]);
  }

  /// 一笔资金转移在两端分别是支出与收入：转出账户的一端显示支出，
  /// 转入账户的一端显示收入。这里只决定行内正负号与颜色，不计入收支
  /// 合计；串联经过的中间账户一进一出，只作路径证据。
  for (var i = 0; i < txns.length; i++) {
    final txn = txns[i];
    if (txn.flow != FlowKind.transfer) continue;
    final group = finalGroupByTxn[txn.id];
    if (group == null) continue;
    if (txn.accountId != group.fromAccountId &&
        txn.accountId != group.toAccountId) {
      continue;
    }
    txns[i] = txn.copyWith(
      statFlow: txn.direction == Direction.outflow
          ? FlowKind.expense
          : FlowKind.income,
    );
  }

  final advanceIssues = <PendingItem>[];

  /// 对外往来：原始流水挂 advanceId，收回 / 还款时补一条资金腿。
  /// 内部欠条（账户间待补回）不补资金腿：补回就是真实的资金转移，
  /// 只给关联的那条入账转移腿挂 advanceId，不改它的收支口径。
  for (var borrowIndex = 0; borrowIndex < borrows.length; borrowIndex++) {
    final borrow = borrows[borrowIndex];
    if (borrow.isInternal) {
      for (final event
          in repayEventsById[borrow.id] ?? const <BorrowRepaid>[]) {
        final linkedId = event.txnId;
        if (linkedId == null || linkedId.isEmpty) continue;
        final targetId = survivorId(linkedId);
        final index = txns.indexWhere((txn) => txn.id == targetId);
        if (index < 0) continue;
        final txn = txns[index];
        if (txn.direction != Direction.inflow || txn.advanceId != null) {
          continue;
        }
        if (txn.accountId != borrow.fromAccountId) continue;
        txns[index] = txn.copyWith(
          advanceId: borrow.id,
          advanceRole: AdvanceRole.settlement,
          advanceKind: borrow.advanceKind,
          advanceState: borrow.state,
          advanceSettledCents: event.amountCents,
        );
      }
      continue;
    }
    final isPayable = borrow.isPayable;
    final effectiveCancelled =
        borrow.cancelled &&
        borrow.repaidCents == 0 &&
        borrow.writtenOffCents == 0;

    final originId = borrow.originTxnId;
    if (!effectiveCancelled && originId != null && originId.isNotEmpty) {
      final targetId = survivorId(originId);
      final index = txns.indexWhere((txn) => txn.id == targetId);
      if (index < 0) {
        // 原始支出被删掉不等于这笔往来消失：常见做法是把手输的那条删掉、
        // 换成截图识别出来的真实流水。欠条降级成没有来源的独立待收 / 待还，
        // 界面上标注来源已删除，由用户决定记收回、结束还是取消；恢复那条
        // 流水后关联自动接回，所以这里不写任何 op，也不再报待确认。
        borrows[borrowIndex] = borrow.copyWith(originMissing: true);
      } else {
        final origin = txns[index];
        // 待收和待还（智能还款计划）可以同时存在：消费归入还款计划时，流水
        // 的核算账户会从资金账户改到对应的负债账户，但待收回仍挂在原支出上，
        // 不能因为账户搬迁就把关联断掉。
        final originOnRepaymentPlan =
            !isPayable &&
            origin.flow == FlowKind.expense &&
            repaymentPlanAccounts.contains(origin.accountId);
        final matches = isPayable
            ? origin.direction == Direction.inflow &&
                  origin.accountId == borrow.toAccountId
            : origin.direction == Direction.outflow &&
                  (origin.accountId == borrow.fromAccountId ||
                      originOnRepaymentPlan) &&
                  (origin.flow == FlowKind.expense ||
                      origin.flow == FlowKind.excluded);
        if (matches) {
          txns[index] = origin.copyWith(
            advanceId: borrow.id,
            advanceRole: AdvanceRole.origin,
            advanceKind: borrow.advanceKind,
            advanceState: borrow.state,
            personalExpenseCents: 0,
          );
        }
      }
    }

    for (final event in repayEventsById[borrow.id] ?? const <BorrowRepaid>[]) {
      if (effectiveCancelled) continue;
      final settledAt = event.settledAt ?? event.recordedAt;
      final expectedDirection = isPayable
          ? Direction.outflow
          : Direction.inflow;
      final linkedId = event.txnId;
      if (linkedId != null && linkedId.isNotEmpty) {
        final targetId = survivorId(linkedId);
        final index = txns.indexWhere((txn) => txn.id == targetId);
        final linked = index >= 0 ? txns[index] : null;
        if (linked != null && linked.direction == expectedDirection) {
          if (linked.advanceId == null) {
            txns[index] = linked.copyWith(
              advanceId: borrow.id,
              advanceRole: AdvanceRole.settlement,
              advanceKind: borrow.advanceKind,
              advanceState: borrow.state,
              advanceSettledCents: event.amountCents,
            );
          } else if (linked.advanceRole == AdvanceRole.settlement) {
            // 一笔流水核销多笔欠条：结算金额累加，口径仍是「不算收入支出」。
            txns[index] = linked.copyWith(
              advanceSettledCents: linked.advanceSettledCents + event.amountCents,
            );
          } else {
            advanceIssues.add(
              PendingItem(
                kind: PendingKind.advanceIssue,
                txnId: linked.id,
                message: '垫付结算关联的流水对不上，未自动改统计',
              ),
            );
          }
        } else {
          advanceIssues.add(
            PendingItem(
              kind: PendingKind.advanceIssue,
              txnId: index >= 0 ? txns[index].id : null,
              message: '垫付结算关联的流水对不上，未自动改统计',
            ),
          );
        }
        continue;
      }
      final accountId = isPayable ? borrow.toAccountId : borrow.fromAccountId;
      // 只记欠条、没有指定账户时不补资金腿，账面余额不变。
      if (accountId == null) continue;
      // 不要求补回原账户的欠条：收回 / 还款落在哪个账户由真实流水关联
      // 表达，这里不再替用户动原账户的余额。
      if (!borrow.settleToOrigin) continue;
      txns.add(
        Txn(
          id: 'advanceSettle:${event.id}',
          accountId: accountId,
          occurredAt: settledAt,
          amountCents: event.amountCents,
          direction: expectedDirection,
          counterparty: borrow.externalParty ?? '',
          description: isPayable ? '偿还借入' : '收回垫付',
          externalId: null,
          status: TxnStatus.ok,
          // 收回自己的钱不是收入，还款也不是支出；余额照常变动。
          flow: isPayable ? FlowKind.excluded : FlowKind.income,
          sources: const {TxnSource.manual},
          platforms: const {TxnPlatform.manual},
          groupId: null,
          rawId: '',
          rowIndex: 0,
          advanceId: borrow.id,
          advanceRole: AdvanceRole.settlement,
          advanceKind: borrow.advanceKind,
          advanceState: borrow.state,
          advanceSettledCents: event.amountCents,
        ),
      );
    }
  }

  /// 类目：用户锁 > 商户记忆 > 账单分类 > 关键词。用户锁不写进 Txn 之前，
  /// 先从字段锁里取出来；商户记忆只从用户改过的流水学习。
  final categoryLocks = <String, String>{};
  // 手动记账时选的类目就是一次用户归类，和后续在详情里改类目一样写进
  // 同一套「用户锁」，自动归类不会再覆盖。
  for (final manual in manualTxns) {
    final categoryId = manual.categoryId;
    if (categoryId == null || categoryId.isEmpty) continue;
    categoryLocks['manual:${manual.id}'] = categoryId;
  }
  for (final lock in fieldLocks) {
    if (lock.field != 'categoryId') continue;
    if (clearedByDeletion(lock.txnId, lock.recordedAt)) continue;
    final value = lock.value;
    if (value is! String) continue;
    categoryLocks[survivorId(lock.txnId)] = value;
  }

  final merchantRules = <String, String?>{};
  for (final entry in categoryLocks.entries) {
    final txn = txns.where((item) => item.id == entry.key).firstOrNull;
    if (txn == null) continue;
    final key = merchantCategoryKey(txn);
    if (key.isEmpty) continue;
    merchantRules[key] = entry.value.isEmpty ? null : entry.value;
  }

  for (var i = 0; i < txns.length; i++) {
    final txn = txns[i];
    final locked = categoryLocks[txn.id];
    if (locked != null) {
      final id = locked.isEmpty ? null : locked;
      txns[i] = txn.copyWith(
        categoryId: id,
        clearCategory: id == null,
        categoryPath: categoryTree.pathOf(id),
        categorySource: CategorySource.user,
      );
      continue;
    }
    final match = autoCategoryOf(txn, categoryTree, merchantRules);
    if (match == null) continue;
    final id = match.id;
    txns[i] = txn.copyWith(
      categoryId: id,
      clearCategory: id == null,
      categoryPath: categoryTree.pathOf(id),
      categorySource: match.source,
    );
  }

  txns.sort((a, b) {
    final byTime = a.occurredAt.compareTo(b.occurredAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });

  final pathMatch = matchPaths(
    txns.where((txn) => txn.advanceRole != AdvanceRole.settlement).toList(),
    config,
    rejectedTxnIds: rejectedPathIds,
    confirmedPaths: confirmedPaths,
  );

  /// 路径把同一次支付的订单与支付渠道读成两条；同账户、同额、同向时
  /// 只留钱真正动过的那一层，避免零钱被扣两次。
  final folded = _foldPathDuplicates(txns, pathMatch.paths, corrections);
  if (folded.length != txns.length) {
    txns
      ..clear()
      ..addAll(folded);
  }

  const investedFlows = {
    FlowKind.transfer,
    FlowKind.investmentIn,
    FlowKind.investmentOut,
  };

  int signedDelta(Iterable<Txn> items) => items
      .where(
        (txn) => !txn.isClosed && !txn.isAccountUnread && txn.affectsBalance,
      )
      .fold<int>(
        0,
        (sum, txn) =>
            sum +
            (txn.direction == Direction.inflow
                ? txn.amountCents
                : -txn.amountCents),
      );

  final balances = <String, int>{};
  final netInvested = <String, int>{};
  for (final account in accounts.values) {
    final anchor = account.openingBalanceAt;
    final mine = txns.where((txn) => txn.accountId == account.id);
    final counted = anchor == null
        ? mine
        : mine.where((txn) => txn.occurredAt.isAfter(anchor));
    balances[account.id] = account.openingBalanceCents + signedDelta(counted);
    if (account.isInvestment) {
      netInvested[account.id] =
          account.openingBalanceCents +
          signedDelta(counted.where((txn) => investedFlows.contains(txn.flow)));
    }
  }

  /// 同一账户取时间最晚的那条余额短信，并与「那一刻」的推算余额比对。
  final latestSms = <String, ({int cents, DateTime at, String accountId})>{};
  for (final entry in evidence.parsedByRaw.entries) {
    final raw = evidence.raws[entry.key];
    final balanceText = raw?.meta['balance'];
    if (balanceText == null || entry.value.drafts.isEmpty) continue;
    final cents = Money.tryParse(balanceText)?.cents;
    if (cents == null) continue;
    final accountId = resolve(
      accountIdOf(entry.value.drafts.first.accountHint),
    );
    final at = raw!.recordedAt;
    final current = latestSms[accountId];
    if (current == null || at.isAfter(current.at)) {
      latestSms[accountId] = (cents: cents, at: at, accountId: accountId);
    }
  }

  final smsChecks = <String, SmsBalanceCheck>{};
  for (final entry in latestSms.entries) {
    final snapshot = entry.value;
    final account = accounts[snapshot.accountId];
    if (account == null) continue;
    final upTo = txns.where(
      (txn) =>
          txn.accountId == account.id && !txn.occurredAt.isAfter(snapshot.at),
    );
    smsChecks[entry.key] = (
      smsCents: snapshot.cents,
      derivedCents: account.openingBalanceCents + signedDelta(upTo),
      at: snapshot.at,
    );
  }

  /// 待处理项是对「当前还存在的流水」的提示：用户删掉其中一条后，
  /// 旧候选不能继续留在卡片上，否则点开只会提示记录已不存在。
  final liveTxnIds = {for (final txn in txns) txn.id};
  bool hasLiveCandidates(PendingItem item) {
    if (item.kind == PendingKind.mergeCandidate) {
      return item.candidateTxnIds.length >= 2 &&
          item.candidateTxnIds.every(liveTxnIds.contains);
    }
    if (item.kind == PendingKind.pathCandidate) {
      return item.candidatePaths.any(
        (path) => path.length >= 2 && path.every(liveTxnIds.contains),
      );
    }
    return item.txnId == null || liveTxnIds.contains(item.txnId);
  }

  final pending = <PendingItem>[
    for (final account in accounts.values)
      if (!account.claimed)
        PendingItem(
          kind: PendingKind.unclaimedAccount,
          txnId: null,
          message: '账户「${account.displayName}」未注册',
        ),
    for (final raw in evidence.raws.values)
      if (!raw.purged && !evidence.parsedByRaw.containsKey(raw.id))
        PendingItem(
          kind: PendingKind.unparsedRaw,
          txnId: null,
          message: '原始记录 ${raw.id} 尚未解析',
        ),
    for (final parsed in evidence.parsedByRaw.values)
      for (final issue in parsed.issues)
        PendingItem(
          kind: PendingKind.parseIssue,
          txnId: null,
          message: '第 ${issue.rowIndex} 行 ${issue.field}：${issue.message}',
        ),
    ...mergeOutcome.pending.where(hasLiveCandidates),
    ...pairing.pending.where(
      (item) => !rejectedId.contains(item.txnId) && hasLiveCandidates(item),
    ),
    ...pathMatch.pending.where(hasLiveCandidates),
    ...advanceIssues.where(hasLiveCandidates),
  ];

  /// 删除账户只隐藏账户本身，不删流水：相关流水继续计入收支统计，
  /// 账户名也保留下来，流水列表里仍能看出钱原来记在哪个账户。
  for (final accountId in deletedAccounts) {
    final account = accounts[accountId];
    if (account == null) continue;
    accounts[accountId] = Account(
      id: account.id,
      displayName: account.displayName,
      type: account.type,
      claimed: account.claimed,
      openingBalanceCents: account.openingBalanceCents,
      openingBalanceAt: account.openingBalanceAt,
      countsAsAsset: false,
      deleted: true,
    );
  }

  final accountList = accounts.values.toList()
    ..sort((a, b) => a.id.compareTo(b.id));

  final accountKinds = {
    for (final account in accountList) account.id: account.kind,
  };
  for (var index = 0; index < txns.length; index++) {
    final txn = txns[index];
    final kind = accountKinds[txn.accountId];
    if (kind != null && kind != txn.accountKind) {
      txns[index] = txn.copyWith(accountKind: kind);
    }
  }

  final refundLinks = _refundLinksOf(txns);
  if (refundLinks.isNotEmpty) {
    // 退款是退款期间的费用冲减，不回头删除原期间的支出。关联成功后保留
    // 原笔在它的发生期间，退款腿统一为反方向的费用调整。
    for (var index = 0; index < txns.length; index++) {
      final txn = txns[index];
      final link = refundLinks
          .where(
            (item) =>
                item.originalTxnId == txn.id || item.refundTxnId == txn.id,
          )
          .firstOrNull;
      if (link == null) continue;
      if (link.originalTxnId == txn.id &&
          txn.flow == FlowKind.expense &&
          txn.status != TxnStatus.ok &&
          txn.status != TxnStatus.pending) {
        txns[index] = txn.copyWith(status: TxnStatus.ok);
        continue;
      }
      if (link.refundTxnId == txn.id) {
        final original = txns
            .where((item) => item.id == link.originalTxnId)
            .firstOrNull;
        if (original?.flow == FlowKind.expense) {
          txns[index] = txn.copyWith(
            direction: Direction.inflow,
            flow: FlowKind.expense,
          );
        } else if (txn.direction != Direction.inflow) {
          txns[index] = txn.copyWith(direction: Direction.inflow);
        }
      }
    }
  }

  final detectedGaps = detectGaps(
    txns: txns.where((txn) => !txn.isAccountUnread).toList(),
    smsChecks: smsChecks,
    batches: evidence.batches,
    reportNoData: !config.historyImportInProgress,
  );

  final accountAttributions = [
    for (final txn in txns)
      if (txn.accountId case final accountId?)
        AccountAttribution(
          id: '${txn.id}:funding',
          txnId: txn.id,
          accountId: accountId,
          role: AccountAttributionRole.funding,
          status: corrections[txn.id]?['accountId'] is String
              ? AccountAttributionStatus.confirmed
              : AccountAttributionStatus.candidate,
          origin: corrections[txn.id]?['accountId'] is String
              ? 'manual'
              : 'recognizer:legacy_account_projection@1',
          confidence: 1,
        ),
  ];

  final expenseAdjustments = <ExpenseAdjustment>[];
  for (final op in writtenOffBorrows) {
    final borrow = borrows
        .where((item) => item.id == op.borrowId && item.isExternalReceivable)
        .firstOrNull;
    if (borrow == null) continue;
    final nominalBefore =
        borrow.amountCents -
        borrow.repaidCents -
        (borrow.writtenOffCents - op.amountCents);
    final outstandingBefore = nominalBefore < 0 ? 0 : nominalBefore;
    final lossEstimate = borrow.estimatedLossCents < outstandingBefore
        ? borrow.estimatedLossCents
        : outstandingBefore;
    expenseAdjustments.add(
      ExpenseAdjustment(
        id: 'writeoff:${op.id}',
        occurredAt: op.occurredAt ?? op.recordedAt,
        amountCents: outstandingBefore - lossEstimate,
        categoryId: op.categoryId,
        label: '垫付无法收回',
      ),
    );
  }

  return LedgerView(
    accounts: accountTracking ? accountList : const [],
    accountTrackingEnabled: accountTracking,
    txns: txns,
    deletedTxns: merged
        .where((txn) => deletedIds.contains(txn.id))
        .map(withCorrections)
        .toList(),
    groups: groups,
    pending: pending,
    borrows: borrows,
    gaps: detectedGaps,
    reconciliationTodos: _reconciliationTodosOf(
      txns: txns,
      batches: evidence.batches,
      gaps: detectedGaps,
      decisions: mergeDecisions,
      deletedIds: deletedIds,
      survivorId: survivorId,
      survivorOf: survivorMap,
    ),
    balancesCents: accountTracking ? balances : const {},
    netInvestedCents: accountTracking ? netInvested : const {},
    totalFundsBaselineCents: fundsBaseline?.amountCents ?? 0,
    totalFundsBaselineAt: fundsBaseline == null
        ? null
        : (fundsBaseline.occurredOn ?? fundsBaseline.recordedAt),
    incomeLeverageLimitPercent:
        leverageLimit?.percent ?? defaultIncomeLeverageLimitPercent,
    categories: categoryTree,
    parties: partyBook,
    paths: pathMatch.paths,
    wechatTransferInbox: wechatTransfers,
    refundLinks: refundLinks,
    accountAttributions: accountAttributions,
    expenseAdjustments: expenseAdjustments,
    mergeSurvivorOf: survivorMap,
  );
}

/// 待办列表：导入批次里还没解决的行，加上 gap 检测出来的缺口。
///
/// 判定口径：批次记录了 pendingRows；这些行只要没被合并决定、删除或自动
/// 合并吸收，就仍然是待办。候选只按金额与方向列出，账户与时间交给界面上
/// 的合并提示再判断。
/// 对账候选的时间口径：两边都有置信时间区间时必须重叠，同额但相隔几周的
/// 流水不再进入候选；没有区间的流水仍列出来，让用户自己判断。
/// 两份原文都只给到点时留十分钟：候选是给人判断的，页面晚到几分钟很常见。
bool _timeCompatibleForReconcile(Txn left, Txn right) {
  final a = left.timeWindow;
  final b = right.timeWindow;
  if (a == null || b == null) return true;
  if (a.compatible(b)) return true;
  if (!a.isPoint || !b.isPoint) return false;
  return a.from.difference(b.from).abs() <= const Duration(minutes: 10);
}

List<ReconciliationTodo> _reconciliationTodosOf({
  required List<Txn> txns,
  required List<ImportBatchRecorded> batches,
  required List<Gap> gaps,
  required List<MergeDecision> decisions,
  required Set<String> deletedIds,
  required String Function(String) survivorId,
  required Map<String, String> survivorOf,
}) {
  final resolved = <String>{
    for (final decision in decisions) ...decision.txnIds,
  };
  final byId = {for (final txn in txns) txn.id: txn};
  final todos = <ReconciliationTodo>[];

  for (final batch in batches) {
    if (batch.rejectedReason != null ||
        batch.rawId.isEmpty ||
        batch.pendingRows.isEmpty) {
      continue;
    }
    final rows = <ReconciliationRow>[];
    for (final rowIndex in batch.pendingRows) {
      final id = txnIdOf(batch.rawId, rowIndex);
      final absorbedAnother = survivorOf.entries.any(
        (entry) => entry.key != id && entry.value == id,
      );
      if (resolved.contains(id) ||
          absorbedAnother ||
          deletedIds.contains(id) ||
          deletedIds.contains(survivorId(id))) {
        continue;
      }
      final txn = byId[id];
      // 已经被自动合并吸收，说明这笔已有结论。
      if (txn == null) continue;
      final candidates =
          [
            for (final other in txns)
              if (other.id != id &&
                  other.amountCents == txn.amountCents &&
                  other.direction == txn.direction &&
                  _timeCompatibleForReconcile(txn, other))
                other,
          ]..sort((a, b) {
            final byDelta = a.occurredAt
                .difference(txn.occurredAt)
                .abs()
                .compareTo(b.occurredAt.difference(txn.occurredAt).abs());
            return byDelta != 0 ? byDelta : a.id.compareTo(b.id);
          });
      rows.add(
        ReconciliationRow(
          txnId: id,
          candidateTxnIds: [for (final item in candidates) item.id],
        ),
      );
    }
    if (rows.isEmpty) continue;
    todos.add(
      ReconciliationTodo(
        id: 'batch:${batch.batchId}',
        kind: ReconciliationTodoKind.importBatch,
        at: batch.recordedAt,
        title: '${_batchSourceLabel(batch.source)}账单',
        detail:
            '${rows.length} 条待对账 · ${_shortDate(batch.rangeStart)} ~ ${_shortDate(batch.rangeEnd)}',
        rows: rows,
        totalCount: batch.pendingRows.length,
        batchId: batch.batchId,
      ),
    );
  }

  for (final gap in gaps) {
    todos.add(
      ReconciliationTodo(
        id: 'gap:${gap.accountId}:${gap.day.millisecondsSinceEpoch}:${gap.kind.name}',
        kind: ReconciliationTodoKind.gap,
        at: gap.day,
        title: switch (gap.kind) {
          GapKind.noData => '整天无流水',
          GapKind.balanceMismatch => '余额对不上',
        },
        detail: gap.message,
        day: gap.day,
        totalCount: 1,
        accountId: gap.accountId.isEmpty ? null : gap.accountId,
      ),
    );
  }

  todos.sort((a, b) {
    final byAt = b.at.compareTo(a.at);
    return byAt != 0 ? byAt : a.id.compareTo(b.id);
  });
  return todos;
}

String _batchSourceLabel(CaptureKind source) => switch (source) {
  CaptureKind.csvWechat => '微信',
  CaptureKind.csvAlipay => '支付宝',
  CaptureKind.csvPouch => '小荷包',
  CaptureKind.csvJd => '京东',
  CaptureKind.csvMeituan => '美团',
  CaptureKind.csvDouyin => '抖音',
  _ => '账单',
};

String _shortDate(DateTime at) =>
    '${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';

/// 退款行通常用原单号加后缀（如支付宝的 `原单号_a_...`）；账户、金额都
/// 对得上时把它们关联起来，流水页折叠成一行。只在两条都还在账本里时
/// 生效，找不到原笔的退款照常单条显示。
List<RefundLink> _refundLinksOf(List<Txn> txns) {
  final byExternalId = <String, Txn>{};
  for (final txn in txns) {
    final externalId = txn.externalId;
    if (externalId == null || externalId.isEmpty) continue;
    byExternalId.putIfAbsent(externalId, () => txn);
  }

  final links = <RefundLink>[];
  final linkedOriginals = <String>{};
  for (final refund in txns) {
    if (refund.status != TxnStatus.refunded) continue;
    final externalId = refund.externalId;
    if (externalId == null || externalId.isEmpty) continue;

    String? originalId;
    for (final candidate in byExternalId.keys) {
      if (candidate == externalId) continue;
      if (!externalId.startsWith('${candidate}_')) continue;
      if (originalId != null && originalId.length >= candidate.length) continue;
      originalId = candidate;
    }
    if (originalId == null) continue;

    final original = byExternalId[originalId]!;
    if (original.accountId != refund.accountId) continue;
    if (original.amountCents != refund.amountCents) continue;
    if (!linkedOriginals.add(original.id)) continue;
    links.add(RefundLink(originalTxnId: original.id, refundTxnId: refund.id));
  }
  return links;
}

/// 支付路径里同账户、同额、同向的两层是同一次支付被读了两遍：保留最深的
/// 一层（资金腿 > 支付单 > 订单），来源与平台取并集。用户改过字段的流水
/// 不参与折叠，避免丢掉明确的账户或收支口径。
List<Txn> _foldPathDuplicates(
  List<Txn> txns,
  List<PaymentPath> paths,
  Map<String, Map<String, Object?>> corrections,
) {
  final byId = {for (final txn in txns) txn.id: txn};
  final removed = <String>{};
  final merged = <String, Txn>{};

  int depthOf(Txn txn) => switch (txn.layer) {
    PaymentLayer.order => 0,
    PaymentLayer.payment => 1,
    PaymentLayer.leg => 2,
  };

  for (final path in paths) {
    final members = [
      for (final id in path.txnIds)
        if (byId[id] != null) byId[id]!,
    ];
    if (members.length < 2) continue;
    members.sort((a, b) => depthOf(a).compareTo(depthOf(b)));
    final survivor = members.last;
    final duplicates = <Txn>[];
    for (final member in members) {
      if (member.id == survivor.id) continue;
      if (member.accountId != survivor.accountId) continue;
      if (member.amountCents != survivor.amountCents) continue;
      if (member.direction != survivor.direction) continue;
      if (corrections.containsKey(member.id)) continue;
      duplicates.add(member);
    }
    if (duplicates.isEmpty) continue;
    for (final duplicate in duplicates) {
      removed.add(duplicate.id);
    }
    merged[survivor.id] = survivor.copyWith(
      sources: {
        for (final member in [survivor, ...duplicates]) ...member.sources,
      },
      platforms: {
        for (final member in [survivor, ...duplicates]) ...member.platforms,
      },
    );
  }

  if (removed.isEmpty) return txns;
  return [
    for (final txn in txns)
      if (!removed.contains(txn.id)) merged[txn.id] ?? txn,
  ];
}
