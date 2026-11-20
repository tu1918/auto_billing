# 按页隔离的主题编辑 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 捏合进入的全屏编辑态成为唯一主题编辑入口，预览为真实尺寸的横向卡片流（相邻页露边、可编辑元素抖动），主题包 JSON 新增 `pages` 段实现「流水/账户/报表/设置」每页配色、组件样式与背景层覆盖全局；页面内触发的弹窗/弹层用页面配置。

**Architecture:** 纯 Dart 的 `ThemeTokens` 增加 `pages` 覆盖段与 `resolveForPage` 合并；`ThemeEditSession` 按当前页路由写入；每页内容用页面合并后的 token 重建 `ThemeData` 包 `Theme`，页面作用域让弹层继承页面主题；页面背景图跟主题包文件一起存取。入口收敛：删独立编辑器 `ThemeEditorPage` 与右上角按钮，捏合可在设置里关闭（默认开）。

**Tech Stack:** Flutter / Dart（Material 3），无新增第三方依赖。Flutter 不在 PATH，用 `/home/tutu/flutter/bin/flutter`。

**Spec:** `docs/superpowers/specs/2026-11-20-page-scoped-theme-edit-design.md`

## Global Constraints

- 不新增第三方依赖；`ThemeTokens` 保持纯 Dart（无 Flutter import）。
- `ThemeTokens.schema` 3 → 4；解析接受 1..4；坏文件整份拒绝（抛 `ThemeTokensError`），`pages` 含未知页名、多余键，或页面 `componentStyles` 里出现 `appBar` / `navigation`，都整份拒绝。
- 页面枚举固定：`ThemePageKind { transactions, accounts, reports, settings }`。
- 页面级 kinds（写页面覆盖段）：`assetsCard, card, reportCard, accountRow, txnRow, listTile`；其余 kinds（含 `appBar`、`navigation`）始终写全局段，页面段不解析它们的覆盖。
- 页面覆盖段 JSON 形状：`{"light": {"seed": "#RRGGBB"}, "dark": {...}, "componentStyles": {"light": {...}, "dark": {...}}, "background": {…同全局 background 结构…}}`，子段缺省合法，只允许这些键；页面声明了 `background` 就**整段替换**全局背景，没声明沿用全局。
- 弹窗/弹层配色跟随触发来源：四个主页签内容树里触发的用所在页配置（`LedgerPageThemeScope` + 统一弹层入口），二级路由与应用层触发的用全局配置；页面弹层里再嵌套弹出的用全局配置（不做作用域穿透）。
- 页面背景图文件跟主题包存取：私有目录 `<id>_page_<页名>.<ext>`；JSON 声明了页面 `background.image` 就必须有对应图片字节（zip 导入）或随 `importTheme` 传入，规则与全局/组件背景图一致；4MB 上限一致。
- UI 文案用中文，与现有页口吻一致；用户可见文案不改既有措辞除非任务明确要求。
- 每个任务结束时：该任务相关测试通过 + `/home/tutu/flutter/bin/flutter analyze` 无告警，然后提交（中文 conventional 风格，如 `feat(theme): ...`）。
- 测试命令统一 `/home/tutu/flutter/bin/flutter test <路径>`；全量回归用 `/home/tutu/flutter/bin/flutter test`。

## Review Focus

- **覆盖必须生效**：页面段里存在的覆盖绝不能静默回落全局——Task 1（`resolveForPage` 断言）、Task 3（页面 `ThemeData` 主色断言）。
- **非法页面段整份拒绝**：未知页名、多余键、页面段里的 `appBar`/`navigation`——Task 1 的解析测试。
- **旧包兼容**：schema 3 无 `pages` → 所有页面解析为纯全局，`hasPageOverrides` 全 false：Task 1。
- **页面背景图声明与文件必须成对**：声明缺文件（zip）或带文件缺声明（importTheme）都被拒——Task 5 的 store 测试。
- **捏合开关关闭后入口仍可用**：关闭捏合时 `PinchToEditDetector` 不包裹（Task 9 的 home_page_test 断言），但设置→主题包→「自定义主题」仍能进入编辑态（Task 9 的 theme_pack_page_test 断言回调被调）。
- **编辑态滑动换页与退出后页序一致**：`PageView.onPageChanged` 先写 `session.page` 再回调（Task 6 测试断言 `session.page` 与回调参数），回调接 `_tabs.animateTo(index)` 保证退出后普通模式停在滑到的页（Task 6 代码步骤固定该接线）。
- **页面触发的弹层真的带页面配色**：在页面作用域内通过统一入口弹出的对话框，其 `Theme` 是页面合并主题——Task 4 的 widget 测试。

---

### Task 1: `pages` 段——模型、解析、合并

**Files:**
- Modify: `lib/domain/theme/theme_tokens.dart`
- Test: `test/domain/theme_tokens_test.dart`

**Interfaces:**
- Produces（后续任务依赖的精确签名）:
  - `enum ThemePageKind { transactions, accounts, reports, settings }`
  - `final class ThemePageTokens`：构造 `const ThemePageTokens({int? lightSeed, int? darkSeed, Map<ThemeComponentKind, ThemeComponentStyle> lightComponentStyles = const {}, Map<ThemeComponentKind, ThemeComponentStyle> darkComponentStyles = const {}, ThemeBackground? background})`；字段同名 final；`bool get isEmpty`（五个字段全空）；`copyWith({int? lightSeed, int? darkSeed, Map<...>? lightComponentStyles, Map<...>? darkComponentStyles, ThemeBackground? background, bool clearLightSeed = false, bool clearDarkSeed = false, bool clearBackground = false})`。
  - `ThemeTokens` 新字段 `final Map<ThemePageKind, ThemePageTokens> pages`（默认 `const {}`）+ `copyWith` 增加 `Map<ThemePageKind, ThemePageTokens>? pages` 参数。
  - `bool hasPageOverrides(ThemePageKind page)`：该页存在任一覆盖（含 background）时 true。
  - `ThemeTokens resolveForPage(ThemePageKind page)`：返回合并副本——`light`/`dark` 若非 null 且页面有对应 seed 则 `copyWith(seed: 页面 seed)`；`lightComponentStyles` = `{...全局, ...页面 light 样式}`（页面优先），dark 同理；`background: 页面.background ?? tokens.background`（整段替换语义）；其余字段原样。
  - `ThemeTokens replacePageComponentStyle(ThemePageKind page, ThemeComponentKind kind, ThemeComponentStyle? style, {required bool dark})`：style 为 null 或 `isEmpty` 时从该页该亮度移除，否则写入；无覆盖时创建该页条目。kind 为 `appBar` / `navigation` 时抛 `ArgumentError`（编辑层路由保证不会走到；解析层另有整份拒绝）。
  - `ThemeTokens withPageSeed(ThemePageKind page, int seed, {required bool dark})`：只写该页该亮度的 seed。
  - `ThemeTokens withoutPage(ThemePageKind page)`：删除该页覆盖（无覆盖时返回等值副本）。
  - `static const schema = 4`（`minSchema` 仍为 1）。

- [ ] **Step 1: 写失败测试**（追加到 `test/domain/theme_tokens_test.dart`，沿用文件内已有的构造 JSON 字符串辅助方式）

