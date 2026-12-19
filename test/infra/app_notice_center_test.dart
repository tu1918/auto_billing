import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/infra/notify/app_notice_center.dart';
import 'package:flowledger/ports/bill_password_notifier.dart';
import 'package:flowledger/ports/txn_notifier.dart';

final class _RecordingTxnNotifier implements TxnNotifier {
  final calls = <String>[];
  final _open = StreamController<String>.broadcast();

  @override
  Future<NotifyState> status() async => NotifyState.granted;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> openSettings() async {
    calls.add('openSettings');
  }

  @override
  Future<bool> notifyNewTxns(int count, {String? txnId}) async {
    calls.add('notifyNewTxns:$count:${txnId ?? ''}');
    return true;
  }

  @override
  Future<bool> notifyAccountConfirmation(int count, {String? txnId}) async {
    calls.add('notifyAccountConfirmation:$count:${txnId ?? ''}');
    return true;
  }

  @override
  Future<bool> notifyWechatTransfer({
    required String title,
    required String body,
  }) async {
    calls.add('notifyWechatTransfer:$title:$body');
    return true;
  }

  @override
  Future<bool> notifyCaptureMissed() async {
    calls.add('notifyCaptureMissed');
    return true;
  }

  @override
  Stream<String> get openTxnRequests => _open.stream;

  @override
  Future<String?> takePendingTxnId() async => 'txn-1';
}

final class _RecordingPasswordNotifier implements BillPasswordNotifier {
  final calls = <String>[];

  @override
  Future<bool> notify({required String title, required String body}) async {
    calls.add('$title:$body');
    return true;
  }
}

void main() {
  test('应用在前台时走应用内通知条，不发系统通知', () async {
    final system = _RecordingTxnNotifier();
    final passwords = _RecordingPasswordNotifier();
    final bars = <(String, String)>[];
    final center = AppNoticeCenter(
      system: system,
      passwords: passwords,
      isForeground: () => true,
      showInAppBar: (title, body) => bars.add((title, body)),
    );

    expect(await center.notifyNewTxns(2, txnId: 't1'), isTrue);
    expect(await center.notifyAccountConfirmation(1, txnId: 't2'), isTrue);
    expect(
      await center.notifyWechatTransfer(title: '微信转账已确认', body: '对方已收款'),
      isTrue,
    );
    expect(await center.notifyCaptureMissed(), isTrue);
    expect(await center.notify(title: '识别到 1 个解压码', body: '解压码：123456'), isTrue);

    expect(system.calls, isEmpty);
    expect(passwords.calls, isEmpty);
    expect(bars, hasLength(5));
    expect(bars.first.$1, '发现 2 笔新流水');
    expect(bars.last.$1, '识别到 1 个解压码');
  });

  test('应用不在前台时走系统通知，不显示应用内通知条', () async {
    final system = _RecordingTxnNotifier();
    final passwords = _RecordingPasswordNotifier();
    final bars = <(String, String)>[];
    final center = AppNoticeCenter(
      system: system,
      passwords: passwords,
      isForeground: () => false,
      showInAppBar: (title, body) => bars.add((title, body)),
    );

    expect(await center.notifyNewTxns(2, txnId: 't1'), isTrue);
    expect(await center.notifyCaptureMissed(), isTrue);
    expect(await center.notify(title: '识别到 1 个解压码', body: '解压码：123456'), isTrue);

    expect(bars, isEmpty);
    expect(system.calls, contains('notifyNewTxns:2:t1'));
    expect(system.calls, contains('notifyCaptureMissed'));
    expect(passwords.calls, hasLength(1));
  });

  test('权限、设置与通知点击回传仍原样交给平台实现', () async {
    final system = _RecordingTxnNotifier();
    final center = AppNoticeCenter(
      system: system,
      passwords: _RecordingPasswordNotifier(),
      isForeground: () => true,
      showInAppBar: (title, body) {},
    );

    expect(await center.status(), NotifyState.granted);
    expect(await center.requestPermission(), isTrue);
    await center.openSettings();
    expect(await center.takePendingTxnId(), 'txn-1');
    expect(system.calls, ['openSettings']);
  });
}
