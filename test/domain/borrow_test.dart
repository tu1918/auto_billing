import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/rules/reminders.dart';

final t0 = DateTime(2026, 11, 7, 10, 0);

Borrowed borrowed({
  String from = '小荷包-水电',
  String? to = '小荷包-生活费',
  int amount = 50000,
  DateTime? due,
  String reason = '临时挪用',
  String id = 'b1',
  DateTime? at,
}) => Borrowed(
  id: id,
  deviceId: 'dev',
  recordedAt: at ?? t0,
  fromAccountId: 'acct:$from',
  toAccountId: to == null ? null : 'acct:$to',
  amountCents: amount,
  dueAt: due ?? DateTime(2026, 11, 15),
  reason: reason,
);

BorrowRepaid repaid({
  String borrowId = 'b1',
  int amount = 50000,
  String id = 'r1',
  DateTime? at,
}) => BorrowRepaid(
  id: id,
  deviceId: 'dev',
  recordedAt: at ?? t0.add(const Duration(days: 1)),
  borrowId: borrowId,
  amountCents: amount,
);

void main() {
  test('B-01 挪用后有未补回金额，部分补回后减少', () {
    final view = derive(fold([borrowed(amount: 50000), repaid(amount: 20000)]));

    expect(view.borrows.single.amountCents, 50000);
    expect(view.borrows.single.repaidCents, 20000);
    expect(view.borrows.single.outstandingCents, 30000);
    expect(view.borrowedOutstandingCents, 30000);
  });

  test('B-02 全部补回后结清', () {
    final view = derive(fold([borrowed(amount: 50000), repaid(amount: 50000)]));

    expect(view.borrows.single.isSettled, isTrue);
    expect(view.borrowedOutstandingCents, 0);
    expect(view.borrowPositionsCents, isEmpty);
  });

  test('B-03 补回超过挪用金额时未补回为 0，不出现负数', () {
    final view = derive(fold([borrowed(amount: 50000), repaid(amount: 60000)]));

    expect(view.borrows.single.outstandingCents, 0);
    expect(view.borrowedOutstandingCents, 0);
  });

  test('B-04 证据顺序不影响补回结果', () {
    final view = derive(fold([repaid(amount: 20000), borrowed(amount: 50000)]));

    expect(view.borrows.single.outstandingCents, 30000);
  });

  test('B-05 账户合并后挪用两侧都跟着新账户', () {
    final view = derive(
      fold([
        borrowed(from: '工行(1234)', to: '招行(1234)'),
        AccountMerged(
          id: 'm1',
          deviceId: 'dev',
          recordedAt: t0,
          fromAccountId: 'acct:工行(1234)',
          intoAccountId: 'acct:工商银行储蓄卡(1234)',
        ),
        AccountMerged(
          id: 'm2',
          deviceId: 'dev',
          recordedAt: t0,
          fromAccountId: 'acct:招行(1234)',
          intoAccountId: 'acct:招商银行储蓄卡(1234)',
        ),
      ]),
    );

    expect(view.borrows.single.fromAccountId, 'acct:工商银行储蓄卡(1234)');
    expect(view.borrows.single.toAccountId, 'acct:招商银行储蓄卡(1234)');
  });

  test('B-06 挪用只是备忘，不改余额、资产与流水', () {
    final view = derive(fold([borrowed(amount: 50000)]));

    expect(view.txnsOf(), isEmpty);
    expect(view.balancesCents, isEmpty);
    expect(view.assetsCents, 0);
  });

  test('B-07 到期前三天提醒、当天提醒、逾期提醒，结清的不提醒', () {
    final view = derive(
      fold([
        borrowed(id: 'b1', due: DateTime(2026, 11, 10)),
        borrowed(id: 'b2', due: DateTime(2026, 11, 7)),
        borrowed(id: 'b3', due: DateTime(2026, 11, 2)),
        borrowed(id: 'b4', due: DateTime(2026, 11, 20)),
        borrowed(id: 'b5', due: DateTime(2026, 11, 8)),
        repaid(borrowId: 'b5', amount: 50000),
      ]),
    );

    final reminders = borrowReminders(view.borrows, t0);

    expect(reminders.map((r) => r.borrowId), ['b3', 'b2', 'b1']);
    expect(reminders[0].kind, BorrowReminderKind.overdue);
    expect(reminders[0].days, -5);
    expect(reminders[0].fromAccountId, 'acct:小荷包-水电');
    expect(reminders[0].toAccountId, 'acct:小荷包-生活费');
    expect(reminders[1].kind, BorrowReminderKind.dueToday);
    expect(reminders[1].days, 0);
    expect(reminders[2].kind, BorrowReminderKind.dueSoon);
    expect(reminders[2].days, 3);
    expect(reminders.map((r) => r.borrowId), isNot(contains('b4')));
    expect(reminders.map((r) => r.borrowId), isNot(contains('b5')));
  });

  test('B-08 挪用与补回的 op 能 JSON 往返', () {
    for (final op in <Op>[borrowed(), borrowed(to: null), repaid()]) {
      expect(
        Op.fromJson(op.toJson()).toJson(),
        op.toJson(),
        reason: op.kind.name,
      );
    }
  });

  test('B-09 挪用两侧的位置一正一负，合计为零', () {
    final view = derive(fold([borrowed(amount: 30000)]));

    expect(view.borrowPositionsCents['acct:小荷包-水电'], 30000);
    expect(view.borrowPositionsCents['acct:小荷包-生活费'], -30000);
    expect(view.borrowPositionsCents.values.reduce((a, b) => a + b), 0);
  });

  test('B-10 部分补回后两侧同步减少', () {
    final view = derive(fold([borrowed(amount: 30000), repaid(amount: 10000)]));

    expect(view.borrowPositionsCents['acct:小荷包-水电'], 20000);
    expect(view.borrowPositionsCents['acct:小荷包-生活费'], -20000);
  });

  test('B-11 没有入账方向时只有被挪用一侧记应收', () {
    final view = derive(fold([borrowed(amount: 30000, to: null)]));

    expect(view.borrowPositionsCents, {'acct:小荷包-水电': 30000});
  });

  test('B-12 资金转移的补回没有期限，不产生到期提醒', () {
    final view = derive(
      fold([
        TransferAdded(
          id: 't1',
          deviceId: 'dev',
          recordedAt: t0,
          fromAccountHint: '零钱',
          toAccountHint: '招商银行储蓄卡',
          amountCents: 50000,
          occurredAt: t0,
          needsRepay: true,
        ),
      ]),
    );

    expect(view.borrows.single.dueAt, isNull);
    expect(borrowReminders(view.borrows, t0), isEmpty);
    expect(view.borrowPositionsCents['acct:零钱'], 50000);
    expect(view.borrowPositionsCents['acct:招商银行储蓄卡'], -50000);
  });
}
