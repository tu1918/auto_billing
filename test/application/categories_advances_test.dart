import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/categories.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/memory_store.dart';

final t0 = DateTime(2026, 11, 10, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> sessionWithExpense(int amountCents) async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  await session.run((tx) async {
    tx.append(
      (opId, now) => Parsed(
        id: opId,
        deviceId: tx.deviceId,
        recordedAt: now,
        rawId: 'raw-expense',
        parserVersion: 1,
        drafts: [
          TxnDraft(
            accountHint: '零钱',
            occurredAt: DateTime(2026, 11, 9, 12),
            amountCents: amountCents,
            direction: Direction.outflow,
            counterparty: '某酒店',
            description: '差旅住宿',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 1,
          ),
        ],
        issues: const [],
      ),
    );
  });
  return session;
}

void main() {
  test('CAT-01 类目可新增、改名、停用与恢复', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final categories = CategoryUseCase(session: session);

    final root = await categories.addRoot(
      kind: CategoryKind.expense,
      name: '宠物',
    );
    expect(categories.tree.pathOf(root), '宠物');

    final child = await categories.addChild(parentId: root, name: '猫粮');
    expect(categories.tree.pathOf(child), '宠物 / 猫粮');

    await categories.rename(categoryId: child, name: '猫砂');
    expect(categories.tree.pathOf(child), '宠物 / 猫砂');

    await categories.setArchived(categoryId: root, archived: true);
    expect(categories.tree.isArchived(child), isTrue);
    expect(
      categories.tree
          .selectableOf(CategoryKind.expense)
          .any((item) => item.id == root),
      isFalse,
    );

    expect(
      () => categories.addChild(parentId: root, name: '罐头'),
      throwsArgumentError,
    );

    await categories.setArchived(categoryId: root, archived: false);
    expect(categories.tree.isArchived(child), isFalse);
  });

  test('CAT-02 同级重名被拒绝', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final categories = CategoryUseCase(session: session);

    await categories.addRoot(kind: CategoryKind.expense, name: '宠物');
    expect(
      () => categories.addRoot(kind: CategoryKind.expense, name: '宠物'),
      throwsArgumentError,
    );
  });

  test('ADV-01 从界面标记垫付、收回与结束', () async {
    final session = await sessionWithExpense(10000);
    final advances = AdvanceUseCase(session: session);

    final borrowId = await advances.markReimbursable(
      txnId: 'txn:raw-expense:1',
      externalParty: '示例公司',
      reason: '差旅',
    );
    expect(session.view.borrows.single.id, borrowId);
    expect(session.view.borrows.single.state, AdvanceState.claimable);
    expect(
      session.view.expenseCents(DateTime(2026, 11), basis: StatsBasis.economic),
      0,
    );

    await advances.settle(borrowId: borrowId, amountCents: 6000);
    expect(session.view.borrows.single.state, AdvanceState.partiallySettled);
    expect(session.view.borrows.single.outstandingCents, 4000);
    expect(session.view.incomeCents(DateTime(2026, 11)), 0);

    await advances.settle(borrowId: borrowId, amountCents: 4000);
    expect(session.view.borrows.single.state, AdvanceState.settled);
    expect(session.view.borrows.single.outstandingCents, 0);
    expect(() => advances.cancel(borrowId), throwsArgumentError);
  });

  test('ADV-02 结算不能超过未结金额', () async {
    final session = await sessionWithExpense(10000);
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.markReimbursable(
      txnId: 'txn:raw-expense:1',
      externalParty: '示例公司',
    );

    expect(
      () => advances.settle(borrowId: borrowId, amountCents: 12000),
      throwsArgumentError,
    );
  });

  test('ADV-03 结束垫付后剩余金额计入个人支出', () async {
    final session = await sessionWithExpense(10000);
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.markReimbursable(
      txnId: 'txn:raw-expense:1',
      externalParty: '示例公司',
    );

    await advances.settle(borrowId: borrowId, amountCents: 6000);
    await advances.close(borrowId);

    expect(session.view.borrows.single.state, AdvanceState.writtenOff);
    expect(session.view.borrows.single.personalCents, 4000);
    expect(
      session.view.expenseCents(DateTime(2026, 11), basis: StatsBasis.economic),
      4000,
    );
    expect(session.view.balancesCents['acct:零钱'], -4000);
    expect(
      session.view.txnsOf().where((txn) => txn.advanceRole == AdvanceRole.origin),
      hasLength(1),
    );
  });

  test('ADV-04 没收回就结束垫付会恢复成普通支出', () async {
    final session = await sessionWithExpense(10000);
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.markReimbursable(
      txnId: 'txn:raw-expense:1',
      externalParty: '示例公司',
    );

    await advances.close(borrowId);

    expect(session.view.borrows.single.state, AdvanceState.cancelled);
    expect(session.view.txnsOf().single.advanceRole, AdvanceRole.none);
    expect(
      session.view.expenseCents(DateTime(2026, 11), basis: StatsBasis.economic),
      10000,
    );
  });

  test('ADV-05 批量收回按每笔未收金额结清', () async {
    final session = await sessionWithExpense(10000);
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.markReimbursable(
      txnId: 'txn:raw-expense:1',
      externalParty: '示例公司',
    );
    await advances.settle(borrowId: borrowId, amountCents: 3000);

    expect(await advances.settleAll([borrowId]), 1);
    expect(session.view.borrows.single.state, AdvanceState.settled);
    expect(session.view.borrows.single.outstandingCents, 0);
  });

  test('ADV-06 批量结束把剩余未收部分计为个人支出', () async {
    final session = await sessionWithExpense(10000);
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.markReimbursable(
      txnId: 'txn:raw-expense:1',
      externalParty: '示例公司',
    );
    await advances.settle(borrowId: borrowId, amountCents: 3000);

    expect(await advances.closeAll([borrowId]), 1);
    expect(session.view.borrows.single.state, AdvanceState.writtenOff);
    expect(session.view.borrows.single.personalCents, 7000);
    expect(
      session.view.expenseCents(DateTime(2026, 11), basis: StatsBasis.economic),
      7000,
    );
  });

  test('ADV-08 未指定约定日期时不生成默认到期日', () async {
    final session = await sessionWithExpense(10000);
    final advances = AdvanceUseCase(session: session);

    await advances.markReimbursable(
      txnId: 'txn:raw-expense:1',
      externalParty: '示例公司',
    );

    expect(session.view.borrows.single.dueAt, isNull);
  });

  test('ADV-09 应收名义金额与预计损失分开记录并参与净资产', () async {
    final session = await sessionWithExpense(10000);
    final advances = AdvanceUseCase(session: session);
    final borrowId = await advances.markReimbursable(
      txnId: 'txn:raw-expense:1',
      externalParty: '示例公司',
    );

    await advances.estimateLoss(borrowId: borrowId, estimatedLossCents: 4000);

    final borrow = session.view.borrows.single;
    expect(borrow.outstandingCents, 10000);
    expect(borrow.estimatedLossCents, 4000);
    expect(borrow.recoverableCents, 6000);
    expect(session.view.receivablesCents, 10000);
    expect(session.view.receivableAllowanceCents, 4000);
    expect(session.view.recoverableReceivablesCents, 6000);
    expect(session.view.netWorthCents, -4000);

    expect(
      () =>
          advances.estimateLoss(borrowId: borrowId, estimatedLossCents: 10001),
      throwsArgumentError,
    );

    await advances.settle(borrowId: borrowId, amountCents: 8000);
    expect(session.view.borrows.single.outstandingCents, 2000);
    expect(session.view.borrows.single.appliedEstimatedLossCents, 2000);
    expect(session.view.borrows.single.recoverableCents, 0);
  });

  test('ADV-07 非支出流水不能标记为可报销', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    await session.run((tx) async {
      tx.append(
        (opId, now) => Parsed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          rawId: 'raw-income',
          parserVersion: 1,
          drafts: [
            TxnDraft(
              accountHint: '零钱',
              occurredAt: DateTime(2026, 11, 9, 12),
              amountCents: 10000,
              direction: Direction.inflow,
              counterparty: '公司',
              description: '工资',
              externalId: null,
              status: TxnStatus.ok,
              flowHint: FlowHint.none,
              rowIndex: 1,
            ),
          ],
          issues: const [],
        ),
      );
    });

    expect(
      () => AdvanceUseCase(session: session)
          .markReimbursable(txnId: 'txn:raw-income:1', externalParty: '示例公司'),
      throwsArgumentError,
    );
  });
}
