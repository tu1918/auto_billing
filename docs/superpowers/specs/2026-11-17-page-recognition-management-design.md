# 无障碍识别管理（页面文字 / 截图识别）设计

- 日期：2026-11-17
- 状态：待实现
- 关联：`docs/page-adaptation.md`、`docs/architecture.md`（§9、§10）

## 1. 背景与目标

设置里现在有两处与页面识别有关：一张「页面识别」卡片（读页面文字、空树页截图识别两个总开关），和「高级 → 页面适配」（按规则文件列出的内置/导入条目，只能启停内置文件）。用户无法按应用或按页面关闭识别，导入文件也不能停用。

目标：

- 把「页面适配」入口改名为「无障碍识别管理」，管理页成为页面识别的唯一入口。
- 顶部两个可展开区块：**页面文字识别**（读无障碍节点）与**截图识别**（空树页 OCR），各自的开关就是原来的两个总开关。设置页不再保留「页面识别」卡片。
- 区块内按应用聚合；应用行可以批量启停该应用的这一种识别方式，展开后按页面逐个启停。
- 导入的适配文件用 `appName` 声明所属应用，用于分组显示；内置页面的应用名来自 `page_rules.dart` 的 `label`。
- 文案精简；需要解释的隐私/生效范围放进「?」弹层，不铺在页面上。

非目标：

- 不枚举手机里已安装的所有应用（需要 `QUERY_ALL_PACKAGES`，商店与隐私成本都不划算）。应用列表只来自内置来源与导入文件声明。
- 不改解析语义、金额/方向规则；关闭只影响之后采集的页面，不重放历史。
- 不动通知、短信采集的开关。

## 2. 方案选择

- **A（采用）**：沿用「一份适配 JSON 就是一页规则」。给 schema 加可选 `appName`；管理页按包分组，内置与导入文件都能按页启停；停用状态写进现有 `settings.json`；没登记具体页的整包放行应用补一行「其他页面」。
- B：只做界面分组，导入文件仍然只能删除、不能停用。改动最少，但「按页停用」对导入文件不成立。
- C：把 `page_rules.dart` 的内置来源也数据化，页面清单统一进一份可管理文件。更彻底，但要改注入、加载与多份测试，当前收益不足。

选 A：复用现有校验、注入、重启流程，改动集中在管理页、`settings.json` 与注入过滤。

## 3. 交互结构

设置页「高级」下的入口改成一张简单卡片/列表项：标题「无障碍识别管理」，副标题「按应用管理页面文字与截图识别」；有未生效改动时副标题追加「重启后生效」。点进管理页。

管理页：

- 标题「无障碍识别管理」，右上角「?」打开说明弹层。
- 两个可展开区块，顺序固定：
  1. **页面文字识别** — 开关绑定 `UiPrefs.pageReadEnabled`。
  2. **截图识别** — 开关绑定 `UiPrefs.pageOcrEnabled`；读页面文字关闭时置灰，并提示先开启上一项。
- 每个区块内按应用分组的可展开列表：
  - 应用行：应用名 + 「n/m 页」+ 批量开关。批量开关只作用于当前区块（这一种识别方式）的应用内页面；开启=该应用此方式的所有页面全部开启，关闭=全部关闭。部分页面开启时，应用开关显示为开。
  - 展开后是页面行：页面名 + 状态（已停用 / 未生效 / 错误 / 被更高优先级覆盖）+ 页面开关；导入文件的行额外给「编辑」「删除」入口（溢出菜单）。
- 区块为空时显示一行短文案（例如「还没有可识别的应用」）。
- 页面底部保留「导入适配文件」；有未生效改动时显示「重启应用」按钮。
- 「?」说明弹层内容：两种方式的区别（读节点 / 空树页截图且图片不保存）、总开关与按应用/按页面关闭的区别、应用列表来自内置与导入规则、`appName` 的用途、改动重启后生效、关闭不影响历史流水。

文案原则：页面主体上一律一句话；隐私边界、生效时机这类长解释只放在「?」里。

## 4. 数据模型

### 4.1 识别方式与页面归属

```dart
enum PageMethod { tree, ocr }
```

一页的归属按规则声明计算：

- 有 `match.ocrActivityContains` → 属于 OCR；同时有普通 `activityContains` 时两种都算。
- 没有 `ocrActivityContains`，但 `activityContains` 命中所属包在内置 `ocrActivityHints` 里的片段（微信 `.remittance.`、`.luckymoney.`）→ 只算 OCR（这些页面实际读不到节点文字）。
- 其余 → 只算页面文字识别。
- 只整包放行的应用（美团、京东等）没有具体页规则，生成一个虚拟页「其他页面（整包放行）」，只算页面文字识别。

### 4.2 `appName`

- schema 1 增加可选顶层字段 `appName`（字符串，≤128 字），与 `name` 同级。
- 应用显示名优先级：内置 `page_rules.dart` 中该包名的 `label` → 适配文件的 `appName` → 包名。
- 内置文件不必补 `appName`（用内置 `label`）；导入文件建议声明。包名未在内置来源登记且文件没写 `appName` 时，按包名显示，并在导入结果里提示「未声明 appName，将按包名显示」。
- `appName` 只用于展示与分组，不参与匹配、不注入 Kotlin。

### 4.3 页面键

停用状态按稳定的页面键保存：

- 真实页面：适配文件的 `id`。
- 微信转账：`@group:wechat.transfer`。`wechat_transfer_in.json` 与 `wechat_transfer_out.json` 共用同一个转账状态机，合并成一页显示与启停，避免只关一半导致状态机仍在记账。
- 整包放行应用：`@package:<包名>`。

