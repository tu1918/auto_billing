import 'dart:convert';
import 'dart:io';

import '../../ports/account_prefs.dart';

/// 账户偏好在应用私有目录存成一个小 JSON：
/// `{"ignored":["acct:抖音余额"]}`。损坏时按空集合处理。
final class FileAccountPrefsStore implements AccountPrefsStore {
  FileAccountPrefsStore({required Directory directory})
    : _file = File(
        '${directory.path}${Platform.pathSeparator}account_prefs.json',
      );

  final File _file;

  @override
  Future<Set<String>> loadIgnored() async {
    if (!await _file.exists()) return const {};
    try {
      final raw = jsonDecode(await _file.readAsString());
      if (raw is! Map) return const {};
      final ignored = raw['ignored'];
      if (ignored is! List) return const {};
      return {
        for (final id in ignored)
          if (id is String && id.isNotEmpty) id,
      };
    } on Object {
      return const {};
    }
  }

  @override
  Future<void> saveIgnored(Set<String> accountIds) async {
    await _file.parent.create(recursive: true);
    final payload = jsonEncode({
      'ignored': accountIds.toList()..sort(),
    });
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(payload, flush: true);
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
  MemoryAccountPrefsStore([Iterable<String> ignored = const []])
    : _ignored = {...ignored};

  Set<String> _ignored;

  @override
  Future<Set<String>> loadIgnored() async => {..._ignored};

  @override
  Future<void> saveIgnored(Set<String> accountIds) async {
    _ignored = {...accountIds};
  }
}
