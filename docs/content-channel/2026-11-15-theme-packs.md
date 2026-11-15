# 外部主题包 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让用户导入、预览、应用、分享外部主题包，默认外观不变，不引入账号、鉴权或网络依赖。

**Architecture:** 领域层用纯 Dart 解析主题 token（颜色存 ARGB int，不依赖 Flutter）；infra 把主题包落在应用私有目录并复用 `DeviceBridge` 的文件选择与分享；app 层把当前选择的 token 传给 `buildLedgerTheme`；设置页负责导入、预览、切换与导出。

**Tech Stack:** Flutter Material 3、Dart、`dart:io`（仅 infra / ui）、`flutter_test`。不新增依赖。

**Spec:** `docs/content-channel/2026-11-15-content-channel-design.md`

## Global Constraints

- 不改账本、采集、解析与合并逻辑；主题只影响展示。
- 不传 token 时 `buildLedgerTheme()` 的输出必须与当前完全一致。
- 不引入账号、网络、支付、鉴权、运行时字体或新依赖。
- 主题 schema 1，单文件 ≤ 32 KB，未知字段整份拒绝。
- 不校验来源、不签名；允许用户自由分享主题文件。
- `lib/domain` 与 `lib/ports` 不得 import `package:flutter/*` 或 `dart:io`（由 `test/boundary/imports_test.dart` 守卫）。
- 文件选择与分享走现有 `DeviceBridge.pickJsonFile` / `shareFile`；写入路径必须在应用私有目录内。
- 每个任务结束提交一次，但不推送。

## File Structure

**新增：**

- `lib/domain/theme/theme_tokens.dart`：主题包模型、校验、解析与序列化。纯 Dart。
- `lib/ports/theme_extensions.dart`：主题包仓库端口与管理视图模型。
- `lib/application/usecases/theme_extensions.dart`：加载、导入、删除、export、按 id 取 token。
- `lib/infra/theme/theme_extension_store.dart`：内置资源 + 私有目录读写。
- `lib/ui/pages/theme_pack_page.dart`：主题列表、预览、导入、分享、恢复默认。
- `lib/ui/widgets/theme_pack_card.dart`：设置页入口卡。
- `assets/themes/paper.json`、`assets/themes/night.json`：随包内置的示例主题。
- `test/domain/theme_tokens_test.dart`、`test/ui/theme_tokens_apply_test.dart`、`test/infra/theme_extension_store_test.dart`、`test/application/theme_extensions_test.dart`、`test/ui/theme_pack_page_test.dart`、`test/boundary/theme_usage_test.dart`。

**修改：**

- `lib/ui/theme/ledger_theme.dart`：`buildLedgerTheme` 接受 token。
- `lib/ui/pages/home_page.dart`、`lib/ui/pages/account_detail_page.dart`、`lib/ui/widgets/txn_day_section.dart`：去掉绕过主题的硬编码颜色。
- `lib/ports/ui_prefs.dart`、`lib/infra/store/file_ui_prefs_store.dart`、`lib/application/usecases/ui_prefs.dart`：保存当前主题 id。
- `lib/app/bootstrap.dart`、`lib/app/app.dart`：加载主题服务并构建 `ThemeData`。
- `lib/ui/pages/settings_page.dart`：接入主题包入口。
- `pubspec.yaml`：登记 `assets/themes/`。
- `test/infra/ui_prefs_store_test.dart`、`test/ui/settings_page_test.dart`：补主题 id 与入口断言。

---

### Task 1: 主题 token 模型与校验

**Files:**
- Create: `lib/domain/theme/theme_tokens.dart`
- Test: `test/domain/theme_tokens_test.dart`

**Interfaces:**
- Produces:
  - `ThemeTokens { String id; String name; int version; String? author; String? license; ThemePalette? light; ThemePalette? dark; ThemeShape shape; double textScale; }`
  - `ThemePalette { int seed; int? surface; int? onSurface; int? tertiary; int? error; }`
  - `ThemeShape { double buttonRadius; double cardRadius; double dialogRadius; double sheetRadius; }`
  - `ThemeTokensError implements Exception`
  - `ThemeTokens parseThemeTokens(String source)`
  - `Map<String, Object?> themeTokensToJson(ThemeTokens tokens)`

