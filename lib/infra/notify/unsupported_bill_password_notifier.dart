import '../../ports/bill_password_notifier.dart';

/// 没有系统通知实现的平台；iOS 接入时换成自己的实现。
final class UnsupportedBillPasswordNotifier implements BillPasswordNotifier {
  const UnsupportedBillPasswordNotifier();

  @override
  Future<bool> notify({required String title, required String body}) async =>
      false;
}
