import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/rules/own_account.dart';
import 'package:flowledger/domain/rules/transfer_chain.dart';

final t0 = DateTime(2026, 11, 12, 10);

RawCaptured raw(String id, CaptureKind kind) => RawCaptured(
  id: id,
  deviceId: 'dev',
  recordedAt: t0,
  source: kind,
  payload: '',
  occurredAt: null,
  meta: const {},
);

Parsed parsed(String rawId, List<TxnDraft> drafts, {int version = 2}) => Parsed(
  id: 'p-$rawId',
  deviceId: 'dev',
  recordedAt: t0,
  rawId: rawId,
  parserVersion: version,
  drafts: drafts,
  issues: const [],
);

TxnDraft draft({
  required String account,
  required int amount,
  required Direction direction,
  required int row,
  String counterparty = '',
  String description = '',
  String? externalId,
  FlowHint flowHint = FlowHint.transfer,
  DateTime? at,
}) => TxnDraft(
  accountHint: account,
  occurredAt: at ?? t0,
  amountCents: amount,
  direction: direction,
  counterparty: counterparty,
  description: description,
  externalId: externalId,
  status: TxnStatus.ok,
  flowHint: flowHint,
  rowIndex: row,
  timeExplicit: true,
  counterpartyExplicit: counterparty.isNotEmpty,
);

Txn txn({
  required String id,
  required String account,
  required Direction direction,
  int amount = 20000,
  DateTime? at,
  String counterparty = '',
  String description = '',
  FlowKind flow = FlowKind.transfer,
}) => Txn(
  id: id,
  accountId: account,
  occurredAt: at ?? t0,
  amountCents: amount,
  direction: direction,
  counterparty: counterparty,
  description: description,
  externalId: null,
  status: TxnStatus.ok,
  flow: flow,
  sources: const {TxnSource.csv},
  groupId: null,
  rawId: 'r',
  rowIndex: 0,
);

Account account(String id, AccountType type, {String? name}) => Account(
  id: id,
  displayName: name ?? id.replaceFirst('acct:', ''),
  type: type,
  claimed: true,
  openingBalanceCents: 0,
  countsAsAsset: true,
);