- [ ] **Step 1: 写失败测试**

```dart
// test/domain/theme_tokens_test.dart
const sample = '''
{
  "schema": 1,
  "id": "ink-wash",
  "name": "水墨",
  "version": 1,
  "light": {"seed": "#123E35", "surface": "#F4F6F2", "onSurface": "#17231F"},
  "dark": {"seed": "#9BD4BD", "surface": "#111915"},
  "shape": {"buttonRadius": 10, "cardRadius": 18, "dialogRadius": 22, "sheetRadius": 26},
  "textScale": 1.05
}
''';

test('完整主题包解析出颜色、圆角与字号', () {
  final tokens = parseThemeTokens(sample);
  expect(tokens.id, 'ink-wash');
  expect(tokens.light!.seed, 0xFF123E35);
  expect(tokens.light!.surface, 0xFFF4F6F2);
  expect(tokens.dark!.onSurface, isNull);
  expect(tokens.shape.cardRadius, 18);
  expect(tokens.textScale, 1.05);
});

test('非法颜色、3 位 hex、未知字段、越界圆角整份拒绝', () {
  expect(() => parseThemeTokens(sample.replaceFirst('#123E35', '#123')),
      throwsA(isA<ThemeTokensError>()));
  expect(() => parseThemeTokens(sample.replaceFirst('"schema": 1', '"schema": 1, "foo": 1')),
      throwsA(isA<ThemeTokensError>()));
  expect(() => parseThemeTokens(sample.replaceFirst('"cardRadius": 18', '"cardRadius": 100')),
      throwsA(isA<ThemeTokensError>()));
  expect(() => parseThemeTokens('{"schema":1,"id":"up","name":"x","version":1}'),
      throwsA(isA<ThemeTokensError>()));
});

test('至少提供一套明暗调色板', () {
  expect(() => parseThemeTokens('{"schema":1,"id":"bad","name":"x","version":1}'),
      throwsA(isA<ThemeTokensError>()));
});

test('序列化后可以原样解析回来', () {
  final tokens = parseThemeTokens(sample);
  final again = parseThemeTokens(jsonEncode(themeTokensToJson(tokens)));
  expect(again.id, tokens.id);
  expect(again.light!.seed, tokens.light!.seed);
  expect(again.shape.sheetRadius, tokens.shape.sheetRadius);
});
```

- [ ] **Step 2: 运行测试，确认因文件不存在失败**

Run: `/home/tutu/flutter/bin/flutter test test/domain/theme_tokens_test.dart`
Expected: FAIL，提示 `theme_tokens.dart` 不存在。

- [ ] **Step 3: 实现解析与序列化**

实现要点：

- `maxBytes = 32 * 1024`，解析前按 UTF-8 字节数拒绝超限。
- `id` 用 `^[a-z0-9][a-z0-9._-]{0,63}$`；`name` 去空白后长度 1~32；`version` 1~100000。
- 颜色只接受 `^#[0-9a-fA-F]{6}$`，解析为 `0xFF000000 | value`；未知字段用白名单整份拒绝。
- `shape` 缺省为 12 / 20 / 24 / 28；半径 0~48；`textScale` 0.85~1.3。
- `light`、`dark` 至少一个非空；缺失的字段保持 `null`。
- `themeTokensToJson` 输出 `#RRGGBB`，省略值为 null 的字段。

- [ ] **Step 4: 运行测试并静态检查**

Run: `/home/tutu/flutter/bin/flutter test test/domain/theme_tokens_test.dart && /home/tutu/flutter/bin/flutter analyze lib/domain/theme`
Expected: PASS，analyze 无问题。

- [ ] **Step 5: 提交**

```bash
git add lib/domain/theme/theme_tokens.dart test/domain/theme_tokens_test.dart
git commit -m "feat: add external theme token model"
```

---

### Task 2: 主题 token 接入 ThemeData，并清理硬编码颜色

