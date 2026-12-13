import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/planning.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import 'planning_entry_dialog.dart';

/// 记一笔计划归还 / 设分期计划：入口预设欠条，方向跟着欠条走。
/// 返回是否保存了计划（取消或失败时为 false）。
Future<bool> openAdvancePlanEntry(
  BuildContext context, {
  required LedgerSession session,
  required Borrow borrow,
  required bool repeat,
}) async {
  final party = borrow.externalParty?.trim();
  final input = await showPlanningEntryDialog(
    context,
    view: session.view,
    now: session.now,
    initialAdvanceId: borrow.id,
    initialTitle: party != null && party.isNotEmpty ? party : '归还欠款',
    initialAmountCents: borrow.outstandingCents,
    initialRepeat: repeat,
  );
  if (input == null || !context.mounted) return false;
  final planning = PlanningUseCase(session: session);
  try {
    if (input.repeat) {
      await planning.createRecurring(
        kind: input.kind,
        title: input.title,
        amountCents: input.amountCents,
        firstDueAt: input.firstDueAt,
        recurrence: input.recurrence,
        endDate: input.endDate,
        windowDays: input.windowDays,
        accountId: input.accountId,
        advanceId: input.advanceId,
        principalCents: input.principalCents,
      );
    } else {
      await planning.addFutureFlow(
        kind: input.kind,
        title: input.title,
        amountCents: input.amountCents,
        expectedAt: input.firstDueAt,
        windowDays: input.windowDays,
        accountId: input.accountId,
        advanceId: input.advanceId,
        principalCents: input.principalCents,
        commitment: input.committed
            ? CommitmentKind.committed
            : CommitmentKind.discretionary,
      );
    }
    return true;
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存失败：$error')));
    }
    return false;
  }
}
