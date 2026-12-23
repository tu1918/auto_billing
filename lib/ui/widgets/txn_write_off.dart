import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/parties.dart';
import '../../application/usecases/write_off.dart';
import '../../core/money.dart';
import '../../domain/model/repayment_method.dart';
import '../adapters/party_schedule_plan_adapter.dart';
import '../theme/page_themes.dart';
import 'party_schedule_dialog.dart';

/// 流水上点「核销」后的完整流程（待入账卡片与流水详情共用）：
/// 选对象 → 校验金额 → 金额小于欠款时按对象支持的还款方式选 → 写入核销。
///
/// 收入核销待收：不区分超出 / 不足，按未收余额封顶记收回，差额留在对象页
/// 手动结清；支出核销待还：金额等于实际欠款直接核销；金额小于欠款才需要选
/// 部分还款或分期；超出待还金额直接拒绝。计划期次 / 待收待还节点同样走这里，
/// 只写计划结算记录。
Future<bool> runTxnWriteOff(
  BuildContext context, {
  required LedgerSession session,
  required String txnId,
  required bool income,
  required int amountCents,
}) async {
  final targets = writeOffTargets(
    session,
    direction: income
        ? WriteOffDirection.receivable
        : WriteOffDirection.payable,
  );
  if (targets.isEmpty) {
    _snack(context, income ? '没有可核销的待收对象' : '没有可核销的待还对象');
    return false;
  }
  final picked = await showWriteOffTargetPicker(
    context,
    income: income,
    targets: targets,
    amountCents: amountCents,
  );
  if (picked == null || !context.mounted) return false;

  if (income) {
    final applied = amountCents < picked.outstandingCents
        ? amountCents
        : picked.outstandingCents;
    try {
      await applyTxnWriteOff(
        session: session,
        txnId: txnId,
        target: picked,
        amountCents: applied,
      );
    } catch (error) {
      if (context.mounted) _snack(context, '核销失败：$error');
      return false;
    }
    if (context.mounted) _snack(context, '已核销待收 ¥ ${Money(applied)}');
    return true;
  }

  if (amountCents > picked.outstandingCents) {
    _snack(context, '超出待还金额 ¥ ${Money(picked.outstandingCents)}，不能核销');
    return false;
  }

  var method = RepaymentMethod.partial;
  if (amountCents < picked.outstandingCents) {
    final methods = picked.methods;
    if (methods.isEmpty) {
      _snack(context, '这个对象没有可用的还款方式');
      return false;
    }
    if (methods.length == 1) {
      method = methods.first;
    } else {
      final pickedMethod = await showRepaymentMethodPicker(
        context,
        methods: methods,
        amountCents: amountCents,
        outstandingCents: picked.outstandingCents,
      );
      if (pickedMethod == null || !context.mounted) return false;
      method = pickedMethod;
    }
  }

  PartyScheduleDraft? schedule;
  String? schedulePartyId;
  if (method == RepaymentMethod.installment && picked is WriteOffBorrowTarget) {
    final remaining = picked.outstandingCents - amountCents;
    final draft = await showPartyScheduleDialog(
      context,
      receivable: false,
      today: session.now,
      initialStart: _nextMonthSameDay(session.now),
      initialAmountCents: remaining,
      helperText:
          '本次先核销 ¥ ${Money(amountCents)}，剩余未结 ¥ ${Money(remaining)} '
          '会按下面的排期在「${picked.title}」名下生成还款期次。',
    );
    if (draft == null || !context.mounted) return false;
    schedule = draft;
    final partyName = picked.borrow.externalParty?.trim() ?? '';
    if (partyName.isNotEmpty) {
      schedulePartyId = await _ensurePartyId(session: session, name: partyName);
    }
    if (!context.mounted) return false;
    if (schedulePartyId == null) {
      _snack(context, '这笔待还没有往来对象，无法生成还款排期');
      return false;
    }
  }

  try {
    await applyTxnWriteOff(
      session: session,
      txnId: txnId,
      target: picked,
      amountCents: amountCents,
      method: method,
    );
    if (schedule != null && schedulePartyId != null) {
      await createPartySchedule(
        session: session,
        partyId: schedulePartyId,
        receivable: false,
        draft: schedule,
      );
    }
  } catch (error) {
    if (context.mounted) _snack(context, '核销失败：$error');
    return false;
  }
  if (context.mounted) {
    _snack(context, '已核销待还 ¥ ${Money(amountCents)}');
  }
  return true;
}

Future<String?> _ensurePartyId({
  required LedgerSession session,
  required String name,
}) async {
  final existing = session.view.parties.byName(name);
  if (existing != null) return existing.id;
  try {
    return await PartyUseCase(session: session).add(name);
  } on Object {
    return session.view.parties.byName(name)?.id;
  }
}

