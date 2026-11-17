# 无障碍识别管理 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把「页面适配」改成「无障碍识别管理」：按识别方式、应用、页面三级启停页面文字读取与截图 OCR。

**Architecture:** 沿用一份适配 JSON 一页规则的模型；给 schema 加 `appName`，给页面加 `PageMethod` 归属，停用状态按方式写进 `settings.json`（`disabledTree` / `disabledOcr`）。管理页用 Application 层组装的只读视图渲染两个可展开区块；注入前在 Dart 侧裁剪规则，Kotlin 不改。

**Tech Stack:** Flutter / Dart 3、flutter_test、现有 `MethodChannel('flowledger/capture')` 注入。

**Spec:** `docs/superpowers/specs/2026-11-17-page-recognition-management-design.md`

## Global Constraints

- UI 文案中文、精简；隐私边界与生效时机只放在「?」弹层。
- 不新增依赖；不改 Kotlin（`PageOcr`、`PageGate`、`PageWatcher` 保持原样）。
- 启停只落盘，重启应用后生效；不推进解析版本，不重放历史。
- 设置页不再有独立的「页面识别」卡片。
- 应用列表只来自 `page_rules.dart` 内置来源与导入文件声明；不枚举已安装应用。
- `appName` 选填，≤128 字；应用显示名优先级：内置 `label` → 文件 `appName` → 包名。
- 微信转账两页（`wechat.transfer_in` / `wechat.transfer_out`）合并为 `@group:wechat.transfer` 一页管理。
- `PageWordsChannel.version` 保持 `9`（注入 payload 结构不变）。

## Review Focus

- 旧版 `settings.json` 只有 `disabledBuiltins`：升级后必须同时停用两种方式，不能把用户关掉的页面重新打开。测试在 Task 3。
- 导入文件没写 `appName` 且包名未登记：显示包名而不是空白或规则名。测试在 Task 2、Task 4。
- 微信转账组停用后，共用状态机不能再生成转账/退款流水。测试在 Task 6。
- 只关「其他页面」但保留某条页面规则：该页面仍应被读取和解析；反过来只关页面时包内其他页面仍走内置粗筛。测试在 Task 5、Task 6。
- 读页面文字总开关关闭时，截图识别必须一起失效；OCR 区块的开关要置灰。测试在 Task 5、Task 7。

---

### Task 1: schema 支持 `appName`

**Files:**
- Modify: `lib/domain/parser/page_extension.dart`
- Test: `test/domain/page_extension_test.dart`

**Interfaces:**
- Produces: `PageExtension.appName`（`String?`）；`PageExtension.toJson()['appName']` 仅在非空时出现。

- [ ] **Step 1: 写失败测试**

在 `test/domain/page_extension_test.dart` 末尾追加：

```dart
test('X-40 appName 可选，写入展示名并 round-trip', () {
  final withName = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.app",
  "name": "示例页面",
  "appName": "示例应用",
  "priority": 100,
  "match": { "package": "com.example.pay" },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
  expect(withName.appName, '示例应用');
  expect(withName.toJson()['appName'], '示例应用');

  final without = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.noapp",
  "name": "无应用名",
  "priority": 100,
  "match": { "package": "com.example.pay" },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
  expect(without.appName, isNull);
  expect(without.toJson().containsKey('appName'), isFalse);
});

test('X-41 appName 不是字符串或过长时整份拒绝', () {
  String json(String appName) => '''
{
  "schema": 1,
  "id": "demo.bad",
  "name": "坏应用名",
  "appName": $appName,
  "priority": 100,
  "match": { "package": "com.example.pay" },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''';
  expect(() => PageExtension.fromJsonString(json('123')),
      throwsA(isA<PageExtensionError>()));
  expect(() => PageExtension.fromJsonString(json('"${'长' * 129}"')),
      throwsA(isA<PageExtensionError>()));
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/domain/page_extension_test.dart`
Expected: FAIL，`appName` 被当成未知字段。

- [ ] **Step 3: 实现**

`PageExtension` 增加 `final String? appName;` 与构造参数 `this.appName`；`fromJson` 用 `appName: json.containsKey('appName') ? _string(json, 'appName') : null`；`toJson` 在 `name` 后加 `if (appName != null) 'appName': appName,`；`_topKeys` 加入 `'appName'`。

