import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/capture_review_sheet.dart';

import 'phone_viewport.dart';

final _at = DateTime(2026, 12, 14, 10, 30);

final class _FixedClock implements Clock {
  @override
  DateTime now() => _at;
}

final class _SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'review-${_next++}';
}

Future<LedgerSession> _session() async {
  final store = MemoryStore();
  await store.append([
    RawCaptured(
      id: 'raw-manual',
      deviceId: 'dev',
      recordedAt: _at,
      source: CaptureKind.alipayPage,
      payload: '支付成功 ¥12.00 收款方：便利店',
      occurredAt: _at,
      meta: const {'manual': 'true'},
    ),
    Parsed(
      id: 'parsed-manual',
      deviceId: 'dev',
      recordedAt: _at,
      rawId: 'raw-manual',
      parserVersion: 1,
      drafts: [
        TxnDraft(
          accountHint: '支付宝余额',
          occurredAt: _at,
          amountCents: 1200,
          direction: Direction.outflow,
          counterparty: '便利店',
          description: '支付宝页面',
          externalId: null,
          status: TxnStatus.ok,
          flowHint: FlowHint.none,
          rowIndex: 0,
        ),
      ],
      issues: const [],
    ),
  ], base: 0);
  final session = LedgerSession(
    store: store,
    clock: _FixedClock(),
    idGen: _SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

void main() {
  testWidgets('待入账卡片补全对方说明后确认并移出列表', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final txn = session.view.captureReviewTxns.single;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showCaptureReviewSheet(
                  context,
                  session: session,
                  editTxn: EditTxnUseCase(session: session),
                  accountTrackingEnabled: true,
                ),
                child: const Text('打开待入账'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开待入账'));
    await tester.pumpAndSettle();

    expect(find.text('待入账'), findsOneWidget);
    expect(find.text('对方'), findsOneWidget);
    expect(find.text('说明'), findsOneWidget);
    expect(find.text('类目'), findsOneWidget);
    expect(find.text('预算'), findsOneWidget);
    expect(find.textContaining('支付页面'), findsOneWidget);

    await tester.enterText(
      find.byKey(ValueKey('capture-review-counterparty-${txn.id}')),
      '街角咖啡',
    );
    await tester.enterText(
      find.byKey(ValueKey('capture-review-description-${txn.id}')),
      '早餐',
    );
    final confirm = find.byKey(ValueKey('capture-review-confirm-${txn.id}'));
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.txns.single.counterparty, '街角咖啡');
    expect(session.view.txns.single.description, '早餐');
    expect(find.text('没有待入账流水'), findsOneWidget);
  });

  testWidgets('左右滑动直接入账并清掉页面模板说明', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showCaptureReviewSheet(
                  context,
                  session: session,
                  editTxn: EditTxnUseCase(session: session),
                  accountTrackingEnabled: false,
                ),
                child: const Text('打开待入账'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开待入账'));
    await tester.pumpAndSettle();

    final cardBounds = tester.getRect(find.byType(Dismissible));
    final gesture = await tester.startGesture(
      Offset(cardBounds.right - 32, cardBounds.top + 42),
    );
    await gesture.moveBy(const Offset(-180, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-360, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.txns.single.counterparty, '便利店');
    expect(session.view.txns.single.description, '');
    expect(find.text('没有待入账流水'), findsOneWidget);
  });
}
