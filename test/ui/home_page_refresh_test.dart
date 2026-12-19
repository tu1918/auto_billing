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
import 'package:flowledger/ports/device_bridge.dart';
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
  final events = <CapturedEvent>[];

  @override
  TxnSource get source => TxnSource.notify;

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
}) async {
  usePhoneHeight(tester);
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();

  final watcher = QueueWatcher();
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

  testWidgets('回到前台没有待入账时弹窗说明识别失败原因', (tester) async {
    final device = FakeDeviceBridge()
      ..pendingCaptureOutcomeNotice = CaptureOutcomeNotice(
        title: '截图未识别',
        message: '截图里没有可识别文字',
        at: DateTime.now(),
      );
    await pumpHome(tester, device: device);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(device.takePendingCaptureOutcomeNoticeCount, greaterThanOrEqualTo(1));
    expect(find.text('截图未识别'), findsOneWidget);
    expect(find.text('截图里没有可识别文字'), findsOneWidget);
    expect(find.text('知道了'), findsOneWidget);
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

  testWidgets('采集轮询到新流水后首页立即刷新', (tester) async {
    final (session, watcher, runner) = await pumpHome(tester);
    expect(find.text('便利店'), findsNothing);
    expect(session.view.txns, isEmpty);

    watcher.events.add(payment('notify-1'));
    await runner.poll();
    await tester.pumpAndSettle();

    expect(session.view.txns, hasLength(1));
    expect(find.text('便利店'), findsOneWidget);
  });

  testWidgets('从后台回到账本时立即采集并刷新流水', (tester) async {
    final (session, watcher, _) = await pumpHome(tester);
    expect(session.view.txns, isEmpty);

    watcher.events.add(payment('notify-2'));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(session.view.txns, hasLength(1));
    expect(find.text('便利店'), findsOneWidget);
  });
}
