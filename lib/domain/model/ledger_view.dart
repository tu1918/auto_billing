import 'account_attribution.dart';
import 'category.dart';
import 'draft.dart';
import 'financial_effect.dart';
import 'income_leverage.dart';
import 'payment_path.dart';
import 'party.dart';
import 'time_window.dart';
import 'wechat_transfer.dart';

export 'financial_effect.dart';

enum TxnSource { csv, sms, notify, manual, pouch, marketplace, page }

/// 这笔流水来自哪个平台。`TxnSource` 区分的是证据来源（账单、小荷包明细、
/// 平台订单、支付页面、通知、短信、手动），分不清微信和支付宝；对账时
/// 需要平台标记。
enum TxnPlatform { wechat, alipay, jd, meituan, douyin, bank, manual }

enum FlowKind {
  income,
  expense,
  transfer,
  investmentIn,
  investmentOut,
  yieldIncome,
  adjustment,

  /// 用户判定这笔钱不计入收支：余额照旧按方向变动，只是不进收入/支出统计。
  excluded,
}

enum PendingKind {
  transferCandidate,
  parseIssue,
  unclaimedAccount,
  unparsedRaw,
  mergeCandidate,
  pathCandidate,
  advanceIssue,
}

/// 垫付 / 应收 / 应付的类型。外部报销和内部需补回的资金流转共用一套生命周期。
/// `debt` 是反方向：别人借给我，我欠对方，出现在待还里。
enum AdvanceKind { reimbursement, internalTransfer, loan, other, debt }

enum AdvanceClaimStatus { none, pending }

/// 垫付在流水里扮演的角色。原始支出与收回各一条。
enum AdvanceRole { none, origin, settlement }

enum AdvanceState {
  claimable,
  pending,
  partiallySettled,
  settled,
  writtenOff,
  cancelled,
}

enum GapKind { noData, balanceMismatch }

enum ReconciliationTodoKind { importBatch, gap }

/// 一条待对账流水，以及可以合并的候选。
final class ReconciliationRow {
  const ReconciliationRow({
    required this.txnId,
    this.candidateTxnIds = const [],
  });

  final String txnId;
  final List<String> candidateTxnIds;
}

/// 待办列表里的一条：一批导入的未决行，或一个 gap。
final class ReconciliationTodo {
  const ReconciliationTodo({
    required this.id,
    required this.kind,
    required this.at,
    required this.title,
    required this.detail,
    this.rows = const [],
    this.totalCount = 0,
    this.batchId,
    this.day,
    this.accountId,
  });

  final String id;
  final ReconciliationTodoKind kind;

  /// 排序键：导入批次用导入时间，gap 用发生日期。
  final DateTime at;
  final String title;
  final String detail;
  final List<ReconciliationRow> rows;

  /// 这条待办一开始有多少行；进度按它和 [rows] 的差计算。
  final int totalCount;
  final String? batchId;
  final DateTime? day;
  final String? accountId;
}

final class Account {
  const Account({
    required this.id,
    required this.displayName,
    required this.type,
    required this.claimed,
    required this.openingBalanceCents,
    required this.countsAsAsset,
    this.openingBalanceAt,
    this.deleted = false,
  });

  final String id;
  final String displayName;
  final AccountType type;
  final bool claimed;
  final int openingBalanceCents;

  /// 期初余额对应的时刻。注册时就是注册那一刻，之前的流水已经在期初里。
  final DateTime? openingBalanceAt;
  final bool countsAsAsset;

  /// 账户已从账户列表删除，但它的流水仍保留并继续计入收支统计。
  final bool deleted;

  bool get isInvestment => type == AccountType.investment;

  /// 花呗、信用卡与他人垫付是欠款，不是自己的钱。
  bool get isLiability =>
      type == AccountType.huabei ||
      type == AccountType.creditCard ||
      type == AccountType.othersAdvance;

  /// 核算位置。花呗、信用卡和他人垫付是负债，其余现有账户都是资金池账户。
  AccountKind get kind => isLiability ? AccountKind.debt : AccountKind.funds;
}

/// 不伴随账户资金移动、但需要在确认期间进入报表的支出。
///
/// 例如垫付最终无法收回：现金在原始付款日已经流出，损失则在确认无法
/// 收回的日期确认，两者不能互相覆盖。
final class ExpenseAdjustment {
  const ExpenseAdjustment({
    required this.id,
    required this.occurredAt,
    required this.amountCents,
    this.categoryId,
    this.label = '',
  });

  final String id;
  final DateTime occurredAt;
  final int amountCents;
  final String? categoryId;
  final String label;
}

final class Txn {
  const Txn({
    required this.id,
    required this.accountId,
    this.accountKind = AccountKind.funds,
    required this.occurredAt,
    this.timeWindow,
    required this.amountCents,
    required this.direction,
    required this.counterparty,
    required this.description,
    this.title = '',
    required this.externalId,
    required this.status,
    required this.flow,
    required this.sources,
    required this.groupId,
    required this.rawId,
    required this.rowIndex,
    this.platforms = const {},
    this.layer = PaymentLayer.leg,
    this.matchTime,
    this.parentExternalId,
    this.channel,
    this.statFlow,
    this.accountInferred = false,
    this.accountLocked = false,
    this.billCategoryHint,
    this.categoryId,
    this.categoryPath,
    this.categorySource = CategorySource.none,
    this.advanceId,
    this.advanceRole = AdvanceRole.none,
    this.advanceKind,
    this.advanceState,
    this.personalExpenseCents = 0,
    this.advanceSettledCents = 0,
    this.affectsBalance = true,
    this.needsReview = false,
    this.amountCandidatesCents = const [],
  });