**Files:**
- Modify: `lib/ui/theme/ledger_theme.dart:16`
- Modify: `lib/ui/pages/home_page.dart:823`
- Modify: `lib/ui/pages/account_detail_page.dart:291,317,354`
- Modify: `lib/ui/widgets/txn_day_section.dart:456,779`
- Test: `test/ui/theme_tokens_apply_test.dart`
- Test: `test/boundary/theme_usage_test.dart`

**Interfaces:**
- Consumes: `ThemeTokens`、`ThemePalette`、`ThemeShape` from Task 1。
- Produces: `ThemeData buildLedgerTheme([Brightness brightness = Brightness.light, ThemeTokens? tokens])`。

- [ ] **Step 1: 写失败测试**

```dart
// test/ui/theme_tokens_apply_test.dart
// 在文件顶部放一份与 Task 1 相同的 sample 常量。
const sample = ''' …与 Task 1 的主题 JSON 相同… ''';

test('不传 token 时保持现有配色', () {
  expect(buildLedgerTheme().colorScheme.primary, const Color(0xFF123E35));
  expect(buildLedgerTheme(Brightness.dark).colorScheme.surface,
      const Color(0xFF111915));
});

test('token 覆盖 surface/onSurface 与卡片圆角', () {
  final tokens = parseThemeTokens(sample);
  final theme = buildLedgerTheme(Brightness.light, tokens);
  expect(theme.colorScheme.surface, const Color(0xFFF4F6F2));
  expect(theme.colorScheme.onSurface, const Color(0xFF17231F));
  final shape = theme.cardTheme.shape! as RoundedRectangleBorder;
  expect(shape.borderRadius, BorderRadius.circular(18));
});

test('只提供亮色包时，暗色模式回退内置暗色调色板', () {
  final theme = buildLedgerTheme(Brightness.dark, parseThemeTokens(sample));
  expect(theme.brightness, Brightness.dark);
  expect(theme.colorScheme.surface, const Color(0xFF111915));
});
```

```dart
// test/boundary/theme_usage_test.dart
test('lib/ui 不直接引用 LedgerColors，主题才能整体替换', () {
  for (final file in Directory('lib/ui').listSync(recursive: true).whereType<File>()) {
    if (file.path.endsWith('theme/ledger_theme.dart')) continue;
    expect(file.readAsStringSync().contains('LedgerColors.'), isFalse,
        reason: file.path);
  }
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_tokens_apply_test.dart test/boundary/theme_usage_test.dart`
Expected: FAIL，`buildLedgerTheme` 不接受第二个参数，且 5 个 UI 文件仍引用 `LedgerColors`。

- [ ] **Step 3: 让 `buildLedgerTheme` 接受 token**

签名改为 `ThemeData buildLedgerTheme([Brightness brightness = Brightness.light, ThemeTokens? tokens])`。

实现顺序：

1. 按现有逻辑算出默认 `ColorScheme` 与 `TextTheme`。
2. 取 `final palette = brightness == Brightness.dark ? tokens?.dark : tokens?.light;`
3. `palette != null` 时：

```dart
final scheme = ColorScheme.fromSeed(
  seedColor: Color(palette.seed),
  brightness: brightness,
).copyWith(
  surface: palette.surface == null ? null : Color(palette.surface!),
  onSurface: palette.onSurface == null ? null : Color(palette.onSurface!),
  tertiary: palette.tertiary == null ? null : Color(palette.tertiary!),
  error: palette.error == null ? null : Color(palette.error!),
  surfaceTint: Colors.transparent,
);
```

4. `palette == null` 时仍用现有 `ColorScheme`（保证暗色回退与默认外观不变）。
5. 用 `tokens?.shape.buttonRadius ?? 12` 等替换 `buttonRadius`；卡片 20、对话框 24、bottom sheet 28 同样取值。
6. `textTheme` 在 `base.textTheme.apply(...)` 时加 `fontSizeFactor: tokens?.textScale ?? 1.0`。