```dart
group('pages 页面覆盖段', () {
  const base = '''
{
  "schema": 4, "id": "paged", "name": "分页", "version": 1,
  "light": {"seed": "#123E35"}, "dark": {"seed": "#9BD4BD"},
  "componentStyles": {"light": {"card": {"radius": 30}}},
  "pages": {
    "reports": {
      "light": {"seed": "#3557A8"},
      "background": {"image": "reports.png"},
      "componentStyles": {"light": {"card": {"radius": 12}, "reportCard": {"background": "#FF0000"}}}
    }
  }
}
''';
  test('schema 4 解析 pages 并合并覆盖', () {
    final tokens = parseThemeTokens(base);
    expect(tokens.schema, 4);
    expect(tokens.hasPageOverrides(ThemePageKind.reports), isTrue);
    expect(tokens.hasPageOverrides(ThemePageKind.transactions), isFalse);
    final merged = tokens.resolveForPage(ThemePageKind.reports);
    expect(merged.light!.seed, 0xFF3557A8);
    expect(merged.background?.image, 'reports.png'); // 整段替换
    expect(
      merged.lightComponentStyles[ThemeComponentKind.card]!.radius,
      12,
    );
    expect(
      merged.lightComponentStyles[ThemeComponentKind.reportCard]!.background,
      0xFFFF0000,
    );
    // 未覆盖页面与全局完全一致
    final plain = tokens.resolveForPage(ThemePageKind.transactions);
    expect(plain.light!.seed, tokens.light!.seed);
    expect(plain.lightComponentStyles[ThemeComponentKind.card]!.radius, 30);
    expect(plain.background, isNull);
    // 原始 tokens 不被合并污染
    expect(tokens.light!.seed, 0xFF123E35);
    expect(tokens.lightComponentStyles[ThemeComponentKind.card]!.radius, 30);
  });

  test('页面段声明 background 时整段替换全局，未声明沿用全局', () {
    final withGlobal = parseThemeTokens(base.replaceFirst(
      '"light": {"seed": "#123E35"}, "dark": {"seed": "#9BD4BD"},',
      '"light": {"seed": "#123E35"}, "dark": {"seed": "#9BD4BD"},'
          ' "background": {"color": "#101418"},',
    ));
    expect(
      withGlobal.resolveForPage(ThemePageKind.reports).background?.image,
      'reports.png',
    );
    expect(
      withGlobal.resolveForPage(ThemePageKind.reports).background?.color,
      isNull,
    ); // 整段替换：全局 color 不渗入
    expect(
      withGlobal.resolveForPage(ThemePageKind.settings).background?.color,
      0xFF101418,
    ); // 未声明页面沿用全局
  });

  test('replacePageComponentStyle / withPageSeed / withoutPage', () {
    final tokens = parseThemeTokens(base);
    final seeded = tokens.withPageSeed(
      ThemePageKind.transactions,
      0xFF112233,
      dark: false,
    );
    expect(seeded.pages[ThemePageKind.transactions]!.lightSeed, 0xFF112233);
    final styled = seeded.replacePageComponentStyle(
      ThemePageKind.transactions,
      ThemeComponentKind.txnRow,
      const ThemeComponentStyle(radius: 8),
      dark: false,
    );
    expect(
      styled.resolveForPage(ThemePageKind.transactions)
          .lightComponentStyles[ThemeComponentKind.txnRow]!.radius,
      8,
    );
    final cleared = styled.replacePageComponentStyle(
      ThemePageKind.transactions,
      ThemeComponentKind.txnRow,
      const ThemeComponentStyle(),
      dark: false,
    );
    expect(
      cleared.resolveForPage(ThemePageKind.transactions)
          .lightComponentStyles[ThemeComponentKind.txnRow],
      isNull,
    );
    final wiped = styled.withoutPage(ThemePageKind.transactions);
    expect(wiped.hasPageOverrides(ThemePageKind.transactions), isFalse);
    expect(
      tokens.withoutPage(ThemePageKind.settings).pages
          .containsKey(ThemePageKind.settings),
      isFalse,
    );
  });

  test('toJson 往回读保留 pages，空 pages 不写键', () {
    final tokens = parseThemeTokens(base);
    final json = themeTokensToJson(tokens);
    final again = parseThemeTokens(jsonEncode(json));
    expect(
      again.resolveForPage(ThemePageKind.reports)
          .lightComponentStyles[ThemeComponentKind.reportCard]!.background,
      0xFFFF0000,
    );
    expect(again.light!.seed, 0xFF3557A8);
    expect(again.resolveForPage(ThemePageKind.reports).background?.image,
        'reports.png');
    final bare = parseThemeTokens('''
{"schema": 3, "id": "old", "name": "旧包", "version": 1, "light": {"seed": "#123E35"}}
''');
    expect(themeTokensToJson(bare).containsKey('pages'), isFalse);
    for (final page in ThemePageKind.values) {
      expect(bare.hasPageOverrides(page), isFalse);
    }
  });

  test('未知页名、多余键与页面段里的 appBar/navigation 整份拒绝', () {
    expect(
      () => parseThemeTokens(base.replaceFirst('"reports"', '"hidden"')),
      throwsA(isA<ThemeTokensError>()),
    );
    expect(
      () => parseThemeTokens('''
{"schema": 4, "id": "bad", "name": "坏", "version": 1,
 "light": {"seed": "#123E35"},
 "pages": {"reports": {"light": {"seed": "#112233", "primary": "#333333"}}}}
'''),
      throwsA(isA<ThemeTokensError>()),
    );
    for (final kind in ['appBar', 'navigation']) {
      expect(
        () => parseThemeTokens('''
{"schema": 4, "id": "bad2", "name": "坏", "version": 1,
 "light": {"seed": "#123E35"},
 "pages": {"reports": {"componentStyles": {"light": {"$kind": {"radius": 10}}}}}}
'''),
        throwsA(isA<ThemeTokensError>()),
      );
    }
  });
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/domain/theme_tokens_test.dart`
Expected: FAIL（`ThemePageKind`、`pages`、`resolveForPage` 未定义）

- [ ] **Step 3: 实现** `lib/domain/theme/theme_tokens.dart`

- 新增 `ThemePageKind` 枚举与 `ThemePageTokens` 类（签名见 Interfaces）。
- `ThemeTokens`：`schema` 改 4，新增 `pages` 字段与 `copyWith` 参数，实现 `hasPageOverrides` / `resolveForPage` / `replacePageComponentStyle` / `withPageSeed` / `withoutPage`。
- 解析：`_tokenFields` 加 `'pages'`；新增 `_parsePages`——键必须 ∈ 四个页名，页对象 `_rejectUnknown` 只允许 `{'light','dark','componentStyles','background'}`；`light`/`dark` 只允许 `{'seed'}`（`_parseColor`，缺失报 `'pages.<页>.light.seed 不能为空'`）；`componentStyles` 复用 `_parseComponentStyleMap` 并额外拒绝 `appBar` / `navigation` 键（错误信息 `'pages.<页>.componentStyles 不允许覆盖 <kind>'`）；`background` 复用 `_parseBackground`（错误前缀 `pages.<页>`）。
- 序列化：`themeTokensToJson` 加 `if (tokens.pages.isNotEmpty) 'pages': {...}`；子段只写非空项（seed 有值才写 `light`/`dark`，样式表非空才写 `componentStyles`，background 非 null 才写）。

