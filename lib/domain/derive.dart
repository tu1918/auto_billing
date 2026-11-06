import '../core/money.dart';
import 'derivation_config.dart';
import 'model/draft.dart';
import 'model/evidence.dart';
import 'model/ledger_view.dart';
import 'model/op.dart';
import 'rules/classify.dart';
import 'rules/dedupe.dart';
import 'rules/gap.dart';
import 'rules/pairing.dart';

export 'derivation_config.dart';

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

TxnSource sourceOf(CaptureKind kind) => switch (kind) {
      CaptureKind.csvWechat || CaptureKind.csvAlipay => TxnSource.csv,
      CaptureKind.bankSms => TxnSource.sms,
      CaptureKind.wechatNotify || CaptureKind.alipayNotify => TxnSource.notify,
    };

FlowKind flowKindOf(TxnDraft draft) => switch (draft.flowHint) {
      FlowHint.transfer => FlowKind.transfer,
      FlowHint.yieldIncome => FlowKind.yieldIncome,
      FlowHint.investmentIn => FlowKind.investmentIn,
      FlowHint.investmentOut => FlowKind.investmentOut,
      FlowHint.none => draft.direction == Direction.outflow
          ? FlowKind.expense
          : FlowKind.income,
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
  final rawTxns = <Txn>[];

  /// 账单里的显式标记（如支付宝「不计收支」）优先于关键词推断。
  final explicitFlows = <String, FlowKind>{};

  for (final entry in evidence.parsedByRaw.entries) {
    final source = evidence.raws[entry.key] == null
        ? TxnSource.csv
        : sourceOf(evidence.raws[entry.key]!.source);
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
      final txnId = 'txn:${entry.key}:${draft.rowIndex}';
      if (draft.flowHint != FlowHint.none) {
        explicitFlows[txnId] = flowKindOf(draft);
      }
      rawTxns.add(
        Txn(
          id: txnId,
          accountId: accountId,
          occurredAt: draft.occurredAt,
          amountCents: draft.amountCents,
          direction: draft.direction,
          counterparty: draft.counterparty,
          description: draft.description,
          externalId: draft.externalId,
          status: draft.status,
          flow: flowKindOf(draft),
          sources: {source},
          groupId: null,
          rawId: entry.key,
          rowIndex: draft.rowIndex,
        ),
      );
    }
  }

  final merged = mergeTxns(rawTxns, window: config.mergeWindow).txns;
  final classified = merged
      .map((txn) => txn.copyWith(flow: explicitFlows[txn.id] ?? classify(txn)))
      .toList();
  final pairing = pairTransfers(classified, config);

  final groupByTxn = <String, TransferGroup>{};
  for (final group in pairing.groups) {
    for (final id in group.txnIds) {
      groupByTxn[id] = group;
    }
  }

  final txns = classified
      .map((txn) {
        final group = groupByTxn[txn.id];
        if (group == null) return txn;
        return txn.copyWith(groupId: group.id, flow: FlowKind.transfer);
      })
      .toList()
    ..sort((a, b) {
      final byTime = a.occurredAt.compareTo(b.occurredAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });

  /// 银行短信自带的余额，用来和推算余额对账。
  final smsBalances = <String, ({int cents, DateTime at})>{};
  for (final entry in evidence.parsedByRaw.entries) {
    final raw = evidence.raws[entry.key];
    final balanceText = raw?.meta['balance'];
    if (balanceText == null || entry.value.drafts.isEmpty) continue;
    final cents = Money.tryParse(balanceText)?.cents;
    if (cents == null) continue;
    final accountId = resolve(accountIdOf(entry.value.drafts.first.accountHint));
    smsBalances[accountId] = (cents: cents, at: raw!.recordedAt);
  }

  const investedFlows = {
    FlowKind.transfer,
    FlowKind.investmentIn,
    FlowKind.investmentOut,
  };

  final balances = <String, int>{};
  final netInvested = <String, int>{};
  for (final account in accounts.values) {
    final mine = txns.where((txn) => txn.accountId == account.id);
    int delta(Iterable<Txn> items) => items.fold<int>(
          0,
          (sum, txn) => sum +
              (txn.direction == Direction.inflow
                  ? txn.amountCents
                  : -txn.amountCents),
        );
    if (account.isInvestment) {
      netInvested[account.id] = account.openingBalanceCents +
          delta(mine.where((txn) => investedFlows.contains(txn.flow)));
    } else {
      balances[account.id] = account.openingBalanceCents + delta(mine);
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
    ...pairing.pending,
  ];

  final accountList = accounts.values.toList()
    ..sort((a, b) => a.id.compareTo(b.id));

  return LedgerView(
    accounts: accountList,
    txns: txns,
    groups: pairing.groups,
    pending: pending,
    gaps: detectGaps(
      txns: txns,
      balances: balances,
      smsBalances: smsBalances,
      batches: evidence.batches,
    ),
    balancesCents: balances,
    netInvestedCents: netInvested,
  );
}
