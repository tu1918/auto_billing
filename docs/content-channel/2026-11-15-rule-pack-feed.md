# 规则包热更新与静态内容分发 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让新增页面适配和主题包通过静态 `index.json` 热更新，不再依赖 APK 发版；网络默认关闭，只下载不上传。

**Architecture:** 页面适配 schema 增加一个声明式传输字段 `ocrActivityContains`，并入现有 Kotlin 粗筛注入；新增纯 Dart 的索引模型、`ContentFeedSource` 端口和 `dart:io` 实现；应用层 `ContentFeedService` 按版本与 sha256 下载、校验、写入现有仓库；设置页提供开关和手动检查。

**Tech Stack:** Flutter Material 3、Dart、`dart:io`（仅 infra / ui）、`package:crypto`、`flutter_test`。不新增依赖。

**Spec:** `docs/content-channel/2026-11-15-content-channel-design.md`

**前置依赖：** `docs/content-channel/2026-11-15-theme-packs.md` 的 Task 1~3（`ThemeTokens`、`ThemeExtensionService`）。本计划不重复实现它们。

## Global Constraints

- 自动记账能力不参与付费、不做鉴权；内容更新不改变任何功能可用性。
- 网络默认关闭；只有用户开启“自动检查更新”或手动点击后才发起请求。
- 只允许 https，且包 URL 必须与 index 同源；禁止重定向到其它主机。
- 不发送账号、设备号、账本内容或统计参数；请求只有 GET。
- 包完整性用 sha256；哈希不符、校验失败、写入失败都不写盘、不推进版本。
- 单个 index ≤ 256 KB，单个包 ≤ 128 KB，index 最多 200 个包。
- 主题包更新不得改变用户当前选择的主题。
- `lib/domain` 与 `lib/ports` 不得 import `package:flutter/*` 或 `dart:io`；`lib/application` 不得 import `infra` / `ui` / `dart:io`。
- 每个任务结束提交一次，但不推送。

## Review Focus

- 旧客户端遇到新索引：未知字段必须忽略，`minApiVersion` 高于自身能力时必须跳过整包，不能让新 schema 的规则进入旧解析器。
- 下载中断、哈希不符、包校验失败：不得留下半份文件，不得推进已安装版本，下一次检查要能重试。
- 同一 id 的包更新只能覆盖自己：不能改动其它规则，也不能删除用户导入的规则或主题。
- 主题包更新不得改变用户当前选择；用户正在使用的主题不能被中途替换。
- 关闭自动检查时绝不发起网络请求；开启时请求只带路径，不带任何用户数据。

## File Structure

**新增：**

- `lib/domain/content/feed_index.dart`：索引与包引用模型、严格解析。
- `lib/ports/content_feed.dart`：`ContentFeedSource`、`ContentFeedStateStore`。
- `lib/infra/feed/http_content_feed_source.dart`：https 下载、大小上限、同源校验。
- `lib/infra/feed/file_content_feed_state_store.dart`：已安装版本落盘。
- `lib/application/usecases/content_feed.dart`：`ContentFeedService` 与 `FeedResult`。
- `lib/ui/widgets/content_update_card.dart`：开关、手动检查、结果展示。
- `test/domain/feed_index_test.dart`、`test/infra/http_content_feed_source_test.dart`、`test/infra/file_content_feed_state_store_test.dart`、`test/application/content_feed_test.dart`、`test/ui/content_update_card_test.dart`。

**修改：**

- `lib/domain/parser/page_extension.dart`：`PageExtensionMatch.ocrActivityContains`。
- `lib/infra/capture/page_words_channel.dart`：合并扩展 OCR 并升版本号。
- `lib/ports/ui_prefs.dart`、`lib/infra/store/file_ui_prefs_store.dart`、`lib/application/usecases/ui_prefs.dart`：自动检查开关。
- `lib/app/bootstrap.dart`、`lib/app/app.dart`：构造 feed 服务、启动时按开关检查。
- `lib/ui/pages/settings_page.dart`、`lib/ui/pages/home_page.dart`：接入更新卡。
- `test/domain/page_extension_test.dart`、`test/boundary/page_words_injection_test.dart`、`test/infra/ui_prefs_store_test.dart`、`test/ui/settings_page_test.dart`：补断言。

