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
    final builtinEntries = <({String source, String text})>[];
    final errors = <String>[];

    for (final asset in builtinAssets) {
      try {
        final text = await _bundle.loadString(asset);
        final entry = (source: asset, text: text);
        entries.add(entry);
        builtinEntries.add(entry);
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
          errors.add(
            '${_nameOf(entry.source)}：id ${extension.id} 与 $existing 重复',
          );
          continue;
        }
        byId[extension.id] = _nameOf(entry.source);
        parsed.add(extension);
      } on PageExtensionError catch (error) {
        errors.add('${_nameOf(entry.source)}：${error.message}');
      }
    }

    final active = _withoutConflicts(parsed, errors);
    final revision = _revisionFor(
      entries: entries,
      builtinEntries: builtinEntries,
      errors: errors,
    );
    return PageExtensionCatalog(
      extensions: active,
      errors: List.unmodifiable(errors),
      revision: revision,
    );
  }

  /// 导入一份用户选中的 JSON，成功后写入私有目录并重新加载。
  ///
  /// 已有规则处理同一页面时先返回 [PageExtensionImport.duplicates]，
  /// 由界面确认后再带 [confirmDuplicate] 调用一次。
  @override
  Future<PageExtensionImport> importText(
    String text, {
    bool confirmDuplicate = false,
  }) async {
    final PageExtension extension;
    try {
      if (text.length > PageExtension.maxBytes) {
        return PageExtensionImport(catalog: await load(), error: '文件超过 64KB');
      }
      extension = PageExtension.fromJsonString(text);
    } on PageExtensionError catch (error) {
      return PageExtensionImport(catalog: await load(), error: error.message);
    }

    final current = await load();
    final duplicates = [
      for (final existing in current.extensions)
        if (existing.match.targetsSamePage(extension.match))
          '${existing.name}（${existing.id}）',
    ];
    if (duplicates.isNotEmpty && !confirmDuplicate) {
      return PageExtensionImport(
        catalog: current,
        id: extension.id,
        duplicates: List.unmodifiable(duplicates),
      );
    }

    await directory.create(recursive: true);
    final file = File(
      '${directory.path}${Platform.pathSeparator}${extension.id}.json',
    );
    try {
      file.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(extension.toJson()),
      );
    } catch (error) {
      return PageExtensionImport(catalog: await load(), error: '写入失败：$error');
    }
    final catalog = await load();
    final expected = jsonEncode(extension.toJson());
    final active = catalog.extensions.any(
      (item) =>
          item.id == extension.id && jsonEncode(item.toJson()) == expected,
    );
    return PageExtensionImport(
      catalog: catalog,
      id: extension.id,
      warning: active ? null : _notActiveReason(catalog, extension.id),
    );
  }

  String _notActiveReason(PageExtensionCatalog catalog, String id) {
    final relevant = catalog.errors
        .where((error) => error.contains(id) || error.contains('匹配条件重复'))
        .toList();
    if (relevant.isEmpty) return '规则已保存，但当前没有启用';
    return '规则已保存，但当前没有启用：${relevant.join('；')}';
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
      errors.add('扩展匹配条件重复，已停用：${group.map((item) => item.id).join('、')}');
    }
    active.sort((a, b) {
      final byPriority = b.priority.compareTo(a.priority);
      return byPriority != 0 ? byPriority : a.id.compareTo(b.id);
    });
    return List.unmodifiable(active);
  }

  /// 只有内置内容变化才推进版本，让升级 App 后能重放旧原文；导入文件
  /// 不改变版本，避免导入适配文件时顺手改写历史流水。
  /// 用毫秒时间戳保证删掉文件后版本也不会回退。
  int _revisionFor({
    required List<({String source, String text})> entries,
    required List<({String source, String text})> builtinEntries,
    required List<String> errors,
  }) {
    final digest = _digest([
      for (final entry in builtinEntries) '${entry.source}\n${entry.text}',
    ]);
    final state = _readState();
    if (state?.fingerprint == digest) return state!.revision;

    // 旧版 fingerprint 也包含导入文件与错误。升级后第一次加载若命中旧指纹，
    // 沿用 revision 并改写成新指纹，避免升级本身触发一次历史重放。
    final legacyDigest = _digest([
      for (final entry in entries) '${entry.source}\n${entry.text}',
      ...errors,
    ]);
    if (state?.fingerprint == legacyDigest) {
      _writeState({'revision': state!.revision, 'fingerprint': digest});
      return state.revision;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final revision = state == null || state.revision < now
        ? now
        : state.revision + 1;
    _writeState({'revision': revision, 'fingerprint': digest});
    return revision;
  }

  static String _digest(List<String> parts) =>
      sha256.convert(utf8.encode(parts.join('\n---\n'))).toString();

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
      File('${directory.path}${Platform.pathSeparator}$_stateFile')
          .writeAsStringSync(jsonEncode(state));
    } catch (_) {
      // 状态写不进去只影响重放，下次再启动还会重新计算。
    }
  }
}
