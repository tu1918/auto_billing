import '../../application/session/ledger_session.dart';
import '../../domain/derive_plan_day_reminders.dart';
import '../../ports/plan_reminder_scheduler.dart';

/// 启动或账本变化后刷新“明天开始 / 到期”的本地提醒。
///
/// 只在系统通知已经可用时安排；不会为了提醒再次弹权限框。
final class PlanReminderService {
  const PlanReminderService({
    required this.scheduler,
    this.reminderHour = 9,
    this.notificationId = 100001,
  });

  final PlanReminderScheduler scheduler;
  final int reminderHour;
  final int notificationId;

  Future<bool> refresh(LedgerSession session) async {
    final now = session.now;
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final activePlanNodeIds = session.planBudgetView.nodes
        .map((node) => node.id)
        .toSet()
        .difference(session.planBudgetLifecycleOn(tomorrow).closedNodeIds);
    final reminders = derivePlanDayBeforeReminders(
      planning: session.planning,
      smartRepaymentPlans: session.smartRepaymentPlans,
      planView: session.planView,
      planBudget: session.planBudgetView,
      activePlanNodeIds: activePlanNodeIds,
      borrows: session.view.borrows,
      now: now,
    );

    if (!await scheduler.ensureAvailable()) return false;
    await scheduler.cancelAll();
    if (reminders.isEmpty) return true;
    return scheduler.schedule(
      id: notificationId,
      title: '明日计划提醒',
      body: reminders.summaryText,
      at: DateTime(tomorrow.year, tomorrow.month, tomorrow.day, reminderHour),
    );
  }
}