---

### Task 1: 规则包声明 OCR 触发 Activity

**状态：** 2026-11-16 已落地（`match.ocrActivityContains` + `ocrGated`）。`_sourcesOf` 仍保持私有，注入行为由 `test/boundary/page_words_injection_test.dart` 覆盖，不再公开成 `buildPageWordsSources`。

**Files:**
- Modify: `lib/domain/parser/page_extension.dart:20-97, 307-314, 567-572`
- Modify: `lib/infra/capture/page_words_channel.dart:14, 42-84`
- Test: `test/domain/page_extension_test.dart`
- Test: `test/boundary/page_words_injection_test.dart`

**Interfaces:**
- Consumes: 现有 `PageExtension` schema 1。
- Produces:
  - `PageExtensionMatch.ocrActivityContains -> List<String>`，JSON 键 `match.ocrActivityContains`。
  - `List<Map<String, Object?>> buildPageWordsSources(List<PageExtension> extensions)`（原 `_sourcesOf` 公开化，纯函数，便于单测）。
  - `PageWordsChannel.version` 从 8 升到 9。

- [ ] **Step 1: 写失败测试**

```dart
// 追加到 test/domain/page_extension_test.dart
test('规则包可以声明 OCR 触发 Activity，未知字段仍拒绝', () {
  final extension = PageExtension.fromJsonString('''
  {
    "schema": 1,
    "id": "demo.ocr",
    "name": "示例 OCR 页",
    "priority": 100,
    "match": {
      "package": "com.example.pay",
      "activityContains": [".cashier."],
      "ocrActivityContains": [".receipt."]
    },
    "successWords": ["支付成功"],
    "account": {"default": "示例余额"}
  }
  ''');
  expect(extension.match.ocrActivityContains, ['.receipt.']);
  expect(extension.toJson()['match'], containsPair('ocrActivityContains', ['.receipt.']));

  expect(
    () => PageExtension.fromJsonString('''
    {
      "schema": 1,
      "id": "demo.bad",
      "name": "坏字段",
      "priority": 100,
      "match": {"package": "com.example.pay", "ocrHint": [".x."]},
      "successWords": ["支付成功"],
      "account": {"default": "示例余额"}
    }
    '''),
    throwsA(isA<PageExtensionError>()),
  );
});
```

```dart
// 追加到 test/boundary/page_words_injection_test.dart
test('新包可以在适配文件里声明 OCR Activity', () async {
  calls.clear();
  final extension = PageExtension.fromJsonString('''
  {
    "schema": 1,
    "id": "demo.ocr",
    "name": "示例 OCR 页",
    "priority": 100,
    "match": {
      "package": "com.example.pay",
      "activityContains": [".cashier."],
      "ocrActivityContains": [".receipt."]
    },
    "successWords": ["支付成功"],
    "account": {"default": "示例余额"}
  }
  ''');
  await const PageWordsChannel(channel: channel).inject(extensions: [extension]);

  final demo = sourceOf(sourcesOf(calls.single), 'com.example.pay');
  expect(demo['ocr'], isEmpty);
  expect(demo['ocrGated'], ['.receipt.']);
});

test('已登记包的 OCR 声明进 ocrGated，内置无条件 OCR 保留', () {
  final sources = buildPageWordsSources([_wechatOcr()]);
  final wechat = sourceOf(sources, 'com.tencent.mm');
  expect(wechat['ocr'], containsAll(['.remittance.', '.luckymoney.']));
  expect(wechat['ocrGated'], contains('.newpage.'));
});
```

