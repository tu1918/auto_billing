// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../adapters/plan_editor_plan_adapter.dart';
import 'plan_create_tray.dart';

enum _SavingKind { fixed, free }

enum _FixedSavingKind { goal, monthly }

/// 新建攒钱计划的两级底部弹层：先选固定攒 / 随意攒；固定攒再选目标攒 / 无目标。
///
/// 固定攒的目标攒按已攒、目标金额和目标日期反算每月攒多少钱；无目标只定每月
/// 攒多少。随意攒没有固定金额，想攒多少攒多少。返回创建形态，取消时返回 null。
Future<SavingPlanCreateMode?> showSavingPlanCreateFlow(
  BuildContext context,
) async {
  final kind = await showPlanCreateTray<_SavingKind>(
    context,
    title: '新建攒钱计划',
    hint: '固定攒每月攒一笔；随意攒想攒多少攒多少。',
    types: const [
      PlanCreateType(
        key: ValueKey('saving-plan-create-fixed'),
        icon: Icons.event_repeat_rounded,
        title: '固定攒',
        subtitle: '每月固定攒一笔，可以自动攒并按计划预算占用',
        value: _SavingKind.fixed,
      ),
      PlanCreateType(
        key: ValueKey('saving-plan-create-free'),
        icon: Icons.savings_outlined,
        title: '随意攒',
        subtitle: '想攒多少攒多少，随时用「攒一笔」攒进来',
        value: _SavingKind.free,
      ),
    ],
  );
  if (kind == null) return null;
  if (kind == _SavingKind.free) return SavingPlanCreateMode.free;
  if (!context.mounted) return null;
  final fixed = await showPlanCreateTray<_FixedSavingKind>(
    context,
    title: '固定攒',
    hint: '目标攒按目标日算出每月金额；无目标只定每月攒多少。',
    types: const [
      PlanCreateType(
        key: ValueKey('saving-plan-create-goal'),
        icon: Icons.flag_outlined,
        title: '目标攒',
        subtitle: '填已攒、目标金额和目标日期，自动算出每月攒多少',
        value: _FixedSavingKind.goal,
      ),
      PlanCreateType(
        key: ValueKey('saving-plan-create-monthly'),
        icon: Icons.calendar_month_outlined,
        title: '无目标',
        subtitle: '没有目标金额，固定每月攒多少',
        value: _FixedSavingKind.monthly,
      ),
    ],
  );
  return switch (fixed) {
    null => null,
    _FixedSavingKind.goal => SavingPlanCreateMode.goal,
    _FixedSavingKind.monthly => SavingPlanCreateMode.fixedMonthly,
  };
}