  final String id;
  final String? accountId;

  /// 派生时从账户登记写入的核算位置。原生手工构造的旧流水默认是资金账户。
  final AccountKind accountKind;
  final DateTime occurredAt;

  /// 真实发生时间可能落在的区间。为空表示这条来源没有给出可信时间，
  /// 不参与「同一笔」的时间判定。
  final TimeWindow? timeWindow;
  final int amountCents;

  /// 金额有多个可信候选、仍在等待用户选择。选择前 [amountCents] 为 0，
  /// 因此不会把任何猜测金额计入余额、报表或流水合计。
  final List<int> amountCandidatesCents;

  final Direction direction;
  final String counterparty;
  final String description;

  /// 用户自定义的显示标题；为空时按对方、说明依次回退。
  final String title;
  final String? externalId;
  final TxnStatus status;
  final FlowKind flow;

  String get displayTitle {
    final custom = title.trim();
    if (custom.isNotEmpty) return custom;
    final party = counterparty.trim();
    if (party.isNotEmpty) return party;
    return description.trim();
  }

  /// 这笔流水由哪些来源共同证明。
  final Set<TxnSource> sources;

  /// 这笔流水来自哪些平台。合并后可能同时有微信与银行等。
  final Set<TxnPlatform> platforms;
  final String? groupId;
  final String rawId;
  final int rowIndex;

  /// 这笔记录在支付路径上的层，旧数据默认资金腿。
  final PaymentLayer layer;

  /// 跨层匹配用的时间，缺失时退回 occurredAt。
  final DateTime? matchTime;

  /// 上家的交易号，用于跨层强键匹配。
  final String? parentExternalId;

  /// 渠道标识：alipay / wechat / meituan 等。
  final String? channel;

  /// 收支统计口径。为空时跟随 [flow]。资金转移的两端在派生层分别写成
  /// 支出 / 收入，只决定流水行的正负号与颜色，不计入收入 / 支出合计。
  final FlowKind? statFlow;

  /// 账户是解析器补的兜底，原文没有识别到具体账户。
  final bool accountInferred;

  /// 用户已经明确确认过账户（手动选择或读过之后落到默认账户）。
  /// 与 [accountInferred] 一起决定这笔流水是否仍未读。
  final bool accountLocked;

  /// 没识别到账户、用户还没读过：列表里显示应用默认账户，但不计入余额。
  bool get isAccountUnread => accountInferred && !accountLocked;

  /// 账单原文里的分类（支付宝交易分类 / 微信交易类型等），只用于展示与
  /// 自动归类，不反推账单类型。
  final String? billCategoryHint;
  final String? categoryId;

  /// 派生时算好的类目路径；类目改名后重算，UI 不用再查树。
  final String? categoryPath;
  final CategorySource categorySource;

  /// 垫付 / 应收：原始支出与收回各挂同一个 advanceId。
  final String? advanceId;
  final AdvanceRole advanceRole;
  final AdvanceKind? advanceKind;
  final AdvanceState? advanceState;

  /// 原始支出里最终由自己承担的金额。垫付期间为 0；结束垫付后只记
  /// 未收回的部分，仍按原支出月份计入消费。
  final int personalExpenseCents;

  /// 收回流水里用于结清垫付的部分。收回金额大于未结金额时，多出来的
  /// 溢余按收入计入经济实质口径。
  final int advanceSettledCents;

  /// 关闭的流水不影响余额；垫付原始支出本身仍照常动余额。
  final bool affectsBalance;

  /// 截图 / 分享识别产生，仍等待用户补全并确认。与 [status] 无关：
  /// 支付成功页通常是普通有效流水，但仍需要一次人工复核。
  final bool needsReview;

  bool get needsAmountChoice =>
      amountCents <= 0 && amountCandidatesCents.length > 1;

  TxnEffects get effects => txnEffectsOf(this, accountKind: accountKind);

  bool get countsAsIncome => effects.economicIncomeCents > 0;

  /// 这笔流水里算作收入的金额。收回垫付只把溢余算收入，结清部分是
  /// 自己的钱回到账户，不构成收入。
  int get countedIncomeCents {
    if (advanceRole != AdvanceRole.settlement) return amountCents;
    final left = amountCents - advanceSettledCents;
    return left < 0 ? 0 : left;
  }

  /// 这笔流水里算作个人消费的金额。普通流水就是整笔金额；
  /// 往来的结算流水冲本金不进支出，只有利息部分算。
  int get countedExpenseCents {
    switch (advanceRole) {
      case AdvanceRole.origin:
        return personalExpenseCents;
      case AdvanceRole.settlement:
        final left = amountCents - advanceSettledCents;
        return left < 0 ? 0 : left;
      case AdvanceRole.none:
        return amountCents;
    }
  }

