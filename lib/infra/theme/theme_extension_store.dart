import 'dart:io';

import 'package:flutter/services.dart';

import '../../domain/theme/theme_tokens.dart';
import '../../ports/theme_extensions.dart';

/// 主包自带的内置主题。资源路径同时是打包清单，新增内置主题时
/// 在这里和 `pubspec.yaml` 的 assets 里各加一行。
const builtinThemeAssets = [
  'assets/themes/paper.json',
  'assets/themes/night.json',
  'assets/themes/ios.json',
];

/// 主题包仓库：内置只看主包资源，导入的文件落在应用私有目录。
final class ThemeExtensionStore implements ThemeExtensionRepository {
  ThemeExtensionStore({
    required this.directory,
    AssetBundle? bundle,
    this.builtinAssets = builtinThemeAssets,
  }) : _bundle = bundle ?? rootBundle;

  final Directory directory;
  final AssetBundle _bundle;
  final List<String> builtinAssets;

  @override
  Future<ThemeCatalog> load() async {
    await directory.create(recursive: true);

    final entries = <ThemeEntry>[];
    for (var i = 0; i < builtinAssets.length; i++) {
      final asset = builtinAssets[i];
      final fallback = '内置主题 ${i + 1}';
      try {
        final text = await _bundle.loadString(asset);
        entries.add(
          _entryFromText(
            source: asset,
            text: text,
            builtin: true,
            fallbackLabel: fallback,
          ),
        );
      } catch (_) {
        entries.add(
          ThemeEntry(
            source: asset,
            label: fallback,
            text: '',
            builtin: true,
            error: '读取失败',
          ),
        );
      }
    }

    final imported = _importedFiles();
    for (var i = 0; i < imported.length; i++) {
      final file = imported[i];
      final fallback = '导入的主题 ${i + 1}';
      try {
        entries.add(
          _entryFromText(
            source: file.path,
            text: file.readAsStringSync(),
            builtin: false,
            fallbackLabel: fallback,
          ),
        );
      } catch (_) {
        entries.add(
          ThemeEntry(
            source: file.path,
            label: fallback,
            text: '',
            error: '读取失败',
          ),
        );
      }
    }

    final errors = <String>[];
    final seenIds = <String>{};
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final error = entry.error;
      if (error != null) {
        errors.add('${entry.label}：$error');
        continue;
      }
      final id = entry.id;
      if (id == null) continue;
      if (!seenIds.add(id)) {
        entries[i] = ThemeEntry(
          source: entry.source,
          label: entry.label,
          text: entry.text,
          builtin: entry.builtin,
          error: 'id $id 重复',
        );
        errors.add('${entry.label}：id $id 重复');
      }
    }

    return ThemeCatalog(
      entries: List.unmodifiable(entries),
      errors: List.unmodifiable(errors),
    );
  }

  @override
  Future<ThemeImport> importText(String text) async {
    final ThemeTokens tokens;
    try {
      tokens = parseThemeTokens(text);
    } on ThemeTokensError catch (error) {
      return ThemeImport(catalog: await load(), error: error.message);
    }

    final current = await load();
    final target = _fileForId(tokens.id);
    for (final entry in current.entries) {
      if (entry.id != tokens.id) continue;
      if (entry.builtin) {
        return ThemeImport(
          catalog: current,
          id: tokens.id,
          error: 'id 已被内置主题使用，请修改 JSON 里的 id',
        );
      }
      if (!_sameFile(entry.source, target.path)) {
        return ThemeImport(
          catalog: current,
          id: tokens.id,
          error: 'id 已被另一份导入文件使用',
        );
      }
    }

    try {
      await directory.create(recursive: true);
      final temporary = File('${target.path}.tmp');
      temporary.writeAsStringSync(text);
      temporary.renameSync(target.path);
    } catch (_) {
      return ThemeImport(catalog: await load(), id: tokens.id, error: '写入失败');
    }
    return ThemeImport(catalog: await load(), id: tokens.id);
  }

  @override
  Future<ThemeCatalog> deleteImported(String id) async {
    final current = await load();
    for (final entry in current.entries) {
      if (entry.id != id || entry.builtin) continue;
      final file = File(entry.source);
      if (file.existsSync()) file.deleteSync();
      break;
    }
    return load();
  }

  @override
  Future<String?> exportFile(String id, String directoryPath) async {
    final current = await load();
    ThemeEntry? target;
    for (final entry in current.entries) {
      if (entry.id == id) {
        target = entry;
        break;
      }
    }
    if (target == null) return null;
    try {
      final output = Directory(directoryPath);
      await output.create(recursive: true);
      final file = File(
        '${output.path}${Platform.pathSeparator}theme-$id.json',
      );
      file.writeAsStringSync(target.text);
      return file.absolute.path;
    } catch (_) {
      return null;
    }
  }

  ThemeEntry _entryFromText({
    required String source,
    required String text,
    required bool builtin,
    required String fallbackLabel,
  }) {
    try {
      final tokens = parseThemeTokens(text);
      return ThemeEntry(
        source: source,
        label: tokens.name,
        text: text,
        tokens: tokens,
        builtin: builtin,
      );
    } on ThemeTokensError catch (error) {
      return ThemeEntry(
        source: source,
        label: fallbackLabel,
        text: text,
        builtin: builtin,
        error: error.message,
      );
    }
  }

  List<File> _importedFiles() {
    if (!directory.existsSync()) return const [];
    final files = directory
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.json'))
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  File _fileForId(String id) =>
      File('${directory.path}${Platform.pathSeparator}$id.json');

  bool _sameFile(String left, String right) =>
      File(left).absolute.path == File(right).absolute.path;
}
