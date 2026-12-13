import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/infra/theme/theme_extension_store.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';

import '../fixtures/test_images.dart';

void main() {
  test('导出再导入后 token、组件样式与背景图一致', () async {
    final root = await Directory.systemTemp.createTemp('theme-wysiwyg');
    addTearDown(() => root.delete(recursive: true));

    final source = ThemeExtensionStore(
      directory: Directory('${root.path}/source'),
      builtinAssets: const [],
    );
    const text = '''
{
  "schema": 2, "id": "wysiwyg", "name": "所见即所得", "version": 1,
  "light": {"seed": "#123E35"},
  "dark": {"seed": "#9BD4BD"},
  "componentStyles": {
    "light": {"card": {"radius": 30, "opacity": 0.7}, "money": {"fontSize": 40}},
    "dark": {"card": {"radius": 22}, "money": {"fontSize": 38}}
  },
  "background": {"image": "background.png", "imageFit": "contain", "scrimOpacity": 0.3}
}
''';
    expect(
      (await source.importTheme(text, backgroundImage: pngHeader())).error,
      isNull,
    );
    final exported = await source.exportFile('wysiwyg', '${root.path}/export');
    expect(exported, isNotNull);

    final target = ThemeExtensionStore(
      directory: Directory('${root.path}/target'),
      builtinAssets: const [],
    );
    expect(
      (await target.importPack(File(exported!).readAsBytesSync())).error,
      isNull,
    );

    final entry = (await target.load()).entries.single;
    final tokens = entry.tokens!;
    expect(tokens.lightComponentStyles[ThemeComponentKind.card]!.radius, 30);
    expect(tokens.darkComponentStyles[ThemeComponentKind.card]!.radius, 22);
    expect(tokens.background!.imageFit, ThemeImageFit.contain);
    expect(entry.backgroundPath, isNotNull);
    expect(File(entry.backgroundPath!).existsSync(), isTrue);

    final light = buildLedgerThemeWithBackground(
      Brightness.light,
      tokens,
      null,
      backgroundImagePath: entry.backgroundPath,
    );
    final dark = buildLedgerThemeWithBackground(
      Brightness.dark,
      tokens,
      null,
      backgroundImagePath: entry.backgroundPath,
    );
    expect(
      (light.cardTheme.shape! as RoundedSuperellipseBorder).borderRadius,
      BorderRadius.circular(30),
    );
    expect(
      (dark.cardTheme.shape! as RoundedSuperellipseBorder).borderRadius,
      BorderRadius.circular(22),
    );
    expect(light.scaffoldBackgroundColor, Colors.transparent);
  });
}