  bool get countsAsExpense => effects.economicExpenseCents != 0;

  bool countsAsIncomeUnder(StatsBasis basis) => effects.incomeUnder(basis) > 0;

  int countedIncomeCentsUnder(StatsBasis basis) => effects.incomeUnder(basis);

  int countedExpenseCentsUnder(StatsBasis basis) => effects.expenseUnder(basis);

  /// 账户视图里的收支：资金转移的端点腿按方向算作这个账户的收入 / 支出。
  /// 账本合计（[LedgerView.incomeCents] / [LedgerView.expenseCents]）不计
  /// 资金转移，避免自己的钱在账户间挪动时把收支撑大；串联经过的中间腿
  /// 只是路径证据，也不计入。
  ///
  /// 账户视图按现金流：垫付原始支出算这个账户的支出，收回算收入。
  bool get countsAsAccountIncome =>
      isEffective &&
      affectsBalance &&
      (flow == FlowKind.income ||
          flow == FlowKind.yieldIncome ||
          statFlow == FlowKind.income);

  bool get countsAsAccountExpense =>
      isEffective &&
      affectsBalance &&
      (flow == FlowKind.expense || statFlow == FlowKind.expense);

  DateTime get effectiveMatchTime => matchTime ?? occurredAt;

  bool get isRefunded => status == TxnStatus.refunded;

  bool get isClosed => status == TxnStatus.closed;

  /// 既不是退款也不是关闭：这笔钱真的动过。`pending` 已扣款，仍算有效。
  bool get isEffective => !isRefunded && !isClosed;

  Txn copyWith({
    String? accountId,
    AccountKind? accountKind,
    int? amountCents,
    TxnStatus? status,
    FlowKind? flow,
    Direction? direction,
    String? counterparty,
    String? description,
    String? title,
    String? groupId,
    Set<TxnSource>? sources,
    Set<TxnPlatform>? platforms,
    PaymentLayer? layer,
    DateTime? matchTime,
    String? parentExternalId,
    String? channel,
    FlowKind? statFlow,
    bool? accountInferred,
    bool? accountLocked,
    String? billCategoryHint,
    TimeWindow? timeWindow,
    String? categoryId,
    bool clearCategory = false,
    String? categoryPath,
    CategorySource? categorySource,
    String? advanceId,
    bool clearAdvance = false,
    AdvanceRole? advanceRole,
    AdvanceKind? advanceKind,
    AdvanceState? advanceState,
    int? personalExpenseCents,
    int? advanceSettledCents,
    bool? affectsBalance,
    bool? needsReview,
  }) => Txn(
    id: id,
    accountId: accountId ?? this.accountId,
    accountKind: accountKind ?? this.accountKind,
    occurredAt: occurredAt,
    timeWindow: timeWindow ?? this.timeWindow,
    amountCents: amountCents ?? this.amountCents,
    amountCandidatesCents: amountCandidatesCents,
    direction: direction ?? this.direction,
    counterparty: counterparty ?? this.counterparty,
    description: description ?? this.description,
    title: title ?? this.title,
    externalId: externalId,
    status: status ?? this.status,
    flow: flow ?? this.flow,
    sources: sources ?? this.sources,
    platforms: platforms ?? this.platforms,
    groupId: groupId ?? this.groupId,
    rawId: rawId,
    rowIndex: rowIndex,
    layer: layer ?? this.layer,
    matchTime: matchTime ?? this.matchTime,
    parentExternalId: parentExternalId ?? this.parentExternalId,
    channel: channel ?? this.channel,
    statFlow: statFlow ?? this.statFlow,
    accountInferred: accountInferred ?? this.accountInferred,
    accountLocked: accountLocked ?? this.accountLocked,
    billCategoryHint: billCategoryHint ?? this.billCategoryHint,
    categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
    categoryPath: clearCategory ? null : (categoryPath ?? this.categoryPath),
    categorySource: categorySource ?? this.categorySource,
    advanceId: clearAdvance ? null : (advanceId ?? this.advanceId),
    advanceRole: advanceRole ?? this.advanceRole,
    advanceKind: advanceKind ?? this.advanceKind,
    advanceState: advanceState ?? this.advanceState,
    personalExpenseCents: personalExpenseCents ?? this.personalExpenseCents,
    advanceSettledCents: advanceSettledCents ?? this.advanceSettledCents,
    affectsBalance: affectsBalance ?? this.affectsBalance,
    needsReview: needsReview ?? this.needsReview,
  );
}

final class TransferGroup {
  const TransferGroup({
    required this.id,
    required this.txnIds,
    required this.confidence,
    this.fromAccountId,
    this.toAccountId,
  });

  final String id;
  final List<String> txnIds;
  final double confidence;

  /// 这笔资金转移的起点与终点。多段串联时是首尾两端，中间腿仍在 [txnIds]。
  /// 旧的手动组可能没有两端，展示层退回按方向取第一条腿。
  final String? fromAccountId;
  final String? toAccountId;
}

