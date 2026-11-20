import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';

ThemeDraft _draft() => const ThemeDraft(
  tokens: ThemeTokens(
    id: 'custom',
    name: '我的主题',
    version: 1,
    light: ThemePalette(seed: 0xFF123E35),
    dark: ThemePalette(seed: 0xFF9BD4BD),
  ),
);

void main() {
  test('改一套会同步到另一套，切换亮度后停止同步', () {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );

    session.updateStyle(
      ThemeComponentKind.button,
      const ThemeComponentStyle(background: 0xFFFFFFFF, radius: 22),
    );
    expect(
      session.draft.tokens.lightComponentStyles[ThemeComponentKind.button]?.radius,
      22,
    );
    expect(
      session.draft.tokens.darkComponentStyles[ThemeComponentKind.button]?.radius,
      22,
    );
    expect(
      session.draft.tokens.darkComponentStyles[ThemeComponentKind.button]
          ?.background,
      isNotNull,
    );

    session.switchBrightness();
    expect(session.editingBrightness, Brightness.dark);
    expect(session.syncBrightness, isFalse);
    session.updateStyle(
      ThemeComponentKind.button,
      const ThemeComponentStyle(radius: 8),
    );
    expect(
      session.draft.tokens.darkComponentStyles[ThemeComponentKind.button]?.radius,
      8,
    );
    expect(
      session.draft.tokens.lightComponentStyles[ThemeComponentKind.button]?.radius,
      22,
    );
  });

  test('撤销、重做与连续滑动合并', () {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    expect(session.canUndo, isFalse);

    session.updateStyle(
      ThemeComponentKind.button,
      const ThemeComponentStyle(radius: 20),
      coalesceKey: 'drag',
    );
    session.updateStyle(
      ThemeComponentKind.button,
      const ThemeComponentStyle(radius: 24),
      coalesceKey: 'drag',
    );
    expect(session.canUndo, isTrue);
    expect(
      session.draft.tokens.lightComponentStyles[ThemeComponentKind.button]?.radius,
      24,
    );

    session.undo();
    expect(
      session.draft.tokens.lightComponentStyles[ThemeComponentKind.button],
      isNull,
    );
    session.redo();
    expect(
      session.draft.tokens.lightComponentStyles[ThemeComponentKind.button]?.radius,
      24,
    );
  });

  test('组件图随撤销恢复', () {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    session.setComponentImage(
      ThemeComponentKind.card,
      Uint8List.fromList([1, 2, 3]),
      'card.png',
    );
    expect(
      session.draft.tokens.componentImages[ThemeComponentKind.card],
      'card.png',
    );
    session.undo();
    expect(session.draft.tokens.componentImages, isEmpty);
    expect(session.draft.componentImageBytes, isEmpty);
  });

  test('页面级组件写进当前页覆盖段，导航写全局段', () {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    session
      ..updateStyle(
        ThemeComponentKind.txnRow,
        const ThemeComponentStyle(radius: 9),
      )
      ..page = ThemePageKind.reports
      ..updateStyle(
        ThemeComponentKind.txnRow,
        const ThemeComponentStyle(radius: 4),
      )
      ..updateStyle(
        ThemeComponentKind.navigation,
        const ThemeComponentStyle(radius: 20),
      );
    final tokens = session.draft.tokens;
    expect(
      tokens.resolveForPage(ThemePageKind.transactions)
          .lightComponentStyles[ThemeComponentKind.txnRow]!.radius,
      9,
    );
    expect(
      tokens.resolveForPage(ThemePageKind.reports)
          .lightComponentStyles[ThemeComponentKind.txnRow]!.radius,
      4,
    );
    // navigation 永远全局：报表页改的是全局段
    expect(
      tokens.lightComponentStyles[ThemeComponentKind.navigation]!.radius,
      20,
    );
    expect(tokens.hasPageOverrides(ThemePageKind.transactions), isTrue);
  });

  test('updatePageSeed 同步亮度时连另一套一起写，resetPageOverrides 清页', () {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    )..page = ThemePageKind.accounts;
    session.updatePageSeed(0xFF112233);
    expect(
      session.draft.tokens.pages[ThemePageKind.accounts]!.lightSeed,
      0xFF112233,
    );
    expect(
      session.draft.tokens.pages[ThemePageKind.accounts]!.darkSeed,
      isNotNull,
    ); // 同步开启：暗色 seed 被 HSL/角色映射写入
    session.switchBrightness(); // 同步永久关闭
    session.updatePageSeed(0xFF445566);
    final page = session.draft.tokens.pages[ThemePageKind.accounts]!;
    expect(page.darkSeed, 0xFF445566);
    expect(page.lightSeed, 0xFF112233);
    session.resetPageOverrides();
    expect(
      session.draft.tokens.hasPageOverrides(ThemePageKind.accounts),
      isFalse,
    );
  });

  test('applyImageSeed 重设双端种子并清组件颜色覆盖，页面背景保留', () {
    final base = _draft().tokens.copyWith(
      lightComponentStyles: {
        ThemeComponentKind.card: const ThemeComponentStyle(
          background: 0xFF123E35,
          radius: 30,
        ),
      },
      pages: {
        ThemePageKind.reports: const ThemePageTokens(
          background: ThemeBackground(image: 'reports.png'),
          lightComponentStyles: {
            ThemeComponentKind.reportCard: ThemeComponentStyle(
              background: 0xFF112233,
              radius: 18,
            ),
          },
        ),
      },
    );
    final session = ThemeEditSession(
      initial: ThemeDraft(tokens: base),
      editingBrightness: Brightness.light,
    );
    session.applyImageSeed(0xFF808080);
    expect(session.draft.tokens.light!.seed, 0xFF808080);
    expect(session.draft.tokens.dark!.seed, 0xFF808080);
    final card =
        session.draft.tokens.lightComponentStyles[ThemeComponentKind.card]!;
    expect(card.background, isNull);
    expect(card.radius, 30); // 非颜色字段保留
    expect(
      session.draft.tokens.pages[ThemePageKind.reports]!.background?.image,
      'reports.png',
    );
    expect(
      session.draft.tokens.pages[ThemePageKind.reports]!
          .lightComponentStyles[ThemeComponentKind.reportCard]!.background,
      isNull,
    );
  });

  test('页面背景图与全局背景图分别设置、清除', () {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    session.setBackgroundImage(Uint8List.fromList([1]), 'bg.png');
    expect(session.draft.tokens.background?.image, 'bg.png');
    expect(session.draft.backgroundBytes, isNotNull);
    session.setPageBackgroundImage(
      ThemePageKind.transactions,
      Uint8List.fromList([2]),
      'txns.png',
    );
    expect(
      session.draft.tokens.pages[ThemePageKind.transactions]!.background
          ?.image,
      'txns.png',
    );
    expect(
      session.draft.pageBackgroundBytes[ThemePageKind.transactions],
      isNotNull,
    );
    // 重置本页也要清掉该页的背景字节，否则保存会被 store 拒绝。
    session.resetPageOverrides();
    expect(
      session.draft.pageBackgroundBytes.containsKey(ThemePageKind.transactions),
      isFalse,
    );
    expect(
      session.draft.tokens.pages.containsKey(ThemePageKind.transactions),
      isFalse,
    );

    session.setPageBackgroundImage(
      ThemePageKind.transactions,
      Uint8List.fromList([2]),
      'txns.png',
    );
    session.clearPageBackgroundImage(ThemePageKind.transactions);
    expect(
      session.draft.tokens.pages.containsKey(ThemePageKind.transactions),
      isFalse,
    );
    session.clearBackgroundImage();
    expect(session.draft.tokens.background?.image, isNull);
    expect(session.draft.backgroundBytes, isNull);
  });

  test('page 与 pageHasOverrides', () {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    expect(session.page, ThemePageKind.transactions);
    expect(session.pageHasOverrides, isFalse);
    session.updateStyle(
      ThemeComponentKind.listTile,
      const ThemeComponentStyle(radius: 6),
    );
    expect(session.pageHasOverrides, isTrue);
  });
}
