import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';

import '../../domain/theme/image_resource.dart';
import '../../domain/theme/theme_tokens.dart';
import '../../ports/theme_extensions.dart';

/// 主包自带的内置主题。资源路径同时是打包清单，新增内置主题时
/// 在这里和 `pubspec.yaml` 的 assets 里各加一行。
const _componentImageKinds = {
  ThemeComponentKind.appBar,
  ThemeComponentKind.assetsCard,
  ThemeComponentKind.card,
  ThemeComponentKind.reportCard,
  ThemeComponentKind.accountRow,
  ThemeComponentKind.txnRow,
  ThemeComponentKind.button,
  ThemeComponentKind.listTile,
  ThemeComponentKind.navigation,
};

const builtinThemeAssets = [
  'assets/themes/paper.json',
  'assets/themes/night.json',
  'assets/themes/ios.json',
  'assets/themes/deep-whale.json',
];

/// 主题包自带字体的上限；原生选择器总上限是 12MB。
const maxThemeFontBytes = 8 * 1024 * 1024;
const maxThemePackBytes = 12 * 1024 * 1024;
const maxBackgroundBytes = 4 * 1024 * 1024;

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
  Future<ThemeImport> importText(String text) => importTheme(text);

  @override
  Future<ThemeImport> importTheme(
    String text, {
    Uint8List? backgroundImage,
    Map<ThemeComponentKind, Uint8List> componentImages = const {},
    Map<ThemePageKind, Uint8List> pageBackgroundImages = const {},
  }) async {
    final ThemeTokens tokens;
    try {
      tokens = parseThemeTokens(text);
    } on ThemeTokensError catch (error) {
      return ThemeImport(catalog: await load(), error: error.message);
    }

    if (tokens.typography?.fontFile != null) {
      return ThemeImport(
        catalog: await load(),
        id: tokens.id,
        error: '带字体的主题请导入 zip 主题包',
      );
    }

    final imageName = tokens.background?.image;
    if (imageName != null && backgroundImage == null) {
      return ThemeImport(
        catalog: await load(),
        id: tokens.id,
        error: '带背景图的主题请导入 zip 主题包',
      );
    }
    if (backgroundImage != null) {
      if (imageName == null) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '主题没有声明背景图',
        );
      }
      if (backgroundImage.length > maxBackgroundBytes) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '背景图超过 4MB',
        );
      }
      final resource = backgroundResourceName(backgroundImage);
      if (resource == null || resource != _canonicalImageName(imageName)) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '背景图格式与声明不一致',
        );
      }
    }

    for (final entry in tokens.componentImages.entries) {
      final bytes = componentImages[entry.key];
      if (bytes == null) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '带组件背景图的主题请导入 zip 主题包',
        );
      }
      if (bytes.length > maxBackgroundBytes) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '组件背景图超过 4MB',
        );
      }
      final extension = backgroundResourceName(bytes)?.split('.').last;
      if (extension != _canonicalImageName(entry.value).split('.').last) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '组件背景图格式与声明不一致',
        );
      }
    }
    for (final kind in componentImages.keys) {
      if (!tokens.componentImages.containsKey(kind)) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '主题没有声明组件背景图 ${kind.name}',
        );
      }
    }

    for (final page in pageBackgroundImages.keys) {
      if (tokens.pages[page]?.background?.image == null) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '主题没有声明页面背景图 ${page.name}',
        );
      }
    }
    for (final entry in tokens.pages.entries) {
      final image = entry.value.background?.image;
      if (image == null) continue;
      final bytes = pageBackgroundImages[entry.key];
      if (bytes == null) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '带页面背景图的主题请导入 zip 主题包',
        );
      }
      if (bytes.length > maxBackgroundBytes) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '页面背景图超过 4MB',
        );
      }
      final extension = backgroundResourceName(bytes)?.split('.').last;
      if (extension != _canonicalImageName(image).split('.').last) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '页面背景图格式与声明不一致',
        );
      }
    }

    final current = await load();
    final conflict = _conflict(current, tokens.id);
    if (conflict != null) {
      return ThemeImport(catalog: current, id: tokens.id, error: conflict);
    }

    try {
      await _writeTheme(
        tokens,
        text,
        backgroundBytes: backgroundImage,
        componentImages: componentImages,
        pageBackgroundImages: pageBackgroundImages,
      );
    } catch (_) {
      return ThemeImport(catalog: await load(), id: tokens.id, error: '写入失败');
    }
    return ThemeImport(catalog: await load(), id: tokens.id);
  }

  @override
  Future<ThemeImport> importPack(Uint8List bytes) async {
    if (bytes.length > maxThemePackBytes) {
      return ThemeImport(catalog: await load(), error: '主题包超过 12MB');
    }
    if (!_isZip(bytes)) {
      try {
        return await importText(utf8.decode(bytes));
      } on FormatException {
        return ThemeImport(catalog: await load(), error: '主题包不是有效的 JSON 或 zip');
      }
    }

    late final ArchiveFile jsonFile;
    late final Map<String, ArchiveFile> files;
    try {
      final archive = ZipDecoder().decodeBytes(bytes, verify: true);
      final found = <String, ArchiveFile>{};
      ArchiveFile? theme;
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        final name = entry.name.replaceAll('\\', '/');
        if (name.startsWith('__MACOSX/')) continue;
        if (name.split('/').last.startsWith('.')) continue;
        if (found.containsKey(name)) {
          return ThemeImport(catalog: await load(), error: '主题包里有重复文件 $name');
        }
        found[name] = entry;
        if (name == 'theme.json' || name.endsWith('/theme.json')) {
          if (theme != null) {
            return ThemeImport(
              catalog: await load(),
              error: '主题包里有多个 theme.json',
            );
          }
          theme = entry;
        }
      }
      if (theme == null) {
        return ThemeImport(catalog: await load(), error: '主题包里没有 theme.json');
      }
      jsonFile = theme;
      files = found;
    } on ArchiveException catch (error) {
      return ThemeImport(
        catalog: await load(),
        error: '主题包损坏：${error.message}',
      );
    }

    final ThemeTokens tokens;
    try {
      tokens = parseThemeTokens(utf8.decode(jsonFile.content));
    } on ThemeTokensError catch (error) {
      return ThemeImport(catalog: await load(), error: error.message);
    } on FormatException {
      return ThemeImport(catalog: await load(), error: 'theme.json 不是 UTF-8');
    }

    Uint8List? fontBytes;
    final fontFile = tokens.typography?.fontFile;
    if (fontFile != null) {
      final font = files[fontFile];
      if (font == null) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '主题包缺少字体文件 $fontFile',
        );
      }
      if (font.size > maxThemeFontBytes) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '字体文件超过 8MB',
        );
      }
      fontBytes = Uint8List.fromList(font.content);
      if (!_looksLikeFont(fontBytes)) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '字体文件格式不正确',
        );
      }
    }

    Uint8List? backgroundBytes;
    final imageName = tokens.background?.image;
    if (imageName != null) {
      final image = files[imageName];
      if (image == null) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '主题包缺少背景图 $imageName',
        );
      }
      if (image.size > maxBackgroundBytes) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '背景图超过 4MB',
        );
      }
      final imageBytes = Uint8List.fromList(image.content);
      if (backgroundResourceName(imageBytes) !=
          _canonicalImageName(imageName)) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '背景图格式与文件名不符',
        );
      }
      backgroundBytes = imageBytes;
    }

    final componentImages = <ThemeComponentKind, Uint8List>{};
    for (final entry in tokens.componentImages.entries) {
      final image = files[entry.value];
      if (image == null) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '主题包缺少组件背景图 ${entry.value}',
        );
      }
      if (image.size > maxBackgroundBytes) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '组件背景图超过 4MB',
        );
      }
      final bytes = Uint8List.fromList(image.content);
      if (backgroundResourceName(bytes)?.split('.').last !=
          _canonicalImageName(entry.value).split('.').last) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '组件背景图格式与文件名不符',
        );
      }
      componentImages[entry.key] = bytes;
    }

    final pageBackgroundImages = <ThemePageKind, Uint8List>{};
    for (final entry in tokens.pages.entries) {
      final image = entry.value.background?.image;
      if (image == null) continue;
      final file = files[image];
      if (file == null) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '主题包缺少页面背景图 $image',
        );
      }
      if (file.size > maxBackgroundBytes) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '页面背景图超过 4MB',
        );
      }
      final bytes = Uint8List.fromList(file.content);
      if (backgroundResourceName(bytes)?.split('.').last !=
          _canonicalImageName(image).split('.').last) {
        return ThemeImport(
          catalog: await load(),
          id: tokens.id,
          error: '页面背景图格式与文件名不符',
        );
      }
      pageBackgroundImages[entry.key] = bytes;
    }

    final current = await load();
    final conflict = _conflict(current, tokens.id);
    if (conflict != null) {
      return ThemeImport(catalog: current, id: tokens.id, error: conflict);
    }

    try {
      await _writeTheme(
        tokens,
        utf8.decode(jsonFile.content),
        fontBytes: fontBytes,
        backgroundBytes: backgroundBytes,
        componentImages: componentImages,
        pageBackgroundImages: pageBackgroundImages,
      );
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
      _deleteFonts(id);
      _deleteBackgrounds(id);
      _deleteComponentImages(id);
      _deletePageBackgrounds(id);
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
      final fontPath = target.fontPath;
      final fontName = target.tokens?.typography?.fontFile;
      final imageName = target.tokens?.background?.image;
      final imagePath = target.backgroundPath;
      if (imageName != null &&
          (imagePath == null || !File(imagePath).existsSync())) {
        return null;
      }
      final componentImages =
          target.tokens?.componentImages ??
          const <ThemeComponentKind, String>{};
      for (final entry in componentImages.entries) {
        final path = target.componentImagePaths[entry.key];
        if (path == null || !File(path).existsSync()) return null;
      }
      final pageImages = <String, String>{
        for (final entry in target.tokens?.pages.entries ??
            const <MapEntry<ThemePageKind, ThemePageTokens>>[])
          if (entry.value.background?.image != null)
            entry.value.background!.image!:
                target.pageBackgroundPaths[entry.key] ?? '',
      };
      for (final path in pageImages.values) {
        if (path.isEmpty || !File(path).existsSync()) return null;
      }
      if ((fontPath != null && fontName != null) ||
          imageName != null ||
          componentImages.isNotEmpty ||
          pageImages.isNotEmpty) {
        final archive = Archive()
          ..addFile(ArchiveFile.string('theme.json', target.text));
        if (fontPath != null && fontName != null) {
          archive.addFile(
            ArchiveFile(
              fontName,
              File(fontPath).lengthSync(),
              File(fontPath).readAsBytesSync(),
            ),
          );
        }
        if (imageName != null) {
          archive.addFile(
            ArchiveFile(
              imageName,
              File(imagePath!).lengthSync(),
              File(imagePath).readAsBytesSync(),
            ),
          );
        }
        for (final entry in componentImages.entries) {
          final path = target.componentImagePaths[entry.key]!;
          archive.addFile(
            ArchiveFile(
              entry.value,
              File(path).lengthSync(),
              File(path).readAsBytesSync(),
            ),
          );
        }
        for (final entry in pageImages.entries) {
          archive.addFile(
            ArchiveFile(
              entry.key,
              File(entry.value).lengthSync(),
              File(entry.value).readAsBytesSync(),
            ),
          );
        }
        final file = File(
          '${output.path}${Platform.pathSeparator}theme-$id.zip',
        );
        file.writeAsBytesSync(ZipEncoder().encodeBytes(archive));
        return file.absolute.path;
      }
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
        fontPath: builtin ? null : _fontPathFor(tokens),
        backgroundPath: builtin ? null : _backgroundPathFor(tokens),
        componentImagePaths: builtin
            ? const {}
            : _componentImagePathsFor(tokens),
        pageBackgroundPaths: builtin
            ? const {}
            : _pageBackgroundPathsFor(tokens),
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

  String? _conflict(ThemeCatalog current, String id) {
    for (final entry in current.entries) {
      if (entry.id != id) continue;
      if (entry.builtin) {
        return 'id 已被内置主题使用，请修改 JSON 里的 id';
      }
      if (!_sameFile(entry.source, _fileForId(id).path)) {
        return 'id 已被另一份导入文件使用';
      }
    }
    return null;
  }

  Future<void> _writeTheme(
    ThemeTokens tokens,
    String text, {
    Uint8List? fontBytes,
    Uint8List? backgroundBytes,
    Map<ThemeComponentKind, Uint8List> componentImages = const {},
    Map<ThemePageKind, Uint8List> pageBackgroundImages = const {},
  }) async {
    await directory.create(recursive: true);
    final target = _fileForId(tokens.id);
    final fontName = tokens.typography?.fontFile;
    if (fontName != null && fontBytes != null) {
      final targetFont = _fontFileFor(tokens.id, fontName);
      final temporary = File('${targetFont.path}.tmp');
      temporary.writeAsBytesSync(fontBytes, flush: true);
      temporary.renameSync(targetFont.path);
      for (final extension in const ['.ttf', '.otf']) {
        final stale = File(
          '${directory.path}${Platform.pathSeparator}${tokens.id}$extension',
        );
        if (stale.path != targetFont.path && stale.existsSync()) {
          stale.deleteSync();
        }
      }
    } else if (fontName == null) {
      _deleteFonts(tokens.id);
    }

    if (backgroundBytes != null) {
      final resource = backgroundResourceName(backgroundBytes)!;
      final extension = _canonicalImageName(resource).split('.').last;
      final targetImage = _backgroundFileFor(tokens.id, extension);
      final temporary = File('${targetImage.path}.tmp');
      temporary.writeAsBytesSync(backgroundBytes, flush: true);
      temporary.renameSync(targetImage.path);
      _deleteBackgrounds(tokens.id, keep: targetImage.path);
    } else {
      _deleteBackgrounds(tokens.id);
    }

    final keptComponents = <String>{};
    for (final kind in _componentImageKinds) {
      final bytes = componentImages[kind];
      final declared = tokens.componentImages[kind];
      if (bytes == null || declared == null) continue;
      final extension = _canonicalImageName(declared).split('.').last;
      final targetImage = _componentImageFileFor(tokens.id, kind, extension);
      final temporary = File('${targetImage.path}.tmp');
      temporary.writeAsBytesSync(bytes, flush: true);
      temporary.renameSync(targetImage.path);
      keptComponents.add(targetImage.path);
    }
    _deleteComponentImages(tokens.id, keep: keptComponents);

    final keptPages = <String>{};
    for (final entry in tokens.pages.entries) {
      final declared = entry.value.background?.image;
      if (declared == null) continue;
      final bytes = pageBackgroundImages[entry.key];
      if (bytes == null) continue;
      final extension = _canonicalImageName(declared).split('.').last;
      final targetImage = _pageBackgroundFileFor(tokens.id, entry.key, extension);
      final temporary = File('${targetImage.path}.tmp');
      temporary.writeAsBytesSync(bytes, flush: true);
      temporary.renameSync(targetImage.path);
      keptPages.add(targetImage.path);
    }
    _deletePageBackgrounds(tokens.id, keep: keptPages);

    final temporary = File('${target.path}.tmp');
    temporary.writeAsStringSync(text);
    temporary.renameSync(target.path);
  }

  String? _fontPathFor(ThemeTokens tokens) {
    final fontFile = tokens.typography?.fontFile;
    if (fontFile == null) return null;
    final file = _fontFileFor(tokens.id, fontFile);
    return file.existsSync() ? file.absolute.path : null;
  }

  String? _backgroundPathFor(ThemeTokens tokens) {
    final image = tokens.background?.image;
    if (image == null) return null;
    final extension = _canonicalImageName(image).split('.').last;
    final file = _backgroundFileFor(tokens.id, extension);
    return file.existsSync() ? file.absolute.path : null;
  }

  Map<ThemeComponentKind, String> _componentImagePathsFor(ThemeTokens tokens) {
    final result = <ThemeComponentKind, String>{};
    for (final entry in tokens.componentImages.entries) {
      final extension = _canonicalImageName(entry.value).split('.').last;
      final file = _componentImageFileFor(tokens.id, entry.key, extension);
      if (file.existsSync()) result[entry.key] = file.absolute.path;
    }
    return result;
  }

  File _componentImageFileFor(
    String id,
    ThemeComponentKind kind,
    String extension,
  ) => File(
    '${directory.path}${Platform.pathSeparator}${id}_${kind.name}.$extension',
  );

  void _deleteComponentImages(String id, {Set<String> keep = const {}}) {
    for (final kind in _componentImageKinds) {
      for (final extension in const ['png', 'jpg', 'jpeg', 'webp']) {
        final file = _componentImageFileFor(id, kind, extension);
        if (keep.contains(file.path)) continue;
        if (file.existsSync()) file.deleteSync();
      }
    }
  }

  File _pageBackgroundFileFor(String id, ThemePageKind page, String extension) =>
      File(
        '${directory.path}${Platform.pathSeparator}'
        '${id}_page_${page.name}.$extension',
      );

  void _deletePageBackgrounds(String id, {Set<String> keep = const {}}) {
    for (final page in ThemePageKind.values) {
      for (final extension in const ['png', 'jpg', 'jpeg', 'webp']) {
        final file = _pageBackgroundFileFor(id, page, extension);
        if (keep.contains(file.path)) continue;
        if (file.existsSync()) file.deleteSync();
      }
    }
  }

  Map<ThemePageKind, String> _pageBackgroundPathsFor(ThemeTokens tokens) {
    final result = <ThemePageKind, String>{};
    for (final entry in tokens.pages.entries) {
      final image = entry.value.background?.image;
      if (image == null) continue;
      final extension = _canonicalImageName(image).split('.').last;
      final file = _pageBackgroundFileFor(tokens.id, entry.key, extension);
      if (file.existsSync()) result[entry.key] = file.absolute.path;
    }
    return result;
  }

  File _backgroundFileFor(String id, String extension) =>
      File('${directory.path}${Platform.pathSeparator}${id}_bg.$extension');

  void _deleteBackgrounds(String id, {String? keep}) {
    for (final extension in const ['png', 'jpg', 'jpeg', 'webp']) {
      final file = _backgroundFileFor(id, extension);
      if (file.path == keep) continue;
      if (file.existsSync()) file.deleteSync();
    }
  }

  String _canonicalImageName(String name) => name.endsWith('.jpeg')
      ? '${name.substring(0, name.length - 5)}.jpg'
      : name;

  void _deleteFonts(String id) {
    for (final extension in const ['.ttf', '.otf']) {
      final file = File(
        '${directory.path}${Platform.pathSeparator}$id$extension',
      );
      if (file.existsSync()) file.deleteSync();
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

  File _fontFileFor(String id, String fontName) {
    final extension = fontName.toLowerCase().endsWith('.otf') ? '.otf' : '.ttf';
    return File('${directory.path}${Platform.pathSeparator}$id$extension');
  }

  bool _sameFile(String left, String right) =>
      File(left).absolute.path == File(right).absolute.path;

  bool _isZip(Uint8List bytes) =>
      bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;

  bool _looksLikeFont(Uint8List bytes) {
    if (bytes.length < 4) return false;
    final b0 = bytes[0];
    final b1 = bytes[1];
    final b2 = bytes[2];
    final b3 = bytes[3];
    return (b0 == 0 && b1 == 1 && b2 == 0 && b3 == 0) ||
        (b0 == 0x4F && b1 == 0x54 && b2 == 0x54 && b3 == 0x4F) ||
        (b0 == 0x74 && b1 == 0x72 && b2 == 0x75 && b3 == 0x65) ||
        (b0 == 0x74 && b1 == 0x74 && b2 == 0x63 && b3 == 0x66);
  }
}
