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

/// 认领之后算作自己资产的账户类型。花呗、信用卡是欠款，不在此列。
const _assetTypes = {
  AccountType.wechatWallet,
  AccountType.alipayWallet,
  AccountType.bankCard,
  AccountType.investment,
  AccountType.savingsPouch,
  AccountType.cash,
};

AccountType accountTypeOf(String hint) {
  if (hint.contains('小荷包')) return AccountType.savingsPouch;
  if (hint.contains('余额宝') ||
      hint.contains('零钱通') ||
      hint.contains('理财通') ||
      hint.contains('基金') ||
      hint.contains('理财') ||
      hint.contains('黄金') ||
      hint.contains('定期') ||
      hint.contains('帮你投')) {
    return AccountType.investment;
  }
  if (hint.contains('花呗')) return AccountType.huabei;
  if (hint.contains('信用卡')) return AccountType.creditCard;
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
  final rawClaims = <String, AccountClaimed>{};
  final merges = <String, String>{};
  final deleted = <String>{};
  final corrections = <String, Map<String, Object?>>{};
  final confirmedGroups = <List<String>>[];
  final rejectedId = <String>{};
  final adjustments = <AdjustmentAdded>[];
  final borrowedOps = <Borrowed>[];
  final repayOps = <BorrowRepaid>[];

  for (final decision in evidence.decisions) {
    switch (decision) {
      case AccountClaimed():
        rawClaims[decision.accountId] = decision;
      case AccountMerged():
        merges[decision.fromAccountId] = decision.intoAccountId;
      case TxnDeleted():
        deleted.add(decision.txnId);
      case FieldLocked():
        corrections.putIfAbsent(decision.txnId, () => {})[decision.field] =
            decision.value;
      case TransferConfirmed():
        confirmedGroups.add(decision.txnIds);
      case TransferRejected():
        rejectedId.addAll(decision.txnIds);
      case AdjustmentAdded():
        adjustments.add(decision);
      case Borrowed():
        borrowedOps.add(decision);
      case BorrowRepaid():
        repayOps.add(decision);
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

  /// 认领跟着逻辑实体走：合并之后仍然认得出来。
  final claims = <String, AccountClaimed>{
    for (final entry in rawClaims.entries) resolve(entry.key): entry.value,
  };

  final repaidById = <String, int>{};
  for (final op in repayOps) {
    repaidById[op.borrowId] = (repaidById[op.borrowId] ?? 0) + op.amountCents;
  }

  final borrows = [
    for (final op in borrowedOps)
      Borrow(
        id: op.id,
        fromAccountId: resolve(op.fromAccountId),
        toAccountId:
            op.toAccountId == null ? null : resolve(op.toAccountId!),
        amountCents: op.amountCents,
        borrowedAt: op.recordedAt,
        dueAt: op.dueAt,
        reason: op.reason,
        repaidCents: repaidById[op.id] ?? 0,
      ),
  ]..sort((a, b) {
      final byDue = a.dueAt.compareTo(b.dueAt);
      return byDue != 0 ? byDue : a.id.compareTo(b.id);
    });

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
          openingBalanceAt: claim?.recordedAt,
          countsAsAsset: claim != null && _assetTypes.contains(claim.type),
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
      .where((txn) => !deleted.contains(txn.id))
      .map((txn) => txn.copyWith(flow: explicitFlows[txn.id] ?? classify(txn)))
      .toList();

  final pairing = pairTransfers(
    classified.where((txn) => !rejectedId.contains(txn.id)).toList(),
    config,
  );

  final groups = <TransferGroup>[...pairing.groups];
  for (final ids in confirmedGroups) {
    final sorted = [...ids]..sort();
    groups.add(
      TransferGroup(id: sorted.first, txnIds: sorted, confidence: 1.0),
    );
  }

  final groupByTxn = <String, TransferGroup>{};
  for (final group in groups) {
    for (final id in group.txnIds) {
      groupByTxn[id] = group;
    }
  }

  Txn withCorrections(Txn txn) {
    final patch = corrections[txn.id];
    if (patch == null) return txn;
    return Txn(
      id: txn.id,
      accountId: txn.accountId,
      occurredAt: txn.occurredAt,
      amountCents: txn.amountCents,
      direction: txn.direction,
      counterparty: patch['counterparty'] as String? ?? txn.counterparty,
      description: patch['description'] as String? ?? txn.description,
      externalId: txn.externalId,
      status: txn.status,
      flow: txn.flow,
      sources: txn.sources,
      groupId: txn.groupId,
      rawId: txn.rawId,
      rowIndex: txn.rowIndex,
    );
  }

  final txns = classified
      .map((txn) {
        final group = groupByTxn[txn.id];
        final grouped = group == null
            ? txn
            : txn.copyWith(groupId: group.id, flow: FlowKind.transfer);
        return withCorrections(grouped);
      })
      .toList();

  for (final adjustment in adjustments) {
    final accountId = resolve(adjustment.accountId);
    accounts.putIfAbsent(
      accountId,
      () => Account(
        id: accountId,
        displayName: adjustment.accountId.replaceFirst('acct:', ''),
        type: accountTypeOf(adjustment.accountId),
        claimed: true,
        openingBalanceCents: 0,
        countsAsAsset:
            _assetTypes.contains(accountTypeOf(adjustment.accountId)),
      ),
    );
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
        groupId: null,
        rawId: '',
        rowIndex: 0,
      ),
    );
  }

  txns.sort((a, b) {
    final byTime = a.occurredAt.compareTo(b.occurredAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });

  const investedFlows = {
    FlowKind.transfer,
    FlowKind.investmentIn,
    FlowKind.investmentOut,
  };

  int signedDelta(Iterable<Txn> items) => items
      .where((txn) => !txn.isClosed)
      .fold<int>(
        0,
        (sum, txn) => sum +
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
      netInvested[account.id] = account.openingBalanceCents +
          signedDelta(counted.where((txn) => investedFlows.contains(txn.flow)));
    }
  }

  /// 同一账户取时间最晚的那条余额短信，并与「那一刻」的推算余额比对。
  final latestSms =
      <String, ({int cents, DateTime at, String accountId})>{};
  for (final entry in evidence.parsedByRaw.entries) {
    final raw = evidence.raws[entry.key];
    final balanceText = raw?.meta['balance'];
    if (balanceText == null || entry.value.drafts.isEmpty) continue;
    final cents = Money.tryParse(balanceText)?.cents;
    if (cents == null) continue;
    final accountId = resolve(accountIdOf(entry.value.drafts.first.accountHint));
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
    final upTo = txns.where((txn) =>
        txn.accountId == account.id && !txn.occurredAt.isAfter(snapshot.at));
    smsChecks[entry.key] = (
      smsCents: snapshot.cents,
      derivedCents: account.openingBalanceCents + signedDelta(upTo),
      at: snapshot.at,
    );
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
    for (final parsed in evidence.parsedByRaw.values)
      for (final issue in parsed.issues)
        PendingItem(
          kind: PendingKind.parseIssue,
          txnId: null,
          message: '第 ${issue.rowIndex} 行 ${issue.field}：${issue.message}',
        ),
    ...pairing.pending.where((item) => !rejectedId.contains(item.txnId)),
  ];

  final accountList = accounts.values.toList()
    ..sort((a, b) => a.id.compareTo(b.id));

  return LedgerView(
    accounts: accountList,
    txns: txns,
    groups: groups,
    pending: pending,
    borrows: borrows,
    gaps: detectGaps(
      txns: txns,
      smsChecks: smsChecks,
      batches: evidence.batches,
    ),
    balancesCents: balances,
    netInvestedCents: netInvested,
  );
}
