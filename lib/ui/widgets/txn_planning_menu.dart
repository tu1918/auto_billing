import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import 'ledger_glass_adaptation.dart';

/// 对一条流水做规划的入口。记一笔、待入账卡片和流水详情共用同一套菜单，
/// 分类入口则只负责修正收支方向与类目。
///
/// 待收是对外垫付、之后要收回的钱；待还既指收入侧的借入，
/// 也指支出侧把消费记入智能还款计划（见各处调用）。
enum TxnPlanningAction {
  confirmEntry,
  receivable,
  payable,
  writeOff,
  installment,
  recurring,
  transfer,
}

final class TxnPlanningMenu extends StatelessWidget {
  const TxnPlanningMenu({
    super.key,
    required this.menuKey,
    this.receivableKey,
    this.payableKey,
    this.canConfirmEntry = false,
    this.confirmEntryKey,
    this.confirmEntrySubtitle,
    this.canReceivable = false,
    this.canPayable = false,
    this.canWriteOff = false,
    required this.installmentKey,
    required this.recurringKey,
    required this.canInstallment,
    required this.canRecurring,
    required this.enabled,
    required this.onSelected,
    this.receivableSubtitle,
    this.payableSubtitle,
    this.writeOffKey,
    this.writeOffSubtitle,
    this.recurringStatus,
    this.installmentStatus,
    this.selectedAction,
    this.selectedActions = const {},
    this.canTransfer = false,
    this.transferKey,
    this.transferStatus,
  });

  final Key menuKey;
  final Key? receivableKey;
  final Key? payableKey;
  final Key installmentKey;
  final Key recurringKey;
  final bool canConfirmEntry;
  final Key? confirmEntryKey;
  final String? confirmEntrySubtitle;
  final bool canReceivable;
  final bool canPayable;
  final bool canWriteOff;
  final bool canInstallment;
  final bool canRecurring;
  final bool enabled;
  final ValueChanged<TxnPlanningAction> onSelected;
  final String? receivableSubtitle;
  final String? payableSubtitle;
  final Key? writeOffKey;
  final String? writeOffSubtitle;
  final String? recurringStatus;
  final String? installmentStatus;
  final TxnPlanningAction? selectedAction;
  final Set<TxnPlanningAction> selectedActions;
  final bool canTransfer;
  final Key? transferKey;
  final String? transferStatus;

  @override
  Widget build(BuildContext context) {
    if (!canConfirmEntry &&
        !canReceivable &&
        !canPayable &&
        !canWriteOff &&
        !canInstallment &&
        !canRecurring &&
        !canTransfer) {
      return const SizedBox.shrink();
    }

    bool isSelected(TxnPlanningAction action) =>
        selectedAction == action || selectedActions.contains(action);
    Widget? selectedMark(TxnPlanningAction action) =>
        isSelected(action) ? const Icon(Icons.check_rounded, size: 18) : null;

    final menuItems = <Widget>[
      if (canConfirmEntry)
        GlassMenuItem(
          key: confirmEntryKey,
          title: '确认入账',
          icon: const Icon(Icons.task_alt_outlined),
          subtitle: confirmEntrySubtitle,
          enabled: enabled,
          onTap: () => onSelected(TxnPlanningAction.confirmEntry),
        ),
      if (canReceivable)
        GlassMenuItem(
          key: receivableKey,
          title: '待收',
          icon: const Icon(Icons.call_received_outlined),
          subtitle: receivableSubtitle,
          enabled: enabled,
          isSelected: isSelected(TxnPlanningAction.receivable),
          trailing: selectedMark(TxnPlanningAction.receivable),
          onTap: () => onSelected(TxnPlanningAction.receivable),
        ),
      if (canPayable)
        GlassMenuItem(
          key: payableKey,
          title: '待还',
          icon: const Icon(Icons.assignment_return_outlined),
          subtitle: payableSubtitle,
          enabled: enabled,
          isSelected: isSelected(TxnPlanningAction.payable),
          trailing: selectedMark(TxnPlanningAction.payable),
          onTap: () => onSelected(TxnPlanningAction.payable),
        ),
      if (canWriteOff)
        GlassMenuItem(
          key: writeOffKey,
          title: '核销',
          icon: const Icon(Icons.price_check_outlined),
          subtitle: writeOffSubtitle,
          enabled: enabled,
          onTap: () => onSelected(TxnPlanningAction.writeOff),
        ),
      if (canInstallment)
        GlassMenuItem(
          key: installmentKey,
          title: '分期',
          icon: const Icon(Icons.view_timeline_outlined),
          subtitle: installmentStatus,
          enabled: enabled,
          isSelected: isSelected(TxnPlanningAction.installment),
          trailing: selectedMark(TxnPlanningAction.installment),
          onTap: () => onSelected(TxnPlanningAction.installment),
        ),
      if (canRecurring)
        GlassMenuItem(
          key: recurringKey,
          title: '周期',
          subtitle: recurringStatus,
          icon: const Icon(Icons.event_repeat_outlined),
          enabled: enabled,
          isSelected: isSelected(TxnPlanningAction.recurring),
          trailing: selectedMark(TxnPlanningAction.recurring),
          onTap: () => onSelected(TxnPlanningAction.recurring),
        ),
      if (canTransfer)
        GlassMenuItem(
          key: transferKey,
          title: '资金转移',
          subtitle: transferStatus,
          icon: const Icon(Icons.swap_horiz_rounded),
          enabled: enabled,
          isSelected: isSelected(TxnPlanningAction.transfer),
          trailing: selectedMark(TxnPlanningAction.transfer),
          onTap: () => onSelected(TxnPlanningAction.transfer),
        ),
    ];

    final navStyle = context.ledgerComponentStyle(
      ThemeComponentKind.navigation,
    );
    final navColor = navStyle?.background == null
        ? Theme.of(context).colorScheme.surfaceContainerLowest
        : Color(navStyle!.background!);
    return GlassButtonGroup.icons(
      key: menuKey,
      items: [
        GlassButtonGroupItem.menu(
          icon: const Icon(Icons.more_horiz_rounded),
          label: '更多操作',
          menuAlignment: GlassMenuAlignment.topRight,
          menuItems: menuItems,
          menuWidth: 230,
        ),
      ],
      borderRadius: 1000,
      iconSize: 22,
      itemPadding: const EdgeInsets.all(13),
      settings: ledgerTraySurfaceSettingsOf(context, tint: navColor),
      quality: ledgerGlassQualityOf(context),
    );
  }
}