final class PendingItem {
  const PendingItem({
    required this.kind,
    required this.txnId,
    required this.message,
    this.candidateTxnIds = const [],
    this.candidatePaths = const [],
  });

  final PendingKind kind;
  final String? txnId;
  final String message;

  /// 疑似同一笔的候选流水 id。合并器不替用户决定时，把候选一起交出来。
  final List<String> candidateTxnIds;

  /// 路径候选：每个元素是一条候选路径的流水 id 列表。
  final List<List<String>> candidatePaths;
}

/// 一笔收回 / 还款的结算事实：金额与到账日独立于是否绑定了流水。
///
/// 只记欠条、没有绑定真实流水的还款也有结算记录，规划色带与对象排期
/// 都按它所在日期结清，而不是等一条流水来证明。
final class BorrowSettlement {
  const BorrowSettlement({
    required this.amountCents,
    required this.settledAt,
    this.txnId,
  });

  final int amountCents;
  final DateTime settledAt;
  final String? txnId;
}

/// 从某个资金位置临时挪到另一个资金位置的钱，以及约定什么时候补回。
/// 两侧都要能查到：被挪用的一侧待收回，占用的一侧待归还。
final class Borrow {
  const Borrow({
    required this.id,
    required this.fromAccountId,
    required this.toAccountId,
    required this.amountCents,
    required this.borrowedAt,
    required this.dueAt,
    required this.reason,
    required this.repaidCents,
    this.advanceKind = AdvanceKind.internalTransfer,
    this.originTxnId,
    this.externalParty,
    this.claimStatus = AdvanceClaimStatus.none,
    this.settleToOrigin = true,
    this.writtenOffCents = 0,
    this.estimatedLossCents = 0,
    this.settlements = const [],
    this.cancelled = false,
    this.originMissing = false,
    this.budgetId,
  });

  final String id;

  /// 钱从哪一侧出：待收时是我的账户，待还时是对外的人（没有账户）。
  final String? fromAccountId;
  final String? toAccountId;
  final int amountCents;
  final DateTime borrowedAt;

  /// 约定的补回时间。资金转移附带的补回没有期限，这里为空。
  final DateTime? dueAt;
  final String reason;
  final int repaidCents;

  final AdvanceKind advanceKind;

  /// 被标记为垫付的原始支出；手动借出 / 内部转移可能为空。
  final String? originTxnId;

  /// 外部公司 / 保险 / 个人。`toAccountId == null` 时展示。
  final String? externalParty;
  final AdvanceClaimStatus claimStatus;

  /// 没有关联流水的收回 / 还款是否强制落回原账户。false 时不补资金腿，
  /// 账户余额不动；钱实际到哪由真实流水关联表达。
  final bool settleToOrigin;

  /// 结束垫付时不再收回、转为自己承担的金额。不改余额。
  final int writtenOffCents;

  /// 对尚未收回金额作出的预计损失。名义应收和损失估计分开保存，
  /// 后续收款或核销不会改写当初的名义金额。
  final int estimatedLossCents;

  /// 每笔收回 / 还款的结算事实，按发生时间保留；绑定流水与否都记。
  final List<BorrowSettlement> settlements;

  final bool cancelled;

  /// 原始支出被用户删掉了：欠条仍然有效（钱还该收 / 还该还），
  /// 只是没有可点的来源流水，界面上要说明白，不再当成待确认异常。
  final bool originMissing;

  /// 这笔垫付 / 待收占用的分配预算节点；空表示不占用任何预算。
  final String? budgetId;

  Borrow copyWith({bool? originMissing}) => Borrow(
    id: id,
    fromAccountId: fromAccountId,
    toAccountId: toAccountId,
    amountCents: amountCents,
    borrowedAt: borrowedAt,
    dueAt: dueAt,
    reason: reason,
    repaidCents: repaidCents,
    advanceKind: advanceKind,
    originTxnId: originTxnId,
    externalParty: externalParty,
    claimStatus: claimStatus,
    settleToOrigin: settleToOrigin,
    writtenOffCents: writtenOffCents,
    estimatedLossCents: estimatedLossCents,
    settlements: settlements,
    cancelled: cancelled,
    originMissing: originMissing ?? this.originMissing,
    budgetId: budgetId,
  );

  int get outstandingCents {
    if (cancelled && repaidCents == 0 && writtenOffCents == 0) return 0;
    final left = amountCents - repaidCents - writtenOffCents;
    return left < 0 ? 0 : left;
  }

  bool get isSettled => outstandingCents == 0;

  /// 当前未收金额能够承载的损失估计。部分收回后，原估计超过未收
  /// 余额的部分自动封顶，不把预计可收回金额变成负数。
  int get appliedEstimatedLossCents => estimatedLossCents < outstandingCents
      ? estimatedLossCents
      : outstandingCents;

  int get recoverableCents => outstandingCents - appliedEstimatedLossCents;

  bool get isReimbursement => advanceKind == AdvanceKind.reimbursement;

  /// 别人借给我、需要我还的钱。`fromAccountId` 为空，来源是对外的人。
  bool get isPayable => advanceKind == AdvanceKind.debt;