- [ ] **Step 4: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/domain/page_extension_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/domain/parser/page_extension.dart test/domain/page_extension_test.dart
git commit -m "feat: 页面适配文件支持 appName"
```

---

### Task 2: 页面方法、页面键与应用名

**Files:**
- Modify: `lib/domain/parser/page_extension.dart`（加 `PageMethod`）
- Create: `lib/domain/parser/page_recognition.dart`
- Test: `test/domain/page_recognition_test.dart`

**Interfaces:**
- Produces:
  - `enum PageMethod { tree, ocr }`（放在 `page_extension.dart`，避免 domain 文件互相 import）
  - `const wechatTransferGroupKey = '@group:wechat.transfer';`
  - `const wechatTransferPageIds = {'wechat.transfer_in', 'wechat.transfer_out'};`
  - `String packagePageKey(String packageName)`
  - `PageMethod pageMethodOf(PageExtension extension)`
  - `String pageKeyOf(PageExtension extension)`
  - `String pageLabelOf(PageExtension extension)`（转账组固定显示「微信转账」）
  - `String appLabelOf(PageExtension extension)`
  - `bool extensionMatchesPage(PageExtension extension, PaymentPageText page, List<String> lines)`（同时看 `activityContains` 与 `ocrActivityContains`，用于判断被停用的页面是否命中当前事件）

- [ ] **Step 1: 写失败测试**

新建 `test/domain/page_recognition_test.dart`：

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/page_text.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/page_recognition.dart';

PageExtension _page(String id) => PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "$id",
  "name": "$id",
  "priority": 100,
  "match": { "package": "com.example.pay" },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');

PageExtension _builtin(String file) =>
    PageExtension.fromJsonString(File('assets/pages/$file').readAsStringSync());

void main() {
  test('PR-01 内置页面按实际识别方式归档', () {
    expect(pageMethodOf(_builtin('alipay_transfer.json')), PageMethod.tree);
    expect(pageMethodOf(_builtin('douyin_bill_detail.json')), PageMethod.tree);
    expect(pageMethodOf(_builtin('wechat_transfer_in.json')), PageMethod.ocr);
    expect(pageMethodOf(_builtin('wechat_luckymoney_in.json')), PageMethod.ocr);
    expect(pageMethodOf(_builtin('wechat_appbrand_bill_detail.json')),
        PageMethod.ocr);
  });

  test('PR-02 微信转账两页共用一个键', () {
    expect(pageKeyOf(_builtin('wechat_transfer_in.json')),
        wechatTransferGroupKey);
    expect(pageKeyOf(_builtin('wechat_transfer_out.json')),
        wechatTransferGroupKey);
    expect(pageKeyOf(_builtin('alipay_transfer.json')), 'alipay.transfer');
    expect(pageLabelOf(_builtin('wechat_transfer_out.json')), '微信转账');
    expect(pageLabelOf(_builtin('alipay_transfer.json')), '支付宝转账成功页');
  });

  test('PR-03 应用名优先内置来源，其次 appName，最后包名', () {
    expect(appLabelOf(_builtin('alipay_transfer.json')), '支付宝');
    expect(appLabelOf(_page('demo.unknown')), 'com.example.pay');
    final named = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.named",
  "name": "示例页",
  "appName": "示例应用",
  "priority": 100,
  "match": { "package": "com.example.pay" },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
    expect(appLabelOf(named), '示例应用');
    expect(packagePageKey('com.example.pay'), '@package:com.example.pay');
  });

  test('PR-04 停用页匹配同时看 OCR Activity 与页面文字', () {
    final page = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.ocr",
  "name": "示例 OCR 页",
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "ocrActivityContains": ["BlankTreeActivity"],
    "anyLineContains": ["支付成功"]
  },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
    const text = PaymentPageText(
      packageName: 'com.example.pay',
      activity: 'com.example.pay.BlankTreeActivity',
      lines: ['支付成功', '¥ 12.00'],
    );
    expect(extensionMatchesPage(page, text, text.lines), isTrue);

    const other = PaymentPageText(
      packageName: 'com.example.pay',
      activity: 'com.example.pay.OtherActivity',
      lines: ['支付成功', '¥ 12.00'],
    );
    expect(extensionMatchesPage(page, other, other.lines), isFalse);
  });
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/domain/page_recognition_test.dart`
Expected: FAIL，`page_recognition.dart` 不存在。

- [ ] **Step 3: 实现**

新建 `lib/domain/parser/page_recognition.dart`（`PageMethod` 加在 `page_extension.dart` 里）：

```dart
import '../model/page_text.dart';
import 'page_extension.dart';
import 'page_rules.dart';

const wechatTransferGroupKey = '@group:wechat.transfer';
const wechatTransferPageIds = {'wechat.transfer_in', 'wechat.transfer_out'};

String packagePageKey(String packageName) => '@package:$packageName';

/// 声明了 OCR Activity，或普通 Activity 命中所属包的内置 OCR 片段，
/// 就按截图识别处理；其余页面读无障碍节点。
PageMethod pageMethodOf(PageExtension extension) {
  final match = extension.match;
  if (match.ocrActivityContains.isNotEmpty) return PageMethod.ocr;
  final hints = pageSourceOf(match.packageName)?.ocrActivityHints ?? const [];
  if (match.activityContains.any((activity) => hints.any(activity.contains))) {
    return PageMethod.ocr;
  }
  return PageMethod.tree;
}

String pageKeyOf(PageExtension extension) =>
    wechatTransferPageIds.contains(extension.id)
        ? wechatTransferGroupKey
        : extension.id;

String pageLabelOf(PageExtension extension) =>
    pageKeyOf(extension) == wechatTransferGroupKey ? '微信转账' : extension.name;

String appLabelOf(PageExtension extension) {
  final source = pageSourceOf(extension.match.packageName);
  if (source != null) return source.label;
  return extension.appName ?? extension.match.packageName;
}

bool extensionMatchesPage(
  PageExtension extension,
  PaymentPageText page,
  List<String> lines,
) {
  final match = extension.match;
  final activities = [...match.activityContains, ...match.ocrActivityContains];
  if (activities.isNotEmpty && !activities.any(page.activity.contains)) {
    return false;
  }
  if (match.anyLineContains.isNotEmpty &&
      !match.anyLineContains.any(
        (word) => lines.any((line) => line.contains(word)),
      )) {
    return false;
  }
  return !match.noLineContains.any(
    (word) => lines.any((line) => line.contains(word)),
  );
}
```

`page_recognition.dart` 顶部补 `import '../model/page_text.dart';`。

- [ ] **Step 4: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/domain/page_recognition_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/domain/parser/page_recognition.dart test/domain/page_recognition_test.dart
git commit -m "feat: 页面识别方式与应用分组键"
```

---

### Task 3: 按方式保存启停状态

**Files:**
- Modify: `lib/domain/parser/page_extension.dart`（`PageExtensionEntry`、`PageExtensionCatalog`）
- Modify: `lib/ports/page_extensions.dart`
- Modify: `lib/infra/parser/page_extension_store.dart`
- Test: `test/infra/page_extension_store_test.dart`

**Interfaces:**
- `PageExtensionEntry` 新增 `String packageName`（默认 `''`）与 `PageMethod? method`；页面键统一用 `page_recognition.dart` 的 `pageKeyOf(extension)` 计算，不放进 Entry（避免 domain 文件互相 import）。
- `PageExtensionCatalog` 新增 `Set<String> disabledTree`、`Set<String> disabledOcr`（默认 `const {}`）。
- `PageExtensionRepository` 用下面这个方法替换 `setBuiltinEnabled`：

```dart
Future<PageExtensionCatalog> setPagesEnabled({
  required PageMethod method,
  required Iterable<String> keys,
  required bool enabled,
});
```

- `PageExtensionStore` 的 `settings.json` 读写 `disabledTree` / `disabledOcr`；只在新字段都缺失时用旧 `disabledBuiltins` 迁移。

- [ ] **Step 1: 写失败测试**

在 `test/infra/page_extension_store_test.dart` 中：

0. 顶部补 `import 'package:flowledger/domain/parser/page_recognition.dart';`。

1. 把 S-12 里的 `setBuiltinEnabled('demo.builtin', false)` / `(..., true)` 改为：
```dart
final disabled = await builtinStore.setPagesEnabled(
  method: PageMethod.tree,
  keys: ['demo.builtin'],
  enabled: false,
);
...
final enabled = await builtinStore.setPagesEnabled(
  method: PageMethod.tree,
  keys: ['demo.builtin'],
  enabled: true,
);
```
并断言 `disabled.disabledTree` 包含 `demo.builtin`、`disabled.disabledOcr` 为空。

2. 追加：

```dart
test('S-14 旧 disabledBuiltins 迁移成两种方式都停用', () async {
  File('${directory.path}${Platform.pathSeparator}settings.json')
      .writeAsStringSync(
          '{"disabledBuiltins":["demo.builtin","wechat.transfer_out"]}');
  final bundle = _MemoryBundle({
    'builtin.json': jsonEncode(extensionJson(id: 'demo.builtin')),
  });
  final builtinStore = PageExtensionStore(
    directory: directory,
    bundle: bundle,
    builtinAssets: const ['builtin.json'],
  );
  final catalog = await builtinStore.load();
  expect(catalog.extensions, isEmpty);
  expect(catalog.disabledTree, contains('demo.builtin'));
  expect(catalog.disabledOcr, contains('demo.builtin'));
  expect(catalog.disabledTree, contains(wechatTransferGroupKey));
  expect(catalog.disabledOcr, contains(wechatTransferGroupKey));
});