- [ ] **Step 4: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/domain/theme_tokens_test.dart`
Expected: PASS（含原有用例）

- [ ] **Step 5: 提交**

```bash
git add lib/domain/theme/theme_tokens.dart test/domain/theme_tokens_test.dart
git commit -m "feat(theme): 主题包新增 pages 页面覆盖段（种子/样式/背景）"
```

### Task 2: 编辑会话按页写入

**Files:**
- Modify: `lib/ui/theme/theme_edit_session.dart`
- Test: `test/ui/theme_edit_session_test.dart`

**Interfaces:**
- Consumes: Task 1 的 `replacePageComponentStyle` / `withPageSeed` / `withoutPage` / `pages`。
- Produces:
  - `ThemeDraft` 新字段 `final Map<ThemePageKind, Uint8List> pageBackgroundBytes`（默认 `const {}`）；所有 `_commit(ThemeDraft(...))` 构造点都带上 `pageBackgroundBytes: draft.pageBackgroundBytes`。
  - `static const Set<ThemeComponentKind> pageScopedKinds = {assetsCard, card, reportCard, accountRow, txnRow, listTile}`
  - `ThemePageKind get page`（默认 `ThemePageKind.transactions`）、`set page(ThemePageKind page)`（值变化时 notify）。
  - `void updateStyle(...)` 既有签名不变，路由变化：`pageScopedKinds.contains(kind)` 时写 `draft.tokens.replacePageComponentStyle(page, kind, style, dark: ...)`（同步亮度时对反向亮度同样调 `replacePageComponentStyle`），否则走现有全局路径。
  - `void updatePageSeed(int argb)`：写当前亮度页 seed；`syncBrightness` 为真时反向亮度用现有 `_mapColor(color, role: _ColorRole.background, ...)` 求对应 seed 一并写入；coalesce key `'pageSeed'`。
  - `void resetPageOverrides()`：`draft.tokens.withoutPage(page)`，coalesce `'resetPage'`。
  - `void applyImageSeed(int argb)`：亮/暗两套 `ThemePalette` 的 `seed` 都设为该色；全局与所有页面的 `lightComponentStyles` / `darkComponentStyles` 里每个样式的 `background` / `foreground` / `border` 清空（`copyWith(clear: {...})`），清空后 `isEmpty` 的条目移除；页面 `background` 保留不动；coalesce `'imageSeed'`。（原 `ThemeEditorPage._applyImageSeed` + `_withoutColors` 的会话化移植。）
  - `void setBackgroundImage(Uint8List bytes, String resource)`（全局背景）：`tokens.background = (tokens.background ?? const ThemeBackground()).copyWith(image: resource)`，`draft.backgroundBytes = bytes`，coalesce `'background.image'`。
  - `void clearBackgroundImage()`（全局背景）：`tokens.background?.copyWith(clearImage: true, clearScrim: true)`（结果 `image == null` 时整个 background 置 null），`backgroundBytes = null`，coalesce 同 key。
  - `void setPageBackgroundImage(ThemePageKind page, Uint8List bytes, String resource)`：该页 `background = ThemeBackground(image: resource)`（整段替换语义，页面背景独立于全局），`draft.pageBackgroundBytes[page] = bytes`，coalesce `'pageBackground.<page.name>'`。
  - `void clearPageBackgroundImage(ThemePageKind page)`：该页 `background` 置 null（清掉整段，回退全局背景），`draft.pageBackgroundBytes` 移除该页，coalesce 同 key。
  - `bool get pageHasOverrides`：`draft.tokens.hasPageOverrides(page)`。

- [ ] **Step 1: 写失败测试**（追加到 `test/ui/theme_edit_session_test.dart`，沿用文件里构造 `ThemeDraft`/`ThemeEditSession` 的现有辅助；没有样例辅助就补一个最小 `sampleTokens()`：`ThemeTokens(id: 't', name: '样例', version: 1, light: ThemePalette(seed: 0xFF123E35), dark: ThemePalette(seed: 0xFF9BD4BD))`）

```dart
test('页面级组件写进当前页覆盖段，导航写全局段', () {
  final session = ThemeEditSession(
    initial: ThemeDraft(tokens: sampleTokens()),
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
  expect(tokens.lightComponentStyles[ThemeComponentKind.navigation]!.radius, 20);
  expect(tokens.hasPageOverrides(ThemePageKind.transactions), isTrue);
});

test('updatePageSeed 同步亮度时连另一套一起写，resetPageOverrides 清页', () {
  final session = ThemeEditSession(
    initial: ThemeDraft(tokens: sampleTokens()),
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
  expect(session.draft.tokens.hasPageOverrides(ThemePageKind.accounts), isFalse);
});

test('applyImageSeed 重设双端种子并清组件颜色覆盖，页面背景保留', () {
  final base = sampleTokens().copyWith(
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
  final card = session.draft.tokens.lightComponentStyles[ThemeComponentKind.card]!;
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
    initial: ThemeDraft(tokens: sampleTokens()),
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
  expect(session.draft.pageBackgroundBytes[ThemePageKind.transactions],
      isNotNull);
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
    initial: ThemeDraft(tokens: sampleTokens()),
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
```

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_edit_session_test.dart`
Expected: FAIL（`page` / `updatePageSeed` 等未定义）

- [ ] **Step 3: 实现** `theme_edit_session.dart`

按 Interfaces 逐项实现；`updateStyle` 内先判 `pageScopedKinds`，页面分支复用现有 `_syncedStyle` 做亮度同步；`_commit` 的 coalesce 机制不变；所有 `ThemeDraft` 构造点补 `pageBackgroundBytes`。

- [ ] **Step 4: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_edit_session_test.dart`
Expected: PASS

- [ ] **Step 5: 提交**

```bash
git add lib/ui/theme/theme_edit_session.dart test/ui/theme_edit_session_test.dart
git commit -m "feat(theme): 编辑会话按页面路由组件、种子与背景覆盖"
```

### Task 3: 每页 ThemeData 与页面背景

**Files:**
- Create: `lib/ui/theme/page_themes.dart`
- Modify: `lib/app/app.dart`（构造并下发）
- Modify: `lib/ui/pages/home_page.dart`（TabBarView 子项包 `Theme` + 页面背景层）
- Test: `test/ui/page_themes_test.dart`（新建）

**Interfaces:**
- Consumes: Task 1 `resolveForPage`；现有 `buildLedgerThemeWithBackground(brightness, tokens, fontFamily, {backgroundImagePath, backgroundImageBytes, componentImagePaths, componentImageBytes})`。
- Produces:
  - `final class LedgerPageThemes`：构造 `LedgerPageThemes({required this.tokens, this.fontFamily, this.backgroundImagePath, this.backgroundImageBytes, this.componentImagePaths = const {}, this.componentImageBytes = const {}, this.pageBackgroundPaths = const {}, this.pageBackgroundBytes = const {}})`；`tokens` 为 public final（`ThemeTokens?`）；`ThemeData themeFor(ThemePageKind page, Brightness brightness)`——`tokens == null` 时返回全局构建（忽略 page），否则 `tokens.resolveForPage(page)` 构建；背景图参数按页选择：`tokens.pages[page]?.background?.image != null` 时用 `pageBackgroundPaths[page]` / `pageBackgroundBytes[page]`（都没有就不传图片参数），否则用全局 `backgroundImagePath` / `backgroundImageBytes`；`componentImagePaths` / `componentImageBytes` 始终全局参数；按 `'<page.name>-<brightness.name>'` 记忆化。
  - `final class LedgerPageThemeScope extends InheritedWidget`：`const LedgerPageThemeScope({super.key, required this.kind, required this.themes, required super.child})`；`static LedgerPageThemeScope? maybeOf(BuildContext context)`；`updateShouldNotify` 恒 false。（Task 4 的弹层入口消费。）
  - `HomePage` 新参数 `final LedgerPageThemes? pageThemes;`

- [ ] **Step 1: 写失败测试** `test/ui/page_themes_test.dart`

```dart
test('页面种子改变主色，未覆盖页面与全局一致且实例内记忆化', () {
  final tokens = parseThemeTokens('''
{
  "schema": 4, "id": "paged", "name": "分页", "version": 1,
  "light": {"seed": "#123E35"},
  "pages": {"reports": {"light": {"seed": "#3557A8"}}}
}
''');
  final themes = LedgerPageThemes(tokens: tokens);
  final reports = themes.themeFor(ThemePageKind.reports, Brightness.light);
  final txns = themes.themeFor(ThemePageKind.transactions, Brightness.light);
  expect(
    reports.colorScheme.primary.toARGB32(),
    isNot(txns.colorScheme.primary.toARGB32()),
  );
  expect(themes.themeFor(ThemePageKind.reports, Brightness.light), same(reports));
});

test('页面声明背景图时 themeFor 用页面背景参数，未声明用全局', () {
  final tokens = parseThemeTokens('''
{
  "schema": 4, "id": "pagedbg", "name": "分页背景", "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"image": "global.png"},
  "pages": {"reports": {"background": {"image": "reports.png"}}}
}
''');
  final themes = LedgerPageThemes(
    tokens: tokens,
    pageBackgroundPaths: {
      ThemePageKind.reports: '/tmp/reports.png',
    },
  );
  // 断言方式：themeFor 的 scaffoldBackgroundColor 在带图时应为透明；
  // 全局带图也透明，所以这里用 motif 扩展区分——
  final reports = themes.themeFor(ThemePageKind.reports, Brightness.light);
  final settings = themes.themeFor(ThemePageKind.settings, Brightness.light);
  expect(
    (reports.extension<LedgerMotif>() as LedgerMotif).imagePath,
    '/tmp/reports.png',
  );
  expect(
    (settings.extension<LedgerMotif>() as LedgerMotif).imagePath,
    isNull,
  ); // settings 未声明页面背景：图片参数不传（编辑态由全局字节兜底的场景在 app 层接线）
});
```

（`LedgerMotif` 的字段名以 `lib/ui/theme/ledger_theme.dart` 现有定义为准：若图片路径字段不叫 `imagePath`，用其真实 getter 名改写断言，断言语义不变——页面声明的图片路径进 motif，未声明页面不传。）

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/page_themes_test.dart`
Expected: FAIL（`LedgerPageThemes` 不存在）

- [ ] **Step 3: 实现** `page_themes.dart` + 接线

- 新建 `lib/ui/theme/page_themes.dart`：`LedgerPageThemes`（缓存 map 放实例字段）+ `LedgerPageThemeScope`。
- `app.dart` build：用同一组参数（`active?.draft.tokens ?? _tokens`、`_fontFamily`、全局背景与组件图参数，页面背景参数先传 `const {}`——Task 5 才接线真实路径）构造 `final pageThemes = LedgerPageThemes(...)`，传给 `HomePage(pageThemes: pageThemes, ...)`。
- `home_page.dart`：把现有 TabBarView children 的四个 widget 抽成 `Widget _pageBody(int index)`（内容原样搬移）；`Widget _pageKind(int i) => ThemePageKind.values[i];` 子项改为：

```dart
Widget _themedPage(int i) {
  final themes = widget.pageThemes;
  final kind = ThemePageKind.values[i];
  final inner = themes == null
      ? _pageBody(i)
      : Theme(
          data: themes.themeFor(kind, Theme.of(context).brightness),
          child: LedgerPageThemeScope(
            kind: kind,
            themes: themes,
            child: _pageBody(i),
          ),
        );
  // 页面声明了自己的背景时，在页面 Theme 内画自己的背景层；
  // 没声明沿用 app 层的全局背景，不叠画。
  final declaresBackground =
      themes?.tokens?.pages[kind]?.background != null;
  return declaresBackground
      ? Theme(
          data: themes!.themeFor(kind, Theme.of(context).brightness),
          child: LedgerBackdrop(child: LedgerPageThemeScope(kind: kind, themes: themes, child: _pageBody(i))),
        )
      : inner;
}
```

（实现时把上面示意整理成单一构造：Theme 包 LedgerBackdrop 再包 Scope，条件只决定是否插 LedgerBackdrop；TabBarView children 用 `_themedPage(i)`。普通模式 scaffold 级 `_withBackdrop` 维持现状——全局背景仍由 app 层 builder 画。）

- [ ] **Step 4: 跑测试确认通过 + 相关既有 UI 测试不回归**

Run: `/home/tutu/flutter/bin/flutter test test/ui/page_themes_test.dart test/ui/theme_tokens_apply_test.dart test/ui/home_page_test.dart test/ui/settings_page_test.dart`
Expected: PASS

- [ ] **Step 5: 提交**

```bash
git add lib/ui/theme/page_themes.dart lib/app/app.dart lib/ui/pages/home_page.dart test/ui/page_themes_test.dart
git commit -m "feat(theme): 四个主页签各自应用页面合并主题与页面背景"
```

### Task 4: 页面触发的弹窗/弹层用页面配置

**Files:**
- Modify: `lib/ui/theme/page_themes.dart`（弹层入口 helper）
- Modify（调用点清扫，全部位于四个主页签内容树）: `lib/ui/pages/home_page.dart`、`lib/ui/pages/report_page.dart`、`lib/ui/pages/settings_page.dart`、`lib/ui/widgets/txns_view.dart`、`lib/ui/widgets/accounts_view.dart`、`lib/ui/widgets/txn_detail_sheet.dart`、`lib/ui/widgets/reconciliation_todo_sheet.dart`、`lib/ui/widgets/payment_path_sheet.dart`、`lib/ui/widgets/manual_merge_sheet.dart`、`lib/ui/widgets/merge_candidate_sheet.dart`、`lib/ui/widgets/wechat_transfer_sheet.dart`、`lib/ui/widgets/transfer_mark_dialog.dart`、`lib/ui/widgets/add_txn_dialog.dart`、`lib/ui/widgets/add_open_item_dialog.dart`、`lib/ui/widgets/add_account_dialog.dart`、`lib/ui/widgets/balance_dialog.dart`、`lib/ui/widgets/party_picker.dart`、`lib/ui/widgets/capture_status_card.dart`
- Test: `test/ui/page_dialog_theme_test.dart`（新建）

**Interfaces:**
- Consumes: Task 3 的 `LedgerPageThemeScope` / `LedgerPageThemes.themeFor`。
- Produces（`lib/ui/theme/page_themes.dart` 内新增）:
  - `Future<T?> showLedgerDialog<T>({required BuildContext context, required Widget Function(BuildContext) builder, bool barrierDismissible = true, Color? barrierColor, String? barrierLabel, bool useSafeArea = true, bool useRootNavigator = true, RouteSettings? routeSettings})`：`LedgerPageThemeScope.maybeOf(context)` 非 null 时用 `showDialog`，builder 先经 `_pageThemeBuilder(context, builder)` 包页面 `Theme`；scope 为 null 时等价原 `showDialog`。
  - `Future<T?> showLedgerModalBottomSheet<T>({required BuildContext context, required Widget Function(BuildContext) builder, ...其余参数透传 showModalBottomSheet 常用项（backgroundColor/isScrollControlled/shape 等，以调用点实际用到的为准）})`：同上包装规则。
  - 二级路由与其内部嵌套弹层不改（scope 自然为 null）。

- [ ] **Step 1: 写失败测试** `test/ui/page_dialog_theme_test.dart`

```dart
testWidgets('页面作用域内弹窗带页面主题色，作用域外保持全局', (tester) async {
  final tokens = parseThemeTokens('''
{
  "schema": 4, "id": "dlg", "name": "弹层", "version": 1,
  "light": {"seed": "#123E35"},
  "pages": {"reports": {"light": {"seed": "#3557A8"}}}
}
''');
  final themes = LedgerPageThemes(tokens: tokens);
  Color? capturedPrimary;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (pageContext) => LedgerPageThemeScope(
          kind: ThemePageKind.reports,
          themes: themes,
          child: Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showLedgerDialog(
                  context: pageContext,
                  builder: (dialogContext) => AlertDialog(
                    title: Text('t'),
                    actions: [
                      TextButton(
                        onPressed: () {
                          capturedPrimary = Theme.of(dialogContext)
                              .colorScheme
                              .primary
                              .toARGB32();
                          Navigator.of(dialogContext).pop();
                        },
                        child: const Text('ok'),
                      ),
                    ],
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('ok'));
  await tester.pumpAndSettle();
  final global = themes.themeFor(ThemePageKind.transactions, Brightness.light)
      .colorScheme.primary.toARGB32();
  expect(capturedPrimary, isNot(global));
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/page_dialog_theme_test.dart`
Expected: FAIL（`showLedgerDialog` 未定义）

- [ ] **Step 3: 实现 helper + 调用点清扫**

- 在 `page_themes.dart` 实现两个入口（签名见 Interfaces）。
- 对 Files 列出的每个文件：`showDialog(` → `showLedgerDialog(`、`showModalBottomSheet(` → `showLedgerModalBottomSheet(`（import 补 `page_themes.dart`；参数原样透传）。**二级路由页面（import / password_book / categories / bill_archive / open_items / receivable_parties / account_detail / page_extension_manage）与其内部弹层一律不改**；页面弹层内部再嵌套弹出的调用点也不改（全局兜底，见 Global Constraints）。

- [ ] **Step 4: 跑测试确认通过 + 被清扫页面的既有测试不回归**

Run: `/home/tutu/flutter/bin/flutter test test/ui/page_dialog_theme_test.dart test/ui/home_page_test.dart test/ui/accounts_view_test.dart test/ui/settings_page_test.dart test/ui/report_page_test.dart`
Expected: PASS（`report_page_test.dart` 若不存在则以 `flutter test test/ui` 对应页面测试替代）

- [ ] **Step 5: 提交**

```bash
git add lib/ui/theme/page_themes.dart lib/ui/pages/home_page.dart lib/ui/pages/report_page.dart lib/ui/pages/settings_page.dart lib/ui/widgets/ test/ui/page_dialog_theme_test.dart
git commit -m "feat(theme): 页面触发的弹窗与弹层使用所在页配色"
```

### Task 5: 页面背景图持久化（store/service/app）

**Files:**
- Modify: `lib/ports/theme_extensions.dart`、`lib/application/usecases/theme_extensions.dart`、`lib/infra/theme/theme_extension_store.dart`、`lib/app/app.dart`
- Test: `test/infra/theme_extension_store_test.dart`（扩展）

**Interfaces:**
- Consumes: Task 1 的 `pages[].background.image` 声明。
- Produces:
  - `ThemeEntry` 新字段 `final Map<ThemePageKind, String> pageBackgroundPaths`（默认 `const {}`）。
  - `ThemeExtensionRepository.importTheme` 新可选参数 `Map<ThemePageKind, Uint8List> pageBackgroundImages = const {}`；`_writeTheme` 对应参数。
  - `ThemeExtensionService.importTheme` 透传该参数；新方法 `Map<ThemePageKind, String> pageBackgroundPathsOf(String? id)`（模式同 `componentImagePathsOf`）。
  - store 行为：
    - `importTheme`（JSON 路径）：`tokens.pages` 里声明了 `background.image` 的页必须出现在 `pageBackgroundImages`（缺 → `'带页面背景图的主题请导入 zip 主题包'`）；`pageBackgroundImages` 里有声明没有的页 → `'主题没有声明页面背景图 <页名>'`；字节超 4MB → `'页面背景图超过 4MB'`；扩展名与声明不符 → `'页面背景图格式与声明不一致'`。
    - `importPack`（zip 路径）：按声明名从 zip 根读页面背景图（缺 → `'主题包缺少页面背景图 <name>'`，超限/格式不符错误文案同现有全局/组件图规则）；随 `_writeTheme` 落盘。
    - `_writeTheme`：每页写 `<id>_page_<页名>.<ext>`（tmp+rename，模式同组件图）；该页本轮无字节时删除旧文件（`_deletePageBackgrounds(id, keep: …)`）。
    - `load/_entryFromText`：`pageBackgroundPaths` 用 `_pageBackgroundPathsFor(tokens)` 填充；`deleteImported` 清理页面背景文件；`exportFile` 把页面背景图按声明名加进 zip。
  - `app.dart`：
    - 状态新增 `Map<ThemePageKind, String> _pageBackgroundPaths = const {}`；`_load` 与 `_changeThemePack`（含失败回滚）读写它（`data.themePacks?.pageBackgroundPathsOf(id) ?? const {}`）。
    - `_startThemeEdit`：把现有页面背景文件读进 `pageBackgroundBytes`（`ThemeDraft` 新字段，文件丢失时把对应页的 `background` 声明从 tokens 里去掉——模式同现有全局/组件图处理）。
    - `_confirmThemeEdit`：`importTheme(..., pageBackgroundImages: draft.pageBackgroundBytes)`。
    - `LedgerPageThemes` 构造补 `pageBackgroundPaths: _pageBackgroundPaths`（编辑中为 `const {}`，靠 draft 字节兜底的分支已在 `themeFor` 内处理：页面声明了图而 path 缺失时用 `pageBackgroundBytes`）。

- [ ] **Step 1: 写失败测试**（扩展 `test/infra/theme_extension_store_test.dart`，沿用该文件现有的临时目录与 JSON 夹具构造方式）

```dart
test('importTheme 页面背景图：声明必须带字节，字节必须带声明', () async {
  final store = …// 沿用文件内现有 store 构造辅助
  final result = await store.importTheme(jsonWithPageBackground);
  expect(result.error, '带页面背景图的主题请导入 zip 主题包');
  final result2 = await store.importTheme(
    jsonWithPageBackground,
    pageBackgroundImages: {
      ThemePageKind.transactions: Uint8List.fromList([1]),
    },
  );
  expect(result2.error, '主题没有声明页面背景图 reports');
  final ok = await store.importTheme(
    jsonWithPageBackground,
    pageBackgroundImages: {
      ThemePageKind.reports: pngBytes,
    },
  );
  expect(ok.error, isNull);
  final entry = ok.catalog.entries.firstWhere((e) => e.id == 'pagedbg');
  expect(entry.pageBackgroundPaths[ThemePageKind.reports], isNotNull);
  expect(File(entry.pageBackgroundPaths[ThemePageKind.reports]!).existsSync(), isTrue);
});
```

（夹具常量 `jsonWithPageBackground` = schema 4 主题，`pages.reports.background.image = "reports.png"`；`pngBytes` 用 `test/fixtures/test_images.dart` 的 `solidRedPng` 或该测试文件现有 PNG 夹具；文件内已有 zip/导入用例的写法直接复用。）再补两条：zip 导入带页面背景图的包成功且路径可读、`deleteImported` 后文件被清理。

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/infra/theme_extension_store_test.dart`
Expected: FAIL（新参数/字段不存在）

- [ ] **Step 3: 实现**

按 Interfaces 逐层实现（ports → service → store → app）。store 内文件命名与清理函数仿照现有 `_backgroundFileFor` / `_deleteBackgrounds` 写 `_pageBackgroundFileFor(id, kind, ext)` / `_deletePageBackgrounds`。

- [ ] **Step 4: 跑测试确认通过 + 主题相关测试不回归**

Run: `/home/tutu/flutter/bin/flutter test test/infra/theme_extension_store_test.dart test/ui/theme_pack_wysiwyg_test.dart test/ui/background_image_test.dart test/ui/theme_editor_background_test.dart`
Expected: PASS（若 `background_image_test` / `theme_editor_background_test` 在 Task 8 前仍存在且依赖旧签名，以实际报错为准同步最小适配——它们测试的旧入口在 Task 8/9 才删除，这里只保证编译与语义不破坏）

- [ ] **Step 5: 提交**

```bash
git add lib/ports/theme_extensions.dart lib/application/usecases/theme_extensions.dart lib/infra/theme/theme_extension_store.dart lib/app/app.dart test/infra/theme_extension_store_test.dart
git commit -m "feat(theme): 页面背景图随主题包存取"
```

### Task 6: 编辑态预览改卡片流

**Files:**
- Modify: `lib/ui/widgets/theme_edit_preview.dart`（重写）
- Modify: `lib/ui/pages/home_page.dart`（编辑分支）
- Test: `test/ui/theme_edit_preview_test.dart`（新建）

**Interfaces:**
- Consumes: Task 2 `session.page` setter、Task 3 页面 Theme 与 `_themedPage`。
- Produces:
  - `ThemeEditPreview` 新签名：`const ThemeEditPreview({super.key, required ThemeEditSession session, required List<Widget> pages, required int initialPage, required ValueChanged<int> onPageChanged, required Widget chrome, required Widget panel})`。内部：`PageController(viewportFraction: 0.94, initialPage: initialPage)`；`onPageChanged` 先 `session.page = ThemePageKind.values[index]` 再回调 `onPageChanged(index)`；页面项 `IgnorePointer` 冻结；carousel 上层叠 `GestureDetector(onTapUp, behavior: translucent)` 做 `session.select(session.targetAt(...))`；保留 chrome 行与选中提示文案行（未选中文案改为「点组件调样式，左右滑动换页」）。
  - 删除 `_PageStrip` / `_PageThumb` / `_MiniPage` / `_PreviewPage` / FittedBox 缩放逻辑与 `_pageTitles`。
  - `home_page.dart` 编辑分支：不再把整个 scaffold 交给 preview，而是：

```dart
ThemeEditPreview(
  session: editSession,
  pages: [
    for (var i = 0; i < _tabs.length; i++)
      _withBackdrop(
        context,
        Scaffold(
          appBar: _buildAppBar(context, todos, unreadTodos),
          body: _themedPage(i), // Task 3 产物：页面 Theme + 页面背景 + Scope
        ),
      ),
  ],
  initialPage: _tabs.index,
  onPageChanged: (index) => _tabs.animateTo(index),
  chrome: ThemeEditChrome(...同现状...),
  panel: ThemeEditPanel(session: editSession, device: widget.device),
)
```

编辑态不渲染底部导航栏与 FAB；`onPageChanged` 用 `_tabs.animateTo` 保持退出后普通模式页序一致（TabBarView 与 PageView 不并存，无双重通知问题）。

- [ ] **Step 1: 写失败测试** `test/ui/theme_edit_preview_test.dart`

构造方式参考 `test/ui/theme_editor_background_test.dart` 的 `RecordingThemeRepository` + `ThemeExtensionService` + `ThemeEditScope` 包裹（或直接构造 `ThemeEditSession` 包 `ThemeEditScope`）：

```dart
testWidgets('预览是卡片流：无缩略图条，滑动换页并同步 session.page', (tester) async {
  tester.view.physicalSize = const Size(800, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final session = ThemeEditSession(
    initial: ThemeDraft(tokens: sampleTokens()),
    editingBrightness: Brightness.light,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: ThemeEditScope(
        notifier: session,
        child: ThemeEditPreview(
          session: session,
          pages: [for (final _ in ThemePageKind.values) const SizedBox.expand()],
          initialPage: 0,
          onPageChanged: (index) => changed.add(index),
          chrome: const SizedBox.shrink(),
          panel: const SizedBox.shrink(),
        ),
      ),
    ),
  );
  expect(find.byKey(const ValueKey('theme-edit-page-strip')), findsNothing);
  expect(session.page, ThemePageKind.transactions);
  await tester.fling(find.byType(PageView), const Offset(-400, 0), 600);
  await tester.pumpAndSettle();
  expect(session.page, ThemePageKind.accounts);
  expect(changed, [1]);
});

testWidgets('点按 carousel 命中登记目标选中组件', (tester) async {
  // pages[0] 放一个 ThemeEditTarget(kind: card)（内容固定尺寸 SizedBox），
  // pump 后用 tester.getRect 拿其全局中心，tapAt 触发 overlay 的 onTapUp，
  // 断言 session.selected == ThemeComponentKind.card。
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_edit_preview_test.dart`
Expected: FAIL（新签名/行为不存在）

- [ ] **Step 3: 实现** `theme_edit_preview.dart` 重写 + `home_page.dart` 编辑分支

按 Interfaces 实现；普通分支 TabBarView children 已在 Task 3 改为 `_themedPage(i)`，本任务只动编辑分支。

- [ ] **Step 4: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_edit_preview_test.dart test/ui/theme_edit_target_test.dart test/ui/theme_edit_session_test.dart`
Expected: PASS

- [ ] **Step 5: 提交**

```bash
git add lib/ui/widgets/theme_edit_preview.dart lib/ui/pages/home_page.dart test/ui/theme_edit_preview_test.dart
git commit -m "feat(theme): 编辑态改为真实尺寸卡片流预览"
```

### Task 7: 可编辑元素抖动 + 目标高亮收敛

**Files:**
- Create: `lib/ui/widgets/theme_edit_jiggle.dart`
- Modify: `lib/ui/widgets/theme_edit_target.dart`
- Modify: `lib/ui/widgets/theme_edit_preview.dart`（挂 scope 与 controller）
- Test: `test/ui/theme_edit_target_test.dart`（更新）、`test/ui/theme_edit_preview_test.dart`（补断言）

**Interfaces:**
- Produces:
  - `final class ThemeEditJiggle extends InheritedWidget`：`const ThemeEditJiggle({super.key, required AnimationController controller, required super.child})`；`static ThemeEditJiggle? maybeOf(BuildContext context)`；`updateShouldNotify` 恒 false。
  - `_ThemeEditTargetState.build` 编辑态行为：`session.selected == kind` → 保留现有强调色描边（2px），不再渲染角标文字；未选中 → 无描边、无角标，内容包 `AnimatedBuilder(animation: jiggle.controller)` + `Transform.rotate(angle: sin(controller.value * 2 * pi + phase) * 0.02)`，`phase = kind.index * 0.9`；scope 为 null（非编辑态）时维持现状直接返回 child。嵌套目标（`_InsideTarget` 内层）只做样式、不参与旋转的逻辑不变。
  - `ThemeEditPreview` state：`TickerProviderStateMixin`，创建 `AnimationController(vsync: this, duration: 600ms)..repeat()`，整个 Stack 包 `ThemeEditJiggle(controller: _jiggle, child: ...)`；dispose 释放。

- [ ] **Step 1: 更新测试**

`test/ui/theme_edit_target_test.dart`：删除对角标文字（`componentKindLabels` 文案）的断言；新增「编辑态未选中目标存在 Transform.rotate、选中目标不存在」的断言（自建带 `TickerProviderStateMixin` 的测试 harness 提供 controller，`controller.value = 0.25` 后 pump，比较两个 kind 的目标树里 `Transform.rotate` 的有无与 `transform` 是否恒等矩阵）。

`test/ui/theme_edit_preview_test.dart` 补：pump 后 `find.byType(ThemeEditJiggle)` findsOneWidget。

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_edit_target_test.dart test/ui/theme_edit_preview_test.dart`
Expected: FAIL（`ThemeEditJiggle` 未定义/角标断言仍在）

- [ ] **Step 3: 实现**

按 Interfaces 实现 `theme_edit_jiggle.dart`，改 `theme_edit_target.dart` 的编辑态分支（去掉角标 Stack、描边只在选中时画），preview 挂 scope。

- [ ] **Step 4: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_edit_target_test.dart test/ui/theme_edit_preview_test.dart`
Expected: PASS

- [ ] **Step 5: 提交**

```bash
git add lib/ui/widgets/theme_edit_jiggle.dart lib/ui/widgets/theme_edit_target.dart lib/ui/widgets/theme_edit_preview.dart test/ui/theme_edit_target_test.dart test/ui/theme_edit_preview_test.dart
git commit -m "feat(theme): 编辑态组件 iOS 式抖动并精简高亮"
```

### Task 8: 面板「本页」卡片（种子色 / 本页背景 / 全局背景 / 重置）

**Files:**
- Modify: `lib/ui/widgets/theme_edit_panel.dart`
- Test: `test/ui/theme_edit_panel_test.dart`（新建，替代删除的 `theme_editor_background_test.dart`）

**Interfaces:**
- Consumes: Task 2 的 `updatePageSeed` / `resetPageOverrides` / `applyImageSeed` / `setBackgroundImage` / `setPageBackgroundImage` / `clearPageBackgroundImage` / `pageHasOverrides`；`imagePaletteFromBytes`（`lib/ui/theme/image_palette_io.dart`）；`backgroundResourceName`（`lib/domain/theme/image_resource.dart`）。
- Produces:
  - `_kindPicker` / `_inPlaceKinds` 删除；`selected == null` 时渲染 `_PageCard`：
    - 标题「本页：<页名>」（页名映射 `transactions→流水`、`accounts→账户`、`reports→报表`、`settings→设置`）。
    - 种子色板：`const _presetSeeds = [0xFF123E35, 0xFF3557A8, 0xFF7B4DAB, 0xFFB3472E, 0xFF2E6E4E, 0xFF8A6D3B, 0xFF37474F, 0xFF5D4037]`，每项圆形色块（48px，`ValueKey('theme-page-seed-<index>')`），当前生效 seed（`tokens.pages[page]` 对应亮度 seed ?? 全局 palette seed）带选中描边；点按 → `session.updatePageSeed(argb)`。
    - 「本页背景图」行：预览缩略（页面 `ThemeBackground.image` 或 draft 页面字节）+ 选择/更换/清除 → `session.setPageBackgroundImage(page, bytes, resource)` / `clearPageBackgroundImage(page)`；选择走 `device.pickBackgroundImage()`，4MB 上限校验与格式校验同现有 `_pickImage`。
    - 「全局背景图」行：同布局，操作走 `session.setBackgroundImage` / `clearBackgroundImage`；设置成功后调 `imagePaletteFromBytes`，取色非空则 `session.applyImageSeed(colors.first)` 并 SnackBar「已按图片配色重设整套颜色，组件级颜色覆盖已清空」（空则仅设全局背景图）。
    - 「重置本页」TextButton（`ValueKey('theme-page-reset')`），`!session.pageHasOverrides` 时禁用；点按 → `session.resetPageOverrides()`。
  - 选中组件后的 `_controls` 分支保持不变（写入路由由 session 决定）。

- [ ] **Step 1: 写失败测试** `test/ui/theme_edit_panel_test.dart`

fixture 复用 `test/fixtures/test_images.dart` 的 `solidGrayPng` 与 `theme_editor_background_test.dart` 里的 `FakeDeviceBridge`（搬到本文件或公共 fixtures，`pickedBackgroundImage` 设为 `solidGrayPng`）：

```dart
testWidgets('全局背景图入口：字节入草稿、种子变灰、组件颜色覆盖被清', (tester) async {
  // session 初始 tokens 带 lightComponentStyles card background；pick 返回 solidGrayPng；
  // pump ThemeEditScope + ThemeEditPanel（device: fake）；未选中态点全局背景行的 '选'；
  // 断言 session.draft.backgroundBytes 非空、tokens.light!.seed == 0xFF808080、
  // card.background 为 null、radius 等非颜色字段保留。
});

testWidgets('本页背景图入口只写当前页，全局背景不动', (tester) async {
  // 在 reports 页（session.page = reports）点本页背景行 '选'；
  // 断言 tokens.pages[reports].background.image 非空、tokens.background 仍为 null、
  // draft.pageBackgroundBytes[reports] 非空。
});

testWidgets('种子色板点按写页面覆盖，重置本页清空且按钮禁用态正确', (tester) async {
  // 点 'theme-page-seed-1' → tokens.pages[transactions].lightSeed == _presetSeeds[1]；
  // 'theme-page-reset' 可点 → 清空后按钮 disabled（Widget.isEnabled 断言）。
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_edit_panel_test.dart`
Expected: FAIL

- [ ] **Step 3: 实现** `theme_edit_panel.dart`

按 Interfaces 重写未选中分支；背景图取色为 async（`imagePaletteFromBytes`），在按钮回调里 `await` 后再操作 session。

- [ ] **Step 4: 删除旧测试文件**

```bash
git rm test/ui/theme_editor_background_test.dart
```

（其用例语义已由本任务新文件 + Task 2 的 session 测试覆盖；Task 5 Step 4 若为它做过最小适配，本步一并移除。）

- [ ] **Step 5: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_edit_panel_test.dart test/ui/theme_edit_session_test.dart test/domain/image_palette_test.dart`
Expected: PASS

- [ ] **Step 6: 提交**

```bash
git add lib/ui/widgets/theme_edit_panel.dart test/ui/theme_edit_panel_test.dart
git commit -m "feat(theme): 编辑面板提供本页种子、本页与全局背景、重置本页"
```

### Task 9: 入口收敛 + 捏合开关

**Files:**
- Modify: `lib/ports/ui_prefs.dart`、`lib/infra/store/file_ui_prefs_store.dart`、`lib/application/usecases/ui_prefs.dart`
- Modify: `lib/ui/pages/settings_page.dart`、`lib/ui/pages/home_page.dart`、`lib/ui/pages/theme_pack_page.dart`、`lib/ui/widgets/theme_pack_card.dart`
- Test: `test/application/ui_prefs_test.dart`、`test/ui/settings_page_test.dart`、`test/ui/theme_pack_page_test.dart`、`test/ui/home_page_test.dart`

**Interfaces:**
- Consumes: Task 2/6/8 的编辑态（`_startThemeEdit` 链路已有）。
- Produces:
  - `UiPrefsStore` 接口新增：`Future<bool> loadPinchToEditEnabled()`（缺省 true）、`Future<void> savePinchToEditEnabled(bool enabled)`；`FileUiPrefsStore` 与文件内内存实现都实现（存储键 `'pinchToEditEnabled'`，布尔，缺 true）。
  - `UiPrefsUseCase`：字段 `_pinchToEditEnabled = true`；`load()` 里读取；`bool get pinchToEditEnabled`；`Future<void> setPinchToEditEnabled(bool enabled)`（先存后改内存，与现有 set 系列风格一致，不做回滚）。
  - `SettingsPage` 新参数 `final VoidCallback? onStartThemeEdit;`；外观分组 `ThemePackCard` 之后加开关卡：`LedgerGlassCard` + `LedgerListTile`（`key: ValueKey('settings-pinch-toggle')`，标题「捏合进入外观编辑」，副标题「两指捏合屏幕进入编辑」，trailing `Switch`）→ `uiPrefs.setPinchToEditEnabled`。
  - `ThemePackCard` 新参数 `final VoidCallback? onCustomize;`，透传给 `ThemePackPage`。
  - `ThemePackPage` 新参数 `final VoidCallback? onCustomize;`；`_openEditor` 改为 `_customize`：`onCustomize == null` 时 SnackBar「当前环境不支持自定义主题」；否则 `Navigator.of(context).pop(); widget.onCustomize!();`。tile 副标题改为「进入全屏编辑，逐页调整配色与组件样式」。
  - `HomePage`：给 `SettingsPage` 传 `onStartThemeEdit: widget.onStartThemeEdit`；`ThemePackCard(onCustomize: widget.onStartThemeEdit, ...)`；编辑入口按钮删除（`theme-edit-entry` IconButton 整段移除）；捏合包裹改为：

```dart
final pinchEnabled = widget.uiPrefs?.pinchToEditEnabled ?? true;
if (editSession == null) {
  final scaffold = ...; // 现有 scaffold
  return pinchEnabled
      ? PinchToEditDetector(onPinch: _enterThemeEdit, child: scaffold)
      : scaffold;
}
```

- [ ] **Step 1: 写失败测试**

`test/application/ui_prefs_test.dart`（沿用现有 store/usecase 测试构造）：

```dart
test('pinchToEditEnabled 默认开、可关并可持久化', () async {
  final prefs = UiPrefsUseCase(store: store);
  await prefs.load();
  expect(prefs.pinchToEditEnabled, isTrue);
  await prefs.setPinchToEditEnabled(false);
  final again = UiPrefsUseCase(store: store);
  await again.load();
  expect(again.pinchToEditEnabled, isFalse);
});
```

`test/ui/settings_page_test.dart`：外观分组断言后补——pump 现有设置页，`find.byKey(const ValueKey('settings-pinch-toggle'))` findsOneWidget，点 Switch 后 `uiPrefs.pinchToEditEnabled` 为 false。

`test/ui/home_page_test.dart`（沿用该文件现有 pump HomePage 的夹具）：`uiPrefs.pinchToEditEnabled == true` 时 `find.byType(PinchToEditDetector)` findsOneWidget；置 false 再 pump 后 findsNothing（同时确认 `theme-edit-entry` 按钮在两种状态下都 findsNothing）。

`test/ui/theme_pack_page_test.dart`：把「自定义主题」用例从打开 `ThemeEditorPage` 改为：传 `onCustomize` 记录调用，点 `theme-pack-custom` 后断言回调被调且页面已 pop（`find.byType(ThemePackPage)` findsNothing）。

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/application/ui_prefs_test.dart test/ui/settings_page_test.dart test/ui/theme_pack_page_test.dart test/ui/home_page_test.dart`
Expected: FAIL

- [ ] **Step 3: 实现**

按 Interfaces 逐文件实现；`home_page.dart` 同时完成「删右上角按钮」与「条件捏合」。

- [ ] **Step 4: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/application/ui_prefs_test.dart test/ui/settings_page_test.dart test/ui/theme_pack_page_test.dart test/ui/home_page_test.dart`
Expected: PASS

- [ ] **Step 5: 提交**

```bash
git add lib/ports/ui_prefs.dart lib/infra/store/file_ui_prefs_store.dart lib/application/usecases/ui_prefs.dart lib/ui/pages/settings_page.dart lib/ui/pages/home_page.dart lib/ui/pages/theme_pack_page.dart lib/ui/widgets/theme_pack_card.dart test/application/ui_prefs_test.dart test/ui/settings_page_test.dart test/ui/theme_pack_page_test.dart test/ui/home_page_test.dart
git commit -m "feat(theme): 编辑入口收敛为捏合与主题包入口，捏合可开关"
```

### Task 10: 删除独立编辑器 + 全量回归

**Files:**
- Delete: `lib/ui/pages/theme_editor_page.dart`、`test/ui/theme_editor_page_test.dart`
- Modify: `TODO.md`（外观相关条目补一行「捏合编辑收敛 + 页面级覆盖 + 页面背景」）
- Test: 全量

**Interfaces:**
- Consumes: 前 9 个任务全部产物。
- Produces: 干净的全量绿测试 + analyze；`grep -r "theme_editor_page\|ThemeEditorPage" lib test` 无结果。

- [ ] **Step 1: 删除文件与残留引用**

```bash
git rm lib/ui/pages/theme_editor_page.dart test/ui/theme_editor_page_test.dart
grep -rn "ThemeEditorPage\|theme_editor_page" lib test --include=*.dart
```

有残留引用的逐个清掉（`theme_pack_page.dart` 的 import 与 `_openEditor` 已在 Task 9 移除）。

- [ ] **Step 2: 全量测试 + analyze**

Run: `/home/tutu/flutter/bin/flutter test && /home/tutu/flutter/bin/flutter analyze`
Expected: 全部 PASS；`No issues found!`

- [ ] **Step 3: TODO.md 补记**

在外观/主题相关小节加一行：捏合进入编辑（设置可关）、预览为卡片流、`pages` 页面级覆盖与页面背景跟主题包走、页面触发的弹层用页面配色。

- [ ] **Step 4: 提交**

```bash
git add -A
git commit -m "refactor(theme): 移除独立主题编辑器，编辑能力收进捏合态"
```

- [ ] **Step 5（可选，真机冒烟）**

按 AGENTS.md 用 `tool/install_android.sh` 装到荣耀调试机：捏合进入编辑 → 滑到报表页改种子色与本页背景 → 确认保存 → 验证报表页配色与背景独立、其余页不变、报表页弹筛选带页面配色、重启后仍在。
