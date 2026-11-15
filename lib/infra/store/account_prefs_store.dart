import 'dart:convert';
import 'dart:io';

import '../../ports/account_prefs.dart';

/// 账户偏好与应用默认账户在应用私有目录存成一个小 JSON：
/// `{"ignored":["acct:抖音余额"],"apps":{"wechat":"acct:零钱"}}`。
/// 损坏时按空集合处理。
final class FileAccountPrefsStore implements AccountPrefsStore {
  FileAccountPrefsStore({required Directory directory})
      : _file = File(
          '${directory.path}${Platform.pathSeparator}account_prefs.json',
        );

  final File _file;

  @override
  Future<Set<String>> loadIgnored() async {
    final raw = await _read();
    final ignored = raw['ignored'];
    if (ignored is! List) return const {};
    return {
      for (final id in ignored)
        if (id is String && id.isNotEmpty) id,
    };
  }

  @override
  Future<void> saveIgnored(Set<String> accountIds) async {
    final raw = await _read();
    raw['ignored'] = accountIds.toList()..sort();
    await _write(raw);
  }

  @override
  Future<Map<String, String>> loadAppDefaults() async {
    final raw = await _read();
    final apps = raw['apps'];
    if (apps is! Map) return const {};
    return {
      for (final entry in apps.entries)
        if (entry.key is String &&
            entry.key.toString().isNotEmpty &&
            entry.value is String &&
            (entry.value as String).isNotEmpty)
          entry.key.toString(): entry.value as String,
    };
  }

  @override
  Future<void> saveAppDefaults(Map<String, String> defaults) async {
    final raw = await _read();
    raw['apps'] = {
      for (final entry in defaults.entries)
        if (entry.value.isNotEmpty) entry.key: entry.value,
    };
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
    final text = jsonEncode(payload);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    try {
      await tmp.rename(_file.path);
    } on FileSystemException {
      if (await _file.exists()) await _file.delete();
      await tmp.rename(_file.path);
    }
  }
}

/// 测试与无持久化场景用的内存实现。
final class MemoryAccountPrefsStore implements AccountPrefsStore {
  MemoryAccountPrefsStore([
    Iterable<String> ignored = const [],
    Map<String, String> appDefaults = const {},
  ])  : _ignored = {...ignored},
        _appDefaults = {...appDefaults};

  Set<String> _ignored;
  Map<String, String> _appDefaults;

  @override
  Future<Set<String>> loadIgnored() async => {..._ignored};

  @override
  Future<void> saveIgnored(Set<String> accountIds) async {
    _ignored = {...accountIds};
  }

  @override
  Future<Map<String, String>> loadAppDefaults() async => {..._appDefaults};

  @override
  Future<void> saveAppDefaults(Map<String, String> defaults) async {
    _appDefaults = {...defaults};
  }
}
