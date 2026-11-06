import 'draft.dart';

enum TxnSource { csv, sms, notify, manual }

enum FlowKind {
  income,
  expense,
  transfer,
  investmentIn,
  investmentOut,
  yieldIncome,
  adjustment,
}

enum PendingKind { transferCandidate, parseIssue, unclaimedAccount, unparsedRaw }

enum GapKind { noData, balanceMismatch }

final class Account {
  const Account({
    required this.id,
    required this.displayName,
    required this.type,
    required this.claimed,
    required this.openingBalanceCents,
    required this.countsAsAsset,
  });

  final String id;
  final String displayName;
  final AccountType type;
  final bool claimed;
  final int openingBalanceCents;
  final bool countsAsAsset;

  bool get isInvestment => type == AccountType.investment;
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
    required this.externalId,
    required this.status,
    required this.flow,
    required this.sources,
    required this.groupId,
    required this.rawId,
    required this.rowIndex,
  });

  final String id;
  final String accountId;
  final DateTime occurredAt;
  final int amountCents;
  final Direction direction;
  final String counterparty;
  final String description;
  final String? externalId;
  final TxnStatus status;
  final FlowKind flow;

  /// 这笔流水由哪些来源共同证明。
  final Set<TxnSource> sources;
  final String? groupId;
  final String rawId;
  final int rowIndex;

  bool get isRefunded => status == TxnStatus.refunded;

  bool get isClosed => status == TxnStatus.closed;

  /// 既不是退款也不是关闭：这笔钱真的动过。
  bool get isEffective => !isRefunded && !isClosed;

  Txn copyWith({FlowKind? flow, String? groupId, Set<TxnSource>? sources}) => Txn(
        id: id,
        accountId: accountId,
        occurredAt: occurredAt,
        amountCents: amountCents,
        direction: direction,
        counterparty: counterparty,
        description: description,
        externalId: externalId,
        status: status,
        flow: flow ?? this.flow,
        sources: sources ?? this.sources,
        groupId: groupId ?? this.groupId,
        rawId: rawId,
        rowIndex: rowIndex,
      );
}

final class TransferGroup {
  const TransferGroup({
    required this.id,
    required this.txnIds,
    required this.confidence,
  });

  final String id;
  final List<String> txnIds;
  final double confidence;
}

final class PendingItem {
  const PendingItem({
    required this.kind,
    required this.txnId,
    required this.message,
  });

  final PendingKind kind;
  final String? txnId;
  final String message;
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
    required this.balancesCents,
    required this.netInvestedCents,
  });

  factory LedgerView.empty() => const LedgerView(
        accounts: [],
        txns: [],
        groups: [],
        pending: [],
        gaps: [],
        balancesCents: {},
        netInvestedCents: {},
      );

  final List<Account> accounts;
  final List<Txn> txns;
  final List<TransferGroup> groups;
  final List<PendingItem> pending;
  final List<Gap> gaps;

  /// 现金账户的推算余额。
  final Map<String, int> balancesCents;

  /// 理财账户的累计净投入（转入 − 申购/赎回流出），不是市值。
  final Map<String, int> netInvestedCents;

  bool _inMonth(DateTime at, DateTime month) =>
      at.year == month.year && at.month == month.month;

  int incomeCents(DateTime month) => txns
      .where((txn) =>
          txn.flow == FlowKind.income &&
          txn.isEffective &&
          _inMonth(txn.occurredAt, month))
      .fold(0, (sum, txn) => sum + txn.amountCents);

  int expenseCents(DateTime month) => txns
      .where((txn) =>
          txn.flow == FlowKind.expense &&
          txn.isEffective &&
          _inMonth(txn.occurredAt, month))
      .fold(0, (sum, txn) => sum + txn.amountCents);
}
