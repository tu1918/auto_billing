import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../../domain/parser/page_extension.dart';
import '../../ports/page_extensions.dart';

/// 主包自带的内置适配文件。资源路径同时是打包清单，新增内置页面时
/// 在这里和 `pubspec.yaml` 的 assets 里各加一行。
const builtinPageExtensionAssets = [
  'assets/pages/alipay_transfer.json',
  'assets/pages/alipay_withdraw.json',
  'assets/pages/alipay_cashier.json',
  'assets/pages/alipay_bill_detail.json',
  'assets/pages/douyin_bill_detail.json',
  'assets/pages/wechat_transfer_in.json',
  'assets/pages/wechat_transfer_out.json',
  'assets/pages/wechat_luckymoney_in.json',
];

/// 页面适配文件仓库：内置只看主包资源，导入的文件落在应用私有目录。
/// 校验在加载期完成，解析器只接触通过校验的扩展。
final class PageExtensionStore implements PageExtensionRepository {
  PageExtensionStore({
    required this.directory,
    AssetBundle? bundle,
    this.builtinAssets = builtinPageExtensionAssets,
  }) : _bundle = bundle ?? rootBundle;

  final Directory directory;
  final AssetBundle _bundle;
  final List<String> builtinAssets;

  static const _stateFile = 'state.json';

  @override
  Future<PageExtensionCatalog> load() async {
    await directory.create(recursive: true);
    final entries = <({String source, String text})>[];
    final errors = <String>[];

    for (final asset in builtinAssets) {
      try {
        entries.add((source: asset, text: await _bundle.loadString(asset)));
      } catch (error) {
        errors.add('$asset：读取失败（$error）');
      }
    }
    for (final file in _importedFiles()) {
      final name = file.uri.pathSegments.last;
      try {
        final text = file.readAsStringSync();
        if (text.length > PageExtension.maxBytes) {
          errors.add('$name：文件超过 64KB');
          continue;
        }
        entries.add((source: file.path, text: text));
      } catch (error) {
        errors.add('$name：读取失败（$error）');
      }
    }

    final parsed = <PageExtension>[];
    final byId = <String, String>{};
    for (final entry in entries) {
      try {
        final extension = PageExtension.fromJsonString(entry.text);
        final existing = byId[extension.id];
        if (existing != null) {
          errors.add('${_nameOf(entry.source)}：id ${extension.id} 与 $existing 重复');
          continue;
        }
        byId[extension.id] = _nameOf(entry.source);
        parsed.add(extension);
      } on PageExtensionError catch (error) {
        errors.add('${_nameOf(entry.source)}：${error.message}');
      }
    }

    final active = _withoutConflicts(parsed, errors);
    final revision = _revisionFor(entries, errors);
    return PageExtensionCatalog(
      extensions: active,
      errors: List.unmodifiable(errors),
      revision: revision,
    );
  }

  /// 导入一份用户选中的 JSON，成功后写入私有目录并重新加载。
  @override
  Future<PageExtensionImport> importText(String text) async {
    final PageExtension extension;
    try {
      if (text.length > PageExtension.maxBytes) {
        return PageExtensionImport(
          catalog: await load(),
          error: '文件超过 64KB',
        );
      }
      extension = PageExtension.fromJsonString(text);
    } on PageExtensionError catch (error) {
      return PageExtensionImport(
        catalog: await load(),
        error: error.message,
      );
    }

    await directory.create(recursive: true);
    final file = File('${directory.path}${Platform.pathSeparator}${extension.id}.json');
    try {
      file.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(extension.toJson()),
      );
    } catch (error) {
      return PageExtensionImport(
        catalog: await load(),
        error: '写入失败：$error',
      );
    }
    final catalog = await load();
    return PageExtensionImport(catalog: catalog, id: extension.id);
  }

  List<File> _importedFiles() {
    if (!directory.existsSync()) return const [];
    final files = <File>[];
    for (final entity in directory.listSync()) {
      if (entity is! File) continue;
      if (!entity.path.endsWith('.json')) continue;
      if (entity.path.endsWith(_stateFile)) continue;
      files.add(entity);
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  static String _nameOf(String source) {
    final index = source.lastIndexOf(Platform.pathSeparator);
    return index < 0 ? source : source.substring(index + 1);
  }

  /// 两份扩展匹配同一页时无法判断该用哪份，整组停用并报出来。
  List<PageExtension> _withoutConflicts(
    List<PageExtension> parsed,
    List<String> errors,
  ) {
    final groups = <String, List<PageExtension>>{};
    for (final extension in parsed) {
      final match = extension.match;
      final key = [
        match.packageName,
        ...match.activityContains,
        ...match.anyLineContains,
        ...match.noLineContains,
      ].join('|');
      groups.putIfAbsent(key, () => []).add(extension);
    }
    final active = <PageExtension>[];
    for (final group in groups.values) {
      if (group.length == 1) {
        active.add(group.single);
        continue;
      }
      group.sort((a, b) {
        final byPriority = b.priority.compareTo(a.priority);
        return byPriority != 0 ? byPriority : a.id.compareTo(b.id);
      });
      // 同一页有明确更高优先级时按它解析，方便用导入文件覆盖内置规则；
      // 优先级相同才说明无法判断，整组停用。
      if (group[0].priority > group[1].priority) {
        active.add(group[0]);
        continue;
      }
      errors.add(
        '扩展匹配条件重复，已停用：${group.map((item) => item.id).join('、')}',
      );
    }
    active.sort((a, b) {
      final byPriority = b.priority.compareTo(a.priority);
      return byPriority != 0 ? byPriority : a.id.compareTo(b.id);
    });
    return List.unmodifiable(active);
  }

  /// 内容变化才推进版本；用毫秒时间戳保证删掉文件后版本也不会回退。
  int _revisionFor(List<({String source, String text})> entries, List<String> errors) {
    final digest = sha256
        .convert(
          utf8.encode(
            [
              for (final entry in entries) '${entry.source}\n${entry.text}',
              ...errors,
            ].join('\n---\n'),
          ),
        )
        .toString();
    final state = _readState();
    if (state?.fingerprint == digest) return state!.revision;

    final now = DateTime.now().millisecondsSinceEpoch;
    final revision = state == null || state.revision < now
        ? now
        : state.revision + 1;
    _writeState({'revision': revision, 'fingerprint': digest});
    return revision;
  }

  ({int revision, String fingerprint})? _readState() {
    final file = File('${directory.path}${Platform.pathSeparator}$_stateFile');
    if (!file.existsSync()) return null;
    try {
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map) return null;
      final revision = json['revision'];
      final fingerprint = json['fingerprint'];
      if (revision is! int || fingerprint is! String) return null;
      return (revision: revision, fingerprint: fingerprint);
    } catch (_) {
      return null;
    }
  }

  void _writeState(Map<String, Object?> state) {
    try {
      File(
        '${directory.path}${Platform.pathSeparator}$_stateFile',
      ).writeAsStringSync(jsonEncode(state));
    } catch (_) {
      // 状态写不进去只影响重放，下次再启动还会重新计算。
    }
  }
}
