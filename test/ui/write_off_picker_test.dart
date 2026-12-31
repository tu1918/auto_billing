import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/write_off.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/widgets/txn_write_off.dart';

final _at = DateTime(2026, 12, 14, 12);

final class _FixedClock implements Clock {
  @override
  DateTime now() => _at;
}

final class _SeqIdGen implements IdGen {
  var _next = 0;

  @override
  String newId() => 'picker-${_next++}';
}

Future<LedgerSession> _session() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: _FixedClock(),
    idGen: _SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  await ClaimAccountUseCase(session: session)(
    accountId: 'acct:零钱',
    name: '零钱',
    type: AccountType.wechatWallet,
    openingBalanceCents: 100000,
  );
  return session;
}

class _PickerHost extends StatefulWidget {
  const _PickerHost({required this.session, required this.amountCents});

  final LedgerSession session;
  final int amountCents;

  @override
  State<_PickerHost> createState() => _PickerHostState();
}

class _PickerHostState extends State<_PickerHost> {
  String _result = '无';

  Future<void> _open() async {
    final objects = writeOffObjects(
      widget.session,
      direction: WriteOffDirection.receivable,
    );
    final picked = await showWriteOffObjectPicker(
      context,
      income: true,
      objects: objects,
      amountCents: widget.amountCents,
    );
    if (!mounted) return;
    setState(() {
      _result = picked == null
          ? '取消'
          : picked.map((item) => item.title).join(' + ');
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              key: const ValueKey('open-picker'),
              onPressed: _open,
              child: const Text('打开核销弹层'),
            ),
            Text('结果：$_result'),
          ],
        ),
      ),
    );
  }
}

Future<void> _pumpPicker(
  WidgetTester tester,
  LedgerSession session, {
  int amountCents = 10000,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: _PickerHost(session: session, amountCents: amountCents),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open-picker')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('核销弹层按对象显示，点对象自动匹配它名下的条目', (tester) async {
    final session = await _session();
    final advances = AdvanceUseCase(session: session);
    final firstId = await advances.createReceivable(
      externalParty: '小王',
      amountCents: 30000,
      borrowedAt: DateTime(2026, 12, 1),
      reason: '先借的',
    );
    final secondId = await advances.createReceivable(
      externalParty: '小王',
      amountCents: 20000,
      borrowedAt: DateTime(2026, 12, 5),
      reason: '后借的',
    );
    await advances.createReceivable(
      externalParty: '小李',
      amountCents: 10000,
      borrowedAt: DateTime(2026, 12, 2),
    );

    await _pumpPicker(tester, session, amountCents: 30000);

    // 弹层按对象显示：同一对象的两笔欠条合成一条。
    expect(find.byKey(const ValueKey('write-off-object-party:小王')), findsOneWidget);
    expect(find.byKey(const ValueKey('write-off-object-party:小李')), findsOneWidget);
    // 条目默认收起，点对象后才展开并自动匹配。
    expect(find.byKey(ValueKey('write-off-item-$firstId')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('write-off-object-party:小王')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('write-off-item-$firstId')), findsOneWidget);

    // 金额 30000 只够冲最早那笔：被匹配的条目进入选中态。
    final firstCheck = tester.widget<Checkbox>(
      find.byKey(ValueKey('write-off-item-check-$firstId')),
    );
    expect(firstCheck.value, isTrue);
    final secondCheck = tester.widget<Checkbox>(
      find.byKey(ValueKey('write-off-item-check-$secondId')),
    );
    expect(secondCheck.value, isFalse);
    expect(find.textContaining('已选 1 条'), findsOneWidget);
  });

  testWidgets('手动多选条目后可以确定核销', (tester) async {
    final session = await _session();
    final advances = AdvanceUseCase(session: session);
    final firstId = await advances.createReceivable(
      externalParty: '小王',
      amountCents: 30000,
      borrowedAt: DateTime(2026, 12, 1),
      reason: '先借的',
    );
    final secondId = await advances.createReceivable(
      externalParty: '小王',
      amountCents: 20000,
      borrowedAt: DateTime(2026, 12, 5),
      reason: '后借的',
    );

    await _pumpPicker(tester, session, amountCents: 30000);

    await tester.tap(find.byKey(const ValueKey('write-off-object-party:小王')));
    await tester.pumpAndSettle();
    // 手动再勾上第二条：两条都在选中态。
    await tester.tap(find.byKey(ValueKey('write-off-item-check-$secondId')));
    await tester.pumpAndSettle();

    final firstCheck = tester.widget<Checkbox>(
      find.byKey(ValueKey('write-off-item-check-$firstId')),
    );
    expect(firstCheck.value, isTrue);
    final secondCheck = tester.widget<Checkbox>(
      find.byKey(ValueKey('write-off-item-check-$secondId')),
    );
    expect(secondCheck.value, isTrue);
    expect(find.textContaining('已选 2 条'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('write-off-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('结果：先借的 + 后借的'), findsOneWidget);
  });

  testWidgets('没有选中条目时不能确定核销', (tester) async {
    final session = await _session();
    await AdvanceUseCase(session: session).createReceivable(
      externalParty: '小王',
      amountCents: 30000,
    );

    await _pumpPicker(tester, session);

    final confirm = tester.widget<FilledButton>(
      find.byKey(const ValueKey('write-off-confirm')),
    );
    expect(confirm.onPressed, isNull);
    expect(find.text('还没有选中对象'), findsOneWidget);
  });
}
