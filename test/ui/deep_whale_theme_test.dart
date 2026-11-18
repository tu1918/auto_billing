import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/infra/theme/theme_extension_store.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_backdrop.dart';

const _asset = 'assets/themes/deep-whale.json';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('深海鲸鱼娘主题随包内置，开启毛玻璃与深海背景', () async {
    final tokens = parseThemeTokens(await rootBundle.loadString(_asset));
    expect(tokens.id, 'deep-whale');
    expect(tokens.name, contains('鲸鱼娘'));
    expect(tokens.background!.motif, ThemeMotif.deepWhale);
    expect(tokens.background!.opacity, greaterThan(0));
    expect(builtinThemeAssets, contains(_asset));

    for (final brightness in Brightness.values) {
      final theme = buildLedgerTheme(brightness, tokens);
      final effects = theme.extension<LedgerEffects>()!;
      expect(effects.hasBlur, isTrue);
      expect(effects.surfaceOpacity, lessThan(1));
      expect(effects.navigationSurfaceOpacity, lessThan(1));
      expect(effects.navigationBlurSigma, greaterThan(0));
      expect(theme.extension<LedgerMotif>()!.isDeepWhale, isTrue);
      expect(theme.extension<LedgerComponents>()!.usesBottomTray, isTrue);
    }
  });

  testWidgets('深海主题挂载背景与蕾丝滚边，默认主题不挂载', (tester) async {
    final tokens = await tester.runAsync(
      () async => parseThemeTokens(await rootBundle.loadString(_asset)),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(Brightness.light, tokens),
        home: const Scaffold(
          body: Stack(
            children: [
              LedgerBackdrop(child: Center(child: Text('内容'))),
              Positioned.fill(child: LedgerLaceEdge()),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ledger-backdrop')), findsOneWidget);
    expect(find.byKey(const ValueKey('ledger-lace-edge')), findsOneWidget);
    expect(find.text('内容'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: const Scaffold(
          body: Stack(
            children: [
              LedgerBackdrop(child: Center(child: Text('内容'))),
              Positioned.fill(child: LedgerLaceEdge()),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ledger-backdrop')), findsNothing);
    expect(find.byKey(const ValueKey('ledger-lace-edge')), findsNothing);
    expect(find.text('内容'), findsOneWidget);
  });

  testWidgets('背景层在可滚动容器里按子组件高度铺满', (tester) async {
    final tokens = await tester.runAsync(
      () async => parseThemeTokens(await rootBundle.loadString(_asset)),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(Brightness.light, tokens),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                LedgerBackdrop(
                  child: SizedBox(height: 120, child: Center(child: Text('内容'))),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('内容'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('ledger-backdrop'))).height,
      120,
    );
  });
}
