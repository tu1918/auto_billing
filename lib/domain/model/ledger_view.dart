import 'draft.dart';
import 'payment_path.dart';
import 'wechat_transfer.dart';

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
}

enum GapKind { noData, balanceMismatch }

final class Account {
  const Account({
    required this.id,
    required this.displayName,
    required this.type,
    required this.claimed,
    required this.openingBalanceCents,
    required this.countsAsAsset,
    this.openingBalanceAt,
  });

  final String id;
  final String displayName;
  final AccountType type;
  final bool claimed;
  final int openingBalanceCents;

  /// 期初余额对应的时刻。注册时就是注册那一刻，之前的流水已经在期初里。
  final DateTime? openingBalanceAt;
  final bool countsAsAsset;

  bool get isInvestment => type == AccountType.investment;

  /// 花呗与信用卡是欠款，不是自己的钱。
  bool get isLiability =>
      type == AccountType.huabei || type == AccountType.creditCard;
}

final class Txn {
  const Txn({
    required this.id,
    required this.accountId,
    required this.occurredAt,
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
  });

  final String id;
  final String accountId;
  final DateTime occurredAt;
  final int amountCents;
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

  bool get countsAsIncome =>
      isEffective &&
      (flow == FlowKind.income || flow == FlowKind.yieldIncome);

  bool get countsAsExpense => isEffective && flow == FlowKind.expense;

  /// 账户视图里的收支：资金转移的端点腿按方向算作这个账户的收入 / 支出。
  /// 账本合计（[LedgerView.incomeCents] / [LedgerView.expenseCents]）不计
  /// 资金转移，避免自己的钱在账户间挪动时把收支撑大；串联经过的中间腿
  /// 只是路径证据，也不计入。
  bool get countsAsAccountIncome =>
      countsAsIncome || (isEffective && statFlow == FlowKind.income);

  bool get countsAsAccountExpense =>
      countsAsExpense || (isEffective && statFlow == FlowKind.expense);

  DateTime get effectiveMatchTime => matchTime ?? occurredAt;

  bool get isRefunded => status == TxnStatus.refunded;

  bool get isClosed => status == TxnStatus.closed;

  /// 既不是退款也不是关闭：这笔钱真的动过。`pending` 已扣款，仍算有效。
  bool get isEffective => !isRefunded && !isClosed;

  Txn copyWith({
    String? accountId,
    int? amountCents,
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
  }) => Txn(
    id: id,
    accountId: accountId ?? this.accountId,
    occurredAt: occurredAt,
    amountCents: amountCents ?? this.amountCents,
    direction: direction ?? this.direction,
    counterparty: counterparty ?? this.counterparty,
    description: description ?? this.description,
    title: title ?? this.title,
    externalId: externalId,
    status: status,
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
  });

  final String id;
  final String fromAccountId;
  final String? toAccountId;
  final int amountCents;
  final DateTime borrowedAt;

  /// 约定的补回时间。资金转移附带的补回没有期限，这里为空。
  final DateTime? dueAt;
  final String reason;
  final int repaidCents;

  int get outstandingCents {
    final left = amountCents - repaidCents;
    return left < 0 ? 0 : left;
  }

  bool get isSettled => outstandingCents == 0;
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
    required this.txns,
    required this.groups,
    required this.pending,
    required this.gaps,
    required this.borrows,
    required this.balancesCents,
    required this.netInvestedCents,
    this.paths = const [],
    this.wechatTransferInbox = const WechatTransferState.empty(),
  });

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
  final List<Txn> txns;
  final List<TransferGroup> groups;
  final List<PendingItem> pending;
  final List<Gap> gaps;

  /// 临时挪用留下的欠条，按到期时间排序。
  final List<Borrow> borrows;

  /// 订单 / 支付单 / 资金腿拼出的支付路径，按时间排序。
  final List<PaymentPath> paths;

  /// 微信转账的三个桶：待确认转账、对方已收款待匹配、已退还/过期待匹配。
  /// 桶是派生视图，匹配成功的事件即被消费。
  final WechatTransferState wechatTransferInbox;

  /// 各账户的推算余额：现金账户是现金，理财与小荷包是「期初 + 流水」。
  /// 理财余额是现金成本口径加上已到账收益，不是持仓市值。
  final Map<String, int> balancesCents;

  /// 理财账户的累计净投入（转入 − 申购/赎回流出），不是市值。
  final Map<String, int> netInvestedCents;

  /// 自己的钱：注册过的现金、银行卡、理财与小荷包账户余额之和。
  /// 未注册的账户没有期初锚点，不计入，避免注册前后总资产跳变。
  int get assetsCents => accounts
      .where((account) => account.countsAsAsset)
      .fold(0, (sum, account) => sum + (balancesCents[account.id] ?? 0));

  /// 已登记的信用卡与花呗欠款合计。正余额（多还了）不算负债。
  int get liabilitiesCents => accounts
      .where((account) => account.claimed && account.isLiability)
      .fold(0, (sum, account) {
        final balance = balancesCents[account.id] ?? 0;
        return balance < 0 ? sum - balance : sum;
      });

  /// 还没补回的钱。
  int get borrowedOutstandingCents =>
      borrows.fold(0, (sum, borrow) => sum + borrow.outstandingCents);

  /// 每个资金位置的待补回金额：正数是被挪走、待收回；负数是占用了别的钱、待归还。
  /// 同一笔欠条两侧一正一负，合计为零。
  Map<String, int> get borrowPositionsCents {
    final positions = <String, int>{};
    for (final borrow in borrows) {
      if (borrow.isSettled) continue;
      positions[borrow.fromAccountId] =
          (positions[borrow.fromAccountId] ?? 0) + borrow.outstandingCents;
      final to = borrow.toAccountId;
      if (to != null) {
        positions[to] = (positions[to] ?? 0) - borrow.outstandingCents;
      }
    }
    return positions;
  }

  bool _inMonth(DateTime at, DateTime month) =>
      at.year == month.year && at.month == month.month;

  int incomeCents(DateTime month) => txns
      .where((txn) => txn.countsAsIncome && _inMonth(txn.occurredAt, month))
      .fold(0, (sum, txn) => sum + txn.amountCents);

  /// 收入里由理财产生的那部分。
  int yieldCents(DateTime month) => txns
      .where(
        (txn) =>
            txn.flow == FlowKind.yieldIncome &&
            txn.isEffective &&
            _inMonth(txn.occurredAt, month),
      )
      .fold(0, (sum, txn) => sum + txn.amountCents);

  int expenseCents(DateTime month) => txns
      .where((txn) => txn.countsAsExpense && _inMonth(txn.occurredAt, month))
      .fold(0, (sum, txn) => sum + txn.amountCents);
}
