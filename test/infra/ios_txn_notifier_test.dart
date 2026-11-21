import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/infra/notify/ios_bill_password_notifier.dart';
import 'package:flowledger/infra/notify/ios_txn_notifier.dart';
import 'package:flowledger/ports/txn_notifier.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('flowledger/ios_notification');
  final calls = <MethodCall>[];
  late TestDefaultBinaryMessenger messenger;

  setUp(() {
    calls.clear();
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'status' => {'supported': true, 'granted': true},
        'requestPermission' ||
        'notify' ||
        'notifyAccountConfirm' ||
        'notifyTransfer' ||
        'notifyBillPassword' => true,
        'pendingTxn' => 'txn-cold',
        _ => null,
      };
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('iOS 通知状态、权限、发送与冷启动 id 走同一通道', () async {
    final notifier = IosTxnNotifier();

    expect(await notifier.status(), NotifyState.granted);
    expect(await notifier.requestPermission(), isTrue);
    expect(await notifier.notifyNewTxns(1, txnId: 'txn-1'), isTrue);
    expect(await notifier.notifyAccountConfirmation(2), isTrue);
    expect(
      await notifier.notifyWechatTransfer(title: '已收款', body: '¥23.00'),
      isTrue,
    );
    expect(await notifier.takePendingTxnId(), 'txn-cold');

    expect(calls.map((call) => call.method), [
      'status',
      'requestPermission',
      'notify',
      'notifyAccountConfirm',
      'notifyTransfer',
      'pendingTxn',
    ]);
    expect(calls[2].arguments, {'count': 1, 'txnId': 'txn-1'});
    expect(calls[3].arguments, {'count': 2, 'txnId': null});
    expect(calls[4].arguments, {'title': '已收款', 'body': '¥23.00'});
  });

  test('原生 openTxn 回调推送到通知点击流', () async {
    final notifier = IosTxnNotifier();
    final opened = <String>[];
    final subscription = notifier.openTxnRequests.listen(opened.add);

    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('openTxn', 'txn-hot'),
      ),
      (_) {},
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(opened, ['txn-hot']);
    await subscription.cancel();
  });

  test('解压码通知通过 iOS 通知通道发送', () async {
    const notifier = IosBillPasswordNotifier();

    expect(
      await notifier.notify(title: '识别到 1 个解压码', body: '微信 · 123456'),
      isTrue,
    );

    expect(calls.single.method, 'notifyBillPassword');
    expect(calls.single.arguments, {
      'title': '识别到 1 个解压码',
      'body': '微信 · 123456',
    });
  });
}