`_wechatOcr()` 是一份最小 `PageExtension`，`package` 为 `com.tencent.mm`，`ocrActivityContains: ['.newpage.']`。

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/domain/page_extension_test.dart test/boundary/page_words_injection_test.dart`
Expected: FAIL，`ocrActivityContains` 未定义或被当作未知字段拒绝。

- [ ] **Step 3: 实现 schema 字段**

- `PageExtensionMatch` 增加 `this.ocrActivityContains = const []` 与字段。
- `fromJson` 读 `_strings(matchJson, 'ocrActivityContains')`；`toJson` 输出同名键。
- `_matchKeys` 加 `ocrActivityContains`。
- 校验沿用 `_strings`：非空字符串、最多 64 条、每条最长 64；不做正则。

- [ ] **Step 4: 合并进传输层**

`page_words_channel.dart`：

- 统计 `declaredOcr[packageName]`，注入到单独的 `ocrGated` 列表，不并入 `ocr`：

```dart
'ocr': source.ocrActivityHints,
'ocrGated': declaredOcr[source.packageName]?.toList() ?? const <String>[],
```

- 扩展独有包：`'ocr': const <String>[]`，`'ocrGated': declaredOcr[entry.key]?.toList() ?? const <String>[]`。
- 声明的 OCR Activity 同时并入 `hints` 与 `explicit`：识别结果要过粗筛，Activity 放行不能比解析条件更窄。
- `version` 改为 9。
- 保留 `page_rules.dart` 的内置 OCR 列表作为兜底，不删。
- Kotlin 侧 `gatedOcrMatch` 命中的 OCR 结果先过 `PageGate.rejectReason`（成功词 + 数字）再入队。

- [ ] **Step 5: 运行测试与边界检查**

Run: `/home/tutu/flutter/bin/flutter test test/domain/page_extension_test.dart test/boundary`
Expected: PASS；`test/boundary/page_words_injection_test.dart` 中“没有适配文件时注入的就是 page_rules 这一份”仍成立。

- [ ] **Step 6: 提交**

```bash
git add lib/domain/parser/page_extension.dart lib/infra/capture/page_words_channel.dart \
  test/domain/page_extension_test.dart test/boundary/page_words_injection_test.dart
git commit -m "feat: let page packs declare OCR activities"
```

---

### Task 2: 索引模型与 https 下载源

**Files:**
- Create: `lib/domain/content/feed_index.dart`
- Create: `lib/ports/content_feed.dart`
- Create: `lib/infra/feed/http_content_feed_source.dart`
- Test: `test/domain/feed_index_test.dart`
- Test: `test/infra/http_content_feed_source_test.dart`

**Interfaces:**
- Produces:
  - `enum ContentKind { page, theme }`
  - `const int contentApiVersion = 1;`
  - `FeedIndex { int schema; int revision; List<FeedPackRef> packs; }`
  - `FeedPackRef { ContentKind kind; String id; int version; int minApiVersion; Uri url; String sha256; }`
  - `FeedIndexError implements Exception`
  - `FeedIndex parseFeedIndex(String source, Uri baseUri)`
  - `ContentFeedSource { Future<String> fetch(Uri uri); Uri get baseUri; }`
  - `HttpContentFeedSource({required Uri baseUri, Future<String> Function(Uri)? get})`

- [ ] **Step 1: 写失败测试**

```dart
// test/domain/feed_index_test.dart
final shaA = List.filled(64, 'a').join();
final shaB = List.filled(64, 'b').join();
final index = '''
{
  "schema": 1,
  "revision": 3,
  "packs": [
    {"kind":"page","id":"alipay.cashier","version":4,"minApiVersion":1,
     "url":"packs/pages/alipay.cashier.json","sha256":"$shaA"},
    {"kind":"theme","id":"ink","version":2,
     "url":"https://cdn.example.com/packs/themes/ink.json","sha256":"$shaB"}
  ]
}
''';

test('索引解析出相对与绝对 URL', () {
  final parsed = parseFeedIndex(index, Uri.parse('https://cdn.example.com/content/'));
  expect(parsed.revision, 3);
  expect(parsed.packs[0].url.toString(),
      'https://cdn.example.com/content/packs/pages/alipay.cashier.json');
  expect(parsed.packs[1].minApiVersion, 1);
  expect(parsed.packs[1].url.host, 'cdn.example.com');
});

