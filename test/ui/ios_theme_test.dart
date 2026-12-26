import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/infra/theme/theme_extension_store.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_page_transitions.dart';

const _asset = 'assets/themes/ios.json';

double _contrast(Color foreground, Color background) {
  final lighter = foreground.computeLuminance() > background.computeLuminance()
      ? foreground
      : background;
  final darker = identical(lighter, foreground) ? background : foreground;
  return (lighter.computeLuminance() + 0.05) /
      (darker.computeLuminance() + 0.05);
}

RoundedSuperellipseBorder _cardShape(ThemeData theme) =>
    theme.cardTheme.shape! as RoundedSuperellipseBorder;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('iOS 主题包通过校验并作为唯一内置默认主题', () async {
    final text = await rootBundle.loadString(_asset);
    final tokens = parseThemeTokens(text);
    expect(tokens.id, 'ios');
    expect(tokens.name, '默认主题');
    expect(tokens.light!.primary, 0xFF007AFF);
    expect(tokens.dark!.primary, 0xFF0A84FF);
    expect(tokens.shape.cardRadius, 24);
    expect(tokens.typography!.titleWeight, 600);
    expect(builtinThemeAssets, [_asset]);
  });

  test('亮色主题呈现 iOS 分组背景、白卡片与系统圆角', () async {
    final tokens = parseThemeTokens(await rootBundle.loadString(_asset));
    final theme = buildLedgerTheme(Brightness.light, tokens);
    final colors = theme.colorScheme;

    expect(colors.surface, const Color(0xFFF2F2F7));
    expect(theme.scaffoldBackgroundColor, const Color(0xFFF2F2F7));
    expect(colors.surfaceContainerLowest, const Color(0xFFFFFFFF));
    expect(theme.cardTheme.color, const Color(0xFFFFFFFF));
    expect(colors.primary, const Color(0xFF007AFF));
    expect(colors.onSurface, const Color(0xFF000000));
    expect(colors.onSurfaceVariant, const Color(0xFF6D6D72));
    expect(colors.outline, const Color(0xFFC6C6C8));
    expect(colors.error, const Color(0xFFFF3B30));

    expect(_cardShape(theme).borderRadius, BorderRadius.circular(24));
    expect(theme.textTheme.titleLarge!.fontWeight, FontWeight.w600);
    expect(theme.textTheme.titleLarge!.fontSize, 17);
    expect(theme.textTheme.bodyMedium!.fontSize, 17);
    expect(theme.textTheme.bodySmall!.fontSize, 13);
    expect(theme.textTheme.labelLarge!.fontWeight, FontWeight.w500);
    expect(theme.appBarTheme.centerTitle, isTrue);
    final androidTransition =
        theme.pageTransitionsTheme.builders[TargetPlatform.android];
    expect(androidTransition, isA<LedgerBackdropPageTransitionsBuilder>());
    expect(
      (androidTransition! as LedgerBackdropPageTransitionsBuilder).inner,
      isA<CupertinoPageTransitionsBuilder>(),
    );
    expect(theme.cardTheme.elevation, 0);
    final effects = theme.extension<LedgerEffects>()!;
    expect(effects.hasBlur, isFalse);
    expect(effects.surfaceOpacity, 1);
    expect(effects.navigationSurfaceOpacity, 0.94);
    expect(effects.navigationBlurSigma, 10);
    expect(theme.extension<LedgerComponents>()!.usesCupertinoControls, isTrue);
  });

  test('暗色主题使用 iOS 纯黑背景与 1C1C1E 卡片', () async {
    final tokens = parseThemeTokens(await rootBundle.loadString(_asset));
    final theme = buildLedgerTheme(Brightness.dark, tokens);
    final colors = theme.colorScheme;

    expect(colors.surface, const Color(0xFF000000));
    expect(theme.cardTheme.color, const Color(0xFF1C1C1E));
    expect(colors.primary, const Color(0xFF0A84FF));
    expect(colors.onSurface, const Color(0xFFFFFFFF));
    expect(colors.onSurfaceVariant, const Color(0xFFAEAEB2));
    expect(colors.outline, const Color(0xFF38383A));
  });

  test('正文与次要文字两套明暗方案都达到 4.5:1', () async {
    final tokens = parseThemeTokens(await rootBundle.loadString(_asset));
    for (final brightness in Brightness.values) {
      final colors = buildLedgerTheme(brightness, tokens).colorScheme;
      expect(
        _contrast(colors.onSurface, colors.surface),
        greaterThanOrEqualTo(4.5),
        reason: '$brightness onSurface',
      );
      expect(
        _contrast(colors.onSurfaceVariant, colors.surfaceContainerLowest),
        greaterThanOrEqualTo(4.5),
        reason: '$brightness onSurfaceVariant',
      );
    }
  });

  testWidgets('常用 Material 组件在 iOS 主题下可构建', (tester) async {
    final tokens = await tester.runAsync(
      () async => parseThemeTokens(await rootBundle.loadString(_asset)),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(Brightness.light, tokens),
        home: Scaffold(
          appBar: AppBar(title: const Text('账户')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Column(
                  children: [
                    const ListTile(title: Text('微信'), subtitle: Text('零钱')),
                    Switch(value: true, onChanged: (_) {}),
                  ],
                ),
              ),
              FilledButton(onPressed: () {}, child: const Text('按钮')),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('全部')),
                  ButtonSegment(value: 1, label: Text('支出')),
                ],
                selected: const {0},
                onSelectionChanged: (_) {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
