import '../../domain/model/ledger_view.dart';
import '../../ports/ui_prefs.dart';

/// 界面偏好：通知类型开关在内存里保留一份，采集轮询与设置页共用同一实例，
/// 设置页改完立即生效，不必等下一轮重新读文件。
final class UiPrefsUseCase {
  UiPrefsUseCase({
    required this.store,
    Set<TxnNotifyType>? notifications,
    ThemePreference? theme,
  }) : _notifications = {...(notifications ?? TxnNotifyType.values)},
       _theme = theme ?? ThemePreference.system;
  final UiPrefsStore store;
  Set<TxnNotifyType> _notifications;
  ThemePreference _theme;
  StatsBasis _statsBasis = StatsBasis.economic;
  DateTime? _iosOnboardingCompletedAt;
  DateTime? _androidPermissionSetupCompletedAt;
  bool _autoRecognizePasswords = true;
  int _billArchiveRecoveryVersion = 0;

  Set<TxnNotifyType> get notifications => {..._notifications};

  ThemePreference get theme => _theme;

  StatsBasis get statsBasis => _statsBasis;

  bool get iosOnboardingCompleted => _iosOnboardingCompletedAt != null;

  bool get androidPermissionSetupCompleted =>
      _androidPermissionSetupCompletedAt != null;

  bool get autoRecognizePasswords => _autoRecognizePasswords;

  int get billArchiveRecoveryVersion => _billArchiveRecoveryVersion;

  bool isNotificationEnabled(TxnNotifyType type) =>
      _notifications.contains(type);

  Future<void> load() async {
    _notifications = {...await store.loadNotificationTypes()};
    _theme = await store.loadTheme();
    _statsBasis = await store.loadStatsBasis();
    _iosOnboardingCompletedAt = await store.loadIosOnboardingCompletedAt();
    _androidPermissionSetupCompletedAt =
        await store.loadAndroidPermissionSetupCompletedAt();
    _autoRecognizePasswords = await store.loadAutoRecognizePasswords();
    _billArchiveRecoveryVersion = await store.loadBillArchiveRecoveryVersion();
  }

  Future<void> completeIosOnboarding({DateTime? at}) async {
    final completedAt = (at ?? DateTime.now()).toUtc();
    await store.saveIosOnboardingCompletedAt(completedAt);
    _iosOnboardingCompletedAt = completedAt;
  }

  Future<void> completeAndroidPermissionSetup({DateTime? at}) async {
    final completedAt = (at ?? DateTime.now()).toUtc();
    await store.saveAndroidPermissionSetupCompletedAt(completedAt);
    _androidPermissionSetupCompletedAt = completedAt;
  }

  Future<void> loadNotifications() async {
    _notifications = {...await store.loadNotificationTypes()};
  }

  Future<void> setTheme(ThemePreference theme) async {
    await store.saveTheme(theme);
    _theme = theme;
  }

  Future<void> setStatsBasis(StatsBasis basis) async {
    await store.saveStatsBasis(basis);
    _statsBasis = basis;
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

  Future<void> setAutoRecognizePasswords(bool enabled) async {
    await store.saveAutoRecognizePasswords(enabled);
    _autoRecognizePasswords = enabled;
  }

  Future<void> setBillArchiveRecoveryVersion(int version) async {
    await store.saveBillArchiveRecoveryVersion(version);
    _billArchiveRecoveryVersion = version;
  }
}
