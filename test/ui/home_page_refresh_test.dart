import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/capture_test_support.dart';

import 'package:flowledger/application/capture/capture_runner.dart';
import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/account_prefs.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/application/usecases/link_paths.dart';
import 'package:flowledger/application/usecases/merge_accounts.dart';
import 'package:flowledger/application/usecases/merge_txns.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/infra/device/unsupported_device_bridge.dart';
import 'package:flowledger/infra/store/account_prefs_store.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ui/pages/home_page.dart';
import 'package:flowledger/ui/widgets/capture_review_sheet.dart';

import '../ui/phone_viewport.dart';
import 'fake_device_bridge.dart';

final t0 = DateTime(2026, 11, 9, 10, 30);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

final class SilentDiagnostics implements Diagnostics {
  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics.json');
}

/// 采集队列由测试手动追加；每次 drain 返回当前队列。
final class QueueWatcher implements BillingWatcher {
  QueueWatcher({this.source = TxnSource.notify});

  final events = <CapturedEvent>[];

  @override
  final TxnSource source;

  @override
  Future<WatcherStatus> status() async =>
      WatcherStatus(source: source, running: true, permissionGranted: true);

  @override
  Future<List<CapturedEvent>> drain() async => [...events];

  @override
  Future<void> ack() async {}

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestPermission() async {}
}

CapturedEvent payment(String id) => CapturedEvent(
  id: id,
  kind: CaptureKind.wechatNotify,
  payload: '微信支付\n支付成功 ¥12.00 收款方: 便利店',
  occurredAt: t0,
  meta: const {'package': 'com.tencent.mm'},
);

CapturedEvent manualScreenshot(String id) => CapturedEvent(
  id: id,
  kind: CaptureKind.wechatNotify,
  payload: '微信支付\n支付成功 ¥12.00 收款方: 便利店',
  occurredAt: t0,
  meta: const {'package': 'com.tencent.mm', 'manual': 'true'},
);

/// 支付宝账单详情页整页文字：显式支付时间，重复提交时按同一笔合并。
const alipayDetailPayload =
    '账单详情\n'
    '抖音电商商家\n'
    '-354.00\n'
    '交易成功\n'
    '支付时间\n'
    '2026-12-02 18:09:36\n'
    '付款方式\n'
    '花呗\n'
    '收款方全称\n'
    '上海格物致品网络科技有限公司';

CapturedEvent alipayDetail(String id) => CapturedEvent(
  id: id,
  kind: CaptureKind.page,
  payload: alipayDetailPayload,
  occurredAt: t0,
  meta: const {'package': 'ios.manual', 'manual': 'true', 'sourceHint': '支付宝'},
);

CapturedEvent manualUnrecognized(String id) => CapturedEvent(
  id: id,
  kind: CaptureKind.page,
  payload: '今天天气 22 度',
  occurredAt: t0,
  meta: const {'package': 'android.share', 'manual': 'true'},
);

