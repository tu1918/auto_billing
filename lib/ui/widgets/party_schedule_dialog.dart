import 'package:flutter/material.dart';

import '../adapters/party_schedule_plan_adapter.dart';
import '../pages/party_schedule_create_page.dart';
import '../widgets/plan_create_tray.dart';

/// 给往来对象加一条收款 / 还款排期。
///
/// 一次性与周期（分期）是两种不同类型的计划：先用托盘选类型，再进入只填
/// 该类型必要信息的独立创建页。开始日留空表示未排期：返回的草稿
/// [PartyScheduleDraft.start] 为空，调用方按约定不写任何计划。
Future<PartyScheduleDraft?> showPartyScheduleDialog(
  BuildContext context, {
  required bool receivable,
  required DateTime today,
  DateTime? initialStart,
  int? initialAmountCents,
  String? helperText,
}) async {
  final kind = await showPlanCreateTray<PartyScheduleCreateKind>(
    context,
    title: receivable ? '添加收款排期' : '添加还款排期',
    hint: '两种排期各有一张只填必要信息的创建页。',
    types: const [
      PlanCreateType(
        key: ValueKey('party-schedule-kind-once'),
        icon: Icons.event_available_outlined,
        title: '一次性排期',
        subtitle: '一笔金额与预计日期；不填日期只记未排期',
        value: PartyScheduleCreateKind.once,
      ),
      PlanCreateType(
        key: ValueKey('party-schedule-kind-recurring'),
        icon: Icons.event_repeat_outlined,
        title: '周期 / 分期排期',
        subtitle: '按每天 / 每周 / 每月 / 每年重复，可限期数',
        value: PartyScheduleCreateKind.recurring,
      ),
    ],
  );
  if (kind == null || !context.mounted) return null;
  return Navigator.of(context).push<PartyScheduleDraft>(
    MaterialPageRoute<PartyScheduleDraft>(
      builder: (_) => PartyScheduleCreatePage(
        kind: kind,
        receivable: receivable,
        today: today,
        initialStart: initialStart,
        initialAmountCents: initialAmountCents,
        helperText: helperText,
      ),
    ),
  );
}