  /// 对外待收：钱从我的账户出去，等对方还。记成备忘时没有账户。
  bool get isExternalReceivable => !isPayable && toAccountId == null;

  /// 账户之间的待补回 / 待归还，合并看净资产时两侧抵消。
  bool get isInternal =>
      !isPayable && fromAccountId != null && toAccountId != null;

  /// 对外应收 / 应付才构成特殊账户位置；同一资金池内部周转不生成
  /// claim 或 debt 账户。
  AccountKind? get specialAccountKind {
    if (isInternal) return null;
    if (isPayable) return AccountKind.debt;
    if (isExternalReceivable) return AccountKind.claim;
    return null;
  }

  /// 不再等收回、最终由自己承担的部分。取消垫付时是整笔未收回金额；
  /// 结束垫付时是剩余未结部分。
  int get personalCents {
    final left = amountCents - repaidCents - writtenOffCents;
    if (cancelled) return left < 0 ? writtenOffCents : writtenOffCents + left;
    return writtenOffCents;
  }

  AdvanceState get state {
    if (cancelled && repaidCents == 0 && writtenOffCents == 0) {
      return AdvanceState.cancelled;
    }
    if (outstandingCents == 0) {
      if (repaidCents >= amountCents) return AdvanceState.settled;
      return AdvanceState.writtenOff;
    }
    if (repaidCents > 0 || writtenOffCents > 0) {
      return AdvanceState.partiallySettled;
    }
    if (claimStatus == AdvanceClaimStatus.pending) return AdvanceState.pending;
    return AdvanceState.claimable;
  }
}

/// 资金池边界外的账户位置。余额统一为正的「还欠多少」或「应收多少」。
final class SpecialAccount {
  const SpecialAccount({
    required this.id,
    required this.displayName,
    required this.kind,
    required this.balanceCents,
  }) : assert(kind != AccountKind.funds),
       assert(balanceCents >= 0);

  final String id;
  final String displayName;
  final AccountKind kind;
  final int balanceCents;
}

final class Gap {
  const Gap({
    required this.accountId,
    required this.day,
    required this.kind,
    required this.message,
  });

  final String accountId;
  final DateTime day;
  final GapKind kind;
  final String message;
}

final class LedgerView {
  const LedgerView({
    required this.accounts,
    required List<Txn> txns,
    this.deletedTxns = const [],
    required this.groups,
    required this.pending,
    required this.gaps,
    required this.borrows,
    required this.balancesCents,
    required this.netInvestedCents,
    this.categories = CategoryTree.empty,
    this.parties = PartyBook.empty,
    this.paths = const [],
    this.wechatTransferInbox = const WechatTransferState.empty(),
    this.refundLinks = const [],
    this.reconciliationTodos = const [],
    this.accountAttributions = const [],
    this.expenseAdjustments = const [],
    this.mergeSurvivorOf = const {},
    this.totalFundsBaselineCents = 0,
    this.totalFundsBaselineAt,
    this.incomeLeverageLimitPercent = defaultIncomeLeverageLimitPercent,
    this.accountTrackingEnabled = true,
  }) : _txns = txns;

  factory LedgerView.empty() => const LedgerView(
    accounts: [],
    txns: [],
    groups: [],
    pending: [],
    gaps: [],
    borrows: [],
    balancesCents: {},
    netInvestedCents: {},
  );

  final List<Account> accounts;

  /// 账户追踪关闭时按一个默认资金池核算：没有账户归因的流水也照常流入/流出一个池。
  final bool accountTrackingEnabled;
  final List<Txn> _txns;

  /// 用户明确删除后仍保留在账本里的流水，供审计 / 回收站使用。
  final List<Txn> deletedTxns;
  final List<TransferGroup> groups;
  final List<PendingItem> pending;
  final List<Gap> gaps;
  final List<ReconciliationTodo> reconciliationTodos;

  /// 流水到账户的独立归因；自动候选不写 op。
  final List<AccountAttribution> accountAttributions;

  /// 不经过账户余额、但计入确认期间费用的事件。
  final List<ExpenseAdjustment> expenseAdjustments;

  /// 被合并掉的流水 id → 合并后保留的流水 id。采集提交后靠它判断
  /// 「这次识别到的内容并进了哪条已有流水」，未进入合并组的不在表里。
  final Map<String, String> mergeSurvivorOf;

  /// 领域层取流水的统一入口。默认不含已删除的流水。
  List<Txn> txnsOf({bool includeDeleted = false}) =>
      includeDeleted ? [..._txns, ...deletedTxns] : _txns;

  /// 自动识别后还没人工确认的截图流水，按时间从新到旧。
  List<Txn> get captureReviewTxns {
    final pending =
        [
          for (final txn in txnsOf())
            if (txn.needsReview && txn.isEffective) txn,
        ]..sort((a, b) {
          final byTime = b.occurredAt.compareTo(a.occurredAt);
          return byTime != 0 ? byTime : b.id.compareTo(a.id);
        });
    return pending;
  }

  /// 内置类目 + 用户类目 op 的合成树。
  final CategoryTree categories;

  /// 可复用的待收对象；垫付本身仍按名称字符串保存。
  final PartyBook parties;

