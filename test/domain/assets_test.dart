import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/evidence.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

TxnDraft draft({
  required String account,
  int amount = 1000,
  Direction direction = Direction.inflow,
  String description = '默认',
  String counterparty = '',
  DateTime? at,
  int row = 0,
  FlowHint flowHint = FlowHint.none,
}) => TxnDraft(
  accountHint: account,
  occurredAt: at ?? t0,
  amountCents: amount,
  direction: direction,
  counterparty: counterparty,
  description: description,
  externalId: null,
  status: TxnStatus.ok,
  flowHint: flowHint,
  rowIndex: row,
);

AccountClaimed claim({
  required String account,
  required AccountType type,
  int opening = 0,
  DateTime? at,
  String id = 'c1',
}) => AccountClaimed(
  id: id,
  deviceId: 'dev',
  recordedAt: at ?? t0,
  accountId: 'acct:$account',
  name: account,
  type: type,
  openingBalanceCents: opening,
);

Evidence evidenceWith(List<TxnDraft> drafts, {List<Op> extra = const []}) =>
    fold([
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r1',
        parserVersion: 1,
        drafts: drafts,
        issues: const [],
      ),
      ...extra,
    ]);

void main() {
  test('A-01 小荷包是资产账户，理财关键词都归投资', () {
    expect(accountTypeOf('小荷包'), AccountType.savingsPouch);
    expect(accountTypeOf('余额宝'), AccountType.investment);
    expect(accountTypeOf('黄金'), AccountType.investment);
    expect(accountTypeOf('定期'), AccountType.investment);
    expect(accountTypeOf('账户余额'), AccountType.alipayWallet);
  });

  test('A-01b 京东白条与美团月付是负债，平台余额是资产账户', () {
    expect(accountTypeOf('京东白条'), AccountType.creditCard);
    expect(accountTypeOf('美团月付'), AccountType.creditCard);
    expect(accountTypeOf('京东余额'), AccountType.jdWallet);
    expect(accountTypeOf('美团余额'), AccountType.meituanWallet);
  });

  test('A-01c 京东/美团的支付方式归并到同一个钱包账户', () {
    expect(canonicalAccountHint('微信支付'), '零钱');
    expect(canonicalAccountHint('支付宝支付'), '支付宝余额');
    expect(canonicalAccountHint('/', source: CaptureKind.csvJd), '京东余额');
    expect(canonicalAccountHint('/', source: CaptureKind.csvMeituan), '美团余额');
    expect(sourceOf(CaptureKind.csvJd), TxnSource.marketplace);
    expect(platformOf(CaptureKind.csvJd), TxnPlatform.jd);
    expect(platformOf(CaptureKind.csvMeituan), TxnPlatform.meituan);
  });

  test('A-01d 旧数据的组合支付方式仍归到真实出资账户', () {
    expect(canonicalAccountHint('工商银行储蓄卡(5590)&红包'), '工商银行储蓄卡(5590)');
    expect(canonicalAccountHint('红包&花呗'), '花呗');
    expect(
      canonicalAccountHint('账户余额&支付宝小荷包(水电煤气（250）)'),
      '支付宝余额',
    );
  });

  test('A-01e 银行卡尾号的全半角括号与空格归到同一个账户', () {
    expect(
      canonicalAccountHint('工商银行储蓄卡（5590）'),
      '工商银行储蓄卡(5590)',
    );
    expect(
      canonicalAccountHint('工商银行储蓄卡 (5590)'),
      '工商银行储蓄卡(5590)',
    );
    expect(
      canonicalAccountHint('工商银行储蓄卡( 5590 )'),
      '工商银行储蓄卡(5590)',
    );
    expect(
      canonicalAccountHint('工商银行借记卡（5590）'),
      '工商银行储蓄卡(5590)',
    );
    expect(
      canonicalAccountHint('工商银行借记卡（ 5590 ）'),
      '工商银行储蓄卡(5590)',
    );
    // 小荷包这类自定义括号名不是卡号，不能被改写。
    expect(
      canonicalAccountHint('支付宝小荷包(水电煤气（250）)'),
      '支付宝小荷包(水电煤气（250）)',
    );
  });

  test('A-02 认领后余额、余额宝、小荷包都进资产合计', () {
    final view = derive(
      evidenceWith(
        [
          draft(account: '账户余额', at: t0.subtract(const Duration(days: 1))),
          draft(account: '余额宝', at: t0.subtract(const Duration(days: 1))),
          draft(account: '小荷包', at: t0.subtract(const Duration(days: 1))),
        ],
        extra: [
          claim(
            account: '账户余额',
            type: AccountType.alipayWallet,
            opening: 200000,
          ),
          claim(
            account: '余额宝',
            type: AccountType.investment,
            opening: 3000000,
            id: 'c2',
          ),
          claim(
            account: '小荷包',
            type: AccountType.savingsPouch,
            opening: 50000,
            id: 'c3',
          ),
        ],
      ),
    );

    expect(view.assetsCents, 3250000);
    expect(view.accounts.every((account) => account.countsAsAsset), isTrue);
  });

  test('A-03 未认领的账户不计入资产', () {
    final view = derive(evidenceWith([draft(account: '余额宝', amount: 100000)]));

    expect(view.balancesCents['acct:余额宝'], 100000);
    expect(view.assetsCents, 0);
  });

  test('A-04 理财余额含收益，净投入不含收益', () {
    final view = derive(
      evidenceWith(
        [
          draft(account: '余额宝', amount: 2000, description: '余额宝-单笔转入'),
          draft(
            account: '余额宝',
            amount: 1000,
            direction: Direction.outflow,
            description: '基金申购',
            row: 1,
          ),
          draft(account: '余额宝', amount: 3, description: '余额宝-收益发放', row: 2),
        ],
        extra: [
          claim(
            account: '余额宝',
            type: AccountType.investment,
            at: DateTime(2026, 11, 1),
          ),
        ],
      ),
    );

    expect(view.balancesCents['acct:余额宝'], 1003);
    expect(view.netInvestedCents['acct:余额宝'], 1000);
    expect(view.assetsCents, 1003);
  });

  test('A-05 收益计入收入，也能单独查', () {
    final view = derive(
      evidenceWith([draft(account: '余额宝', amount: 3, description: '余额宝-收益发放')]),
    );

    expect(view.yieldCents(DateTime(2026, 11)), 3);
    expect(view.incomeCents(DateTime(2026, 11)), 3);
  });

  test('A-06 期初余额以认领时刻为锚，之前的流水不重复算', () {
    final view = derive(
      evidenceWith(
        [
          draft(
            account: '账户余额',
            amount: 100,
            at: t0.subtract(const Duration(days: 1)),
          ),
          draft(
            account: '账户余额',
            amount: 50,
            at: t0.add(const Duration(days: 1)),
            row: 1,
          ),
          draft(account: '账户余额', amount: 50, at: t0, row: 2),
        ],
        extra: [
          claim(account: '账户余额', type: AccountType.alipayWallet, opening: 1000),
        ],
      ),
    );

    expect(view.balancesCents['acct:支付宝余额'], 1050);
  });

  test('A-07 花呗是负债，认领了也不计入资产', () {
    final view = derive(
      evidenceWith(
        [
          draft(
            account: '花呗',
            amount: 100,
            direction: Direction.outflow,
            description: '便利店',
          ),
        ],
        extra: [claim(account: '花呗', type: AccountType.huabei)],
      ),
    );

    expect(view.accounts.single.isLiability, isTrue);
    expect(view.accounts.single.countsAsAsset, isFalse);
    expect(view.assetsCents, 0);
  });

  test('A-07b 总负债只统计已登记负债账户的欠款', () {
    final view = derive(
      evidenceWith(
        [
          draft(
            account: '花呗',
            amount: 100,
            direction: Direction.outflow,
            description: '便利店',
            at: t0.add(const Duration(days: 1)),
          ),
        ],
        extra: [claim(account: '花呗', type: AccountType.huabei, opening: -1000)],
      ),
    );

    expect(view.liabilitiesCents, 1100);
    expect(view.assetsCents, 0);
  });

  test('A-07c 负债账户多还的钱不算负债', () {
    final view = derive(
      Evidence.empty().apply(
        claim(account: '信用卡', type: AccountType.creditCard, opening: 500),
      ),
    );

    expect(view.liabilitiesCents, 0);
  });

  test('A-08 只有认领、没有流水的账户也会出现在账户列表并计入资产', () {
    final view = derive(
      Evidence.empty().apply(
        claim(account: '零钱通', type: AccountType.investment, opening: 500000),
      ),
    );

    final account = view.accounts.single;
    expect(account.id, 'acct:零钱通');
    expect(account.claimed, isTrue);
    expect(account.displayName, '零钱通');
    expect(account.openingBalanceAt, t0);
    expect(view.balancesCents['acct:零钱通'], 500000);
    expect(view.assetsCents, 500000);
  });

  test('A-09 账户余额的几种写法归到同一个支付宝账户，认领跟着走', () {
    final view = derive(
      evidenceWith(
        [
          draft(
            account: '账户余额',
            amount: 100,
            at: t0.add(const Duration(days: 1)),
          ),
          draft(
            account: '支付宝余额',
            amount: 50,
            at: t0.add(const Duration(days: 2)),
            row: 1,
          ),
          draft(
            account: '余额',
            amount: 25,
            at: t0.add(const Duration(days: 3)),
            row: 2,
          ),
        ],
        extra: [
          claim(account: '账户余额', type: AccountType.alipayWallet, opening: 1000),
        ],
      ),
    );

    final account = view.accounts.single;
    expect(account.id, 'acct:支付宝余额');
    expect(account.claimed, isTrue);
    expect(view.balancesCents['acct:支付宝余额'], 1175);
  });

  test('A-10 优惠后缀与银行名前缀不产生新账户', () {
    final view = derive(
      evidenceWith([
        draft(
          account: '工商银行储蓄卡(5590)',
          amount: 100,
          at: t0.add(const Duration(days: 1)),
        ),
        draft(
          account: '工商银行储蓄卡(5590)&红包',
          amount: 50,
          at: t0.add(const Duration(days: 2)),
          row: 1,
        ),
        draft(
          account: '中国工商银行储蓄卡(5590)',
          amount: 25,
          at: t0.add(const Duration(days: 3)),
          row: 2,
        ),
        draft(
          account: '余额宝&红包',
          amount: 10,
          at: t0.add(const Duration(days: 4)),
          row: 3,
        ),
      ]),
    );

    final bank = view.accounts.firstWhere(
      (account) => account.id == 'acct:工商银行储蓄卡(5590)',
    );
    expect(bank.displayName, '工商银行储蓄卡(5590)');
    expect(view.balancesCents['acct:工商银行储蓄卡(5590)'], 175);
    expect(view.accounts.map((account) => account.id), contains('acct:余额宝'));
    expect(
      view.accounts.map((account) => account.id),
      isNot(contains('acct:余额宝&红包')),
    );
  });

  test('A-12 小荷包的转入与转出会补到小荷包一侧，余额不再只减不增', () {
    final view = derive(
      evidenceWith([
        draft(
          account: '工商银行储蓄卡(5590)',
          amount: 20000,
          direction: Direction.outflow,
          counterparty: '支付宝小荷包(生活费)',
          description: '支付宝小荷包-转入',
        ),
        draft(
          account: '支付宝小荷包(生活费)',
          amount: 5000,
          direction: Direction.outflow,
          counterparty: '某便利店',
          description: '买水',
          row: 1,
          flowHint: FlowHint.transfer,
        ),
        draft(
          account: '账户余额',
          amount: 3000,
          direction: Direction.inflow,
          counterparty: '支付宝小荷包(生活费)',
          description: '支付宝小荷包-转出到余额',
          row: 2,
        ),
      ]),
    );

    expect(view.balancesCents['acct:支付宝小荷包(生活费)'], 12000);
    final pouchTxns = view.txnsOf()
        .where((txn) => txn.accountId == 'acct:支付宝小荷包(生活费)')
        .toList();
    expect(pouchTxns, hasLength(3));
    expect(pouchTxns.every((txn) => txn.flow == FlowKind.transfer), isTrue);
    expect(
      pouchTxns
          .where((txn) => txn.direction == Direction.inflow)
          .single
          .amountCents,
      20000,
    );
  });

  test('A-13 小荷包合并后，补出来的对向流水跟着目标账户走', () {
    final view = derive(
      evidenceWith(
        [
          draft(
            account: '工商银行储蓄卡(5590)',
            amount: 8000,
            direction: Direction.outflow,
            counterparty: '支付宝小荷包(旧名字)',
            description: '支付宝小荷包-转入',
          ),
        ],
        extra: [
          AccountMerged(
            id: 'm1',
            deviceId: 'dev',
            recordedAt: t0,
            fromAccountId: 'acct:支付宝小荷包(旧名字)',
            intoAccountId: 'acct:支付宝小荷包(新名字)',
          ),
        ],
      ),
    );

    expect(view.accounts.map((account) => account.id), [
      'acct:工商银行储蓄卡(5590)',
      'acct:支付宝小荷包(新名字)',
    ]);
    expect(view.balancesCents['acct:支付宝小荷包(新名字)'], 8000);
    expect(
      view.txnsOf().where((txn) => txn.accountId == 'acct:支付宝小荷包(新名字)'),
      hasLength(1),
    );
  });

  test('A-14 对方名字像小荷包、但不是转入转出的消费不会补对向流水', () {
    final view = derive(
      evidenceWith([
        draft(
          account: '支付宝余额',
          amount: 500,
          direction: Direction.outflow,
          counterparty: '小荷包便利店',
          description: '买水',
        ),
      ]),
    );

    expect(view.accounts, hasLength(1));
    expect(view.txnsOf(), hasLength(1));
    expect(view.assetsCents, 0);
  });

  test('A-11 微信转账收款的「/」归到零钱，支付宝的同写法归到支付宝余额', () {
    Evidence withSource(CaptureKind source) => fold([
      RawCaptured(
        id: 'r1',
        deviceId: 'dev',
        recordedAt: t0,
        source: source,
        payload: '',
        occurredAt: null,
        meta: const {},
      ),
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r1',
        parserVersion: 1,
        drafts: [
          draft(account: '/', amount: 2500, direction: Direction.inflow),
        ],
        issues: const [],
      ),
    ]);

    final wechat = derive(withSource(CaptureKind.csvWechat));
    expect(wechat.accounts.single.id, 'acct:零钱');
    expect(wechat.accounts.single.type, AccountType.wechatWallet);

    final alipay = derive(withSource(CaptureKind.csvAlipay));
    expect(alipay.accounts.single.id, 'acct:支付宝余额');
    expect(alipay.accounts.single.type, AccountType.alipayWallet);
  });
}
