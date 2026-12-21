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
      session
          .draft
          .tokens
          .lightComponentStyles[ThemeComponentKind.button]
          ?.radius,
      22,
    );
    expect(
      session
          .draft
          .tokens
          .darkComponentStyles[ThemeComponentKind.button]
          ?.radius,
      22,
    );
    expect(
      session
          .draft
          .tokens
          .darkComponentStyles[ThemeComponentKind.button]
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
      session
          .draft
          .tokens
          .darkComponentStyles[ThemeComponentKind.button]
          ?.radius,
      8,
    );
    expect(
      session
          .draft
          .tokens
          .lightComponentStyles[ThemeComponentKind.button]
          ?.radius,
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
      session
          .draft
          .tokens
          .lightComponentStyles[ThemeComponentKind.button]
          ?.radius,
      24,
    );

    session.undo();
    expect(
      session.draft.tokens.lightComponentStyles[ThemeComponentKind.button],
      isNull,
    );
    session.redo();
    expect(
      session
          .draft
          .tokens
          .lightComponentStyles[ThemeComponentKind.button]
          ?.radius,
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
    )..page = ThemePageKind.transactions;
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
      tokens
          .resolveForPage(ThemePageKind.transactions)
          .lightComponentStyles[ThemeComponentKind.txnRow]!
          .radius,
      9,
    );
    expect(
      tokens
          .resolveForPage(ThemePageKind.reports)
          .lightComponentStyles[ThemeComponentKind.txnRow]!
          .radius,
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

  test('applyBackgroundSeed 重设双端种子并清组件颜色覆盖，页面背景保留', () {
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
    session.applyBackgroundSeed(0xFF808080);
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
      session
          .draft
          .tokens
          .pages[ThemePageKind.reports]!
          .lightComponentStyles[ThemeComponentKind.reportCard]!
          .background,
      isNull,
    );
  });

  test('applyBackgroundSeed 清除页面种子，避免页面继续沿用旧主色', () {
    final session = ThemeEditSession(
      initial: ThemeDraft(
        tokens: _draft().tokens.copyWith(
          pages: {
            ThemePageKind.transactions: const ThemePageTokens(
              lightSeed: 0xFF3557A8,
              darkSeed: 0xFF1A2B53,
              background: ThemeBackground(color: 0xFFEEEEEE),
            ),
          },
        ),
      ),
      editingBrightness: Brightness.light,
    );

    session.applyBackgroundSeed(0xFFB3472E);

    final page = session.draft.tokens.pages[ThemePageKind.transactions]!;
    expect(page.lightSeed, isNull);
    expect(page.darkSeed, isNull);
    expect(page.background?.color, 0xFFEEEEEE);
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
      session.draft.tokens.pages[ThemePageKind.transactions]!.background?.image,
      'txns.png',
    );
    expect(
      session.draft.pageBackgroundBytes[ThemePageKind.transactions],
      isNotNull,
    );
    // 重置本页也要清掉该页的背景字节，否则保存会被 store 拒绝。
    session.page = ThemePageKind.transactions;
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

  test('裁切预览只改渲染草稿，不进历史', () {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    final previewBytes = Uint8List.fromList([1, 2, 3]);

    session.previewGlobalBackground(previewBytes, 'background.png');
    expect(session.isPreviewing, isTrue);
    expect(session.renderDraft.backgroundBytes, same(previewBytes));
    expect(session.renderDraft.tokens.background?.image, 'background.png');
    // 真实草稿与撤销历史都不动。
    expect(session.draft.backgroundBytes, isNull);
    expect(session.draft.tokens.background, isNull);
    expect(session.canUndo, isFalse);

    session.clearBackgroundPreview();
    expect(session.isPreviewing, isFalse);
    expect(session.renderDraft.backgroundBytes, isNull);
    expect(session.canUndo, isFalse);

    session.previewPageBackground(
      ThemePageKind.reports,
      previewBytes,
      'reports.png',
    );
    expect(
      session
          .renderDraft
          .tokens
          .pages[ThemePageKind.reports]!
          .background
          ?.image,
      'reports.png',
    );
    expect(
      session.renderDraft.pageBackgroundBytes[ThemePageKind.reports],
      same(previewBytes),
    );
    expect(session.draft.tokens.pages[ThemePageKind.reports], isNull);

    session.previewComponentImage(
      ThemeComponentKind.assetsCard,
      previewBytes,
      'assetsCard.png',
    );
    expect(
      session.renderDraft.tokens.componentImages[ThemeComponentKind.assetsCard],
      'assetsCard.png',
    );
    expect(
      session.renderDraft.componentImageBytes[ThemeComponentKind.assetsCard],
      same(previewBytes),
    );
    expect(
      session.draft.componentImageBytes[ThemeComponentKind.assetsCard],
      isNull,
    );

    // 任何真实改动都取代预览。
    session.updatePageSeed(0xFF112233);
    expect(session.isPreviewing, isFalse);
    expect(session.renderDraft.tokens.pages[ThemePageKind.reports], isNull);
  });

  test('纯色预览只改渲染草稿，托盘收起与裁切隐藏互不影响', () {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );

    session.previewBackgroundColor(0xFF336699);
    expect(session.isPreviewing, isTrue);
    expect(session.renderDraft.tokens.background?.color, 0xFF336699);
    expect(session.draft.tokens.background, isNull);
    expect(session.canUndo, isFalse);

    session.clearBackgroundPreview();
    expect(session.isPreviewing, isFalse);

    session.previewPageBackgroundColor(ThemePageKind.reports, 0xFF445566);
    expect(
      session
          .renderDraft
          .tokens
          .pages[ThemePageKind.reports]
          ?.background
          ?.color,
      0xFF445566,
    );
    expect(session.draft.tokens.pages[ThemePageKind.reports], isNull);
    session.clearBackgroundPreview();

    expect(session.chromeCollapsed, isFalse);
    session.toggleChromeCollapsed();
    expect(session.chromeCollapsed, isTrue);
    session.setChromeHidden(true);
    expect(session.chromeHidden, isTrue);
    expect(session.chromeCollapsed, isTrue);
    session.setChromeHidden(false);
    expect(session.chromeHidden, isFalse);
    expect(session.chromeCollapsed, isTrue);
  });

  test('page 与 pageHasOverrides', () {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    expect(session.page, ThemePageKind.home);
    expect(session.pageHasOverrides, isFalse);
    session.updateStyle(
      ThemeComponentKind.listTile,
      const ThemeComponentStyle(radius: 6),
    );
    expect(session.pageHasOverrides, isTrue);
  });
}
