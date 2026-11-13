import '../core/money.dart';
import 'derivation_config.dart';
import 'model/draft.dart';
import 'model/evidence.dart';
import 'model/ledger_view.dart';
import 'model/op.dart';
import 'parser/alipay_payment_method.dart';
import 'parser/registry.dart' show alipayParserVersion;
import 'rules/classify.dart';
import 'rules/dedupe.dart';
import 'rules/gap.dart';
import 'rules/pairing.dart';
import 'rules/path_matching.dart';

export 'derivation_config.dart';

/// 认领之后算作自己资产的账户类型。花呗、信用卡是欠款，不在此列。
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
  // 京东白条、美团月付都是先消费后还款的负债，不是自己的钱。
  if (hint.contains('白条') || hint.contains('月付')) {
    return AccountType.creditCard;
  }
  if (hint.contains('京东余额')) return AccountType.jdWallet;
  if (hint.contains('美团余额')) return AccountType.meituanWallet;
  if (hint.contains('抖音余额')) return AccountType.douyinWallet;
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

/// 账单里的支付方式会带优惠后缀（如「工商银行储蓄卡(5590)&红包」），
/// 也会用「账户余额」「余额」「支付宝余额」指同一个位置。账户身份按
/// 规范化后的文本生成，避免一笔优惠造出一个新账户。
String canonicalAccountHint(String hint, {CaptureKind? source}) {
  var text = hint.trim();
  // 旧数据里组合支付可能还没被拆开：优惠段不是账户，取第一个出资段。
  final funding = alipayFundingAccountOf(text);
  if (funding != null) text = funding;

  if (text.isEmpty || text == '/') {
    return switch (source) {
      CaptureKind.csvAlipay ||
      CaptureKind.csvPouch ||
      CaptureKind.alipayNotify ||
      CaptureKind.alipayPage => '支付宝余额',
      CaptureKind.csvJd => '京东余额',
      CaptureKind.csvMeituan => '美团余额',
      CaptureKind.csvDouyin => '抖音余额',
      _ => '零钱',
    };
  }
  if (text == '账户余额' || text == '余额' || text == '支付宝余额') {
    return '支付宝余额';
  }
  if (text == '微信零钱' || text == '零钱' || text == '微信支付') return '零钱';
  // 京东/美团账单里的支付方式写的是「微信支付 / 支付宝支付」，
  // 指的就是对应的钱包，不能因此多出两个账户。
  if (text == '支付宝支付' || text == '支付宝') return '支付宝余额';
  if (text == '京东支付') return '京东余额';
  if (text == '美团支付') return '美团余额';

  for (final bank in const ['工商银行', '建设银行', '农业银行']) {
    final prefixed = '中国$bank';
    if (text.startsWith(prefixed)) {
      text = '$bank${text.substring(prefixed.length)}';
      break;
    }
  }
  return text;
}

TxnSource sourceOf(CaptureKind kind) => switch (kind) {
  CaptureKind.csvWechat || CaptureKind.csvAlipay => TxnSource.csv,
  CaptureKind.csvPouch => TxnSource.pouch,
  CaptureKind.csvJd ||
  CaptureKind.csvMeituan ||
  CaptureKind.csvDouyin => TxnSource.marketplace,
  CaptureKind.bankSms => TxnSource.sms,
  CaptureKind.wechatNotify || CaptureKind.alipayNotify => TxnSource.notify,
  CaptureKind.wechatPage || CaptureKind.alipayPage => TxnSource.page,
};

/// 账单原文写的是真实商品/用途；通知、短信、页面只有模板文案。
bool _descriptionExplicitOf(TxnSource source) => switch (source) {
  TxnSource.csv || TxnSource.pouch || TxnSource.marketplace => true,
  TxnSource.notify ||
  TxnSource.sms ||
  TxnSource.page ||
  TxnSource.manual => false,
};

TxnPlatform? platformOf(CaptureKind? kind) => switch (kind) {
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
  null => null,
};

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

/// 外层账户上「支付宝小荷包-转入 / 转出」的对方账户文本。
/// 只有明确是转账方向时才补对向流水，避免把小荷包里的消费当成账户间转账。
String? _savingsPouchHintOf(Txn txn) {
  if (txn.flow != FlowKind.transfer) return null;
  if (!txn.counterparty.contains('小荷包')) return null;
  if (!txn.description.contains('转入') && !txn.description.contains('转出')) {
    return null;
  }
  final hint = canonicalAccountHint(txn.counterparty);
  return accountTypeOf(hint) == AccountType.savingsPouch ? hint : null;
}