DateTime _nextMonthSameDay(DateTime now) =>
    DateTime(now.year, now.month + 1, now.day);

void _snack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// 选一个要核销的待收 / 待还对象。
Future<WriteOffTarget?> showWriteOffTargetPicker(
  BuildContext context, {
  required bool income,
  required List<WriteOffTarget> targets,
  required int amountCents,
}) {
  return showLedgerModalBottomSheet<WriteOffTarget>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final colors = theme.colorScheme;
      final height = math.min(
        520.0,
        MediaQuery.sizeOf(sheetContext).height * 0.66,
      );
      return SafeArea(
        child: SizedBox(
          height: height,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            income ? '核销待收' : '核销待还',
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '这笔${income ? '收入' : '支出'} '
                            '¥ ${Money(amountCents)} 记到哪个对象上？',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('write-off-picker-close'),
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      tooltip: '关闭',
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: colors.outlineVariant.withValues(alpha: 0.55),
              ),
              Expanded(
                child: ListView(
                  key: const ValueKey('write-off-targets'),
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
                  children: [
                    for (final target in targets)
                      ListTile(
                        key: ValueKey('write-off-target-${target.id}'),
                        leading: Icon(switch (target) {
                          WriteOffCreditProductTarget() =>
                            Icons.credit_card_outlined,
                          WriteOffPlanTarget(:final isRecurring) =>
                            isRecurring
                                ? Icons.event_repeat_outlined
                                : Icons.event_note_outlined,
                          WriteOffBorrowTarget() =>
                            income
                                ? Icons.call_received_outlined
                                : Icons.assignment_return_outlined,
                        }, color: colors.onSurfaceVariant),
                        title: Text(target.title),
                        subtitle: Text(_targetSubtitle(target)),
                        trailing: Text(
                          '¥ ${Money(target.outstandingCents)}',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        onTap: () => Navigator.of(sheetContext).pop(target),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// 金额小于欠款金额时选择还款方式；选项来自对象本身（信贷产品 / 往来对象）。
Future<RepaymentMethod?> showRepaymentMethodPicker(
  BuildContext context, {
  required List<RepaymentMethod> methods,
  required int amountCents,
  required int outstandingCents,
}) {
  return showLedgerModalBottomSheet<RepaymentMethod>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final colors = theme.colorScheme;
      final remaining = outstandingCents - amountCents;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('还款方式', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      '本次 ¥ ${Money(amountCents)} · 未结 ¥ ${Money(outstandingCents)}，'
                      '金额小于欠款，选一种还款方式',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              for (final method in methods)
                ListTile(
                  key: ValueKey('write-off-method-${method.name}'),
                  leading: Icon(
                    method == RepaymentMethod.installment
                        ? Icons.view_timeline_outlined
                        : Icons.payments_outlined,
                    color: colors.onSurfaceVariant,
                  ),
                  title: Text(method.label),
                  subtitle: Text(
                    method == RepaymentMethod.installment
                        ? '本次先核销 ¥ ${Money(amountCents)}，剩余 '
                              '¥ ${Money(remaining)} 生成还款排期'
                        : '本次核销 ¥ ${Money(amountCents)}，剩余 '
                              '¥ ${Money(remaining)} 留在待还里',
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(method),
                ),
            ],
          ),
        ),
      );
    },
  );
}

String _targetSubtitle(WriteOffTarget target) {
  final parts = <String>['未结 ¥ ${Money(target.outstandingCents)}'];
  switch (target) {
    case WriteOffBorrowTarget(:final borrow):
      final dueAt = borrow.dueAt;
      if (dueAt != null) parts.add('约定 ${_shortDate(dueAt)}');
      final reason = borrow.reason.trim();
      if (reason.isNotEmpty) parts.add(reason);
    case WriteOffCreditProductTarget(:final profile, :final openOccurrences):
      parts.add('$openOccurrences 期未结');
      final dueDay = profile.dueDay;
      if (dueDay != null) parts.add('每月 $dueDay 日还款');
    case WriteOffPlanTarget(:final node, :final isRecurring):
      final end = node.period.end;
      parts.add(
        end == null
            ? '${_shortDate(node.period.start)} 起'
            : '${_shortDate(node.period.start)} ~ ${_shortDate(end)}',
      );
      parts.add(isRecurring ? '周期期次' : '待收待还');
  }
  return parts.join(' · ');
}

String _shortDate(DateTime at) =>
    '${at.year}-${at.month.toString().padLeft(2, '0')}-'
    '${at.day.toString().padLeft(2, '0')}';
