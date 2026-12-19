import '../../ports/bill_password_notifier.dart';
import '../../ports/txn_notifier.dart';

/// 应用内通知条的回调：标题 + 正文（正文可为空）。
typedef InAppNoticeBar = void Function(String title, String body);

/// 统一的通知出口：应用在前台时显示应用内通知条，不在前台才发系统通知。
///
/// 采集、转账、解压码等提醒都走这里，避免「App 开着还弹系统通知」。
/// 权限、已发通知的点击回传等系统通道能力仍原样委托给平台实现。
final class AppNoticeCenter implements TxnNotifier, BillPasswordNotifier {
  AppNoticeCenter({
    required TxnNotifier system,
    required BillPasswordNotifier passwords,
    required bool Function() isForeground,
    required InAppNoticeBar showInAppBar,
  }) : _system = system,
       _passwords = passwords,
       _isForeground = isForeground,
       _showInAppBar = showInAppBar;

  final TxnNotifier _system;
  final BillPasswordNotifier _passwords;
  final bool Function() _isForeground;
  final InAppNoticeBar _showInAppBar;

  Future<bool> _dispatch({
    required String title,
    required String body,
    required Future<bool> Function() post,
  }) {
    if (_isForeground()) {
      _showInAppBar(title, body);
      return Future<bool>.value(true);
    }
    return post();
  }

  @override
  Future<NotifyState> status() => _system.status();

  @override
  Future<bool> requestPermission() => _system.requestPermission();

  @override
  Future<void> openSettings() => _system.openSettings();

  @override
  Stream<String> get openTxnRequests => _system.openTxnRequests;

  @override
  Future<String?> takePendingTxnId() => _system.takePendingTxnId();

  @override
  Future<bool> notifyNewTxns(int count, {String? txnId}) {
    if (count <= 0) return Future<bool>.value(false);
    return _dispatch(
      title: '发现 $count 笔新流水',
      body: '',
      post: () => _system.notifyNewTxns(count, txnId: txnId),
    );
  }

  @override
  Future<bool> notifyAccountConfirmation(int count, {String? txnId}) {
    if (count <= 0) return Future<bool>.value(false);
    return _dispatch(
      title: '有 $count 笔流水待补账户',
      body: '',
      post: () => _system.notifyAccountConfirmation(count, txnId: txnId),
    );
  }

  @override
  Future<bool> notifyWechatTransfer({
    required String title,
    required String body,
  }) {
    return _dispatch(
      title: title,
      body: body,
      post: () => _system.notifyWechatTransfer(title: title, body: body),
    );
  }

  @override
  Future<bool> notifyCaptureMissed() {
    return _dispatch(
      title: '未识别到流水',
      body: '这张截图里没有识别到可入账的流水，可以重新截图再试',
      post: _system.notifyCaptureMissed,
    );
  }

  @override
  Future<bool> notify({required String title, required String body}) {
    return _dispatch(
      title: title,
      body: body,
      post: () => _passwords.notify(title: title, body: body),
    );
  }
}