### 4.4 `settings.json`

沿用页面适配私有目录里的 `settings.json`：

```json
{
  "disabledTree": ["wechat.appbrand_bill_detail"],
  "disabledOcr": ["wechat.transfer_out"],
  "disabledBuiltins": ["alipay.withdraw"]
}
```

- `disabledBuiltins` 是旧版字段，只在两个新字段都缺失时作为迁移来源读取，并同时并入两种方式；写入时不再产生它。
- 页面只要在任一方式下启用，就仍参与解析；两种方式都停用才整页退出解析。
- 微信转账组、整包放行键按同样规则读写。

### 4.5 条目与目录

- `PageExtension` 增加 `appName`。
- `PageExtensionEntry` 增加所属包名、应用名、`Set<PageMethod> methods` 与按方式的启用状态；`enabled` 语义改为「至少一种方式启用」。
- `PageExtensionCatalog` 带上 `disabledTree` / `disabledOcr`，供注入与分组视图使用。
- 应用分组与虚拟页由 Application 层组装成只读视图（`application/views`），UI 不自己推导分组或应用名。

## 5. 生效链路

1. **加载**：`PageExtensionStore.load()` 读 `settings.json`，按方式计算每页启用状态，产出目录与停用集合；导入文件的停用状态与内置一致。导入或编辑文件后，该页的停用状态清空（用户刚导入/保存，视为要用）。
2. **解析**：`PageExtensionService` 只把「至少一种方式启用」的规则交给解析器。微信转账组停用时，`parsePaymentPageEvent` 不跑转账状态机，避免页面关了仍在记转账。
3. **注入**：`PageWordsChannel.inject` 接收停用集合，按方式裁剪：
   - 页面文字：停用的页从 `activities`、`hints`、`explicit`、`declare` 中移除。
   - 截图识别：停用的页从 `ocr` / `ocrGated` 中移除；内置 `ocrActivityHints` 只在对应页面仍启用时保留。
   - 整包放行应用停用：整个来源不注入；该包若还有启用的 OCR 页，则保留来源但清空页面文字相关字段，只留 OCR 列表。
   - 提示词：只合并仍启用的页面的 `successWords`。
4. **原生侧**：仍先过 `PrivacyGate.pageRead` / `pageOcr`；OCR 依赖读页面文字的总开关。页面文字被关掉的 OCR 页会走「读节点被拒 → 空树页截图」的原路径，因此不需要改 Kotlin。
5. **生效时机**：与管理页现状一致——保存后提示重启，重启时重新加载并注入。启停不推进解析版本，不重放历史原文。

## 6. 文件改动

| 位置 | 改动 |
|---|---|
| `lib/domain/parser/page_extension.dart` | `appName` 字段与校验；`PageMethod`；页面方式归属；条目的按方式状态 |
| `lib/domain/parser/page_recognition.dart`（新） | 页面方式判断、微信转账组与整包放行虚拟页的键 |
| `lib/application/views/page_recognition.dart`（新） | 按方式 + 应用分组的只读视图 DTO |
| `lib/application/usecases/page_extensions.dart` | 暴露分组视图；按页/按应用启停；注入参数 |
| `lib/ports/page_extensions.dart` | 批量启停接口（页面键 + 方式 + 开关） |
| `lib/infra/parser/page_extension_store.dart` | `settings.json` 新字段与迁移；按方式启停；导入/编辑清除停用 |
| `lib/infra/capture/page_words_channel.dart` | 按方式裁剪注入规则 |
| `lib/application/capture/watcher_parsers.dart` | 转账状态机的启用开关 |
| `lib/ui/pages/page_extension_manage_page.dart` | 重构为两个区块 + 应用分组 + 「?」 |
| `lib/ui/widgets/page_extension_card.dart` | 改成简洁入口 |
| `lib/ui/pages/settings_page.dart` | 删除 `_PageCaptureSwitchesCard` 与引用 |
| `docs/page-adaptation.md`、`docs/architecture.md`、`docs/compliance.md` | 入口名称、`appName`、`settings.json`、开关位置同步 |

## 7. 验证

- `flutter analyze` 无问题；`flutter test` 全量通过。
- 新增/更新测试：
  - 域：`appName` 校验与回退；页面方式归属（转账、红包、小程序、整包放行）；`settings.json` 旧字段迁移。
  - 仓储：按方式启停落盘、重启后保持；导入/编辑清除停用；两种方式都停用才退出解析。
  - 应用：分组视图的应用名与页面列表；应用批量开关；注入集合随停用变化。
  - 边界：停用页面文字后注入里没有该 Activity；停用 OCR 后没有 `ocr` / `ocrGated`；整包应用停用后不注入。
  - UI：两个区块、应用展开、总开关联动、导入文件编辑/删除、重启提示、设置页不再出现「页面识别」卡片。
- 真机走一遍：关某个应用 → 重启 → 该应用页面不再入账；关某页 OCR → 微信空树页不再识别；两个总开关关掉后无障碍服务不读页面；「?」弹层文案可读。

## 8. 决策与假设（实现者按此执行）

- 微信转账收款/付款两页合并为「微信转账」一页管理，因为二者共用状态机；其余页面一份文件一行。
- `ios.*` 来源不生成虚拟应用行；导入文件若声明 iOS 来源仍按文件显示。
- 应用行开关是批量操作，不单独存储应用级停用状态；页面状态是唯一事实来源。
- `appName` 选填，缺失时回退包名并提示；不改内置 JSON。
- 权限引导页（首次开启无障碍后的「页面识别范围」）保留现有两个开关，不并入管理页。
- 启停按现有约定在重启后生效，不热替换、不重放历史。