test('未知字段忽略，非法 kind、短哈希、跨源与 http 拒绝', () {
  expect(parseFeedIndex(index.replaceFirst('"revision": 3', '"revision": 3, "x": 1'),
      Uri.parse('https://cdn.example.com/content/')).revision, 3);
  expect(() => parseFeedIndex(index.replaceFirst('"kind":"page"', '"kind":"css"'),
      Uri.parse('https://cdn.example.com/content/')), throwsA(isA<FeedIndexError>()));
  expect(() => parseFeedIndex(index.replaceFirst(shaA, 'abc'),
      Uri.parse('https://cdn.example.com/content/')), throwsA(isA<FeedIndexError>()));
  expect(() => parseFeedIndex(index.replaceFirst('https://cdn.example.com/packs',
      'https://evil.example/packs'), Uri.parse('https://cdn.example.com/content/')),
      throwsA(isA<FeedIndexError>()));
  expect(() => parseFeedIndex(index.replaceFirst('https://cdn.example.com/packs',
      'http://cdn.example.com/packs'), Uri.parse('https://cdn.example.com/content/')),
      throwsA(isA<FeedIndexError>()));
});
```

```dart
// test/infra/http_content_feed_source_test.dart
test('只允许 https、同源与 256KB 以内', () async {
  final seen = <Uri>[];
  final source = HttpContentFeedSource(
    baseUri: Uri.parse('https://cdn.example.com/content/'),
    get: (uri) async { seen.add(uri); return '{}'; },
  );
  await source.fetch(Uri.parse('packs/x.json'));
  expect(seen.single.toString(), 'https://cdn.example.com/content/packs/x.json');

  expect(() => source.fetch(Uri.parse('http://cdn.example.com/x.json')),
      throwsA(isA<ContentFeedError>()));
  expect(() => source.fetch(Uri.parse('https://evil.example/x.json')),
      throwsA(isA<ContentFeedError>()));
  expect(
    () => HttpContentFeedSource(
      baseUri: Uri.parse('https://cdn.example.com/content/'),
      get: (_) async => 'x' * (256 * 1024 + 1),
    ).fetch(Uri.parse('index.json')),
    throwsA(isA<ContentFeedError>()),
  );
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/domain/feed_index_test.dart test/infra/http_content_feed_source_test.dart`
Expected: FAIL，文件不存在。

- [ ] **Step 3: 实现索引解析**

- `schema` 必须为 1；`revision` 1~1000000；`packs` 最多 200。
- 忽略未知顶层与 pack 字段（索引需要向后兼容）。
- `id` 用 `^[a-z0-9][a-z0-9._-]{0,63}$`。
- `version` 1~100000；`minApiVersion` 缺省 1，范围 1~1000。
- `sha256` 必须 64 位十六进制，统一转小写。
- `url` 用 `baseUri.resolveUri` 解析；要求 `scheme == https` 且 `host == baseUri.host`。
- 任一包非法则整份索引拒绝。

- [ ] **Step 4: 实现端口与下载源**

```dart
// lib/ports/content_feed.dart
abstract interface class ContentFeedSource {
  Uri get baseUri;
  Future<String> fetch(Uri uri);
}

final class ContentFeedError implements Exception {
  const ContentFeedError(this.message);
  final String message;
  @override
  String toString() => message;
}
```

`HttpContentFeedSource.fetch`：

1. 用 `baseUri.resolveUri(uri)` 得到绝对 URI。
2. 校验 https、host 与 base 相同。
3. 调注入的 `get`（测试用）或默认 `_httpGet`。
4. UTF-8 字节数 > 256 KB 时抛 `ContentFeedError`。

默认 `_httpGet` 用 `dart:io` 的 `HttpClient`：`connectionTimeout = 8s`，GET，`followRedirects = false`，非 200 抛错，读完立即 `close()`。

- [ ] **Step 5: 运行测试**

Run: `/home/tutu/flutter/bin/flutter test test/domain/feed_index_test.dart test/infra/http_content_feed_source_test.dart`
Expected: PASS。

- [ ] **Step 6: 提交**

```bash
git add lib/domain/content/feed_index.dart lib/ports/content_feed.dart \
  lib/infra/feed/http_content_feed_source.dart test/domain/feed_index_test.dart \
  test/infra/http_content_feed_source_test.dart
git commit -m "feat: add static content feed index and https source"
```

---

### Task 3: 内容更新服务

**Files:**
- Create: `lib/application/usecases/content_feed.dart`
- Modify: `lib/ports/content_feed.dart`（追加 `ContentFeedStateStore`）
- Create: `lib/infra/feed/file_content_feed_state_store.dart`
- Test: `test/application/content_feed_test.dart`
- Test: `test/infra/file_content_feed_state_store_test.dart`

**Interfaces:**
- Consumes: `ContentFeedSource`、`FeedIndex`、`PageExtensionService`、`ThemeExtensionService`、`Diagnostics`。
- Produces:
  - `ContentFeedStateStore { Future<Map<String, int>> load(); Future<void> save(Map<String, int> versions); }`
  - `FileContentFeedStateStore({required Directory directory})`
  - `FeedResult { int updatedPages; int updatedThemes; int failed; String? error; DateTime checkedAt; }`
  - `ContentFeedService({required ContentFeedSource source, required PageExtensionService pages, required ThemeExtensionService themes, required ContentFeedStateStore state, required Diagnostics diagnostics, DateTime Function()? now})`
  - `Future<FeedResult> ContentFeedService.check()`

- [ ] **Step 1: 写失败测试**

```dart
// test/application/content_feed_test.dart
test('首次检查安装页面与主题包，第二次跳过', () async {
  final source = _FakeSource(packs: {
    'packs/pages/demo.json': demoPageJson,
    'packs/themes/ink.json': inkThemeJson,
  });
  final service = ContentFeedService(
    source: source,
    pages: pageService,   // PageExtensionStore(builtinAssets: const [])
    themes: themeService, // ThemeExtensionStore(builtinAssets: const [])
    state: FileContentFeedStateStore(directory: temp),
    diagnostics: _SilentDiagnostics(), // 参考 test/application/page_extensions_service_test.dart:24
    now: () => DateTime(2026, 11, 15, 12),
  );

  final first = await service.check();
  expect(first.updatedPages, 1);
  expect(first.updatedThemes, 1);
  expect(first.failed, 0);
  expect(File('${temp.path}/page_extensions/demo.cashier.json').existsSync(), isTrue);

  final second = await service.check();
  expect(second.updatedPages, 0);
  expect(source.packFetches, 1); // 只发生在第一次；index 每次都会拉
});

test('哈希不符或包非法时不写盘、不推进版本', () async {
  final source = _FakeSource(packs: {'packs/pages/demo.json': demoPageJson}, badHash: true);
  final first = await service.check();
  expect(first.failed, 1);
  expect(File('${temp.path}/page_extensions/demo.cashier.json').existsSync(), isFalse);
  expect(await service.state.load(), isEmpty);
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/application/content_feed_test.dart test/infra/file_content_feed_state_store_test.dart`
Expected: FAIL，服务与状态仓库不存在。

- [ ] **Step 3: 实现状态仓库**

- 文件：`<directory>/content_feed_state.json`，格式 `{"schema":1,"versions":{"page:alipay.cashier":4}}`。
- 读取损坏时返回空 map；写入用临时文件 + rename。
- 测试覆盖：保存后新实例读回；损坏文件返回空。

- [ ] **Step 4: 实现检查服务**

`check()` 行为：

1. `source.fetch(Uri.parse('index.json'))` → `parseFeedIndex(text, source.baseUri)`；失败返回 `FeedResult(error: '$e')`。
2. `final installed = await state.load();`
3. 遍历 `index.packs`：
   - 若 `ref.minApiVersion > contentApiVersion`，跳过该包并写 warning；
   - 若 `installed['${kind.name}:${id}'] ?? 0 >= version`，跳过。
5. 下载 `ref.url`；重新计算 `sha256.convert(utf8.encode(text)).toString()`，与 `ref.sha256` 比较。
6. 页面包调用 `pages.import(text, confirmDuplicate: true)`；有 `error` 视为失败。
7. 主题包调用 `themes.import(text)`；有 `error` 视为失败。
8. 成功后写入 `installed`，最后统一 `state.save(installed)`。
9. 单包失败只加 `failed` 并写诊断，不中断其余包。
10. 返回计数与 `checkedAt`。

诊断事件：`content_feed_checked`（含 updated/failed）、`content_feed_pack_failed`（含 id、error）。

- [ ] **Step 5: 运行测试**

Run: `/home/tutu/flutter/bin/flutter test test/application/content_feed_test.dart test/infra/file_content_feed_state_store_test.dart`
Expected: PASS。

- [ ] **Step 6: 提交**

```bash
git add lib/application/usecases/content_feed.dart lib/ports/content_feed.dart \
  lib/infra/feed/file_content_feed_state_store.dart \
  test/application/content_feed_test.dart test/infra/file_content_feed_state_store_test.dart
git commit -m "feat: add content feed update service"
```

---

### Task 4: 自动检查开关与启动接线

**Files:**
- Modify: `lib/ports/ui_prefs.dart`
- Modify: `lib/infra/store/file_ui_prefs_store.dart`
- Modify: `lib/application/usecases/ui_prefs.dart`
- Modify: `lib/app/bootstrap.dart:56-104, 214-234`
- Modify: `lib/app/app.dart`
- Test: `test/infra/ui_prefs_store_test.dart`

**Interfaces:**
- Produces:
  - `UiPrefsStore.loadContentUpdatesEnabled() -> Future<bool>`（默认 false）
  - `UiPrefsStore.saveContentUpdatesEnabled(bool)`
  - `UiPrefsUseCase.contentUpdatesEnabled -> bool`、`Future<void> setContentUpdatesEnabled(bool)`
  - `BootData.contentFeed -> ContentFeedService?`
  - `const String contentFeedBaseUrl = String.fromEnvironment('CONTENT_FEED_BASE_URL');`（在 `bootstrap.dart` 内私有）

- [ ] **Step 1: 写失败测试**

```dart
// 追加到 test/infra/ui_prefs_store_test.dart
test('自动检查开关默认关闭并能落盘', () async {
  final directory = await Directory.systemTemp.createTemp('ui_prefs_feed');
  addTearDown(() => directory.delete(recursive: true));

  final store = FileUiPrefsStore(directory: directory);
  expect(await store.loadContentUpdatesEnabled(), isFalse);
  await store.saveContentUpdatesEnabled(true);
  expect(await FileUiPrefsStore(directory: directory).loadContentUpdatesEnabled(), isTrue);
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/infra/ui_prefs_store_test.dart`
Expected: FAIL，方法未定义。

- [ ] **Step 3: 实现偏好方法**

- 文件键 `contentUpdates`，只接受 bool；其它类型按 false。
- `UiPrefsUseCase` 加载时读一次，提供 getter/setter；setter 先写后改内存。

- [ ] **Step 4: 接线 bootstrap 与启动检查**

`bootstrap()`：

```dart
const baseUrl = String.fromEnvironment('CONTENT_FEED_BASE_URL');
ContentFeedService? contentFeed;
if (baseUrl.isNotEmpty) {
  contentFeed = ContentFeedService(
    source: HttpContentFeedSource(baseUri: Uri.parse(baseUrl)),
    pages: pageExtensions,
    themes: themePacks,
    state: FileContentFeedStateStore(
      directory: Directory('${support.path}${Platform.pathSeparator}content_feed'),
    ),
    diagnostics: diagnostics,
  );
}
```

- `BootData` 增加可选 `contentFeed`。
- `baseUrl` 为空时 `contentFeed == null`，设置页不显示检查按钮。
- 启动检查放在 `app.dart` 的 `_load()` 之后：

```dart
final data = await (widget.boot ?? bootstrap)();
if (data.uiPrefs.contentUpdatesEnabled && data.contentFeed != null) {
  unawaited(data.contentFeed!.check());
}
```

用 `import 'dart:async';`。检查失败只写诊断，不打断启动、不弹窗。

- [ ] **Step 5: 运行测试与静态检查**

Run: `/home/tutu/flutter/bin/flutter test test/infra/ui_prefs_store_test.dart test/app && /home/tutu/flutter/bin/flutter analyze`
Expected: PASS。

- [ ] **Step 6: 提交**

```bash
git add lib/ports/ui_prefs.dart lib/infra/store/file_ui_prefs_store.dart \
  lib/application/usecases/ui_prefs.dart lib/app/bootstrap.dart lib/app/app.dart \
  test/infra/ui_prefs_store_test.dart
git commit -m "feat: wire optional content feed checks"
```

---

### Task 5: 设置页内容更新卡

**Files:**
- Create: `lib/ui/widgets/content_update_card.dart`
- Modify: `lib/ui/pages/settings_page.dart:30-120`
- Modify: `lib/ui/pages/home_page.dart:157-170`
- Test: `test/ui/content_update_card_test.dart`
- Test: `test/ui/settings_page_test.dart`

**Interfaces:**
- Consumes: `UiPrefsUseCase`、`ContentFeedService.check`、`FeedResult`。
- Produces:
  - `ContentUpdateCard({required UiPrefsUseCase prefs, required Future<FeedResult> Function()? check})`
  - `SettingsPage.contentFeed -> ContentFeedService?`

- [ ] **Step 1: 写失败测试**

```dart
// test/ui/content_update_card_test.dart
testWidgets('开关默认关闭，点击检查后显示计数', (tester) async {
  final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
  var checks = 0;
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: ContentUpdateCard(
        prefs: prefs,
        check: () async {
          checks++;
          return FeedResult(
            updatedPages: 2, updatedThemes: 1, failed: 0,
            checkedAt: DateTime(2026, 11, 15, 9, 30),
          );
        },
      ),
    ),
  ));

  expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
  await tester.tap(find.text('立即检查'));
  await tester.pumpAndSettle();
  expect(checks, 1);
  expect(find.textContaining('页面规则 +2'), findsOneWidget);
  expect(find.textContaining('主题 +1'), findsOneWidget);
});

testWidgets('打开开关会持久化', (tester) async {
  final store = MemoryUiPrefsStore();
  final prefs = UiPrefsUseCase(store: store);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: ContentUpdateCard(prefs: prefs, check: null)),
  ));
  await tester.tap(find.byType(Switch));
  await tester.pumpAndSettle();
  expect(prefs.contentUpdatesEnabled, isTrue);
  expect(await store.loadContentUpdatesEnabled(), isTrue);
});
```

```dart
// 追加到 test/ui/settings_page_test.dart
testWidgets('设置页在开启内容源时显示内容更新卡', (tester) async {
  // settings(...) 传 contentFeed 后，断言 find.text('内容更新') 存在。
});
```

- [ ] **Step 2: 运行测试，确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/content_update_card_test.dart test/ui/settings_page_test.dart`
Expected: FAIL，控件与入口不存在。