  /// 临时挪用留下的欠条，按到期时间排序。外部报销与内部需补回共用。
  final List<Borrow> borrows;

  /// 统一的「垫付 / 应收」视图；`borrows` 保留旧名。
  List<Borrow> get advances => borrows;

  AccountAttribution? attributionOf(String txnId) {
    for (final attribution in accountAttributions) {
      if (attribution.txnId == txnId) return attribution;
    }
    return null;
  }

  /// 订单 / 支付单 / 资金腿拼出的支付路径，按时间排序。
  final List<PaymentPath> paths;

  /// 微信转账的三个桶：待确认转账、对方已收款待匹配、已退还/过期待匹配。
  /// 桶是派生视图，匹配成功的事件即被消费。
  final WechatTransferState wechatTransferInbox;

  /// 账单退款行与原笔的关联；两条都在账本里时流水页折叠成一行。
  final List<RefundLink> refundLinks;

  /// 各账户的推算余额：现金账户是现金，理财与小荷包是「期初 + 流水」。
  /// 理财余额是现金成本口径加上已到账收益，不是持仓市值。
  final Map<String, int> balancesCents;

  /// 理财账户的累计净投入（转入 − 申购/赎回流出），不是市值。
  final Map<String, int> netInvestedCents;

  /// 资金池余额：只含常规账户。未登记账户也能先有流水余额，仍属于物理位置；
  /// 是否已有期初锚点由账户页的 [assetsCents] 另行处理。
  int get fundsBalanceCents => accounts
      .where((account) => account.kind == AccountKind.funds && !account.deleted)
      .fold(0, (sum, account) => sum + (balancesCents[account.id] ?? 0));

  /// 用户级默认账户的期初基线与生效时刻。
  final int totalFundsBaselineCents;
  final DateTime? totalFundsBaselineAt;

  /// 支出预算创建时的收入负债比上限（百分比）。
  final int incomeLeverageLimitPercent;

  /// 默认绑定的用户级账户余额：基线 + 基线时刻之后的无账户流水。
  int get defaultAccountFundsCents {
    var delta = 0;
    final anchor = totalFundsBaselineAt;
    for (final txn in txnsOf()) {
      if (txn.accountId != null) continue;
      if (txn.isClosed || txn.isAccountUnread || !txn.affectsBalance) continue;
      if (anchor != null && !txn.occurredAt.isAfter(anchor)) continue;
      delta += txn.direction == Direction.inflow
          ? txn.amountCents
          : -txn.amountCents;
    }
    return totalFundsBaselineCents + delta;
  }

  /// 规划口径的总资金：有账户时是计入现金池的账户余额合计（不含理财）；
  /// 没有账户时退回默认绑定的用户级账户（基线 + 流水）。
  int get totalFundsCents {
    if (accounts.isEmpty) return defaultAccountFundsCents;
    return accounts
        .where(
          (account) =>
              account.kind == AccountKind.funds &&
              account.countsAsAsset &&
              !account.deleted &&
              !account.isInvestment,
        )
        .fold(0, (sum, account) => sum + (balancesCents[account.id] ?? 0));
  }

  /// 已登记、有期初锚点的常规账户余额。这个值仍供预算 / 支出建议使用，
  /// 不是包含应收、溢缴款和负债的财务报表总资产。
  int get assetsCents => accounts
      .where(
        (account) =>
            account.kind == AccountKind.funds &&
            account.countsAsAsset &&
            !account.deleted,
      )
      .fold(0, (sum, account) => sum + (balancesCents[account.id] ?? 0));

  /// 已登记信用账户的欠款合计。正余额（多还了）不算负债，另计入资产。
  int get liabilitiesCents => accounts
      .where(
        (account) =>
            account.kind == AccountKind.debt &&
            account.claimed &&
            !account.deleted,
      )
      .fold(0, (sum, account) {
        final balance = balancesCents[account.id] ?? 0;
        return balance < 0 ? sum - balance : sum;
      });

  /// 还没补回的钱。
  int get borrowedOutstandingCents =>
      borrows.fold(0, (sum, borrow) => sum + borrow.outstandingCents);

  /// 外部垫付的未结金额，算作应收；内部应收与应付在总资产里相互抵消，
  /// 不重复计入。
  int get receivablesCents => borrows
      .where((borrow) => borrow.isExternalReceivable)
      .fold(0, (sum, borrow) => sum + borrow.outstandingCents);

  /// 常规账户中的负债位置与对外借入合并为统一特殊账户视图。待收对象
  /// 也在这里获得稳定 id、类别和余额，计划可以关联而不必读取欠条状态。
  List<SpecialAccount> get specialAccounts {
    final result = <SpecialAccount>[
      for (final account in accounts)
        if (account.kind == AccountKind.debt && !account.deleted)
          SpecialAccount(
            id: account.id,
            displayName: account.displayName,
            kind: AccountKind.debt,
            balanceCents: _positiveOwed(balancesCents[account.id] ?? 0),
          ),
      for (final borrow in borrows)
        if (borrow.specialAccountKind case final kind?)
          if (borrow.outstandingCents > 0)
            SpecialAccount(
              id: 'advance:${borrow.id}',
              displayName: _specialAccountNameOf(borrow),
              kind: kind,
              balanceCents: borrow.outstandingCents,
            ),
    ]..sort((left, right) => left.id.compareTo(right.id));
    return List.unmodifiable(result);
  }