LedgerView derive(
  Evidence evidence, [
  DerivationConfig config = const DerivationConfig(),
]) {
  final rawClaims = <String, AccountClaimed>{};
  final merges = <String, String>{};
  final deleted = <String>{};
  final fieldLocks = <FieldLocked>[];
  final confirmedGroups = <List<String>>[];
  final rejectedId = <String>{};
  final adjustments = <AdjustmentAdded>[];
  final borrowedOps = <Borrowed>[];
  final repayOps = <BorrowRepaid>[];
  final manualTxns = <TxnAdded>[];
  final transferOps = <TransferAdded>[];
  final transferMarks = <TxnTransferMarked>[];
  final mergeDecisions = <MergeDecision>[];
  final confirmedPaths = <PathLinked>[];
  final rejectedPathIds = <String>{};

  for (final decision in evidence.decisions) {
    switch (decision) {
      case AccountClaimed():
        rawClaims[decision.accountId] = decision;
      case AccountMerged():
        merges[decision.fromAccountId] = decision.intoAccountId;
      case TxnDeleted():
        deleted.add(decision.txnId);
      case FieldLocked():
        fieldLocks.add(decision);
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
      case TxnAdded():
        manualTxns.add(decision);
      case TransferAdded():
        transferOps.add(decision);
      case TxnTransferMarked():
        transferMarks.add(decision);
      case TxnMergeConfirmed():
        mergeDecisions.add(
          MergeDecision(
            txnIds: decision.txnIds,
            merged: true,
            keepTxnId: decision.keepTxnId,
          ),
        );
      case TxnMergeRejected():
        mergeDecisions.add(
          MergeDecision(txnIds: decision.txnIds, merged: false),
        );
      case PathLinked():
        confirmedPaths.add(decision);
      case PathRejected():
        rejectedPathIds.addAll(decision.txnIds);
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

  /// 认领跟着逻辑实体走：合并之后仍然认得出来。
  /// 目标账户自己有认领时优先于被合并账户，避免合并方向不同导致
  /// 名称与期初余额随机变化。
  final claims = <String, AccountClaimed>{};
  for (final entry in rawClaims.entries) {
    final accountId = resolve(entry.key);
    if (entry.key == accountId || !claims.containsKey(accountId)) {
      claims[accountId] = entry.value;
    }
  }

  final repaidById = <String, int>{};
  for (final op in repayOps) {
    repaidById[op.borrowId] = (repaidById[op.borrowId] ?? 0) + op.amountCents;
  }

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
        fromAccountId: resolve(op.fromAccountId),
        toAccountId: op.toAccountId == null ? null : resolve(op.toAccountId!),
        amountCents: op.amountCents,
        borrowedAt: op.recordedAt,
        dueAt: op.dueAt,
        reason: op.reason,
        repaidCents: repaidById[op.id] ?? 0,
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
        ),
  ]..sort(compareBorrows);

  final accounts = <String, Account>{};
  final rawTxns = <Txn>[];
  final provenance = <String, DraftProvenance>{};

  /// 账单里的显式标记（如支付宝「不计收支」）优先于关键词推断。
  final explicitFlows = <String, FlowKind>{};

  for (final entry in evidence.parsedByRaw.entries) {
    final raw = evidence.raws[entry.key];
    final source = raw == null ? TxnSource.csv : sourceOf(raw.source);
    for (final draft in entry.value.drafts) {
      final hint = canonicalAccountHint(draft.accountHint, source: raw?.source);
      final platform = platformOf(raw?.source);
      final accountId = resolve(accountIdOf(draft.accountHint));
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
      final txnId = 'txn:${entry.key}:${draft.rowIndex}';
      provenance[txnId] = DraftProvenance(
        timeExplicit: draft.timeExplicit,
        counterpartyExplicit: draft.counterpartyExplicit,
        descriptionExplicit: _descriptionExplicitOf(source),
      );
      final draftFlow = _effectiveFlowHint(
        draft,
        raw?.source,
        entry.value.parserVersion,
      );
      if (draftFlow != FlowHint.none) {
        explicitFlows[txnId] = flowKindOfHint(draftFlow, draft.direction);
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
          flow: flowKindOfHint(draftFlow, draft.direction),
          sources: {source},
          platforms: platform == null ? const {} : {platform},
          groupId: null,
          rawId: entry.key,
          rowIndex: draft.rowIndex,
          layer: draft.layer,
          matchTime: draft.matchTime,
          parentExternalId: draft.parentExternalId,
          channel: draft.channel,
        ),
      );
    }
  }

  /// 认领过的账户即使没有任何流水也要存在：用户可能只录入余额
  /// （例如只有余额、没有流水的零钱通）。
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

  String survivorId(String txnId) => mergeOutcome.survivorOf[txnId] ?? txnId;

  final deletedIds = {for (final id in deleted) survivorId(id)};

  /// 字段锁跟着 survivor 走，按用户决定的先后顺序覆盖：后写的那次生效。
  final corrections = <String, Map<String, Object?>>{};
  for (final lock in fieldLocks) {
    corrections.putIfAbsent(survivorId(lock.txnId), () => {})[lock.field] =
        lock.value;
  }

  final merged = mergeOutcome.txns;
  final classified = merged
      .where((txn) => !deletedIds.contains(txn.id))
      .map((txn) => txn.copyWith(flow: explicitFlows[txn.id] ?? classify(txn)))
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
    final accountId = lockedAccountId ?? txn.accountId;
    if (accountId != txn.accountId) {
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
      occurredAt: txn.occurredAt,
      amountCents: txn.amountCents,
      direction: direction,
      counterparty: patch['counterparty'] as String? ?? txn.counterparty,
      description: patch['description'] as String? ?? txn.description,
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
    );
  }

  final txns = classified.map(withCorrections).toList();

  /// 支付宝账单把「小荷包-转入 / 转出」记在外层账户上，小荷包一侧没有
  /// 对应流水。缺了这一侧，小荷包明细只剩支出，余额会一路算成负数。
  /// 这里按对方账户补一条方向相反的转账流水，让两侧余额同时成立。
  for (final txn in List<Txn>.of(txns)) {
    final hint = _savingsPouchHintOf(txn);
    if (hint == null) continue;
    if (deletedIds.contains('pouch:${txn.id}')) continue;
    final accountId = resolve(accountIdOf(hint));
    if (accountId == txn.accountId) continue;

    /// 如果导入了小荷包自己的收支明细，这一侧已经有真实流水，不再补对向。
    final hasPouchSide = txns.any(
      (other) =>
          other.accountId == accountId &&
          other.amountCents == txn.amountCents &&
          other.direction != txn.direction &&
          other.sources.contains(TxnSource.pouch) &&
          other.occurredAt.difference(txn.occurredAt).abs() <=
              config.mergeWindow,
    );
    if (hasPouchSide) continue;

    accounts.putIfAbsent(
      accountId,
      () => Account(
        id: accountId,
        displayName: hint,
        type: AccountType.savingsPouch,
        claimed: false,
        openingBalanceCents: 0,
        countsAsAsset: false,
      ),
    );

    txns.add(
      Txn(
        id: 'pouch:${txn.id}',
        accountId: accountId,
        occurredAt: txn.occurredAt,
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
        groupId: null,
        rawId: txn.rawId,
        rowIndex: txn.rowIndex,
      ),
    );
  }

  /// 配对必须放在补齐小荷包对侧之后：否则「小荷包-转出到余额」的余额侧
  /// 会跟同一时段、同金额的银行卡微信转账配成一对，真正的两侧反而落单。
  final pairing = pairTransfers(
    txns.where((txn) => !rejectedId.contains(txn.id)).toList(),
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
    final accountId = resolve(adjustment.accountId);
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
    final hint = canonicalAccountHint(manual.accountHint);
    final accountId = resolve(accountIdOf(hint));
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
        ),
      ),
    );
  }

  /// 资金转移是一笔逻辑记录：两条腿 + 一个转账组。它不参与自动配对，
  /// 避免和金额相近的其他流水配错；账户不存在时以未认领状态出现。
  for (final op in transferOps) {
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
      TransferGroup(id: groupId, txnIds: [outId, inId], confidence: 1),
    );
  }

  /// 已有的某一笔流水被标成资金转移：这条流水本身就算一侧，
  /// 用户指定另一侧。只有最后一次标记生效；需要补回时生成欠条。
  /// 流水后来被改成别的状态时，旧的补回义务也跟着失效。
  final latestTransferMark = <String, TxnTransferMarked>{};
  for (final mark in transferMarks) {
    latestTransferMark[survivorId(mark.txnId)] = mark;
  }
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
    final txn = txns[txnIndex];
    if (txn.groupId != null) continue;
    final fromId = resolve(fromHint);
    final toId = resolve(toHint);
    if (fromId == toId) continue;
    final String counterpartId;
    if (txn.accountId == fromId) {
      counterpartId = toId;
    } else if (txn.accountId == toId) {
      counterpartId = fromId;
    } else {
      // 这笔流水不在用户选的两端里，无法判断它是哪一侧。
      continue;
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
      existing = candidates
          .where((item) => item.externalId == key)
          .firstOrNull;
    }
    if (existing == null) {
      final nearby = candidates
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
      txns[txnIndex] = txn.copyWith(
        groupId: groupId,
        flow: FlowKind.transfer,
      );
      txns[existingIndex] = existing.copyWith(
        groupId: groupId,
        flow: FlowKind.transfer,
      );
      groups.add(
        TransferGroup(
          id: groupId,
          txnIds: [txn.id, existing.id],
          confidence: 1,
        ),
      );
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
      TransferGroup(id: groupId, txnIds: [txn.id, otherId], confidence: 1),
    );
  }

  txns.sort((a, b) {
    final byTime = a.occurredAt.compareTo(b.occurredAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  });

  final pathMatch = matchPaths(
    txns,
    config,
    rejectedTxnIds: rejectedPathIds,
    confirmedPaths: confirmedPaths,
  );

  const investedFlows = {
    FlowKind.transfer,
    FlowKind.investmentIn,
    FlowKind.investmentOut,
  };

  int signedDelta(Iterable<Txn> items) => items
      .where((txn) => !txn.isClosed)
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
    ...mergeOutcome.pending,
    ...pairing.pending.where((item) => !rejectedId.contains(item.txnId)),
    ...pathMatch.pending,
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
    paths: pathMatch.paths,
  );
}