Future<(LedgerSession, QueueWatcher, CaptureRunner)> pumpHome(
  WidgetTester tester, {
  FakeDeviceBridge? device,
  UiPrefsUseCase? prefs,
  TxnSource source = TxnSource.notify,
}) async {
  usePhoneHeight(tester);
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();

  final watcher = QueueWatcher(source: source);
  final registry = WatcherRegistry([watcher]);
  final runner = CaptureRunner(
    registry: registry,
    capture: CaptureEventsUseCase(
      session: session,
      registry: registry,
      recognizers: legacyRecognitionRegistry(
        notify: parseNotifyEvent,
        sms: parseSmsEvent,
        page: parsePaymentPageEvent,
        method: parsePaymentMethodEvent,
      ),
      diagnostics: SilentDiagnostics(),
    ),
    diagnostics: SilentDiagnostics(),
    device: const UnsupportedDeviceBridge(),
    interval: const Duration(hours: 1),
  );
  addTearDown(runner.stop);

  await tester.pumpWidget(
    MaterialApp(
      home: HomePage(
        session: session,
        claim: ClaimAccountUseCase(session: session),
        accountPrefs: AccountPrefsUseCase(store: MemoryAccountPrefsStore()),
        merge: MergeAccountsUseCase(session: session),
        editTxn: EditTxnUseCase(session: session),
        confirmMerge: ConfirmTxnMergeUseCase(session: session),
        rejectMerge: RejectTxnMergeUseCase(session: session),
        linkPaths: LinkPathsUseCase(session: session),
        addTxn: AddTxnUseCase(session: session),
        deleteTxn: DeleteTxnUseCase(session: session),
        dataDirectory: '/data/user/0/online.jjji.flowledger/files/ledger',
        device: device ?? FakeDeviceBridge(),
        capture: runner,
        uiPrefs: prefs,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (session, watcher, runner);
}

void main() {
  testWidgets('开启自动进入后识别完成直接打开待入账', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await prefs.setAutoOpenCaptureReview(true);
    final (_, watcher, runner) = await pumpHome(tester, prefs: prefs);

    watcher.events.add(manualScreenshot('manual-auto'));
    await runner.poll();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('capture-review-stack')), findsOneWidget);
    expect(find.text('对方'), findsOneWidget);
  });

  testWidgets('分享识别结果写入后显示待入账卡片入口', (tester) async {
    final (_, watcher, runner) = await pumpHome(tester);

    watcher.events.add(manualScreenshot('manual-card'));
    await runner.poll();
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('home-capture-review')), findsOneWidget);
    expect(find.text('1 笔待入账'), findsOneWidget);
  });

  testWidgets('自动进入只在本次识别出待入账时打开卡片', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    final (_, watcher, runner) = await pumpHome(tester, prefs: prefs);

    // 先留下一条历史待入账，但不开自动进入。
    watcher.events.add(manualScreenshot('manual-old'));
    await runner.poll();
    await tester.pumpAndSettle();
    expect(find.text('1 笔待入账'), findsOneWidget);

    await prefs.setAutoOpenCaptureReview(true);
    watcher.events.add(manualUnrecognized('manual-unrecognized'));
    await runner.poll();
    await tester.pumpAndSettle();

    // 这次没有新增待入账，不能拿历史待入账顶替，也不该自动打开卡片。
    expect(find.byKey(const ValueKey('capture-review-stack')), findsNothing);
    expect(find.text('1 笔待入账'), findsOneWidget);
  });

  testWidgets('回前台消费跳转请求时没有新增待入账就不打开卡片', (tester) async {
    final device = FakeDeviceBridge();
    final (_, watcher, _) = await pumpHome(tester, device: device);
    watcher.events.add(manualUnrecognized('manual-resume-empty'));
    device.pendingCaptureReview = true;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(device.takePendingCaptureReviewCount, greaterThanOrEqualTo(1));
    expect(find.byKey(const ValueKey('capture-review-stack')), findsNothing);
  });

  testWidgets('点首页待入账提醒卡片后由 Hero 展开复核卡片', (tester) async {
    final (_, watcher, runner) = await pumpHome(tester);

    watcher.events.add(manualScreenshot('manual-hero'));
    await runner.poll();
    await tester.pumpAndSettle();

    expect(
      find.byWidgetPredicate(
        (widget) => widget is Hero && widget.tag == captureReviewHeroTag,
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('home-capture-review')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('capture-review-stack')), findsOneWidget);
  });

  testWidgets('回到前台消费分享请求后直接打开待入账卡片', (tester) async {
    final device = FakeDeviceBridge();
    final (_, watcher, _) = await pumpHome(tester, device: device);
    watcher.events.add(manualScreenshot('manual-open'));
    device.pendingCaptureReview = true;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(device.takePendingCaptureReviewCount, greaterThanOrEqualTo(1));
    expect(find.byKey(const ValueKey('capture-review-stack')), findsOneWidget);
    expect(find.text('对方'), findsOneWidget);
  });

  testWidgets('重复识别同一笔时提示已经记过，不再报截图未识别', (tester) async {
    final device = FakeDeviceBridge();
    final (session, watcher, runner) = await pumpHome(
      tester,
      device: device,
      source: TxnSource.page,
    );

    watcher.events.add(alipayDetail('manual-dup-1'));
    await runner.poll();
    await tester.pumpAndSettle();
    expect(session.view.txnsOf(), hasLength(1));
    final existingId = session.view.txnsOf().single.id;

    // 同一笔再来一次（真机上是 19 秒内连按两次快捷指令）：证据照存，
    // 但不新增流水。跳转请求消费掉之后要说清「已经记过了」。
    device.pendingCaptureReview = true;
    watcher.events.add(alipayDetail('manual-dup-2'));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(session.view.txnsOf(), hasLength(1));
    expect(session.view.txnsOf().single.id, existingId);
    expect(find.byKey(const ValueKey('capture-review-stack')), findsNothing);
    expect(find.text('这笔已经记过了'), findsOneWidget);
    expect(find.textContaining('已合并进原记录'), findsOneWidget);
    expect(find.text('截图未识别'), findsNothing);
  });

  testWidgets('采集轮询到新流水后首页立即刷新', (tester) async {
    final (session, watcher, runner) = await pumpHome(tester);
    expect(find.text('便利店'), findsNothing);
    expect(session.view.txnsOf(), isEmpty);

    watcher.events.add(payment('notify-1'));
    await runner.poll();
    await tester.pumpAndSettle();

    expect(session.view.txnsOf(), hasLength(1));
    expect(find.text('便利店'), findsOneWidget);
  });

  testWidgets('从后台回到账本时立即采集并刷新流水', (tester) async {
    final (session, watcher, _) = await pumpHome(tester);
    expect(session.view.txnsOf(), isEmpty);

    watcher.events.add(payment('notify-2'));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(session.view.txnsOf(), hasLength(1));
    expect(find.text('便利店'), findsOneWidget);
  });
}