- [ ] **Step 4: 运行主题测试**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_tokens_apply_test.dart`
Expected: PASS。

- [ ] **Step 5: 清理硬编码颜色**

替换规则：

- `home_page.dart:823`：`color: LedgerColors.green` → `color: Theme.of(context).colorScheme.primary`；同一容器内的 `Colors.white` 文案改为 `colorScheme.onPrimary`，`muted` 改为 `colorScheme.onPrimary.withValues(alpha: 0.72)`。
- `account_detail_page.dart:291`：`Card(color: LedgerColors.green)` → `Card(color: colorScheme.primary)`；卡内白色文字改为 `colorScheme.onPrimary`。
- `account_detail_page.dart:317`：`const Color(0xFFFFB4A5)` → `colorScheme.onPrimary.withValues(alpha: 0.8)`。
- `account_detail_page.dart:354`：按钮 `backgroundColor: Colors.white` → `colorScheme.onPrimary`，`foregroundColor: LedgerColors.green` → `colorScheme.primary`。
- `txn_day_section.dart:456,779`：`BorderSide(color: LedgerColors.jade, width: 1.5)` → `BorderSide(color: colorScheme.primary.withValues(alpha: 0.45), width: 1.5)`；外层 `const BoxDecoration` 改为非 const。
- 平台品牌色（微信绿、支付宝蓝等，`txn_day_section.dart:993-997`）保持不动。

- [ ] **Step 6: 运行边界与 UI 回归**

Run: `/home/tutu/flutter/bin/flutter test test/boundary test/ui`
Expected: PASS。若已有 UI 测试断言了旧的 `LedgerColors` 值，改为断言 `Theme.of(context).colorScheme.primary`。

- [ ] **Step 7: 提交**

```bash
git add lib/ui/theme/ledger_theme.dart lib/ui/pages/home_page.dart \
  lib/ui/pages/account_detail_page.dart lib/ui/widgets/txn_day_section.dart \
  test/ui/theme_tokens_apply_test.dart test/boundary/theme_usage_test.dart
git commit -m "feat: apply external theme tokens to ledger theme"
```

---

### Task 3: 主题包仓库、内置主题与应用服务

**Files:**
- Create: `lib/ports/theme_extensions.dart`
- Create: `lib/infra/theme/theme_extension_store.dart`
- Create: `lib/application/usecases/theme_extensions.dart`
- Create: `assets/themes/paper.json`
- Create: `assets/themes/night.json`
- Modify: `pubspec.yaml`（`assets:` 下增加 `- assets/themes/`）
- Test: `test/infra/theme_extension_store_test.dart`
- Test: `test/application/theme_extensions_test.dart`

**Interfaces:**
- Consumes: `ThemeTokens`、`parseThemeTokens`、`themeTokensToJson`。
- Produces:
  - `ThemeEntry { String source; String label; String text; ThemeTokens? tokens; bool builtin; String? error; String? get id; }`
  - `ThemeCatalog { List<ThemeEntry> entries; List<String> errors; }`
  - `ThemeImport { ThemeCatalog catalog; String? id; String? error; }`
  - `ThemeExtensionRepository { Future<ThemeCatalog> load(); Future<ThemeImport> importText(String text); Future<ThemeCatalog> deleteImported(String id); Future<String?> exportFile(String id, String directoryPath); }`
  - `ThemeExtensionService { ThemeCatalog get catalog; List<ThemeEntry> get entries; ThemeEntry? entryOf(String? id); ThemeTokens? tokensOf(String? id); Future<void> load(); Future<ThemeImport> import(String text); Future<ThemeCatalog> delete(String id); Future<String?> exportFile(String id, String directoryPath); }`

- [ ] **Step 1: 写失败测试**

```dart
// test/infra/theme_extension_store_test.dart
final store = ThemeExtensionStore(
  directory: Directory('${temp.path}/themes'),
  bundle: _MemoryBundle({
    'assets/themes/paper.json': validTheme('paper', '纸白'),
  }),
  builtinAssets: const ['assets/themes/paper.json'],
);

test('内置主题随包加载，导入后落盘并能被新实例读回', () async {
  var catalog = await store.load();
  expect(catalog.entries.single.id, 'paper');

  final result = await store.importText(validTheme('ink', '水墨'));
  expect(result.error, isNull);
  expect(result.catalog.entries.map((e) => e.id), containsAll(['paper', 'ink']));

  final reopened = ThemeExtensionStore(
    directory: Directory('${temp.path}/themes'),
    bundle: _MemoryBundle(const {}),
    builtinAssets: const [],
  );
  expect((await reopened.load()).entries.single.id, 'ink');
});

