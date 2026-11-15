import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/ui/widgets/transfer_detail_sheet.dart';

final now = DateTime(2026, 11, 8, 12);

TxnDraft draft({
  required DateTime at,
  required int amount,
  required Direction direction,
  required String account,
  required int row,
  String counterparty = '',
  String description = '',
  String? externalId,
}) => TxnDraft(
  accountHint: account,
  occurredAt: at,
  amountCents: amount,
  direction: direction,
  counterparty: counterparty,
  description: description,
  externalId: externalId,
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: row,
  layer: PaymentLayer.leg,
);

/// 一笔简单资金转移：零钱 → 支付宝余额。
LedgerView transferGroupView() => derive(
  fold([
    Parsed(
      id: 'p1',
      deviceId: 'dev',
      recordedAt: now,
      rawId: 'r1',
      parserVersion: 1,
      drafts: [
        draft(
          at: DateTime(2026, 11, 9, 10),
          amount: 5000,
          direction: Direction.outflow,
          account: '零钱',
          row: 1,
          counterparty: '支付宝余额',
          description: '转出到余额',
        ),
        draft(
          at: DateTime(2026, 11, 9, 10, 0, 20),
          amount: 5000,
          direction: Direction.inflow,
          account: '支付宝余额',
          row: 2,
          counterparty: '零钱',
          description: '转入',
        ),
      ],
      issues: const [],
    ),
  ]),
);

/// 多段串联：生活费 → 账户余额 → 小猫基金。
LedgerView chainedTransferView() => derive(
  fold([
    Parsed(
      id: 'p1',
      deviceId: 'dev',
      recordedAt: now,
      rawId: 'r1',
      parserVersion: 2,
      drafts: [
        draft(
          at: DateTime(2026, 11, 9, 10),
          amount: 20000,
          direction: Direction.inflow,
          account: '账户余额',
          row: 1,
          counterparty: '支付宝小荷包(生活费)',
          description: '支付宝小荷包-转出',
          externalId: 'T1',
        ),
        draft(
          at: DateTime(2026, 11, 9, 10),
          amount: 20000,
          direction: Direction.outflow,
          account: '账户余额',
          row: 2,
          counterparty: '支付宝小荷包(小猫基金)',
          description: '支付宝小荷包-转入',
          externalId: 'T2',
        ),
        draft(
          at: DateTime(2026, 11, 9, 10),
          amount: 20000,
          direction: Direction.outflow,
          account: '支付宝小荷包(生活费)',
          row: 3,
          description: '转出',
          externalId: 'T1',
        ),
        draft(
          at: DateTime(2026, 11, 9, 10),
          amount: 20000,
          direction: Direction.inflow,
          account: '支付宝小荷包(小猫基金)',
          row: 4,
          description: '转入',
          externalId: 'T2',
        ),
      ],
      issues: const [],
    ),
  ]),
);

Future<void> openSheet(
  WidgetTester tester,
  LedgerView view, {
  TransferDetailActions? actions,
}) async {
  final group = view.groups.single;
  final txnsById = {for (final txn in view.txns) txn.id: txn};
  final members = [for (final id in group.txnIds) txnsById[id]!];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showTransferDetailSheet(
              context,
              group: group,
              members: members,
              view: view,
              actions: actions,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('详情里同时显示转出与转入两侧', (tester) async {
    await openSheet(tester, transferGroupView());

    expect(find.text('资金转移'), findsOneWidget);
    expect(find.text('¥ 50.00'), findsOneWidget);
    expect(find.text('2026-11-09'), findsOneWidget);

    expect(find.text('转出'), findsOneWidget);
    expect(find.text('转入'), findsOneWidget);
    expect(find.text('零钱'), findsNWidgets(2));
    expect(find.text('支付宝余额'), findsNWidgets(2));

    expect(find.textContaining('转出 · 10:00'), findsOneWidget);
    expect(find.textContaining('转入 · 10:00'), findsOneWidget);
    expect(find.text('-¥ 50.00'), findsOneWidget);
    expect(find.text('+¥ 50.00'), findsOneWidget);
    expect(find.text('双方记录'), findsOneWidget);
    expect(find.text('两侧属于同一笔资金转移，删除时会一起移除。'), findsOneWidget);
    // 详情不提供单独修改某一侧的入口，避免两笔可分别编辑的错觉。
    expect(find.text('编辑'), findsNothing);
  });

  testWidgets('多段串联的详情显示完整路径', (tester) async {
    await openSheet(tester, chainedTransferView());

    expect(find.text('转出'), findsOneWidget);
    expect(find.text('途经'), findsOneWidget);
    expect(find.text('转入'), findsOneWidget);
    expect(find.text('支付宝小荷包(生活费)'), findsNWidgets(2));
    // 中间账户就是支付宝余额：路径里一次，两条过路腿各一次。
    expect(find.text('支付宝余额'), findsNWidgets(3));
    expect(find.text('支付宝小荷包(小猫基金)'), findsNWidgets(2));
    expect(find.textContaining('途经 · 10:00'), findsNWidgets(2));
  });

  testWidgets('删除整笔资金转移时两侧一起移除', (tester) async {
    var deleted = 0;
    var changed = 0;
    final TransferDetailActions actions = (
      delete: () async {
        deleted++;
      },
      onChanged: () {
        changed++;
      },
    );
    await openSheet(tester, transferGroupView(), actions: actions);

    await tester.tap(find.byKey(const ValueKey('transfer-delete')));
    await tester.pumpAndSettle();

    expect(find.text('删除这笔资金转移？'), findsOneWidget);
    expect(find.text('转出与转入两侧会一起删除，原账单与导入历史不受影响。'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(deleted, 1);
    expect(changed, 1);
    expect(find.text('资金转移'), findsNothing);
    expect(find.text('已删除这笔资金转移'), findsOneWidget);
  });
}
