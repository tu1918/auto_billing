import '../../ports/ui_prefs.dart';

/// 界面偏好：通知类型开关在内存里保留一份，采集轮询与设置页共用同一实例，
/// 设置页改完立即生效，不必等下一轮重新读文件。
final class UiPrefsUseCase {
  UiPrefsUseCase({required this.store, Set<TxnNotifyType>? notifications})
    : _notifications = {...(notifications ?? TxnNotifyType.values)};

  final UiPrefsStore store;
  Set<TxnNotifyType> _notifications;

  Set<TxnNotifyType> get notifications => {..._notifications};

  bool isNotificationEnabled(TxnNotifyType type) =>
      _notifications.contains(type);

  Future<void> loadNotifications() async {
    _notifications = {...await store.loadNotificationTypes()};
  }

  Future<void> setNotificationEnabled(
    TxnNotifyType type, {
    required bool enabled,
  }) async {
    final next = {..._notifications};
    if (enabled) {
      next.add(type);
    } else {
      next.remove(type);
    }
    await store.saveNotificationTypes(next);
    _notifications = next;
  }
}
