import 'model/draft.dart';
import 'model/evidence.dart';
import 'model/ledger_view.dart';
import 'model/op.dart';

final class DerivationConfig {
  const DerivationConfig({
    this.mergeWindow = const Duration(minutes: 10),
    this.pairWindow = const Duration(minutes: 10),
    this.repayWindow = const Duration(hours: 2),
    this.autoThreshold = 0.8,
    this.pendingThreshold = 0.5,
  });

  final Duration mergeWindow;
  final Duration pairWindow;
  final Duration repayWindow;
  final double autoThreshold;
  final double pendingThreshold;
}

AccountType accountTypeOf(String hint) {
  if (hint.contains('余额宝') ||
      hint.contains('零钱通') ||
      hint.contains('理财通') ||
      hint.contains('基金')) {
    return AccountType.investment;
  }
  if (hint.contains('花呗')) return AccountType.huabei;
  if (hint.contains('零钱') || hint.contains('微信')) {
    return AccountType.wechatWallet;
  }
  if (hint.contains('余额') || hint.contains('支付宝')) {
    return AccountType.alipayWallet;
  }
  if (hint.contains('储蓄卡') || hint.contains('银行') || hint.contains('卡')) {
    return AccountType.bankCard;
  }
  return AccountType.other;
}

String accountIdOf(String hint) => 'acct:$hint';

FlowKind flowKindOf(TxnDraft draft) => switch (draft.flowHint) {
      FlowHint.transfer => FlowKind.transfer,
      FlowHint.yieldIncome => FlowKind.yieldIncome,
      FlowHint.investmentIn => FlowKind.investmentIn,
      FlowHint.investmentOut => FlowKind.investmentOut,
      FlowHint.none =>
        draft.direction == Direction.outflow ? FlowKind.expense : FlowKind.income,
    };

LedgerView derive(
  Evidence evidence, [
  DerivationConfig config = const DerivationConfig(),
]) {
  final claims = <String, AccountClaimed>{};
  final merges = <String, String>{};
  for (final decision in evidence.decisions) {
    switch (decision) {
      case AccountClaimed():
        claims[decision.accountId] = decision;
      case AccountMerged():
        merges[decision.fromAccountId] = decision.intoAccountId;
      default:
        break;
    }
  }

  String resolve(String accountId) {
    var current = accountId;
    final guard = <String>{};
    while (merges.containsKey(current) && guard.add(current)) {
      current = merges[current]!;
    }
    return current;
  }

  final accounts = <String, Account>{};
  final txns = <Txn>[];

  for (final entry in evidence.parsedByRaw.entries) {
    for (final draft in entry.value.drafts) {
      final accountId = resolve(accountIdOf(draft.accountHint));
      accounts.putIfAbsent(accountId, () {
        final claim = claims[accountId];
        return Account(
          id: accountId,
          displayName: claim?.name ?? draft.accountHint,
          type: claim?.type ?? accountTypeOf(draft.accountHint),
          claimed: claim != null,
          openingBalanceCents: claim?.openingBalanceCents ?? 0,
          countsAsAsset: claim != null && claim.type != AccountType.other,
        );
      });
      txns.add(
        Txn(
          id: 'txn:${entry.key}:${draft.rowIndex}',
          accountId: accountId,
          occurredAt: draft.occurredAt,
          amountCents: draft.amountCents,
          direction: draft.direction,
          counterparty: draft.counterparty,
          description: draft.description,
          externalId: draft.externalId,
          status: draft.status,
          flow: flowKindOf(draft),
          sources: const {TxnSource.csv},
          groupId: null,
          rawId: entry.key,
          rowIndex: draft.rowIndex,
        ),
      );
    }
  }

  txns.sort((a, b) {
    final byTime = a.occurredAt.compareTo(b.occurredAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });

  final balances = <String, int>{};
  final netInvested = <String, int>{};
  for (final account in accounts.values) {
    final mine = txns.where((txn) => txn.accountId == account.id);
    final delta = mine.fold<int>(
      0,
      (sum, txn) =>
          sum +
          (txn.direction == Direction.inflow ? txn.amountCents : -txn.amountCents),
    );
    if (account.isInvestment) {
      netInvested[account.id] = account.openingBalanceCents + delta;
    } else {
      balances[account.id] = account.openingBalanceCents + delta;
    }
  }

  final pending = <PendingItem>[
    for (final account in accounts.values)
      if (!account.claimed)
        PendingItem(
          kind: PendingKind.unclaimedAccount,
          txnId: null,
          message: '账户「${account.displayName}」待认领',
        ),
    for (final rawId in evidence.raws.keys)
      if (!evidence.parsedByRaw.containsKey(rawId))
        PendingItem(
          kind: PendingKind.unparsedRaw,
          txnId: null,
          message: '原始记录 $rawId 尚未解析',
        ),
  ];

  final accountList = accounts.values.toList()
    ..sort((a, b) => a.id.compareTo(b.id));

  return LedgerView(
    accounts: accountList,
    txns: txns,
    groups: const [],
    pending: pending,
    gaps: const [],
    balancesCents: balances,
    netInvestedCents: netInvested,
  );
}