test('S-15 OCR 页停用写入 disabledOcr，不影响页面文字', () async {
  final result = await store.importText(jsonEncode({
    ...extensionJson(id: 'demo.ocr'),
    'match': {
      'package': 'com.example.pay',
      'activityContains': ['ResultActivity'],
      'ocrActivityContains': ['BlankTreeActivity'],
    },
  }));
  expect(result.catalog.extensions, hasLength(1));

  final disabled = await store.setPagesEnabled(
    method: PageMethod.ocr,
    keys: ['demo.ocr'],
    enabled: false,
  );
  expect(disabled.disabledOcr, contains('demo.ocr'));
  expect(disabled.disabledTree, isEmpty);
  expect(disabled.extensions, isEmpty);

  final reloaded = await store.load();
  expect(reloaded.entries.single.enabled, isFalse);
  expect(reloaded.entries.single.method, PageMethod.ocr);
});

test('S-16 导入或编辑后重新启用停用的导入页', () async {
  await store.importText(jsonEncode(extensionJson(id: 'demo.cashier')));
  await store.setPagesEnabled(
    method: PageMethod.tree,
    keys: ['demo.cashier'],
    enabled: false,
  );
  expect((await store.load()).extensions, isEmpty);

  final again = await store.importText(
    jsonEncode(extensionJson(id: 'demo.cashier')),
  );
  expect(again.catalog.disabledTree, isNot(contains('demo.cashier')));
  expect(again.catalog.extensions, hasLength(1));
});

test('S-17 导入未登记包且没写 appName 时提示按包名显示', () async {
  final result = await store.importText(jsonEncode(extensionJson(id: 'demo.noapp')));
  expect(result.warning, contains('appName'));
});
```

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/infra/page_extension_store_test.dart`
Expected: FAIL，`setPagesEnabled` / 新字段不存在。

- [ ] **Step 3: 实现**

1. `PageExtensionEntry` 加字段与 `key` getter；`freeze()` 带上 `packageName`、`method`。
2. `PageExtensionCatalog` 加两个集合。
3. Port 换方法（import `page_recognition.dart`）。
4. Store：
   - `_readSettings()` 返回 `({Set<String> disabledTree, Set<String> disabledOcr})`；两个新字段都缺失时把旧 `disabledBuiltins` 同时放进两个集合，并把 `wechat.transfer_in` / `wechat.transfer_out` 展开成 `wechatTransferGroupKey`。
   - `_writeSettings(tree, ocr)` 写两个排序后的数组。
   - `load()` 对所有无错误的条目（内置与导入）设置 `packageName`、`method = pageMethodOf(extension)`、`enabled = !对应集合.contains(pageKeyOf(extension))`；停用时 `note = '已停用'`。
   - `setPagesEnabled`：读设置、改对应集合、写盘、`return load()`。
   - `_savedResult`：加载后若保存的条目 key 在对应停用集合里，`setPagesEnabled(..., enabled: true)` 再重查一次保存条目；`appName` 缺失且包名未在内置 `pageSources` 登记时，warning 追加「未声明 appName，将按包名显示」。需要 import `page_rules.dart`。

- [ ] **Step 4: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/infra/page_extension_store_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/domain/parser/page_extension.dart lib/ports/page_extensions.dart lib/infra/parser/page_extension_store.dart test/infra/page_extension_store_test.dart
git commit -m "feat: 页面启停按识别方式落盘"
```

---

### Task 4: 按方式与应用分组的只读视图

**Files:**
- Create: `lib/application/views/page_recognition.dart`
- Test: `test/application/page_recognition_view_test.dart`

**Interfaces:**
- Produces:

```dart
final class PageRecognitionPage {
  const PageRecognitionPage({
    required this.key,
    required this.label,
    required this.enabled,
    required this.status,
    this.entry,
  });
  final String key;
  final String label;
  final bool enabled;
  final String status; // '' / '已停用' / '未生效' / note
  final PageExtensionEntry? entry; // 虚拟页为 null
}

final class PageRecognitionApp {
  const PageRecognitionApp({
    required this.packageName,
    required this.label,
    required this.pages,
  });
  final String packageName;
  final String label;
  final List<PageRecognitionPage> pages;
  int get enabledCount;
  bool get allEnabled;
}

final class PageRecognitionSection {
  const PageRecognitionSection({required this.method, required this.apps});
  final PageMethod method;
  final List<PageRecognitionApp> apps;
  bool get isEmpty;
}

final class PageRecognitionView {
  const PageRecognitionView({required this.tree, required this.ocr});
  final PageRecognitionSection tree;
  final PageRecognitionSection ocr;
}