- [ ] **Step 3: 实现卡片**

- 标题「内容更新」，副标题「只下载规则与主题，不上传任何数据。」
- `SwitchListTile`：“自动检查更新”，绑定 `prefs.contentUpdatesEnabled`，切换调用 setter。
- `OutlinedButton`：「立即检查」；`check == null` 时禁用并显示「未配置内容源」。
- 检查中禁用按钮并显示进度；完成后显示：
  - 无更新：`已是最新`
  - 有更新：`页面规则 +N，主题 +M`
  - 失败：`失败 K 项，详见诊断日志`
  - 异常：错误文案
- 时间格式 `HH:mm`，不引入 `intl`，手写两位补零。

- [ ] **Step 4: 接入设置页**

- `SettingsPage` 增加可选 `contentFeed`。
- 在「自动记账」分组之后、「高级」之前插入：
  `if (contentFeed != null && uiPrefs != null) ContentUpdateCard(prefs: uiPrefs!, check: contentFeed!.check)`。
- `HomePage` 增加可选 `contentFeed` 并传给 `SettingsPage`；`app.dart` 传入 `data.contentFeed`。

- [ ] **Step 5: 运行 UI 测试与全量回归**

Run: `/home/tutu/flutter/bin/flutter test test/ui test/app && /home/tutu/flutter/bin/flutter analyze`
Expected: PASS。

- [ ] **Step 6: 提交**

```bash
git add lib/ui/widgets/content_update_card.dart lib/ui/pages/settings_page.dart \
  lib/ui/pages/home_page.dart lib/app/app.dart \
  test/ui/content_update_card_test.dart test/ui/settings_page_test.dart
git commit -m "feat: add content update settings card"
```
