# 待入账选计划与核销待收待还设计

- 日期：2026-12-22
- 状态：已实施
- 范围：截图识别待入账卡片增加「关联计划」与右上角「更多操作 → 核销」

## 1. 结论

1. **待入账卡片可以选具体的收支计划**：卡片新增「计划」行，弹层与「记一笔」、
   流水详情共用 `showLinkedPlanPicker`，候选为 `planCandidatesForEntry` 的全部有效计划；
   入账时通过 `PlanFundingUseCase.setExistingTxnPlan` 把整笔流水归属到选中的计划。
2. **右上角「更多操作」增加「核销」**：
   - 收入核销待收：选一个对外待收对象（未结欠条），把这笔收入记成收回；
   - 支出核销待还：选一个待还对象（未结信贷产品或对外借入），把这笔支出记成还款。
3. **还款选项跟着对象本身的可选还款方式**：
   - 金额等于实际欠款（未结金额）→ 直接核销，不选还款方式；
   - 金额小于欠款 → 按对象支持的还款方式选择；
   - 金额大于待还金额 → 提示「超出待还金额」，不写入核销。
4. **待收不区分超出 / 不足**：收入按未收余额封顶记收回，超出部分仍按收入计；
   差额留在对象页手动结清。

## 2. 对象与还款方式

| 对象 | 未结金额 | 还款方式 |
|---|---|---|
| 对外待收欠条（`Borrow.isExternalReceivable`） | `outstandingCents` | 仅收回（不弹方式） |
| 对外待还借入（`Borrow.isPayable`） | `outstandingCents` | 部分还款 / 分期 |
| 信贷产品（`SmartRepaymentPlanProfile`，未结期次余额合计） | 未结期次 `remainingCents` 合计 | 由 `creditProductRepaymentMethods` 决定，当前为部分还款 |

- 部分还款：`AdvanceUseCase.settle(borrowId, amountCents, txnId)`；流水的收回 / 还款
  本金不进收支（`AdvanceRole.settlement`）。
- 分期：本次先按金额核销，再把剩余未结金额用对象排期（`createPartySchedule`，
  `PlanUsage.due` 每月期次）挂到对象名下；弹的就是对象详情页同一个还款排期弹窗。
- 信贷产品：把支出流水改成「资金账户 → 负债账户」的资金转移（无账户时改为不计入），
  再用 `SmartRepaymentPlanUseCase.recordTxnRepayment` 写 `SmartRepaymentRecorded`，
  期次按先后顺序冲减；还款本金不计入支出。

## 3. 改动清单

- `lib/domain/model/repayment_method.dart`：还款方式枚举与文案。
- `lib/domain/model/smart_repayment_plan.dart`：`creditProductRepaymentMethods`。
- `lib/application/usecases/write_off.dart`：核销对象解析与 `applyTxnWriteOff`。
- `lib/application/usecases/smart_repayment_plans.dart`：`recordTxnRepayment`。
- `lib/ui/widgets/txn_planning_menu.dart`：菜单增加 `writeOff`。
- `lib/ui/widgets/txn_write_off.dart`：选对象弹层、还款方式弹层与核销流程编排。
- `lib/ui/widgets/capture_review_sheet.dart`：计划行、核销入口与卡片高度。
- `lib/ui/widgets/party_schedule_dialog.dart`：支持预填金额与说明。
- `lib/ui/pages/smart_repayment_occurrence_page.dart`：还款记录可回查核销流水本身。
- 测试：`test/application/write_off_test.dart`、`test/ui/capture_review_write_off_test.dart`、
  `integration_test/capture_write_off_tour_test.dart`。

## 4. 验证

- `flutter analyze` 无新增 error / warning；`flutter test` 全绿。
- iPhone 17 模拟器：`integration_test/capture_write_off_tour_test.dart` 通过（选计划 → 核销 →
  选部分还款，无溢出）；`tool/dev_sim.sh` 启动无红屏与异常日志。
