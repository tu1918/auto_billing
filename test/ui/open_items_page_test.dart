import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/pages/open_items_page.dart';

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

Future<LedgerSession> sessionWithExpenses(List<int> amounts) async {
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
          for (var i = 0; i < amounts.length; i++)
            TxnDraft(
              accountHint: '零钱',
              occurredAt: DateTime(2026, 11, 9, 12),
              amountCents: amounts[i],
              direction: Direction.outflow,
              counterparty: '某酒店${i + 1}',
              description: '差旅住宿${i + 1}',
              externalId: null,
              status: TxnStatus.ok,
              flowHint: FlowHint.none,
              rowIndex: i + 1,
            ),
        ],
        issues: const [],
      ),
    );
  });
  return session;
}

void main() {
  testWidgets('原始支出被删除的待收标注来源已删除，首页不再报待确认', (tester) async {
    final session = await sessionWithExpenses([10000]);
    await AdvanceUseCase(session: session)
        .markReimbursable(txnId: 'txn:raw-expense:1', externalParty: '甲公司');
    await DeleteTxnUseCase(session: session)('txn:raw-expense:1');

    expect(session.view.borrows.single.originMissing, isTrue);
    expect(
      session.view.pending.where(
        (item) => item.kind == PendingKind.advanceIssue,
      ),
      isEmpty,
    );

    await tester.pumpWidget(MaterialApp(home: OpenItemsPage(session: session)));
    await tester.pumpAndSettle();

    expect(find.textContaining('来源流水已删除'), findsOneWidget);
    expect(find.textContaining('甲公司'), findsWidgets);
  });

  testWidgets('待收待还长按显示对应操作', (tester) async {
    final session = await sessionWithExpenses([10000]);
    await AdvanceUseCase(session: session)
        .markReimbursable(txnId: 'txn:raw-expense:1', externalParty: '甲公司');
    await tester.pumpWidget(MaterialApp(home: OpenItemsPage(session: session)));
    await tester.pumpAndSettle();

    await tester.longPress(find.byKey(const ValueKey('party-position-甲公司')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('open-item-action-settle')),
      findsOneWidget,
    );
    // 欠条的还款安排不属于计划层：往来页只留账户层的记收回 / 记还款。
    expect(find.byKey(const ValueKey('open-item-action-once')), findsNothing);
    expect(
      find.byKey(const ValueKey('open-item-action-installments')),
      findsNothing,
    );
  });

  testWidgets('待收页可全选并批量记收回', (tester) async {
    final session = await sessionWithExpenses([10000, 6000]);
    final advances = AdvanceUseCase(session: session);
    await advances.markReimbursable(
      txnId: 'txn:raw-expense:1',
      externalParty: '甲公司',
    );
    await advances.markReimbursable(
      txnId: 'txn:raw-expense:2',
      externalParty: '乙公司',
    );

    await tester.pumpWidget(MaterialApp(home: OpenItemsPage(session: session)));
    await tester.pumpAndSettle();

    expect(find.text('待收合计'), findsOneWidget);
    expect(find.text('甲公司'), findsOneWidget);
    expect(find.text('乙公司'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('receivables-select-all')));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 个对象 · ¥ 160.00'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('receivables-actions'))).height,
      lessThan(200),
    );

    await tester.tap(find.byKey(const ValueKey('receivables-settle')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('记收回')),
    );
    await tester.pumpAndSettle();

    expect(session.view.borrows.every((borrow) => borrow.isSettled), isTrue);
    expect(find.text('点「添加待收」登记对外垫付或借出的款项。'), findsOneWidget);
  });

  testWidgets('待收页可批量结束没有收回的垫付', (tester) async {
    final session = await sessionWithExpenses([5000]);
    final advances = AdvanceUseCase(session: session);
    await advances.markReimbursable(
      txnId: 'txn:raw-expense:1',
      externalParty: '甲公司',
    );

    await tester.pumpWidget(MaterialApp(home: OpenItemsPage(session: session)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('party-select-甲公司')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('receivables-close')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('结束')),
    );
    await tester.pumpAndSettle();

    expect(session.view.borrows.single.cancelled, isTrue);
    expect(find.text('点「添加待收」登记对外垫付或借出的款项。'), findsOneWidget);
  });

  testWidgets('待收页可以手动添加一笔借出', (tester) async {
    final session = await sessionWithExpenses([]);
    await tester.pumpWidget(MaterialApp(home: OpenItemsPage(session: session)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('open-items-add')));
    await tester.pumpAndSettle();
    expect(find.text('添加待收'), findsWidgets);

    await tester.enterText(find.byType(TextFormField).first, '300');
    await tester.tap(find.byKey(const ValueKey('open-item-party')));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '搜索或新建往来对象'), '小王');
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建往来对象「小王」'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, '添加待收'));
    await tester.pumpAndSettle();

    final borrow = session.view.borrows.single;
    expect(borrow.externalParty, '小王');
    expect(borrow.outstandingCents, 30000);
    expect(borrow.isExternalReceivable, isTrue);
    // 对象行聚合展示净头寸。
    expect(find.byKey(const ValueKey('party-position-小王')), findsOneWidget);
    expect(find.text('¥ 300.00'), findsWidgets);
  });

  testWidgets('待还页可以手动添加一笔借入并记还款', (tester) async {
    final session = await sessionWithExpenses([]);
    await tester.pumpWidget(MaterialApp(home: OpenItemsPage(session: session)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('待还'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('open-items-add')));
    await tester.pumpAndSettle();
    expect(find.text('添加待还'), findsWidgets);

    await tester.enterText(find.byType(TextFormField).first, '500');
    await tester.tap(find.byKey(const ValueKey('open-item-party')));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '搜索或新建往来对象'), '小李');
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建往来对象「小李」'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, '添加待还'));
    await tester.pumpAndSettle();

    final borrow = session.view.borrows.single;
    expect(borrow.isPayable, isTrue);
    expect(borrow.outstandingCents, 50000);
    expect(find.byKey(const ValueKey('party-position-小李')), findsOneWidget);

    // 点开对象详情，逐笔记还款。
    await tester.tap(find.byKey(const ValueKey('party-position-小李')));
    await tester.pumpAndSettle();
    expect(find.text('净待还'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('party-settle-${borrow.id}')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, '记还款'),
      ),
    );
    await tester.pumpAndSettle();
    // 未绑定实际还款流水，二次确认后才记。
    await tester.tap(find.byKey(const ValueKey('settle-repay-confirm')));
    await tester.pumpAndSettle();

    expect(session.view.borrows.single.isSettled, isTrue);

    // 返回往来页：对象两清后从「待还」移到「无债」。
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('party-position-小李')), findsNothing);
    await tester.tap(find.text('无债'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('party-position-小李')), findsOneWidget);
  });

  testWidgets('往来页展示信贷负债与账户间待归还', (tester) async {
    final session = await sessionWithExpenses([5000]);
    await session.run((tx) async {
      tx.append(
        (opId, now) => AccountClaimed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountId: 'acct:信用卡',
          name: '招行信用卡',
          type: AccountType.creditCard,
          openingBalanceCents: 0,
        ),
      );
      tx.append(
        (opId, now) => AccountClaimed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountId: 'acct:银行卡',
          name: '银行卡',
          type: AccountType.bankCard,
          openingBalanceCents: 100000,
        ),
      );
      tx.append(
        (opId, now) => Parsed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          rawId: 'raw-card',
          parserVersion: 1,
          drafts: [
            TxnDraft(
              accountHint: '信用卡',
              occurredAt: DateTime(2026, 11, 11, 12),
              amountCents: 8000,
              direction: Direction.outflow,
              counterparty: '某商场',
              description: '购物',
              externalId: null,
              status: TxnStatus.ok,
              flowHint: FlowHint.none,
              rowIndex: 1,
            ),
          ],
          issues: const [],
        ),
      );
      tx.append(
        (opId, now) => Borrowed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          fromAccountId: 'acct:零钱',
          toAccountId: 'acct:银行卡',
          amountCents: 3000,
          dueAt: DateTime(2026, 12, 1),
          reason: '临时周转',
        ),
      );
    });

    final card = session.view.accounts
        .where((account) => account.id == 'acct:信用卡')
        .firstOrNull;
    expect(card, isNotNull);
    expect(card!.claimed, isTrue);
    expect(card.isLiability, isTrue);
    expect(session.view.balancesCents['acct:信用卡'], -8000);

    await tester.pumpWidget(MaterialApp(home: OpenItemsPage(session: session)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('待还'));
    await tester.pumpAndSettle();

    expect(find.text('待还合计'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('payable-account-acct:信用卡')),
      findsOneWidget,
    );
    expect(find.text('¥ 80.00'), findsWidgets);
    expect(find.textContaining('内部待归还'), findsOneWidget);
  });
  testWidgets('账户关闭时往来页隐藏信贷账户和内部账户往来', (tester) async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    await session.run((tx) async {
      tx.append(
        (opId, now) => AccountClaimed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountId: 'acct:信用卡',
          name: '招行信用卡',
          type: AccountType.creditCard,
          openingBalanceCents: 0,
        ),
      );
      tx.append(
        (opId, now) => AccountClaimed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountId: 'acct:银行卡',
          name: '银行卡',
          type: AccountType.bankCard,
          openingBalanceCents: 100000,
        ),
      );
      tx.append(
        (opId, now) => Borrowed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          fromAccountId: 'acct:零钱',
          toAccountId: 'acct:银行卡',
          amountCents: 3000,
          dueAt: DateTime(2026, 12, 1),
          reason: '临时周转',
        ),
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: OpenItemsPage(session: session, accountTrackingEnabled: false),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('待还'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('payables-total')), findsOneWidget);
    expect(find.textContaining('账户'), findsNothing);
    expect(find.byKey(const ValueKey('payables-internal-total')), findsNothing);
    expect(
      find.byKey(const ValueKey('payable-account-acct:信用卡')),
      findsNothing,
    );
  });
}
