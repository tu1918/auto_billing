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
      ThemeComponentKind.card,
      const ThemeComponentStyle(background: 0xFFFFFFFF, radius: 22),
    );
    expect(
      session.draft.tokens.lightComponentStyles[ThemeComponentKind.card]?.radius,
      22,
    );
    expect(
      session.draft.tokens.darkComponentStyles[ThemeComponentKind.card]?.radius,
      22,
    );
    expect(
      session.draft.tokens.darkComponentStyles[ThemeComponentKind.card]
          ?.background,
      isNotNull,
    );

    session.switchBrightness();
    expect(session.editingBrightness, Brightness.dark);
    expect(session.syncBrightness, isFalse);
    session.updateStyle(
      ThemeComponentKind.card,
      const ThemeComponentStyle(radius: 8),
    );
    expect(
      session.draft.tokens.darkComponentStyles[ThemeComponentKind.card]?.radius,
      8,
    );
    expect(
      session.draft.tokens.lightComponentStyles[ThemeComponentKind.card]?.radius,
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
      ThemeComponentKind.card,
      const ThemeComponentStyle(radius: 20),
      coalesceKey: 'drag',
    );
    session.updateStyle(
      ThemeComponentKind.card,
      const ThemeComponentStyle(radius: 24),
      coalesceKey: 'drag',
    );
    expect(session.canUndo, isTrue);
    expect(
      session.draft.tokens.lightComponentStyles[ThemeComponentKind.card]?.radius,
      24,
    );

    session.undo();
    expect(
      session.draft.tokens.lightComponentStyles[ThemeComponentKind.card],
      isNull,
    );
    session.redo();
    expect(
      session.draft.tokens.lightComponentStyles[ThemeComponentKind.card]?.radius,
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
}