PageRecognitionView buildPageRecognition({
  required List<PageExtensionEntry> entries,
  required Set<String> disabledTree,
  required Set<String> disabledOcr,
});
```

- [ ] **Step 1: 写失败测试**

新建 `test/application/page_recognition_view_test.dart`：

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/views/page_recognition.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/page_recognition.dart';

PageExtensionEntry _entry(String file, {bool enabled = true}) {
  final extension = PageExtension.fromJsonString(
    File('assets/pages/$file').readAsStringSync(),
  );
  return PageExtensionEntry(
    source: file,
    origin: PageExtensionOrigin.builtin,
    label: extension.name,
    text: '',
    enabled: enabled,
    active: enabled,
    extension: extension,
    packageName: extension.match.packageName,
    method: pageMethodOf(extension),
  );
}

void main() {
  test('VR-01 微信转账进截图识别，微信的包内其他页面进页面文字', () {
    final view = buildPageRecognition(
      entries: [_entry('wechat_transfer_in.json')],
      disabledTree: const {},
      disabledOcr: const {},
    );
    final wechatTree = view.tree.apps.singleWhere(
      (app) => app.packageName == 'com.tencent.mm',
    );
    expect(wechatTree.label, '微信支付');
    expect(wechatTree.pages.single.label, '其他页面');
    expect(view.ocr.apps.single.packageName, 'com.tencent.mm');
    expect(view.ocr.apps.single.pages.single.label, '微信转账');
    expect(view.ocr.apps.single.pages.single.key, wechatTransferGroupKey);
  });

  test('VR-01b 微信转账收款与付款合并成同一行', () {
    final view = buildPageRecognition(
      entries: [
        _entry('wechat_transfer_in.json'),
        _entry('wechat_transfer_out.json'),
      ],
      disabledTree: const {},
      disabledOcr: const {},
    );
    final wechat = view.ocr.apps.single;
    expect(wechat.pages, hasLength(1));
    expect(wechat.pages.single.key, wechatTransferGroupKey);
    expect(wechat.pages.single.label, '微信转账');
  });

  test('VR-02 整包放行应用只有一个「其他页面」并可停用', () {
    final view = buildPageRecognition(
      entries: const [],
      disabledTree: {packagePageKey('com.sankuai.meituan')},
      disabledOcr: const {},
    );
    final meituan = view.tree.apps.singleWhere(
      (app) => app.packageName == 'com.sankuai.meituan',
    );
    expect(meituan.label, '美团');
    expect(meituan.pages.single.label, '其他页面');
    expect(meituan.pages.single.enabled, isFalse);
    expect(meituan.pages.single.status, '已停用');
  });

  test('VR-03 导入文件的应用名与错误条目', () {
    final extension = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.app",
  "name": "示例页",
  "appName": "示例应用",
  "priority": 100,
  "match": { "package": "com.example.pay", "activityContains": ["ResultActivity"] },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
    final view = buildPageRecognition(
      entries: [
        PageExtensionEntry(
          source: '/tmp/demo.app.json',
          origin: PageExtensionOrigin.imported,
          label: extension.name,
          text: '',
          enabled: true,
          active: true,
          extension: extension,
          packageName: extension.match.packageName,
          method: pageMethodOf(extension),
        ),
        const PageExtensionEntry(
          source: '/tmp/broken.json',
          origin: PageExtensionOrigin.imported,
          label: '导入的适配文件 2',
          text: '{}',
          enabled: false,
          error: '不是有效的 JSON',
        ),
      ],
      disabledTree: const {},
      disabledOcr: const {},
    );
    final app = view.tree.apps.singleWhere(
      (app) => app.packageName == 'com.example.pay',
    );
    expect(app.label, '示例应用');
    expect(app.pages.single.label, '示例页');
    expect(
      view.tree.apps.any((app) => app.label == '导入的适配文件 2'),
      isFalse,
    );
  });

  test('VR-04 应用批量状态按页面计算', () {
    final view = buildPageRecognition(
      entries: [
        _entry('alipay_transfer.json'),
        _entry('alipay_withdraw.json', enabled: false),
      ],
      disabledTree: const {'alipay.withdraw'},
      disabledOcr: const {},
    );
    final alipay = view.tree.apps.singleWhere(
      (app) => app.packageName == 'com.eg.android.AlipayGphone',
    );
    // 其他页面 + 传入的两条页面（测试只给两条内置规则）
    expect(alipay.pages, hasLength(3));
    expect(alipay.enabledCount, 2);
    expect(alipay.allEnabled, isFalse);
  });
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/application/page_recognition_view_test.dart`
Expected: FAIL，文件不存在。

- [ ] **Step 3: 实现**

算法要点：

- 跳过 `extension == null || error != null` 的条目；`method` 为空时用 `pageMethodOf(extension)` 现算，`packageName` 为空时用 `extension.match.packageName`。
- 同一应用内按 `pageKeyOf` 去重（微信转账两页只留一行），页面名用 `pageLabelOf`。
- 应用名用 `appLabelOf(extension)`；包内页面按条目顺序排列。
- 页面文字区块为每个非 `ios.` 的内置 `pageSources` 加一行虚拟页，键 `packagePageKey(package)`，名称「其他页面」，启用状态由 `disabledTree` 决定。条件：`activities`、`activityHints`、`allowAnyActivity` 至少一项非空。
- 应用顺序：内置 `pageSources` 顺序在前，导入独有包按包名排序在后。
- 状态：`!enabled ? '已停用' : (note ?? (active ? '' : '未生效'))`。
- 截图识别区块只收 OCR 页面条目，不收虚拟页。
- `enabledCount` / `allEnabled` 按 `pages` 计算；空列表 `allEnabled` 为 false。