test('与内置 id 冲突、非法 JSON、删除与导出', () async {
  await store.load();
  expect((await store.importText(validTheme('paper', '覆盖'))).error, isNotNull);
  expect((await store.importText('{bad json')).error, isNotNull);

  await store.importText(validTheme('ink', '水墨'));
  final path = await store.exportFile('ink', '${temp.path}/exports');
  expect(path, isNotNull);
  expect(File(path!).readAsStringSync(), contains('"id": "ink"'));
  expect((await store.deleteImported('ink')).entries.map((e) => e.id), ['paper']);
});
```

```dart
// test/application/theme_extensions_test.dart
test('tokensOf 只返回已加载的包，未知 id 回落 null', () async {
  final service = ThemeExtensionService(store: fakeRepository);
  await service.load();
  expect(service.tokensOf('ink'), isNotNull);
  expect(service.tokensOf('missing'), isNull);
  expect(service.tokensOf(null), isNull);
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/infra/theme_extension_store_test.dart test/application/theme_extensions_test.dart`
Expected: FAIL，相关文件不存在。

- [ ] **Step 3: 实现端口、存储与服务**

实现要点：

- 私有目录：`<support>/themes/<id>.json`；写入用临时文件 + rename，失败不留下半份。
- 内置主题从 `AssetBundle` 读，`builtin: true`，不允许删除。
- `importText`：解析失败返回 `ThemeImport(error: ...)`；id 与内置冲突、或与另一个已导入文件同 id 时拒绝；同 id 的导入文件视为更新并覆盖。
- `exportFile`：把 `entry.text` 写到 `<directoryPath>/theme-<id>.json`，目录不存在时创建，返回绝对路径；未知 id 返回 null。
- 服务只做内存缓存与转发；`tokensOf` 对 `null` 或未知 id 返回 null。
- 两个内置主题 JSON 用 Task 1 的格式；`paper` 用当前亮色配色，`night` 用当前暗色配色，确保它们看起来像成品而不是占位。

- [ ] **Step 4: 运行测试**

Run: `/home/tutu/flutter/bin/flutter test test/infra/theme_extension_store_test.dart test/application/theme_extensions_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/ports/theme_extensions.dart lib/infra/theme/theme_extension_store.dart \
  lib/application/usecases/theme_extensions.dart assets/themes pubspec.yaml \
  test/infra/theme_extension_store_test.dart test/application/theme_extensions_test.dart
git commit -m "feat: add external theme pack repository"
```

---

### Task 4: 保存当前主题并接入启动流程

**Files:**
- Modify: `lib/ports/ui_prefs.dart:17`
- Modify: `lib/infra/store/file_ui_prefs_store.dart`
- Modify: `lib/application/usecases/ui_prefs.dart`
- Modify: `lib/app/bootstrap.dart:56-104, 214-234`
- Modify: `lib/app/app.dart`
- Test: `test/infra/ui_prefs_store_test.dart`
- Test: `test/application/theme_extensions_test.dart`（补 `resolveThemeId`）

**Interfaces:**
- Consumes: `ThemeExtensionService`、`ThemeTokens`。
- Produces:
  - `UiPrefsStore.loadThemeId() -> Future<String?>`、`saveThemeId(String?)`
  - `UiPrefsUseCase.themeId -> String?`、`Future<void> setThemeId(String? id)`
  - `BootData.themePacks -> ThemeExtensionService?`
  - `String? resolveThemeId(String? saved, ThemeExtensionService? themes)`

- [ ] **Step 1: 写失败测试**

```dart
// 追加到 test/infra/ui_prefs_store_test.dart
test('主题 id 落盘、清空后回到默认', () async {
  final directory = await Directory.systemTemp.createTemp('ui_prefs_theme');
  addTearDown(() => directory.delete(recursive: true));

  final store = FileUiPrefsStore(directory: directory);
  expect(await store.loadThemeId(), isNull);
  await store.saveThemeId('ink');
  expect(await FileUiPrefsStore(directory: directory).loadThemeId(), 'ink');
  await store.saveThemeId(null);
  expect(await store.loadThemeId(), isNull);
});
```

```dart
// 追加到 test/application/theme_extensions_test.dart
test('已选主题不存在时 resolveThemeId 回落 null', () async {
  final service = ThemeExtensionService(store: fakeRepository);
  await service.load();
  expect(resolveThemeId('ink', service), 'ink');
  expect(resolveThemeId('deleted', service), isNull);
  expect(resolveThemeId(null, service), isNull);
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/infra/ui_prefs_store_test.dart test/application/theme_extensions_test.dart`
Expected: FAIL，`loadThemeId` / `resolveThemeId` 未定义。

- [ ] **Step 3: 实现偏好与服务解析**

- `FileUiPrefsStore`：键名 `themeId`；空字符串和 null 都删除键。
- `MemoryUiPrefsStore` 同步实现。
- `UiPrefsUseCase`：`load()` 时读 `themeId`；`setThemeId` 先写后改内存，写失败抛出让调用方回滚。
- `resolveThemeId` 放在 `lib/application/usecases/theme_extensions.dart`：`saved == null ? null : (themes?.tokensOf(saved) == null ? null : saved)`。

- [ ] **Step 4: 接入 bootstrap 与 app**

`bootstrap()`：

```dart
final themePacks = ThemeExtensionService(
  store: ThemeExtensionStore(
    directory: Directory('${support.path}${Platform.pathSeparator}themes'),
  ),
);
await themePacks.load();
final savedThemeId = uiPrefs.themeId;
final themeId = resolveThemeId(savedThemeId, themePacks);
if (savedThemeId != null && themeId == null) {
  await uiPrefs.setThemeId(null);
  diagnostics.log(LogLevel.warning, 'theme_pack_missing', {
    'saved': savedThemeId,
  });
}
```

`BootData` 增加可选字段 `themePacks`，构造时传入。

`app.dart`：

- 新增 `ThemeTokens? _tokens`。
- `_load()` 完成时 `_tokens = data.themePacks?.tokensOf(data.uiPrefs.themeId);`。
- `MaterialApp.theme` 改为 `buildLedgerTheme(Brightness.light, _tokens)`，`darkTheme` 同理。
- 新增 `Future<bool> _changeThemePack(BootData data, String? id)`：先 `setState(() => _tokens = data.themePacks?.tokensOf(id))`，再 `await data.uiPrefs.setThemeId(id)`；失败时恢复原 token 与原 id，返回 false。
- 把 `onThemePackChanged: (id) => _changeThemePack(data, id)` 传给 `HomePage`（Task 5 再消费）。

- [ ] **Step 5: 运行测试与静态检查**

Run: `/home/tutu/flutter/bin/flutter test test/infra/ui_prefs_store_test.dart test/application/theme_extensions_test.dart test/app`
Expected: PASS；`test/app` 现有测试仍通过（新增参数必须可选）。

- [ ] **Step 6: 提交**

```bash
git add lib/ports/ui_prefs.dart lib/infra/store/file_ui_prefs_store.dart \
  lib/application/usecases/ui_prefs.dart lib/application/usecases/theme_extensions.dart \
  lib/app/bootstrap.dart lib/app/app.dart test/infra/ui_prefs_store_test.dart \
  test/application/theme_extensions_test.dart
git commit -m "feat: persist and apply selected theme pack"
```

---

### Task 5: 设置页主题包入口、预览与分享

**Files:**
- Create: `lib/ui/widgets/theme_pack_card.dart`
- Create: `lib/ui/pages/theme_pack_page.dart`
- Modify: `lib/ui/pages/settings_page.dart:30-120, 180-205`
- Modify: `lib/ui/pages/home_page.dart:157-170`
- Test: `test/ui/theme_pack_page_test.dart`
- Test: `test/ui/settings_page_test.dart`

**Interfaces:**
- Consumes: `ThemeExtensionService`、`ThemeEntry`、`buildLedgerTheme`、`DeviceBridge.pickJsonFile/shareFile`、`UiPrefsUseCase.themeId`。
- Produces:
  - `SettingsPage.themePacks -> ThemeExtensionService?`
  - `SettingsPage.themeId -> String?`
  - `SettingsPage.onThemePackChanged -> Future<bool> Function(String?)?`
  - `SettingsPage.dataDirectory` 继续用于导出文件；若为空则不显示分享按钮。

- [ ] **Step 1: 写失败测试**

```dart
// test/ui/theme_pack_page_test.dart
testWidgets('列出默认与已导入主题，应用后回调 id', (tester) async {
  String? picked;
  await tester.pumpWidget(MaterialApp(
    home: ThemePackPage(
      service: service, // fake repository 中含 ink
      device: FakeDeviceBridge(),
      dataDirectory: temp.path,
      currentId: null,
      onSelected: (id) async { picked = id; return true; },
    ),
  ));
  await tester.pumpAndSettle();

  expect(find.text('默认外观'), findsOneWidget);
  await tester.tap(find.text('水墨'));
  await tester.pumpAndSettle();
  expect(find.text('应用'), findsOneWidget);
  await tester.tap(find.text('应用'));
  await tester.pumpAndSettle();
  expect(picked, 'ink');
});

testWidgets('导入走 pickJsonFile，分享走 shareFile', (tester) async {
  final bridge = FakeDeviceBridge()
    ..pickedJson = validTheme('ink', '水墨');
  // 打开页面，点「导入主题」，断言 service.import 被调用；
  // 选中 ink 后点分享，断言 bridge.sharedPath 指向 theme-ink.json。
});
```

```dart
// 追加到 test/ui/settings_page_test.dart
testWidgets('设置页显示主题包入口', (tester) async {
  await tester.pumpWidget(settings(showMaintenance: false));
  await tester.pumpAndSettle();
  expect(find.text('主题包'), findsOneWidget);
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/theme_pack_page_test.dart test/ui/settings_page_test.dart`
Expected: FAIL，页面与入口不存在。

- [ ] **Step 3: 实现入口卡与页面**

`ThemePackCard`：

- 标题「主题包」，右侧显示当前名称（默认或主题名）与「管理」。
- 点击进入 `ThemePackPage`，返回后 `setState` 刷新。

`ThemePackPage`：

- 列表第一项「默认外观」，id 为 null。
- 其余按内置在前、导入在后；未通过校验的条目标红并禁用。
- 点击条目弹出预览底栏：`Theme(data: buildLedgerTheme(Brightness.light, tokens), child: ...)` 与暗色各一份样例（卡片、金额、FilledButton、Chip），底部「应用」。
- 「应用」调用 `onSelected(id)`，成功则 `Navigator.pop` 并刷新列表；失败用 SnackBar 提示。
- 「导入主题」：`device.pickJsonFile()` → `service.import(text)`；错误显示 SnackBar，成功后刷新并提示。
- 已导入条目提供「分享」与「删除」；分享调用 `service.exportFile(id, dataDirectory)` 后 `device.shareFile(path)`。
- 页面底部说明：「主题包可以自由分享；导入的文件只存在本机。」

- [ ] **Step 4: 接入设置页与 HomePage**

- `SettingsPage` 在「外观」分组的 `_ThemeCard` 下方插入 `ThemePackCard`（仅当 `themePacks != null`）。
- `HomePage` 新增可选 `themePacks`、`themeId`、`onThemePackChanged`，原样传给 `SettingsPage`。
- `app.dart` 在 `HomePage` 构造处传入这三个值。

- [ ] **Step 5: 运行 UI 测试与全量回归**

Run: `/home/tutu/flutter/bin/flutter test test/ui test/app && /home/tutu/flutter/bin/flutter analyze`
Expected: PASS。

- [ ] **Step 6: 提交**

```bash
git add lib/ui/widgets/theme_pack_card.dart lib/ui/pages/theme_pack_page.dart \
  lib/ui/pages/settings_page.dart lib/ui/pages/home_page.dart lib/app/app.dart \
  test/ui/theme_pack_page_test.dart test/ui/settings_page_test.dart
git commit -m "feat: add theme pack settings entry and preview"
```
