import 'dart:convert';
import 'dart:io';

import '../../domain/model/ledger_view.dart';
import '../../ports/ui_prefs.dart';

/// 界面偏好存成应用私有目录下的小 JSON：
/// `{"notifications":["newTxn","wechatTransfer"]}`。损坏时按默认全开处理。
final class FileUiPrefsStore implements UiPrefsStore {
  FileUiPrefsStore({required Directory directory})
    : _file = File('${directory.path}${Platform.pathSeparator}ui_prefs.json');

  final File _file;

  @override
  Future<Set<TxnNotifyType>> loadNotificationTypes() async {
    final raw = await _read();
    final saved = raw['notifications'];
    if (saved is! List) return {...TxnNotifyType.values};
    final names = TxnNotifyType.values.asNameMap();
    return {
      for (final name in saved)
        if (name is String && names[name] != null) names[name]!,
    };
  }

  @override
  Future<void> saveNotificationTypes(Set<TxnNotifyType> enabled) async {
    final raw = await _read();
    raw['notifications'] = [
      for (final type in TxnNotifyType.values)
        if (enabled.contains(type)) type.name,
    ];
    await _write(raw);
  }

  @override
  Future<ThemePreference> loadTheme() async {
    final raw = await _read();
    final name = raw['theme'];
    if (name is! String) return ThemePreference.system;
    return ThemePreference.values.asNameMap()[name] ?? ThemePreference.system;
  }

  @override
  Future<void> saveTheme(ThemePreference theme) async {
    final raw = await _read();
    raw['theme'] = theme.name;
    await _write(raw);
  }

  @override
  Future<StatsBasis> loadStatsBasis() async {
    final raw = await _read();
    final name = raw['statsBasis'];
    if (name is! String) return StatsBasis.economic;
    return StatsBasis.values.asNameMap()[name] ?? StatsBasis.economic;
  }

  @override
  Future<void> saveStatsBasis(StatsBasis basis) async {
    final raw = await _read();
    raw['statsBasis'] = basis.name;
    await _write(raw);
  }

  @override
  Future<DateTime?> loadIosOnboardingCompletedAt() async {
    final raw = await _read();
    final value = raw['iosOnboardingCompletedAt'];
    if (value is! String) return null;
    return DateTime.tryParse(value);
  }

  @override
  Future<void> saveIosOnboardingCompletedAt(DateTime at) async {
    final raw = await _read();
    raw['iosOnboardingCompletedAt'] = at.toIso8601String();
    await _write(raw);
  }

  @override
  Future<DateTime?> loadAndroidPermissionSetupCompletedAt() async {
    final raw = await _read();
    final value = raw['androidPermissionSetupCompletedAt'];
    if (value is! String) return null;
    return DateTime.tryParse(value);
  }

  @override
  Future<void> saveAndroidPermissionSetupCompletedAt(DateTime at) async {
    final raw = await _read();
    raw['androidPermissionSetupCompletedAt'] = at.toIso8601String();
    await _write(raw);
  }

  @override
  Future<bool> loadAutoRecognizePasswords() async =>
      _readBool('autoRecognizePasswords');

  @override
  Future<void> saveAutoRecognizePasswords(bool enabled) async {
    final raw = await _read();
    raw['autoRecognizePasswords'] = enabled;
    await _write(raw);
  }

  @override
  Future<int> loadBillArchiveRecoveryVersion() async {
    final raw = await _read();
    final value = raw['billArchiveRecoveryVersion'];
    return value is int ? value : 0;
  }

  @override
  Future<void> saveBillArchiveRecoveryVersion(int version) async {
    final raw = await _read();
    raw['billArchiveRecoveryVersion'] = version;
    await _write(raw);
  }

  Future<bool> _readBool(String key) async {
    final raw = await _read();
    final value = raw[key];
    return value is bool ? value : true;
  }

  Future<Map<String, Object?>> _read() async {
    if (!await _file.exists()) return {};
    try {
      final raw = jsonDecode(await _file.readAsString());
      if (raw is! Map) return {};
      return raw.cast<String, Object?>();
    } on Object {
      return {};
    }
  }

  Future<void> _write(Map<String, Object?> payload) async {
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode(payload), flush: true);
    try {
      await tmp.rename(_file.path);
    } on FileSystemException {
      if (await _file.exists()) await _file.delete();
      await tmp.rename(_file.path);
    }
  }
}

/// 测试与无持久化场景用的内存实现。
final class MemoryUiPrefsStore implements UiPrefsStore {
  MemoryUiPrefsStore([
    Set<TxnNotifyType>? enabled,
    this._theme = ThemePreference.system,
    this._iosOnboardingCompletedAt,
  ]) : _enabled = {...(enabled ?? TxnNotifyType.values)};

  Set<TxnNotifyType> _enabled;
  ThemePreference _theme;
  DateTime? _iosOnboardingCompletedAt;

  bool autoRecognizePasswords = true;
  int billArchiveRecoveryVersion = 0;
  DateTime? androidPermissionSetupCompletedAt;

  @override
  Future<Set<TxnNotifyType>> loadNotificationTypes() async => {..._enabled};

  @override
  Future<void> saveNotificationTypes(Set<TxnNotifyType> enabled) async {
    _enabled = {...enabled};
  }

  @override
  Future<ThemePreference> loadTheme() async => _theme;

  @override
  Future<void> saveTheme(ThemePreference theme) async => _theme = theme;

  StatsBasis statsBasis = StatsBasis.economic;

  @override
  Future<StatsBasis> loadStatsBasis() async => statsBasis;

  @override
  Future<void> saveStatsBasis(StatsBasis basis) async => statsBasis = basis;

  @override
  Future<DateTime?> loadIosOnboardingCompletedAt() async =>
      _iosOnboardingCompletedAt;

  @override
  Future<void> saveIosOnboardingCompletedAt(DateTime at) async =>
      _iosOnboardingCompletedAt = at;

  @override
  Future<DateTime?> loadAndroidPermissionSetupCompletedAt() async =>
      androidPermissionSetupCompletedAt;

  @override
  Future<void> saveAndroidPermissionSetupCompletedAt(DateTime at) async =>
      androidPermissionSetupCompletedAt = at;

  @override
  Future<bool> loadAutoRecognizePasswords() async => autoRecognizePasswords;

  @override
  Future<void> saveAutoRecognizePasswords(bool enabled) async =>
      autoRecognizePasswords = enabled;

  @override
  Future<int> loadBillArchiveRecoveryVersion() async =>
      billArchiveRecoveryVersion;

  @override
  Future<void> saveBillArchiveRecoveryVersion(int version) async =>
      billArchiveRecoveryVersion = version;
}
