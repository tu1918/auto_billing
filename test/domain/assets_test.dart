import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/evidence.dart';
import 'package:flowledger/domain/model/op.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

TxnDraft draft({
  required String account,
  int amount = 1000,
  Direction direction = Direction.inflow,
  String description = '默认',
  DateTime? at,
  int row = 0,
}) =>
    TxnDraft(
      accountHint: account,
      occurredAt: at ?? t0,
      amountCents: amount,
      direction: direction,
      counterparty: '',
      description: description,
      externalId: null,
      status: TxnStatus.ok,
      flowHint: FlowHint.none,
      rowIndex: row,
    );

AccountClaimed claim({
  required String account,
  required AccountType type,
  int opening = 0,
  DateTime? at,
  String id = 'c1',
}) =>
    AccountClaimed(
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

  test('A-02 认领后余额、余额宝、小荷包都进资产合计', () {
    final view = derive(evidenceWith(
      [
        draft(account: '账户余额', at: t0.subtract(const Duration(days: 1))),
        draft(account: '余额宝', at: t0.subtract(const Duration(days: 1))),
        draft(account: '小荷包', at: t0.subtract(const Duration(days: 1))),
      ],
      extra: [
        claim(account: '账户余额', type: AccountType.alipayWallet, opening: 200000),
        claim(account: '余额宝', type: AccountType.investment, opening: 3000000, id: 'c2'),
        claim(account: '小荷包', type: AccountType.savingsPouch, opening: 50000, id: 'c3'),
      ],
    ));

    expect(view.assetsCents, 3250000);
    expect(view.accounts.every((account) => account.countsAsAsset), isTrue);
  });

  test('A-03 未认领的账户不计入资产', () {
    final view = derive(evidenceWith([
      draft(account: '余额宝', amount: 100000),
    ]));

    expect(view.balancesCents['acct:余额宝'], 100000);
    expect(view.assetsCents, 0);
  });

  test('A-04 理财余额含收益，净投入不含收益', () {
    final view = derive(evidenceWith(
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
    ));

    expect(view.balancesCents['acct:余额宝'], 1003);
    expect(view.netInvestedCents['acct:余额宝'], 1000);
    expect(view.assetsCents, 1003);
  });

  test('A-05 收益计入收入，也能单独查', () {
    final view = derive(evidenceWith([
      draft(account: '余额宝', amount: 3, description: '余额宝-收益发放'),
    ]));

    expect(view.yieldCents(DateTime(2026, 11)), 3);
    expect(view.incomeCents(DateTime(2026, 11)), 3);
  });

  test('A-06 期初余额以认领时刻为锚，之前的流水不重复算', () {
    final view = derive(evidenceWith(
      [
        draft(account: '账户余额', amount: 100, at: t0.subtract(const Duration(days: 1))),
        draft(account: '账户余额', amount: 50, at: t0.add(const Duration(days: 1)), row: 1),
        draft(account: '账户余额', amount: 50, at: t0, row: 2),
      ],
      extra: [
        claim(account: '账户余额', type: AccountType.alipayWallet, opening: 1000),
      ],
    ));

    expect(view.balancesCents['acct:账户余额'], 1050);
  });

  test('A-07 花呗是负债，认领了也不计入资产', () {
    final view = derive(evidenceWith(
      [
        draft(
          account: '花呗',
          amount: 100,
          direction: Direction.outflow,
          description: '便利店',
        ),
      ],
      extra: [
        claim(account: '花呗', type: AccountType.huabei),
      ],
    ));

    expect(view.accounts.single.isLiability, isTrue);
    expect(view.accounts.single.countsAsAsset, isFalse);
    expect(view.assetsCents, 0);
  });
}