- [ ] **Step 4: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/application/page_recognition_view_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/application/views/page_recognition.dart test/application/page_recognition_view_test.dart
git commit -m "feat: 按方式与应用组装识别页面视图"
```

---

### Task 5: 注入前按方式裁剪规则

**Files:**
- Modify: `lib/infra/capture/page_words_channel.dart`
- Test: `test/boundary/page_words_injection_test.dart`

**Interfaces:**
- `PageWordsChannel.inject` 变为：

```dart
Future<void> inject({
  List<PageExtension> extensions = const [], // 全部有效页面，含被停用的
  Set<String> disabledTree = const {},
  Set<String> disabledOcr = const {},
})
```

- [ ] **Step 1: 写失败测试**

在 `test/boundary/page_words_injection_test.dart` 追加：

```dart
test('停用的页面文字页不进注入，也不带它的成功词', () async {
  calls.clear();
  final custom = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.custom",
  "name": "自定义页",
  "priority": 100,
  "match": { "package": "com.example.pay", "activityContains": ["ResultActivity"] },
  "successWords": ["自定义成功"],
  "account": { "default": "示例余额" }
}
''');
  await const PageWordsChannel(channel: channel).inject(
    extensions: [custom],
    disabledTree: {'demo.custom'},
  );

  final args = calls.single;
  final sources = sourcesOf(args);
  expect(
    sources.any((source) => source['package'] == 'com.example.pay'),
    isFalse,
  );
  expect(args['prompts'], isNot(contains('自定义成功')));
});

test('停用 OCR 页后 ocrGated 清空，页面文字页仍保留', () async {
  calls.clear();
  await const PageWordsChannel(channel: channel).inject(
    extensions: [_demo(), _blankTree()],
    disabledOcr: {'demo.ocr'},
  );

  final source = sourceOf(sourcesOf(calls.single), 'com.example.pay');
  expect(source['hints'], contains('ResultActivity'));
  expect(source['ocrGated'], isEmpty);
});

test('停用整包放行应用后不再注入它的来源', () async {
  calls.clear();
  await const PageWordsChannel(channel: channel).inject(
    disabledTree: {packagePageKey('com.sankuai.meituan')},
  );
  expect(
    sourceOfOrNull(sourcesOf(calls.single), 'com.sankuai.meituan'),
    isNull,
  );
});

test('停用页的独有 Activity 进 blocked，共享 Activity 不封死', () async {
  PageExtension page(String id, String activity) => PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "$id",
  "name": "$id",
  "priority": 100,
  "match": { "package": "com.example.pay", "activityContains": ["$activity"] },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
  calls.clear();
  await const PageWordsChannel(channel: channel).inject(
    extensions: [
      page('demo.one', 'OneActivity'),
      page('demo.two', 'TwoActivity'),
      page('demo.shared', 'OneActivity'),
    ],
    disabledTree: {'demo.two'},
  );
  final source = sourceOf(sourcesOf(calls.single), 'com.example.pay');
  expect(source['blocked'], contains('twoactivity'));
  expect(source['blocked'], isNot(contains('oneactivity')));
});

test('只关「其他页面」时，保留的页面规则仍然注入', () async {
  calls.clear();
  await const PageWordsChannel(channel: channel).inject(
    extensions: [_transfer()],
    disabledTree: {packagePageKey('com.eg.android.AlipayGphone')},
  );
  final source = sourceOf(
    sourcesOf(calls.single),
    'com.eg.android.AlipayGphone',
  );
  expect(source['allowAny'], isFalse);
  expect(
    source['hints'],
    contains('com.alipay.mobile.nebulax.xriver.activity.XRiverActivity'),
  );
});

test('微信转账与红包都停用后不再注入内置 OCR 片段', () async {
  calls.clear();
  await const PageWordsChannel(channel: channel).inject(
    disabledOcr: {wechatTransferGroupKey, 'wechat.luckymoney_in'},
  );
  final wechat = sourceOf(sourcesOf(calls.single), 'com.tencent.mm');
  expect(wechat['ocr'], isEmpty);
});
```

需要在该文件顶部补 import：

```dart
import 'package:flowledger/domain/parser/page_recognition.dart';
```

并补一个辅助函数：

```dart
Map<Object?, Object?>? sourceOfOrNull(
  List<Map<Object?, Object?>> sources,
  String packageName,
) {
  for (final source in sources) {
    if (source['package'] == packageName) return source;
  }
  return null;
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/boundary/page_words_injection_test.dart`
Expected: FAIL，`disabledTree` / `disabledOcr` 不是参数。

- [ ] **Step 3: 实现**

- `inject` 透传两个集合给 `_promptsOf` 与 `_sourcesOf`。
- `_promptsOf`：只收「按自身方式未停用」的页面 `successWords`。
- `_sourcesOf` 接收的是**全部有效页面**（含停用的），用它判断内置 OCR 片段是否还有启用页覆盖；实际注入时再按 `disabledTree` / `disabledOcr` 过滤。
- `_sourcesOf`：
  - 遍历扩展时用 `pageMethodOf` / `pageKeyOf`，跳过对应方式的停用页面。
  - 页面文字页把 `activityContains` 并入 `declared`；OCR 页把 `activityContains` 与 `ocrActivityContains` 都并入 `declared`，只把 `ocrActivityContains` 并入 `gatedOcr`。
  - 内置来源：`disabledTree` 含 `packagePageKey(package)` 时清空 `activities`、`activityHints`、`allowAny`。
  - 内置 `ocrActivityHints` 逐个判断：找到覆盖它的页面规则时，只有覆盖页面启用才保留；没有页面规则覆盖时，该包只要还有启用的 OCR 页就保留。
  - 过滤后 `activities`、`hints`、`allowAny`、`ocr`、`ocrGated` 全空的内置来源不注入。
  - 导入独有的包按启用的扩展重建来源；全部停用时不注入。
  - `explicit` 只来自启用的页面文字页。
  - 停用页的 `activityContains` 若没有被同包任何启用页使用，转小写加入该来源的 `blocked`（Kotlin 已优先检查 `blocked`），让独有页面在传输层就不再读取；共享 Activity 保持可读，交给 Dart 按页跳过。
- 保持 `version = 9` 与 payload 键名不变。

- [ ] **Step 4: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/boundary/page_words_injection_test.dart`
Expected: PASS（含原有用例）。

- [ ] **Step 5: 提交**

```bash
git add lib/infra/capture/page_words_channel.dart test/boundary/page_words_injection_test.dart
git commit -m "feat: 注入规则按识别方式裁剪"
```

---

### Task 6: 服务层启停、分组视图与解析拦截

**Files:**
- Modify: `lib/application/usecases/page_extensions.dart`
- Modify: `lib/application/capture/watcher_parsers.dart`
- Modify: `lib/app/bootstrap.dart`
- Test: `test/application/page_extensions_service_test.dart`

**Interfaces:**
- `PageExtensionService`：

```dart
// 回调签名变为三个参数；extensions 是全部有效页面（含停用），
// 注入侧再按两个集合裁剪。
final Future<void> Function(
  List<PageExtension> extensions,
  Set<String> disabledTree,
  Set<String> disabledOcr,
)? onExtensionsChanged;

Set<String> get disabledTree;
Set<String> get disabledOcr;
PageRecognitionView get recognition;

Future<void> setPagesEnabled({
  required PageMethod method,
  required Iterable<String> keys,
  required bool enabled,
});
```

- Parser 在 `_pageDisabled(event)` 为真时直接返回空结果，其余调用 `parsePaymentPageEvent`。
- `parsePaymentPageEvent` 增加两个可选参数：

```dart
CsvParseResult parsePaymentPageEvent(
  CapturedEvent event, {
  List<PageExtension> extensions = const [],
  List<PageExtension> disabledExtensions = const [],
  bool packageTreeDisabled = false,
})
```

行为：`disabledExtensions` 含转账页时不跑转账状态机；启用的页面规则都没命中时，若有被停用规则按页面文字命中则返回空结果；`packageTreeDisabled` 为真且没有页面规则命中时也返回空结果；否则维持原来的通用解析。

- [ ] **Step 1: 写失败测试**

`test/application/page_extensions_service_test.dart`：

1. 顶部补 import：
```dart
import 'dart:io';

import 'package:flowledger/application/views/page_recognition.dart';
import 'package:flowledger/domain/parser/page_recognition.dart';
import 'package:flowledger/ports/billing_watcher.dart';
```

2. 加一个测试服务工厂（文件里原本没有）：

```dart
Future<PageExtensionService> _serviceFor(_Repository repository) async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: _Clock(),
    idGen: _Ids(),
    deviceId: 'dev',
  );
  await session.load();
  final service = PageExtensionService(
    store: repository,
    session: session,
    diagnostics: const _SilentDiagnostics(),
  );
  await service.load();
  return service;
}
```

3. 把文件里两处已有的 `onExtensionsChanged: (extensions) async {` 改成 `onExtensionsChanged: (extensions, _, __) async {`。

4. 把 `_Repository.setBuiltinEnabled` 换成：
```dart
final toggles = <({PageMethod method, List<String> keys, bool enabled})>[];

@override
Future<PageExtensionCatalog> setPagesEnabled({
  required PageMethod method,
  required Iterable<String> keys,
  required bool enabled,
}) async {
  toggles.add((method: method, keys: [...keys], enabled: enabled));
  return catalog;
}
```

5. 追加测试：

```dart
PageExtensionEntry _disabledTransferEntry() {
  final extension = PageExtension.fromJsonString(
    File('assets/pages/wechat_transfer_in.json').readAsStringSync(),
  );
  return PageExtensionEntry(
    source: 'wechat_transfer_in.json',
    origin: PageExtensionOrigin.builtin,
    label: extension.name,
    text: '',
    enabled: false,
    active: false,
    extension: extension,
    packageName: extension.match.packageName,
    method: PageMethod.ocr,
  );
}

test('按应用批量启停写入仓库并标记重启', () async {
  final repository = _Repository(_catalog([_extension('demo.cashier')]));
  final service = await _serviceFor(repository);
  await service.setPagesEnabled(
    method: PageMethod.tree,
    keys: ['demo.cashier', packagePageKey('com.example.pay')],
    enabled: false,
  );
  expect(repository.toggles.single.method, PageMethod.tree);
  expect(repository.toggles.single.keys,
      ['demo.cashier', '@package:com.example.pay']);
  expect(repository.toggles.single.enabled, isFalse);
  expect(service.needsRestart, isTrue);
});

test('转账组停用后页面事件不再生成转账流水', () async {
  final repository = _Repository(PageExtensionCatalog(
    extensions: const [],
    entries: [_disabledTransferEntry()],
    errors: const [],
    revision: 1,
    disabledOcr: {wechatTransferGroupKey},
  ));
  final service = await _serviceFor(repository);
  final result = service.parser(CapturedEvent(
    id: 'p1',
    kind: CaptureKind.wechatPage,
    payload: ['转账给 张三', '¥ 100.00', '转账时间', '2026年11月14日 09:47:46']
        .join('\n'),
    occurredAt: DateTime(2026, 11, 14, 9, 48),
    meta: const {
      'package': 'com.tencent.mm',
      'activity': 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
      'ocr': 'true',
    },
  ));
  expect(result.drafts, isEmpty);
  expect(result.wechatTransfer, isNull);
});

test('整包应用停用后页面事件不再走通用解析', () async {
  final repository = _Repository(PageExtensionCatalog(
    extensions: const [],
    errors: const [],
    revision: 1,
    disabledTree: {packagePageKey('com.sankuai.meituan')},
  ));
  final service = await _serviceFor(repository);
  final result = service.parser(CapturedEvent(
    id: 'p2',
    kind: CaptureKind.page,
    payload: ['支付成功', '¥ 12.00'].join('\n'),
    occurredAt: DateTime(2026, 11, 14, 12),
    meta: const {
      'package': 'com.sankuai.meituan',
      'activity': 'com.sankuai.meituan.MainActivity',
    },
  ));
  expect(result.drafts, isEmpty);
});

test('同一 Activity 下停用一页不影响按文字命中的另一页', () async {
  PageExtension page(String id, String word) => PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "$id",
  "name": "$id",
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "activityContains": ["ResultActivity"],
    "anyLineContains": ["$word"]
  },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
  PageExtensionEntry entry(PageExtension extension, bool enabled) =>
      PageExtensionEntry(
        source: extension.id,
        origin: PageExtensionOrigin.imported,
        label: extension.name,
        text: '',
        enabled: enabled,
        active: enabled,
        extension: extension,
        packageName: extension.match.packageName,
        method: PageMethod.tree,
      );

  final keep = page('demo.keep', '买咖啡');
  final drop = page('demo.drop', '打车');
  final repository = _Repository(PageExtensionCatalog(
    extensions: [keep],
    entries: [entry(keep, true), entry(drop, false)],
    errors: const [],
    revision: 1,
    disabledTree: {'demo.drop'},
  ));
  final service = await _serviceFor(repository);
  CapturedEvent event(String text) => CapturedEvent(
    id: 'p-$text',
    kind: CaptureKind.page,
    payload: [text, '支付成功', '¥ 12.00'].join('\n'),
    occurredAt: DateTime(2026, 11, 14, 12),
    meta: const {
      'package': 'com.example.pay',
      'activity': 'com.example.pay.ResultActivity',
    },
  );

  expect(service.parser(event('打车')).drafts, isEmpty);
  expect(service.parser(event('买咖啡')).drafts, hasLength(1));
});
```

6. 在加载测试里补断言：回调收到的停用集合与 catalog 一致；停用页面仍出现在回调的 `extensions` 列表里（注入侧需要用它判断 OCR 片段覆盖）。

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/application/page_extensions_service_test.dart`
Expected: FAIL，`setPagesEnabled` / `recognition` 不存在。

- [ ] **Step 3: 实现**

- Service 增加 `_disabledTree` / `_disabledOcr`，`_apply` 与 `_observe` 都从 catalog 同步。
- `recognition` 调用 `buildPageRecognition`。
- `setPagesEnabled` 调仓库、`_observe`、`_needsRestart = true`，记 `page_extension_toggled`（字段 `method` / `count` / `enabled`）。
- `_notifyChanged` 用三参数回调，传全部有效页面（`_entries` 里 `extension != null` 的项，含停用页）；`load()` 保持加载后注入。
- parser：

```dart
List<PageExtension> get _disabledExtensions => [
  for (final entry in _entries)
    if (entry.extension != null && _entryDisabled(entry)) entry.extension!,
];

bool _entryDisabled(PageExtensionEntry entry) {
  final extension = entry.extension!;
  final disabled = pageMethodOf(extension) == PageMethod.ocr
      ? _disabledOcr
      : _disabledTree;
  return disabled.contains(pageKeyOf(extension));
}

BillingEventParser get parser => (event) => parsePaymentPageEvent(
  event,
  extensions: _extensions,
  disabledExtensions: _disabledExtensions,
  packageTreeDisabled:
      _disabledTree.contains(packagePageKey(event.meta['package'] ?? '')),
);
```

- `watcher_parsers.dart` 的 `parsePaymentPageEvent`：`disabledExtensions` 含转账页时跳过 `parseWechatTransferPage`；启用规则都没命中后，依次检查被停用规则是否按页面文字命中、`packageTreeDisabled` 是否为真，命中任一就返回空结果（不再走通用解析）。

- `bootstrap.dart` 的回调改成三参数，`_injectPageWords` 增加两个集合参数并传给 `PageWordsChannel.inject`；日志加 `disabledTree` / `disabledOcr` 数量。

- [ ] **Step 4: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/application/page_extensions_service_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/application/usecases/page_extensions.dart lib/application/capture/watcher_parsers.dart lib/app/bootstrap.dart test/application/page_extensions_service_test.dart
git commit -m "feat: 页面启停服务与解析拦截"
```

---

### Task 7: 管理页与设置入口

**Files:**
- Modify: `lib/ui/widgets/page_extension_card.dart`
- Modify: `lib/ui/pages/page_extension_manage_page.dart`
- Modify: `lib/ui/pages/settings_page.dart`
- Test: `test/ui/page_extension_card_test.dart`

**Interfaces:**
- `PageExtensionCard({service, device, prefs, onChanged})`，`prefs` 为 `UiPrefsUseCase?`。
- `PageExtensionManagePage({service, device, prefs})`，`prefs` 为 `UiPrefsUseCase?`；为空时不渲染两个总开关（迁移/测试场景）。
- 测试用 ValueKey：
  - `page-read-switch`、`page-ocr-switch`
  - `page-app-<method>-<package>`（应用批量开关）
  - `page-switch-<method>-<key>`（页面开关）

- [ ] **Step 1: 写失败测试**

更新 `test/ui/page_extension_card_test.dart`：

1. 所有 `PageExtensionCard(...)` 构造加 `prefs: prefs`；在测试里创建：

```dart
Future<UiPrefsUseCase> _prefs() async {
  final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
  await prefs.load();
  return prefs;
}
```

import `package:flowledger/application/usecases/ui_prefs.dart` 与 `package:flowledger/infra/store/file_ui_prefs_store.dart`。

同时把测试文件里 `_serviceFor` 的 `onExtensionsChanged: (extensions) async { ... }` 改成 `(extensions, _, __) async { ... }`。

2. 标题断言从 `'页面适配'` 改为 `'无障碍识别管理'`；入口不再展开列表，直接进入管理页。把 `_openManage` 改为：

```dart
Future<void> _openManage(WidgetTester tester) async {
  await tester.tap(find.text('无障碍识别管理'));
  await tester.pumpAndSettle();
}
```

3. `_Repository` 的 `setBuiltinEnabled` 换成 `setPagesEnabled`，记录调用并返回 `nextCatalog ?? catalog`。

4. 追加测试：

```dart
testWidgets('管理页有页面文字与截图识别两个区块，总开关改偏好', (tester) async {
  final repository = _Repository(_catalog(entries: [_builtinEntry()]));
  final service = await _serviceFor(repository, (_) {});
  final prefs = await _prefs();

  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: PageExtensionCard(
        service: service,
        device: FakeDeviceBridge(),
        prefs: prefs,
      ),
    ),
  ));
  await _openManage(tester);

  expect(find.text('无障碍识别管理'), findsOneWidget);
  expect(find.text('页面文字识别'), findsOneWidget);
  expect(find.text('截图识别'), findsOneWidget);
  expect(
    tester.widget<Switch>(find.byKey(const ValueKey('page-ocr-switch'))).onChanged,
    isNull,
    reason: '读页面文字关闭时截图识别不可开启',
  );

  await tester.tap(find.byKey(const ValueKey('page-read-switch')));
  await tester.pumpAndSettle();
  expect(prefs.pageReadEnabled, isTrue);
  expect(
    tester.widget<Switch>(find.byKey(const ValueKey('page-ocr-switch'))).onChanged,
    isNotNull,
  );

  await tester.tap(find.byTooltip('说明'));
  await tester.pumpAndSettle();
  expect(find.textContaining('图片不保存'), findsOneWidget);
});

testWidgets('应用批量开关按页面键保存并提示重启', (tester) async {
  final repository = _Repository(_catalog(entries: [_builtinEntry()]));
  final service = await _serviceFor(repository, (_) {});
  final prefs = await _prefs();
  repository.nextCatalog = _catalog(
    entries: [_builtinEntry(enabled: false, active: false)],
  );

  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: PageExtensionCard(
        service: service,
        device: FakeDeviceBridge(),
        prefs: prefs,
      ),
    ),
  ));
  await _openManage(tester);

  await tester.tap(
    find.byKey(const ValueKey('page-app-tree-com.eg.android.AlipayGphone')),
  );
  await tester.pumpAndSettle();

  expect(repository.toggles.single.method.name, 'tree');
  expect(repository.toggles.single.keys, contains('alipay.transfer'));
  expect(find.text('重启应用'), findsOneWidget);
});
```

`_Repository` 里：

```dart
final toggles =
    <({PageMethod method, List<String> keys, bool enabled})>[];

@override
Future<PageExtensionCatalog> setPagesEnabled({
  required PageMethod method,
  required Iterable<String> keys,
  required bool enabled,
}) async {
  toggles.add((method: method, keys: [...keys], enabled: enabled));
  return nextCatalog ?? catalog;
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `/home/tutu/flutter/bin/flutter test test/ui/page_extension_card_test.dart`
Expected: FAIL，构造参数与标题不符。

- [ ] **Step 3: 实现**

1. `PageExtensionCard`：
   - 去掉展开列表与本地重启逻辑；改成 `LedgerGlassCard` + `ListTile`：
     - `onTap` 打开 `PageExtensionManagePage(service, device, prefs)`；
     - 标题「无障碍识别管理」；
     - 副标题 `service.needsRestart ? '已保存，重启应用后生效' : '按应用管理页面文字与截图识别'`；
     - trailing `chevron_right`；
     - 返回后 `setState` 并调用 `onChanged`。
2. `PageExtensionManagePage`：
   - 构造加 `UiPrefsUseCase? prefs`；为空时两个总开关隐藏，只保留应用/页面启停。
   - AppBar 标题「无障碍识别管理」；actions 放「说明」IconButton（`Icons.help_outline`，tooltip「说明」），打开帮助弹层（文案：两种方式的区别、总开关与按应用/页面关闭的区别、应用列表来源、`appName`、重启生效、关闭不改历史）。
   - Body 顶部两个区块：自绘 `ExpansionTile`，`initiallyExpanded` 为 `method == tree`；标题行用 `Row`：[Expanded(标题+一句话副标题), Switch(key)]。
     - 页面文字开关 `key: ValueKey('page-read-switch')`，调用 `prefs.setPageReadEnabled`。
     - 截图开关 `key: ValueKey('page-ocr-switch')`，`onChanged: prefs.pageReadEnabled ? _setOcr : null`；副标题在未开启读文字时写「先开启页面文字识别」。
   - 每个区块内用 `service.recognition.tree.apps` / `.ocr.apps` 渲染应用行与页面行：
     - 应用行：`ExpansionTile`，标题行含应用名、`${enabledCount}/${pages.length} 页`、批量 `Switch(key: ValueKey('page-app-${method.name}-${app.packageName}'))`；批量值 = `allEnabled`，切换时调用 `service.setPagesEnabled(method: method, keys: app.pages.map((p) => p.key), enabled: value)`。
     - 页面行：`ListTile`，标题 `page.label`，`subtitle` 为 `page.status`（空则 `SizedBox.shrink`），trailing 为 `Row(mainAxisSize.min)`：导入页的溢出菜单（编辑/删除）+ `Switch(key: ValueKey('page-switch-${method.name}-${page.key}'))`。
     - 页面开关调用 `service.setPagesEnabled(method: method, keys: [page.key], enabled: value)`。
   - 区块为空时一行「还没有可识别的应用」。
   - 错误条目列表保留在区块下方：`service.entries.where((e) => e.error != null)`，显示 label + error，导入文件给删除按钮。
   - 底部「导入适配文件」与重启提示保持原样。
   - 所有服务调用外面包 `_busy`，失败用 SnackBar 报错；成功后 `setState`。
3. `settings_page.dart`：
   - 删除 `_PageCaptureSwitchesCard` 类与「自动记账」里对它的引用。
   - `PageExtensionCard` 调用加 `prefs: uiPrefs`（可空，不用 `!`）。

- [ ] **Step 4: 跑测试确认通过**

Run: `/home/tutu/flutter/bin/flutter test test/ui/page_extension_card_test.dart`
Expected: PASS。

- [ ] **Step 5: 提交**

```bash
git add lib/ui/widgets/page_extension_card.dart lib/ui/pages/page_extension_manage_page.dart lib/ui/pages/settings_page.dart test/ui/page_extension_card_test.dart
git commit -m "feat: 无障碍识别管理页"
```

---

### Task 8: 文档与全量验证

**Files:**
- Modify: `docs/page-adaptation.md`
- Modify: `docs/architecture.md`
- Modify: `docs/compliance.md`

- [ ] **Step 1: 更新文档**

- `docs/page-adaptation.md`：
  - 入口改为「设置 → 高级 → 无障碍识别管理」；管理页两区块、按应用/页面启停。
  - 字段表加 `appName`（选填，≤128，仅展示与分组）。
  - `settings.json` 改记 `disabledTree` / `disabledOcr`，旧 `disabledBuiltins` 迁移说明。
  - 导入/编辑/启停的生效时机不变（重启、不重放）。
- `docs/architecture.md`：
  - §10「页面能力默认关闭」补一句总开关位于无障碍识别管理页，可按应用/页面细分。
  - §9 注入段补「Dart 按停用集合裁剪 sources 后再注入」。
- `docs/compliance.md`：
  - 4.1 / 4.3 的开关位置改为「无障碍识别管理」；说明仍可随时按应用/页面关闭。

- [ ] **Step 2: 跑静态检查与全量测试**

Run: `/home/tutu/flutter/bin/flutter analyze`
Expected: No issues found.

Run: `/home/tutu/flutter/bin/flutter test`
Expected: 全部通过。若失败，只修本计划引入的问题；无关失败在最终回复里列出。

- [ ] **Step 3: 检查工作区**

Run: `git status --short`
Expected: 只有本计划涉及的文件；删除测试或构建产生的临时文件。

- [ ] **Step 4: 提交**

```bash
git add docs/page-adaptation.md docs/architecture.md docs/compliance.md
git commit -m "docs: 无障碍识别管理"
```
