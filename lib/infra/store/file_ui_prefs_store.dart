import 'dart:convert';
import 'dart:io';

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
  MemoryUiPrefsStore([Set<TxnNotifyType>? enabled])
    : _enabled = {...(enabled ?? TxnNotifyType.values)};

  Set<TxnNotifyType> _enabled;

  @override
  Future<Set<TxnNotifyType>> loadNotificationTypes() async => {..._enabled};

  @override
  Future<void> saveNotificationTypes(Set<TxnNotifyType> enabled) async {
    _enabled = {...enabled};
  }
}
