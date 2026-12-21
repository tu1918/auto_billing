import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_budget.dart';
import '../../application/usecases/plan_recurrence.dart';
import '../../application/usecases/plan_semantics.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';

/// 对象名下收款 / 还款排期的频率。一次性只生成一个单日计划。
enum PartyScheduleFrequency { once, daily, weekly, monthly, yearly }

/// 对象排期表单的结果。
///
/// [start] 为空表示未排期：只记在对象名下，不生成任何计划。
final class PartyScheduleDraft {
  const PartyScheduleDraft({
    required this.amountCents,
    required this.start,
    required this.frequency,
    this.interval = 1,
    this.occurrences,
    this.endingOn,
  });

  final int amountCents;
  final DateTime? start;
  final PartyScheduleFrequency frequency;
  final int interval;

  /// 总期数；空表示不限期数。
  final int? occurrences;
  final DateTime? endingOn;
}

/// 对象排期的标题：待收对象是收款计划，待还对象是还款计划。
String partyScheduleTitle(String partyName, {required bool receivable}) =>
    '${receivable ? '待收' : '待还'} · $partyName';

/// 把对象排期写进计划层。
///
/// 排期是对象规则，不是由单笔流水原地生成的计划：有开始日才生成期次，
/// 没有开始日（[PartyScheduleDraft.start] 为空）直接返回 null，不写任何 op。
/// 一次性排期是一个单日 `PlanUsage.due` 节点；周期 / 分期是一条绑定该对象的
/// `PlanUsage.due` 周期规则，并物化第一期。
Future<String?> createPartySchedule({
  required LedgerSession session,
  required String partyId,
  required bool receivable,
  required PartyScheduleDraft draft,
}) async {
  final start = draft.start;
  if (start == null) return null;
  if (draft.amountCents <= 0) throw ArgumentError('金额需要大于 0');
  final party = session.view.parties.byId(partyId);
  if (party == null) throw ArgumentError('往来对象不存在');
  final title = partyScheduleTitle(party.name, receivable: receivable);
  final direction = receivable
      ? PlanBudgetDirection.inflow
      : PlanBudgetDirection.outflow;
  final day = planBudgetDay(start);

  if (draft.frequency == PartyScheduleFrequency.once) {
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: title,
        direction: direction,
        amountCents: draft.amountCents,
        period: PlanBudgetPeriod(start: day, end: day),
        projection: PlanBudgetByDayProjection(
          entries: [
            PlanBudgetAmountOnDay(day: day, amountCents: draft.amountCents),
          ],
        ),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: ref.id,
        counterpartyId: partyId,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.due,
      ),
    );
    return ref.id;
  }

  final recurrence = PlanRecurrenceUseCase(session: session);
  final ruleId = await recurrence.create(
    CreatePlanRecurrence(
      title: title,
      direction: direction,
      amountCents: draft.amountCents,
      unit: _unit(draft.frequency),
      interval: draft.interval < 1 ? 1 : draft.interval,
      anchorDate: day,
      endingOn: draft.endingOn,
      maxOccurrences: draft.occurrences,
      placement: PlanRecurrencePlacement.onStartDay,
      defaults: PlanRecurrenceDefaults(
        counterpartyId: partyId,
        commitment: CommitmentKind.committed,
        usage: PlanUsage.due,
      ),
    ),
  );
  await recurrence.materialize(
    MaterializePlanRecurrence(ruleId: ruleId, throughDay: day),
  );
  return ruleId;
}

PlanRecurrenceUnit _unit(PartyScheduleFrequency frequency) =>
    switch (frequency) {
      PartyScheduleFrequency.daily => PlanRecurrenceUnit.day,
      PartyScheduleFrequency.weekly => PlanRecurrenceUnit.week,
      PartyScheduleFrequency.monthly => PlanRecurrenceUnit.month,
      PartyScheduleFrequency.yearly => PlanRecurrenceUnit.year,
      PartyScheduleFrequency.once => PlanRecurrenceUnit.day,
    };

/// 对象的排期频率在界面上的文字。
String partyScheduleFrequencyLabel(
  PartyScheduleFrequency frequency,
  int interval,
) {
  final every = interval < 1 ? 1 : interval;
  return switch (frequency) {
    PartyScheduleFrequency.once => '一次性',
    PartyScheduleFrequency.daily => every == 1 ? '每天' : '每 $every 天',
    PartyScheduleFrequency.weekly => every == 1 ? '每周' : '每 $every 周',
    PartyScheduleFrequency.monthly => every == 1 ? '每月' : '每 $every 个月',
    PartyScheduleFrequency.yearly => every == 1 ? '每年' : '每 $every 年',
  };
}