  /// 待收特殊账户余额。内部资金往来两头相抵，不属于对外待收账户。
  int get claimBalanceCents => specialAccounts
      .where((account) => account.kind == AccountKind.claim)
      .fold(0, (sum, account) => sum + account.balanceCents);

  /// 信用账户多还形成的正余额是资产，不能因为账户类型是负债就忽略。
  int get creditBalanceAssetsCents => accounts
      .where((account) => account.kind == AccountKind.debt && !account.deleted)
      .fold(0, (sum, account) {
        final balance = balancesCents[account.id] ?? 0;
        return balance > 0 ? sum + balance : sum;
      });

  /// 名义应收中预计无法收回的部分。
  int get receivableAllowanceCents => borrows
      .where((borrow) => borrow.isExternalReceivable)
      .fold(0, (sum, borrow) => sum + borrow.appliedEstimatedLossCents);

  /// 当前预计能够收回的应收金额。
  int get recoverableReceivablesCents =>
      receivablesCents - receivableAllowanceCents;

  /// 对外欠款（借入）的未结金额。信用卡等负债账户由 [liabilitiesCents] 汇总。
  int get externalPayablesCents => borrows
      .where((borrow) => borrow.isPayable)
      .fold(0, (sum, borrow) => sum + borrow.outstandingCents);

  /// 全部负债特殊账户：信用卡 / 花呗 / 他人垫付，加上对外借入。
  int get debtBalanceCents => specialAccounts
      .where((account) => account.kind == AccountKind.debt)
      .fold(0, (sum, account) => sum + account.balanceCents);

  /// 报表口径下的资产合计，使用有符号信用余额和预计可收回的应收。
  int get totalAssetsCents =>
      fundsBalanceCents +
      creditBalanceAssetsCents +
      recoverableReceivablesCents;

  /// 报表口径下的负债合计。
  int get totalLiabilitiesCents => debtBalanceCents;

  /// 同一核算主体的净资产。与总资产、总负债使用完全相同的账户范围。
  int get netWorthCents => totalAssetsCents - totalLiabilitiesCents;

  /// 每个资金位置的待补回金额：正数是被挪走、待收回；负数是占用了别的钱、待归还。
  /// 同一笔欠条两侧一正一负，合计为零。对外往来没有账户的一侧不产生位置。
  Map<String, int> get borrowPositionsCents {
    final positions = <String, int>{};
    for (final borrow in borrows) {
      if (borrow.isSettled) continue;
      final from = borrow.fromAccountId;
      if (from != null) {
        positions[from] = (positions[from] ?? 0) + borrow.outstandingCents;
      }
      final to = borrow.toAccountId;
      if (to != null) {
        positions[to] = (positions[to] ?? 0) - borrow.outstandingCents;
      }
    }
    return positions;
  }

  bool _inMonth(DateTime at, DateTime month) =>
      at.year == month.year && at.month == month.month;

  int incomeCents(DateTime month, {StatsBasis basis = StatsBasis.economic}) =>
      _effectsInMonth(month)
          .fold(0, (sum, effects) => sum + effects.incomeUnder(basis));

  /// 收入里由理财产生的那部分。
  int yieldCents(DateTime month) => txnsOf()
      .where(
        (txn) =>
            txn.flow == FlowKind.yieldIncome &&
            txn.isEffective &&
            _inMonth(txn.occurredAt, month),
      )
      .fold(0, (sum, txn) => sum + txn.amountCents);

  int expenseCents(DateTime month, {StatsBasis basis = StatsBasis.economic}) {
    final fromTxns = _effectsInMonth(month)
        .fold(0, (sum, effects) => sum + effects.expenseUnder(basis));
    if (basis != StatsBasis.economic) return fromTxns;
    return expenseAdjustments
        .where((item) => _inMonth(item.occurredAt, month))
        .fold(fromTxns, (sum, item) => sum + item.amountCents);
  }

  PoolCashFlow poolCashFlow(DateTime month) => _effectsInMonth(month).fold(
    PoolCashFlow.zero,
    (sum, effects) => sum + PoolCashFlow.fromEffects(effects),
  );

  Iterable<TxnEffects> _effectsInMonth(DateTime month) sync* {
    // 同一组的几条账户腿共同表达一次业务。先汇总物理变化，再按视角投影，
    // 否则还款会在资金腿和负债腿各被解释一次。
    final logicalTransactions = <String, List<Txn>>{};
    for (final txn in txnsOf()) {
      if (!_inMonth(txn.occurredAt, month)) continue;
      final key = txn.groupId == null
          ? 'txn:${txn.id}'
          : 'group:${txn.groupId}';
      logicalTransactions.putIfAbsent(key, () => []).add(txn);
    }
    for (final legs in logicalTransactions.values) {
      yield TxnEffects.combine(legs.map(effectsOf));
    }
  }

