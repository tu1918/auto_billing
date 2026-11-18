import 'dart:io';

import 'package:flutter/services.dart';

import '../../ports/theme_extensions.dart';

/// 把导入主题自带的字体注册进 Flutter。字体在进程内不会卸载，
/// 因此按主题 id 缓存；family 加命名空间，避免不同主题互相覆盖。
final class ThemeFontLoader {
  final Set<String> _loaded = {};

  Future<String?> load(ThemeEntry? entry) async {
    final path = entry?.fontPath;
    final id = entry?.id;
    if (path == null || id == null) return null;
    final family = 'flowledger-theme-$id';
    if (_loaded.contains(family)) return family;
    try {
      final bytes = await File(path).readAsBytes();
      final data = ByteData.sublistView(Uint8List.fromList(bytes));
      final loader = FontLoader(family)..addFont(Future.value(data));
      await loader.load();
      _loaded.add(family);
      return family;
    } catch (_) {
      // 坏字体不阻断启动，主题回退到声明的系统字体。
      return null;
    }
  }
}
