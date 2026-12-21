import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive_party_positions.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/party.dart';

Borrow borrow({
  required String id,
  required AdvanceKind kind,
  required int amountCents,
  String? externalParty,
  String? fromAccountId,
  String? toAccountId,
  int repaidCents = 0,
  bool cancelled = false,
}) => Borrow(
  id: id,
  fromAccountId: fromAccountId,
  toAccountId: toAccountId,
  amountCents: amountCents,
  borrowedAt: DateTime(2026, 11, 1),
  dueAt: null,
  reason: '',
  repaidCents: repaidCents,
  advanceKind: kind,
  externalParty: externalParty,
  cancelled: cancelled,
);

LedgerView view({
  List<Party> parties = const [],
  List<Borrow> borrows = const [],
}) => LedgerView(
  accounts: const [],
  txns: const [],
  groups: const [],
  pending: const [],
  gaps: const [],
  borrows: borrows,
  balancesCents: const {},
  netInvestedCents: const {},
  parties: PartyBook(parties: parties),
);

void main() {
  test('同名待收待还合并成一条，方向由净额正负决定', () {
    final positions = derivePartyPositions(
      view(borrows: [
        borrow(
          id: 'r1',
          kind: AdvanceKind.loan,
          amountCents: 10000,
          externalParty: '张三',
        ),
        borrow(
          id: 'p1',
          kind: AdvanceKind.debt,
          amountCents: 3000,
          externalParty: '张三',
        ),
      ]),
    );
    final position = positions.single;
    expect(position.name, '张三');
    expect(position.receivableCents, 10000);
    expect(position.payableCents, 3000);
    expect(position.netCents, 7000);
    expect(position.direction, PartyDirection.receivable);
  });

  test('净额为负时方向是待还', () {
    final positions = derivePartyPositions(
      view(borrows: [
        borrow(
          id: 'r1',
          kind: AdvanceKind.loan,
          amountCents: 2000,
          externalParty: '李四',
        ),
        borrow(
          id: 'p1',
          kind: AdvanceKind.debt,
          amountCents: 9000,
          externalParty: '李四',
        ),
      ]),
    );
    expect(positions.single.direction, PartyDirection.payable);
    expect(positions.single.netCents, -7000);
  });

  test('全部结清或只登记过的对象是无债', () {
    final positions = derivePartyPositions(
      view(
        parties: const [Party(id: 'p9', name: '王五')],
        borrows: [
          borrow(
            id: 'r1',
            kind: AdvanceKind.loan,
            amountCents: 5000,
            externalParty: '赵六',
            repaidCents: 5000,
          ),
          borrow(
            id: 'r2',
            kind: AdvanceKind.loan,
            amountCents: 4000,
            externalParty: '赵六',
            cancelled: true,
          ),
        ],
      ),
    );
    expect(positions.length, 2);
    final byName = {for (final position in positions) position.name: position};
    // 两清的历史名称也保留一条「无债」，不会凭空消失。
    expect(byName['赵六']?.direction, PartyDirection.settled);
    expect(byName['赵六']?.hasHistory, isTrue);
    expect(byName['王五']?.direction, PartyDirection.settled);
    expect(byName['王五']?.registered, isTrue);
  });

  test('内部账户间往来不进对象头寸', () {
    final positions = derivePartyPositions(
      view(borrows: [
        borrow(
          id: 'i1',
          kind: AdvanceKind.internalTransfer,
          amountCents: 6000,
          fromAccountId: 'acct:a',
          toAccountId: 'acct:b',
        ),
      ]),
    );
    expect(positions, isEmpty);
  });

  test('按净额绝对值降序排列', () {
    final positions = derivePartyPositions(
      view(borrows: [
        borrow(
          id: 'r1',
          kind: AdvanceKind.loan,
          amountCents: 1000,
          externalParty: '小额',
        ),
        borrow(
          id: 'p1',
          kind: AdvanceKind.debt,
          amountCents: 9000,
          externalParty: '大额',
        ),
      ]),
    );
    expect(positions.map((position) => position.name).toList(), ['大额', '小额']);
  });
}