  AccountKind _kindOf(Txn txn) {
    for (final account in accounts) {
      if (account.id == txn.accountId) return account.kind;
    }
    return AccountKind.funds;
  }

  TxnEffects effectsOf(Txn txn) => accountTrackingEnabled
      ? txnEffectsOf(txn, accountKind: _kindOf(txn))
      : txnEffectsOf(txn, accountKind: AccountKind.funds, singlePool: true);
}

TxnEffects txnEffectsOf(
  Txn txn, {
  AccountKind accountKind = AccountKind.funds,
  /// 账户追踪关闭时所有流水都归一个默认资金池：没有 accountId 也照常动余额。
  bool singlePool = false,
}) {
  final effective = txn.isEffective;
  final balanceAffects =
      (singlePool || txn.accountId != null) &&
      !txn.isClosed &&
      !txn.isAccountUnread &&
      txn.affectsBalance;
  final signedAccountDelta = balanceAffects
      ? (txn.direction == Direction.inflow ? txn.amountCents : -txn.amountCents)
      : 0;
  final poolDelta = accountKind == AccountKind.funds ? signedAccountDelta : 0;
  var debtDelta = accountKind == AccountKind.debt ? -signedAccountDelta : 0;
  var claimDelta = accountKind == AccountKind.claim ? -signedAccountDelta : 0;
  final externalAdvance = txn.advanceKind != AdvanceKind.internalTransfer;
  if (balanceAffects &&
      accountKind == AccountKind.funds &&
      externalAdvance &&
      txn.advanceRole == AdvanceRole.origin) {
    if (txn.advanceKind == AdvanceKind.debt) {
      if (txn.direction == Direction.inflow) debtDelta += txn.amountCents;
    } else if (txn.direction == Direction.outflow) {
      claimDelta += txn.amountCents;
    }
  }
  if (balanceAffects &&
      accountKind == AccountKind.funds &&
      externalAdvance &&
      txn.advanceRole == AdvanceRole.settlement &&
      txn.direction == Direction.inflow) {
    claimDelta -= txn.advanceSettledCents;
  }
  if (balanceAffects &&
      accountKind == AccountKind.funds &&
      externalAdvance &&
      txn.advanceRole == AdvanceRole.settlement &&
      txn.direction == Direction.outflow) {
    debtDelta -= txn.advanceSettledCents;
  }

  final incomeAfterSettlement = txn.amountCents - txn.advanceSettledCents;
  final countedIncome = txn.advanceRole != AdvanceRole.settlement
      ? txn.amountCents
      : incomeAfterSettlement < 0
      ? 0
      : incomeAfterSettlement;
  // 收支口径跟着类型走，两侧对称：
  // - 垫付原始支出按个人承担额；
  // - 往来的结算流水冲本金不进收支：收回的溢余才是收入（上面），
  //   还款里超出本金的部分（利息）才是支出（下面）。
  final int countedExpense;
  switch (txn.advanceRole) {
    case AdvanceRole.origin:
      countedExpense = txn.personalExpenseCents;
    case AdvanceRole.settlement:
      final left = txn.amountCents - txn.advanceSettledCents;
      countedExpense = left < 0 ? 0 : left;
    case AdvanceRole.none:
      countedExpense = txn.amountCents;
  }

  final economicIncome =
      effective &&
          !(txn.advanceRole == AdvanceRole.origin &&
              txn.advanceKind == AdvanceKind.debt) &&
          (txn.flow == FlowKind.income || txn.flow == FlowKind.yieldIncome) &&
          countedIncome > 0
      ? countedIncome
      : 0;
  final refundReversal =
      txn.isRefunded &&
      !txn.isClosed &&
      txn.flow == FlowKind.expense &&
      txn.direction == Direction.inflow;
  final refundedPurchase =
      txn.isRefunded &&
      !txn.isClosed &&
      txn.flow == FlowKind.expense &&
      txn.direction == Direction.outflow;
  final economicExpense = txn.flow != FlowKind.expense || countedExpense <= 0
      ? 0
      : effective
      ? countedExpense
      : refundReversal
      ? -countedExpense
      : refundedPurchase
      ? countedExpense
      : 0;
  final isFundsTransfer =
      balanceAffects &&
      accountKind == AccountKind.funds &&
      (txn.flow == FlowKind.transfer ||
          txn.flow == FlowKind.investmentIn ||
          txn.flow == FlowKind.investmentOut);

  return TxnEffects(
    accountDeltaCents: signedAccountDelta,
    poolDeltaCents: poolDelta,
    claimDeltaCents: claimDelta,
    debtDeltaCents: debtDelta,
    economicIncomeCents: economicIncome,
    economicExpenseCents: economicExpense,
    transferInCents: isFundsTransfer && txn.direction == Direction.inflow
        ? txn.amountCents
        : 0,
    transferOutCents: isFundsTransfer && txn.direction == Direction.outflow
        ? txn.amountCents
        : 0,
  );
}

int _positiveOwed(int balanceCents) => balanceCents < 0 ? -balanceCents : 0;

String _specialAccountNameOf(Borrow borrow) {
  final party = borrow.externalParty?.trim() ?? '';
  return party.isEmpty ? borrow.reason : party;
}
