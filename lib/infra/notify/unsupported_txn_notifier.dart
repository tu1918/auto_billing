import '../../ports/txn_notifier.dart';

/// 非 Android 平台没有系统通知采集链路，界面据此隐藏入口。
final class UnsupportedTxnNotifier implements TxnNotifier {
  const UnsupportedTxnNotifier();

  @override
  Future<NotifyState> status() async => NotifyState.unsupported;

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<void> openSettings() async {}

  @override
  Future<bool> notifyNewTxns(int count, {String? txnId}) async => false;

  @override
  Future<bool> notifyAccountConfirmation(int count, {String? txnId}) async =>
      false;

  @override
  Future<bool> notifyWechatTransfer({
    required String title,
    required String body,
  }) async => false;

  @override
  Future<bool> notifyCaptureMissed() async => false;

  @override
  Stream<String> get openTxnRequests => const Stream.empty();

  @override
  Future<String?> takePendingTxnId() async => null;
}
