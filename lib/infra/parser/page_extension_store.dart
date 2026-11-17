import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../../domain/parser/page_extension.dart';
import '../../domain/parser/page_recognition.dart';
import '../../domain/parser/page_rules.dart';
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
  'assets/pages/wechat_appbrand_bill_detail.json',
  'assets/pages/wechat_wallet_bill_detail.json',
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
  static const _settingsFile = 'settings.json';

  @override
  Future<PageExtensionCatalog> load() async {
    await directory.create(recursive: true);

    final builtinSources = <_RawSource>[];
    for (var i = 0; i < builtinAssets.length; i++) {
      final asset = builtinAssets[i];
      final fallback = '内置页面适配 ${i + 1}';
      try {
        final text = await _bundle.loadString(asset);
        builtinSources.add(
          _RawSource(
            source: asset,
            origin: PageExtensionOrigin.builtin,
            label: fallback,
            text: text,
          ),
        );
      } catch (_) {
        builtinSources.add(
          _RawSource(
            source: asset,
            origin: PageExtensionOrigin.builtin,
            label: fallback,
            readError: '读取失败',
          ),
        );
      }
    }

    final importedFiles = _importedFiles();
    final importedSources = <_RawSource>[];
    for (var i = 0; i < importedFiles.length; i++) {
      final file = importedFiles[i];
      final fallback = '导入的适配文件 ${i + 1}';
      try {
        final text = file.readAsStringSync();
        if (text.length > PageExtension.maxBytes) {
          importedSources.add(
            _RawSource(
              source: file.path,
              origin: PageExtensionOrigin.imported,
              label: fallback,
              readError: '文件超过 64KB',
            ),
          );
        } else {
          importedSources.add(
            _RawSource(
              source: file.path,
              origin: PageExtensionOrigin.imported,
              label: fallback,
              text: text,
            ),
          );
        }
      } catch (_) {
        importedSources.add(
          _RawSource(
            source: file.path,
            origin: PageExtensionOrigin.imported,
            label: fallback,
            readError: '读取失败',
          ),
        );
      }
    }

    final entries = <_MutableEntry>[
      for (final source in builtinSources) _parseSource(source),
      for (final source in importedSources) _parseSource(source),
    ];

    _markDuplicateIds(entries);

    final settings = _readSettings();
    for (final entry in entries) {
      final extension = entry.extension;
      if (extension == null || entry.error != null) continue;
      entry.packageName = extension.match.packageName;
      entry.method = pageMethodOf(extension);
      final disabled = entry.method == PageMethod.ocr
          ? settings.disabledOcr
          : settings.disabledTree;
      entry.enabled = !disabled.contains(pageKeyOf(extension));
      if (!entry.enabled) entry.note = '已停用';
    }

    final errors = <String>[
      for (final entry in entries)
        if (entry.error != null) '${entry.label}：${entry.error}',
    ];
    _resolveConflicts(entries, errors);

    final active = [
      for (final entry in entries)
        if (entry.active) entry.extension!,
    ]..sort(_byPriority);

    final revision = _revisionFor(
      entries: [
        for (final source in [...builtinSources, ...importedSources])
          if (source.text != null) (source: source.source, text: source.text!),
      ],
      builtinEntries: [
        for (final source in builtinSources)
          if (source.text != null) (source: source.source, text: source.text!),
      ],
      errors: errors,
    );

    return PageExtensionCatalog(
      extensions: List.unmodifiable(active),
      entries: List.unmodifiable([for (final entry in entries) entry.freeze()]),
      errors: List.unmodifiable(errors),
      revision: revision,
      disabledTree: Set.unmodifiable(settings.disabledTree),
      disabledOcr: Set.unmodifiable(settings.disabledOcr),
    );
  }

  /// 导入一份用户选中的 JSON，成功后写入私有目录。
  ///
  /// id 已被内置规则占用时直接拒绝，不写盘，避免留下每次加载都报错的
  /// 孤儿文件；同 id 的导入文件视为更新，覆盖原文件。
  @override
  Future<PageExtensionImport> importText(
    String text, {
    bool confirmDuplicate = false,
  }) async {
    final parsed = _parseText(text);
    final extension = parsed.extension;
    if (extension == null) {
      return PageExtensionImport(catalog: await load(), error: parsed.error);
    }

    final current = await load();
    final target = _fileForId(extension.id);
    final idConflict = _idConflict(
      current,
      extension.id,
      ignoreSource: target.path,
    );
    if (idConflict != null) {
      return PageExtensionImport(
        catalog: current,
        id: extension.id,
        error: idConflict,
      );
    }

    final sameId = current.entries.where(
      (entry) =>
          entry.origin == PageExtensionOrigin.imported &&
          entry.extension?.id == extension.id,
    );
    if (sameId.any((entry) => !_sameFile(entry.source, target.path))) {
      return PageExtensionImport(
        catalog: current,
        id: extension.id,
        error: '已有一份同 id 的导入文件，请先在管理里删除',
      );
    }

    final duplicates = [
      for (final entry in current.entries)
        if (entry.extension != null &&
            entry.extension!.id != extension.id &&
            entry.extension!.match.targetsSamePage(extension.match))
          entry.label,
    ];
    if (duplicates.isNotEmpty && !confirmDuplicate) {
      return PageExtensionImport(
        catalog: current,
        id: extension.id,
        duplicates: List.unmodifiable(duplicates),
      );
    }

    try {
      target.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(extension.toJson()),
      );
    } catch (_) {
      return PageExtensionImport(catalog: await load(), error: '写入失败');
    }
    return _savedResult(target);
  }

  @override
  Future<PageExtensionImport> updateImported(String source, String text) async {
    final file = _importedFile(source);
    if (file == null || !file.existsSync()) {
      return PageExtensionImport(catalog: await load(), error: '这份导入文件已经不存在');
    }

    final parsed = _parseText(text);
    final extension = parsed.extension;
    if (extension == null) {
      return PageExtensionImport(catalog: await load(), error: parsed.error);
    }

    final current = await load();
    final idConflict = _idConflict(
      current,
      extension.id,
      ignoreSource: file.path,
    );
    if (idConflict != null) {
      return PageExtensionImport(
        catalog: current,
        id: extension.id,
        error: idConflict,
      );
    }

    final target = _fileForId(extension.id);
    if (target.existsSync() && !_sameFile(target.path, file.path)) {
      return PageExtensionImport(
        catalog: current,
        id: extension.id,
        error: 'id 对应的文件已存在，请先在管理里处理',
      );
    }

    try {
      target.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(extension.toJson()),
      );
      if (!_sameFile(file.path, target.path)) file.deleteSync();
    } catch (_) {
      return PageExtensionImport(catalog: await load(), error: '写入失败');
    }
    return _savedResult(target);
  }

  @override
  Future<PageExtensionCatalog> deleteImported(String source) async {
    final file = _importedFile(source);
    if (file != null && file.existsSync()) file.deleteSync();
    return load();
  }

  @override
  Future<PageExtensionCatalog> setPagesEnabled({
    required PageMethod method,
    required Iterable<String> keys,
    required bool enabled,
  }) async {
    final settings = _readSettings();
    final tree = {...settings.disabledTree};
    final ocr = {...settings.disabledOcr};
    final target = method == PageMethod.ocr ? ocr : tree;
    if (enabled) {
      target.removeAll(keys);
    } else {
      target.addAll(keys);
    }
    if (!_writeSettings(tree, ocr)) {
      throw StateError('保存启停状态失败');
    }
    return load();
  }

  Future<PageExtensionImport> _savedResult(File file) async {
    var catalog = await load();
    var saved = _entryOf(catalog, file);
    final extension = saved?.extension;
    if (extension != null) {
      final method = pageMethodOf(extension);
      final key = pageKeyOf(extension);
      final settings = _readSettings();
      final disabled = method == PageMethod.ocr
          ? settings.disabledOcr
          : settings.disabledTree;
      if (disabled.contains(key)) {
        catalog = await setPagesEnabled(
          method: method,
          keys: [key],
          enabled: true,
        );
        saved = _entryOf(catalog, file);
      }
    }
    final warnings = <String>[];
    if (saved != null && !saved.active) {
      warnings.add(
        '已保存，但重启后不会生效：${saved.error ?? saved.note ?? '存在冲突'}',
      );
    }
    final savedExtension = saved?.extension;
    if (savedExtension != null &&
        savedExtension.appName == null &&
        pageSourceOf(savedExtension.match.packageName) == null) {
      warnings.add('未声明 appName，将按包名显示');
    }
    return PageExtensionImport(
      catalog: catalog,
      id: saved?.id,
      warning: warnings.isEmpty ? null : warnings.join('；'),
      requiresRestart: saved != null,
    );
  }

  PageExtensionEntry? _entryOf(PageExtensionCatalog catalog, File file) {
    for (final entry in catalog.entries) {
      if (_sameFile(entry.source, file.path)) return entry;
    }
    return null;
  }

  String? _idConflict(
    PageExtensionCatalog catalog,
    String id, {
    String? ignoreSource,
  }) {
    for (final entry in catalog.entries) {
      final extension = entry.extension;
      if (extension == null || extension.id != id) continue;
      if (ignoreSource != null && _sameFile(entry.source, ignoreSource)) {
        continue;
      }
      if (entry.origin == PageExtensionOrigin.builtin) {
        return 'id 已被内置规则使用，请修改 JSON 里的 id';
      }
      return 'id 已被另一份导入文件使用';
    }
    return null;
  }

  _MutableEntry _parseSource(_RawSource source) {
    final entry = _MutableEntry(
      source: source.source,
      origin: source.origin,
      label: source.label,
      text: source.text ?? '',
    );
    final text = source.text;
    if (text == null) {
      entry.error = source.readError ?? '读取失败';
      entry.enabled = false;
      return entry;
    }
    try {
      final extension = PageExtension.fromJsonString(text);
      entry.extension = extension;
      entry.label = extension.name;
    } on PageExtensionError catch (error) {
      entry.error = error.message;
      entry.enabled = false;
    }
    return entry;
  }

  ({PageExtension? extension, String? error}) _parseText(String text) {
    if (text.length > PageExtension.maxBytes) {
      return (extension: null, error: '文件超过 64KB');
    }
    try {
      return (extension: PageExtension.fromJsonString(text), error: null);
    } on PageExtensionError catch (error) {
      return (extension: null, error: error.message);
    }
  }

  /// 同一 id 只能有一份规则。内置规则优先；导入文件与内置 id 冲突时
  /// 只标记导入文件，不挤掉内置规则。
  void _markDuplicateIds(List<_MutableEntry> entries) {
    final groups = <String, List<_MutableEntry>>{};
    for (final entry in entries) {
      final extension = entry.extension;
      if (extension == null) continue;
      groups.putIfAbsent(extension.id, () => []).add(entry);
    }
    for (final group in groups.values) {
      if (group.length < 2) continue;
      final builtins = group
          .where((entry) => entry.origin == PageExtensionOrigin.builtin)
          .toList();
      if (builtins.isNotEmpty) {
        for (final entry in group) {
          if (entry.origin == PageExtensionOrigin.imported) {
            entry.error = '与内置规则使用同一个 id，未启用';
            entry.enabled = false;
          }
        }
        for (var i = 1; i < builtins.length; i++) {
          builtins[i].error = '与其它内置规则使用同一个 id，未启用';
          builtins[i].enabled = false;
        }
      } else {
        for (final entry in group) {
          entry.error = '与另一份导入文件使用同一个 id，未启用';
          entry.enabled = false;
        }
      }
    }
  }

  void _resolveConflicts(List<_MutableEntry> entries, List<String> errors) {
    final groups = <String, List<_MutableEntry>>{};
    for (final entry in entries) {
      final extension = entry.extension;
      if (extension == null || entry.error != null || !entry.enabled) continue;
      groups.putIfAbsent(_matchKey(extension), () => []).add(entry);
    }
    for (final group in groups.values) {
      if (group.length == 1) {
        group.single.active = true;
        continue;
      }
      group.sort((a, b) {
        final byPriority = b.extension!.priority.compareTo(
          a.extension!.priority,
        );
        return byPriority != 0
            ? byPriority
            : a.extension!.id.compareTo(b.extension!.id);
      });
      if (group[0].extension!.priority > group[1].extension!.priority) {
        group[0].active = true;
        for (final entry in group.skip(1)) {
          entry.note = '被更高优先级的「${group[0].label}」覆盖，未启用';
        }
        continue;
      }
      final names = group.map((entry) => entry.label).join('、');
      errors.add('匹配条件重复，已停用：$names');
      for (final entry in group) {
        entry.error = '匹配条件重复且优先级相同，未启用';
      }
    }
  }

  static String _matchKey(PageExtension extension) {
    final match = extension.match;
    return [
      match.packageName,
      ...match.activityContains,
      ...match.anyLineContains,
      ...match.noLineContains,
    ].join('|');
  }

  static int _byPriority(PageExtension a, PageExtension b) {
    final byPriority = b.priority.compareTo(a.priority);
    return byPriority != 0 ? byPriority : a.id.compareTo(b.id);
  }

  List<File> _importedFiles() {
    if (!directory.existsSync()) return const [];
    final files = <File>[];
    for (final entity in directory.listSync()) {
      if (entity is! File) continue;
      final name = _nameOf(entity.path);
      if (!name.endsWith('.json')) continue;
      if (name == _stateFile || name == _settingsFile) continue;
      files.add(entity);
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  File? _importedFile(String source) {
    final file = File(source).absolute;
    final root = directory.absolute.path;
    final prefix = root.endsWith(Platform.pathSeparator)
        ? root
        : '$root${Platform.pathSeparator}';
    if (!file.path.startsWith(prefix)) return null;
    final name = _nameOf(file.path);
    if (!name.endsWith('.json')) return null;
    if (name == _stateFile || name == _settingsFile) return null;
    return file;
  }

  File _fileForId(String id) =>
      File('${directory.path}${Platform.pathSeparator}$id.json');

  static bool _sameFile(String a, String b) =>
      File(a).absolute.path == File(b).absolute.path;

  static String _nameOf(String source) {
    final index = source.lastIndexOf(Platform.pathSeparator);
    return index < 0 ? source : source.substring(index + 1);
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

  ({Set<String> disabledTree, Set<String> disabledOcr}) _readSettings() {
    final file = File(
      '${directory.path}${Platform.pathSeparator}$_settingsFile',
    );
    const empty = (disabledTree: <String>{}, disabledOcr: <String>{});
    if (!file.existsSync()) return empty;
    try {
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map) return empty;
      final tree = _stringSet(json['disabledTree']);
      final ocr = _stringSet(json['disabledOcr']);
      if (json.containsKey('disabledTree') || json.containsKey('disabledOcr')) {
        return (disabledTree: tree, disabledOcr: ocr);
      }
      // 旧版只有 disabledBuiltins：同时停用两种方式，并把转账页展开成组键。
      final legacy = _stringSet(json['disabledBuiltins']);
      if (legacy.contains('wechat.transfer_in') ||
          legacy.contains('wechat.transfer_out')) {
        legacy.add(wechatTransferGroupKey);
      }
      return (disabledTree: legacy, disabledOcr: {...legacy});
    } catch (_) {
      return empty;
    }
  }

  static Set<String> _stringSet(Object? raw) {
    if (raw is! List) return <String>{};
    return {
      for (final item in raw)
        if (item is String) item,
    };
  }

  bool _writeSettings(Set<String> disabledTree, Set<String> disabledOcr) {
    try {
      File('${directory.path}${Platform.pathSeparator}$_settingsFile')
          .writeAsStringSync(
            jsonEncode({
              'disabledTree': disabledTree.toList()..sort(),
              'disabledOcr': disabledOcr.toList()..sort(),
            }),
          );
      return true;
    } catch (_) {
      // 写不进去只影响启停，由调用方报给界面。
      return false;
    }
  }
}

final class _RawSource {
  const _RawSource({
    required this.source,
    required this.origin,
    required this.label,
    this.text,
    this.readError,
  });

  final String source;
  final PageExtensionOrigin origin;
  final String label;
  final String? text;
  final String? readError;
}

final class _MutableEntry {
  _MutableEntry({
    required this.source,
    required this.origin,
    required this.label,
    required this.text,
  });

  final String source;
  final PageExtensionOrigin origin;
  String label;
  final String text;
  bool enabled = true;
  bool active = false;
  String packageName = '';
  PageMethod? method;
  PageExtension? extension;
  String? error;
  String? note;

  PageExtensionEntry freeze() => PageExtensionEntry(
    source: source,
    origin: origin,
    label: label,
    text: text,
    enabled: enabled,
    active: active,
    extension: extension,
    error: error,
    note: note,
    packageName: packageName,
    method: method,
  );
}