void main() {
  test('他人垫付账户不参与账户名推断：同名对方不会被认成自己的账户', () {
    // 设计约束：他人垫付类型不进关键词推断表。家人转钱给我时，
    // 对方名字就算与这个账户相同，也不会被当成内部转移。
    final accounts = {
      'acct:家人垫付': Account(
        id: 'acct:家人垫付',
        displayName: '家人垫付',
        type: AccountType.othersAdvance,
        claimed: true,
        openingBalanceCents: 0,
        countsAsAsset: false,
      ),
    };
    final txn = Txn(
      id: 'txn:x',
      accountId: 'acct:零钱',
      occurredAt: t0,
      amountCents: 300000,
      direction: Direction.inflow,
      counterparty: '家人垫付',
      description: '转账',
      externalId: null,
      status: TxnStatus.ok,
      flow: FlowKind.transfer,
      sources: const {TxnSource.manual},
      groupId: null,
      rawId: '',
      rowIndex: 0,
    );
    expect(
      ownAccountOf(txn, accounts, (id) => id),
      isNull,
      reason: '他人垫付不在推断表里，按名字不会被认成自己的账户',
    );
  });

  group('自有账户之间的转账', () {
    test('T-01 小荷包→小荷包：主账单与两侧明细合成一组，两端互相填对方', () {
      final view = derive(
        fold([
          raw('ra', CaptureKind.csvAlipay),
          parsed('ra', [
            draft(
              account: '账户余额',
              amount: 20000,
              direction: Direction.inflow,
              counterparty: '支付宝小荷包(生活费)',
              description: '支付宝小荷包-转出',
              externalId: 'T1',
              row: 1,
            ),
            draft(
              account: '账户余额',
              amount: 20000,
              direction: Direction.outflow,
              counterparty: '支付宝小荷包(小猫基金)',
              description: '支付宝小荷包-转入',
              externalId: 'T2',
              row: 2,
            ),
          ]),
          raw('rp', CaptureKind.csvPouch),
          parsed('rp', [
            draft(
              account: '支付宝小荷包(生活费)',
              amount: 20000,
              direction: Direction.outflow,
              description: '转出',
              externalId: 'T1',
              row: 1,
            ),
            draft(
              account: '支付宝小荷包(小猫基金)',
              amount: 20000,
              direction: Direction.inflow,
              description: '转入',
              externalId: 'T2',
              row: 2,
            ),
          ]),
        ]),
      );

      expect(view.groups, hasLength(1));
      final group = view.groups.single;
      expect(group.txnIds, hasLength(4));
      expect(group.fromAccountId, 'acct:支付宝小荷包(生活费)');
      expect(group.toAccountId, 'acct:支付宝小荷包(小猫基金)');

      final source = view.txnsOf().singleWhere(
        (item) => item.accountId == 'acct:支付宝小荷包(生活费)',
      );
      final target = view.txnsOf().singleWhere(
        (item) => item.accountId == 'acct:支付宝小荷包(小猫基金)',
      );
      expect(source.counterparty, '支付宝小荷包(小猫基金)');
      expect(target.counterparty, '支付宝小荷包(生活费)');
      expect(source.statFlow, FlowKind.expense);
      expect(target.statFlow, FlowKind.income);
      // 经过支付宝余额的两条腿是路径证据，不作为收支两端。
      for (final wallet in view.txnsOf().where(
        (item) => item.accountId == 'acct:支付宝余额',
      )) {
        expect(wallet.statFlow, isNull);
      }
      expect(view.balancesCents['acct:支付宝余额'], 0);
      expect(view.balancesCents['acct:支付宝小荷包(生活费)'], -20000);
      expect(view.balancesCents['acct:支付宝小荷包(小猫基金)'], 20000);
      // 两端只决定行内正负号与颜色，仍不计入收支合计。
      expect(view.expenseCents(t0), 0);
      expect(view.incomeCents(t0), 0);
    });

    test('T-02 只有主账单：两个小荷包各补镜像腿，仍是一组四腿', () {
      final view = derive(
        fold([
          raw('ra', CaptureKind.csvAlipay),
          parsed('ra', [
            draft(
              account: '账户余额',
              amount: 20000,
              direction: Direction.inflow,
              counterparty: '支付宝小荷包(生活费)',
              description: '支付宝小荷包-转出',
              externalId: 'T1',
              row: 1,
            ),
            draft(
              account: '账户余额',
              amount: 20000,
              direction: Direction.outflow,
              counterparty: '支付宝小荷包(小猫基金)',
              description: '支付宝小荷包-转入',
              externalId: 'T2',
              row: 2,
            ),
          ]),
        ]),
      );

      expect(view.groups, hasLength(1));
      final group = view.groups.single;
      expect(group.txnIds, hasLength(4));
      expect(
        view.txnsOf().where((item) => item.id.startsWith('pouch:')),
        hasLength(2),
      );
      expect(view.txnsOf(), hasLength(4));
    });

    test('T-03 只有两侧小荷包明细：配对成组并互相填对方', () {
      final view = derive(
        fold([
          raw('rp', CaptureKind.csvPouch),
          parsed('rp', [
            draft(
              account: '支付宝小荷包(生活费)',
              amount: 20000,
              direction: Direction.outflow,
              description: '转出',
              row: 1,
            ),
            draft(
              account: '支付宝小荷包(小猫基金)',
              amount: 20000,
              direction: Direction.inflow,
              description: '转入',
              row: 2,
            ),
          ]),
        ]),
      );

      expect(view.groups, hasLength(1));
      final group = view.groups.single;
      expect(group.txnIds, hasLength(2));
      expect(group.fromAccountId, 'acct:支付宝小荷包(生活费)');
      expect(group.toAccountId, 'acct:支付宝小荷包(小猫基金)');
      final source = view.txnsOf().singleWhere(
        (item) => item.accountId == 'acct:支付宝小荷包(生活费)',
      );
      expect(source.counterparty, '支付宝小荷包(小猫基金)');
    });

    test('T-04 银行卡→小荷包单边流水：补镜像腿并成组', () {
      final view = derive(
        fold([
          raw('ra', CaptureKind.csvAlipay),
          parsed('ra', [
            draft(
              account: '工商银行储蓄卡(5590)',
              amount: 10000,
              direction: Direction.outflow,
              counterparty: '支付宝小荷包(生活费)',
              description: '支付宝小荷包-转入',
              externalId: 'T1',
              row: 1,
            ),
          ]),
        ]),
      );

      expect(view.groups, hasLength(1));
      final group = view.groups.single;
      expect(group.txnIds, hasLength(2));
      expect(group.fromAccountId, 'acct:工商银行储蓄卡(5590)');
      expect(group.toAccountId, 'acct:支付宝小荷包(生活费)');
      final mirror = view.txnsOf().singleWhere(
        (item) => item.accountId == 'acct:支付宝小荷包(生活费)',
      );
      expect(mirror.direction, Direction.inflow);
      expect(mirror.counterparty, '工商银行储蓄卡(5590)');
    });

    test('T-05 识别为资金转移的余额充值：补镜像腿并成一组，两端各计一侧', () {
      final view = derive(
        fold([
          raw('rn', CaptureKind.alipayNotify),
          parsed('rn', [
            draft(
              account: '支付宝余额',
              amount: 500,
              direction: Direction.inflow,
              counterparty: '工商银行储蓄卡(5590)',
              description: '支付宝通知',
              row: 0,
              at: t0.add(const Duration(minutes: 1)),
            ),
          ]),
          AccountClaimed(
            id: 'c1',
            deviceId: 'dev',
            recordedAt: t0,
            accountId: 'acct:工商银行储蓄卡(5590)',
            name: '工商银行储蓄卡(5590)',
            type: AccountType.bankCard,
            openingBalanceCents: 0,
          ),
        ]),
      );

      expect(view.txnsOf(), hasLength(2));
      expect(view.groups, hasLength(1));
      final group = view.groups.single;
      expect(group.fromAccountId, 'acct:工商银行储蓄卡(5590)');
      expect(group.toAccountId, 'acct:支付宝余额');

      final out = view.txnsOf().singleWhere(
        (item) => item.accountId == 'acct:工商银行储蓄卡(5590)',
      );
      final income = view.txnsOf().singleWhere(
        (item) => item.accountId == 'acct:支付宝余额',
      );
      expect(out.direction, Direction.outflow);
      expect(income.direction, Direction.inflow);
      expect(out.groupId, group.id);
      expect(income.groupId, group.id);
      expect(out.counterparty, '支付宝余额');
      expect(income.counterparty, '工商银行储蓄卡(5590)');
      expect(out.statFlow, FlowKind.expense);
      expect(income.statFlow, FlowKind.income);
      // 转移不计入账本合计，只改动两个账户的余额。
      expect(view.expenseCents(t0), 0);
      expect(view.incomeCents(t0), 0);
      expect(view.balancesCents['acct:支付宝余额'], 500);
      expect(view.balancesCents['acct:工商银行储蓄卡(5590)'], -500);
    });
  });

  group('银行卡尾号匹配', () {
    final accounts = <String, Account>{
      'acct:工商银行储蓄卡(1111)': account('acct:工商银行储蓄卡(1111)', AccountType.bankCard),
      'acct:工商银行储蓄卡(2222)': account('acct:工商银行储蓄卡(2222)', AccountType.bankCard),
      'acct:招商银行储蓄卡(3333)': account('acct:招商银行储蓄卡(3333)', AccountType.bankCard),
    };
    String resolve(String id) => id;

    Txn cardTxn(String counterparty) => txn(
      id: 't',
      account: 'acct:支付宝余额',
      direction: Direction.outflow,
      counterparty: counterparty,
      description: '提现',
    );

    test('T-05 对方带尾号时只认同尾号的卡', () {
      expect(
        ownAccountOf(cardTxn('中国工商银行(2222)'), accounts, resolve)?.accountId,
        'acct:工商银行储蓄卡(2222)',
      );
      expect(ownAccountOf(cardTxn('中国工商银行(9999)'), accounts, resolve), isNull);
    });

    test('T-06 对方没尾号时只有该行恰好一张卡才匹配', () {
      expect(ownAccountOf(cardTxn('中国工商银行'), accounts, resolve), isNull);
      final single = {'acct:招商银行储蓄卡(3333)': accounts['acct:招商银行储蓄卡(3333)']!};
      expect(
        ownAccountOf(cardTxn('招商银行'), single, resolve)?.accountId,
        'acct:招商银行储蓄卡(3333)',
      );
    });

    test('T-07 名字像小荷包的商户不算自有账户', () {
      expect(ownAccountOf(cardTxn('小荷包便利店'), accounts, resolve), isNull);
    });
  });

  group('过路多段转移', () {
    test('T-08 三段串联合并成一组，两端为银行卡→理财', () {
      final txns = [
        txn(id: 'a-out', account: 'acct:银行卡', direction: Direction.outflow),
        txn(id: 'x-in', account: 'acct:余额', direction: Direction.inflow),
        txn(id: 'x-out', account: 'acct:余额', direction: Direction.outflow),
        txn(id: 'b-in', account: 'acct:小荷包', direction: Direction.inflow),
        txn(id: 'b-out', account: 'acct:小荷包', direction: Direction.outflow),
        txn(id: 'c-in', account: 'acct:理财', direction: Direction.inflow),
      ];
      final groups = [
        const TransferGroup(
          id: 'g1',
          txnIds: ['a-out', 'x-in'],
          confidence: 1,
          fromAccountId: 'acct:银行卡',
          toAccountId: 'acct:余额',
        ),
        const TransferGroup(
          id: 'g2',
          txnIds: ['x-out', 'b-in'],
          confidence: 1,
          fromAccountId: 'acct:余额',
          toAccountId: 'acct:小荷包',
        ),
        const TransferGroup(
          id: 'g3',
          txnIds: ['b-out', 'c-in'],
          confidence: 1,
          fromAccountId: 'acct:小荷包',
          toAccountId: 'acct:理财',
        ),
      ];

      final merged = mergeTransferChains(
        groups: groups,
        txns: txns,
        protectedGroupIds: const {},
        protectedTxnIds: const {},
        window: const Duration(minutes: 10),
      );

      expect(merged, hasLength(1));
      expect(merged.single.txnIds, hasLength(6));
      expect(merged.single.fromAccountId, 'acct:银行卡');
      expect(merged.single.toAccountId, 'acct:理财');
    });

    test('T-09 同一账户同额同向有多个候选时不合并', () {
      final txns = [
        txn(id: 'a-out', account: 'acct:银行卡', direction: Direction.outflow),
        txn(id: 'x-in', account: 'acct:余额', direction: Direction.inflow),
        txn(id: 'x-out-1', account: 'acct:余额', direction: Direction.outflow),
        txn(id: 'b-in', account: 'acct:小荷包', direction: Direction.inflow),
        txn(id: 'x-out-2', account: 'acct:余额', direction: Direction.outflow),
        txn(id: 'c-in', account: 'acct:理财', direction: Direction.inflow),
      ];
      final groups = [
        const TransferGroup(
          id: 'g1',
          txnIds: ['a-out', 'x-in'],
          confidence: 1,
          fromAccountId: 'acct:银行卡',
          toAccountId: 'acct:余额',
        ),
        const TransferGroup(
          id: 'g2',
          txnIds: ['x-out-1', 'b-in'],
          confidence: 1,
          fromAccountId: 'acct:余额',
          toAccountId: 'acct:小荷包',
        ),
        const TransferGroup(
          id: 'g3',
          txnIds: ['x-out-2', 'c-in'],
          confidence: 1,
          fromAccountId: 'acct:余额',
          toAccountId: 'acct:理财',
        ),
      ];

      final merged = mergeTransferChains(
        groups: groups,
        txns: txns,
        protectedGroupIds: const {},
        protectedTxnIds: const {},
        window: const Duration(minutes: 10),
      );

      expect(merged, hasLength(3));
    });

    test('T-10 手动确认的组不参与过路合并', () {
      final txns = [
        txn(id: 'a-out', account: 'acct:银行卡', direction: Direction.outflow),
        txn(id: 'x-in', account: 'acct:余额', direction: Direction.inflow),
        txn(id: 'x-out', account: 'acct:余额', direction: Direction.outflow),
        txn(id: 'b-in', account: 'acct:小荷包', direction: Direction.inflow),
      ];
      final groups = [
        const TransferGroup(
          id: 'g1',
          txnIds: ['a-out', 'x-in'],
          confidence: 1,
          fromAccountId: 'acct:银行卡',
          toAccountId: 'acct:余额',
        ),
        const TransferGroup(
          id: 'g2',
          txnIds: ['x-out', 'b-in'],
          confidence: 1,
          fromAccountId: 'acct:余额',
          toAccountId: 'acct:小荷包',
        ),
      ];

      final merged = mergeTransferChains(
        groups: groups,
        txns: txns,
        protectedGroupIds: const {'g2'},
        protectedTxnIds: const {},
        window: const Duration(minutes: 10),
      );

      expect(merged, hasLength(2));
    });
  });
}
