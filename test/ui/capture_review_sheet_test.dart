import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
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

    expect(find.text('对方'), findsOneWidget);
    expect(find.text('说明'), findsOneWidget);
    expect(find.text('类目'), findsOneWidget);
    expect(find.text('预算'), findsOneWidget);
    // 复核卡片不再把「支付页面记账」这类采集来源当作说明展示。
    expect(find.textContaining('支付页面'), findsNothing);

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

  testWidgets('左滑删除待入账，撤销后回到牌堆', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    expect(find.text('剩余 1 笔'), findsOneWidget);

    final bounds = tester.getRect(
      find.byKey(const ValueKey('capture-review-stack-top')),
    );
    await _flick(tester, bounds, -320);
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.txns.where((txn) => txn.isEffective), isEmpty);
    expect(find.text('没有待入账流水'), findsOneWidget);

    await tester.tap(find.byType(SnackBarAction).last);
    await tester.pumpAndSettle();
    expect(session.view.captureReviewTxns, hasLength(1));
  });

  testWidgets('右滑按识别方向入账并清掉页面模板说明', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    final bounds = tester.getRect(
      find.byKey(const ValueKey('capture-review-stack-top')),
    );
    await _flick(tester, bounds, 320);
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.txns.single.counterparty, '便利店');
    expect(session.view.txns.single.description, '');
    expect(session.view.txns.single.flow, FlowKind.expense);
    expect(session.view.txns.single.direction, Direction.outflow);
    expect(find.text('没有待入账流水'), findsOneWidget);
  });

  testWidgets('慢速拖动松手弹回，待入账保留', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    final bounds = tester.getRect(
      find.byKey(const ValueKey('capture-review-stack-top')),
    );
    final center = Offset(bounds.center.dx, bounds.top + 42);
    final gesture = await tester.startGesture(center);
    for (var i = 1; i <= 5; i++) {
      await gesture.moveBy(
        const Offset(-30, 0),
        timeStamp: Duration(milliseconds: i * 300),
      );
    }
    await gesture.up(timeStamp: const Duration(milliseconds: 1560));
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, hasLength(1));
    expect(session.view.txns.single.needsReview, isTrue);
  });

  testWidgets('底部按钮代替滑动：右键入账', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    await tester.tap(find.byTooltip('入账'));
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.txns.single.flow, FlowKind.expense);
  });

  testWidgets('底部按钮代替滑动：左键删除', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();

    expect(session.view.captureReviewTxns, isEmpty);
    expect(session.view.txns, isEmpty);
  });

  testWidgets('金额居中、时间靠右，不再显示来源说明和顶部数量角标', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final txn = session.view.captureReviewTxns.single;
    await _openSheet(tester, session, accountTrackingEnabled: false);

    final card = tester.getRect(
      find.byKey(const ValueKey('capture-review-stack-top')),
    );
    final amount = tester.getRect(
      find.byKey(ValueKey('capture-review-amount-${txn.id}')),
    );
    expect((amount.center.dx - card.center.dx).abs(), lessThan(4));

    final time = tester.getRect(find.textContaining('12月14日 10:30'));
    expect(time.right, greaterThan(card.center.dx + 40));

    expect(find.text('支付页面记账'), findsNothing);
    expect(find.text('1'), findsNothing);
    expect(find.text('剩余 1 笔'), findsOneWidget);
  });

  testWidgets('上滑复核页直接退出，不留下无卡片的空壳', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    final txn = session.view.captureReviewTxns.single;
    await _openSheet(tester, session, accountTrackingEnabled: false);

    final amount = tester.getCenter(
      find.byKey(ValueKey('capture-review-amount-${txn.id}')),
    );
    final gesture = await tester.startGesture(amount);
    for (var i = 1; i <= 5; i++) {
      await gesture.moveBy(
        const Offset(0, -24),
        timeStamp: Duration(milliseconds: i * 16),
      );
    }
    await gesture.up(timeStamp: const Duration(milliseconds: 88));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('capture-review-stack')), findsNothing);
    expect(find.text('打开待入账'), findsOneWidget);
  });

  testWidgets('左上角返回按钮与底部操作按钮同尺寸', (tester) async {
    usePhoneHeight(tester);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    final back = tester.getSize(find.byTooltip('返回'));
    final delete = tester.getSize(find.byTooltip('删除'));
    final confirm = tester.getSize(find.byTooltip('入账'));
    expect(back, const Size(58, 58));
    expect(back, delete);
    expect(back, confirm);
  });

  testWidgets('遮罩覆盖状态栏和底部安全区，返回按钮仍避开状态栏', (tester) async {
    usePhoneHeight(tester);
    final dpr = tester.view.devicePixelRatio;
    tester.view.padding = FakeViewPadding(top: 47 * dpr, bottom: 34 * dpr);
    addTearDown(tester.view.resetPadding);
    final session = await _session();
    await _openSheet(tester, session, accountTrackingEnabled: false);

    final screen =
        Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
    final scrim = tester.getRect(
      find.byKey(const ValueKey('capture-review-scrim')),
    );
    expect(scrim, screen);
    expect(tester.getRect(find.byTooltip('返回')).top, greaterThanOrEqualTo(47));
  });
}

Future<void> _openSheet(
  WidgetTester tester,
  LedgerSession session, {
  required bool accountTrackingEnabled,
}) async {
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
                accountTrackingEnabled: accountTrackingEnabled,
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
}

/// 带时间戳的快速手势：让水平速度超过卡堆的飞出阈值。
Future<void> _flick(WidgetTester tester, Rect bounds, double dxTotal) async {
  final center = Offset(bounds.center.dx, bounds.top + 42);
  final gesture = await tester.startGesture(center);
  for (var i = 1; i <= 5; i++) {
    await gesture.moveBy(
      Offset(dxTotal / 5, 0),
      timeStamp: Duration(milliseconds: i * 16),
    );
  }
  await gesture.up(timeStamp: const Duration(milliseconds: 88));
}
