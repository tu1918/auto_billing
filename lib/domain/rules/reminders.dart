import '../model/ledger_view.dart';

enum BorrowReminderKind { dueSoon, dueToday, overdue }

/// 一条「该补回了」的提醒。只是数据，推送由 Scheduler 端口负责。
final class BorrowReminder {
  const BorrowReminder({
    required this.borrowId,
    required this.fromAccountId,
    required this.toAccountId,
    this.externalParty,
    required this.outstandingCents,
    required this.dueAt,
    required this.kind,
    required this.days,
  });

  final String borrowId;

  /// 待收时是出钱的账户；对外待还时为空。
  final String? fromAccountId;
  final String? toAccountId;

  /// 对外往来对象，用于没有账户一侧的提醒文案。
  final String? externalParty;
  final int outstandingCents;
  final DateTime dueAt;
  final BorrowReminderKind kind;

  /// 距到期天数：正数是还剩几天，0 是当天，负数是逾期几天。
  final int days;
}

/// 到期前 [aheadDays] 天开始提醒，到期当天与逾期每天都会命中。
/// 结清的不提醒；按到期时间升序，逾期的最前面。
List<BorrowReminder> borrowReminders(
  Iterable<Borrow> borrows,
  DateTime now, {
  int aheadDays = 3,
}) {
  final today = DateTime(now.year, now.month, now.day);
  final reminders = <BorrowReminder>[];

  for (final borrow in borrows) {
    if (borrow.isSettled) continue;
    final dueAt = borrow.dueAt;
    // 资金转移附带的补回没有约定期限，不参与到期提醒。
    if (dueAt == null) continue;
    final due = DateTime(dueAt.year, dueAt.month, dueAt.day);
    final days = due.difference(today).inDays;

    final BorrowReminderKind kind;
    if (days < 0) {
      kind = BorrowReminderKind.overdue;
    } else if (days == 0) {
      kind = BorrowReminderKind.dueToday;
    } else if (days <= aheadDays) {
      kind = BorrowReminderKind.dueSoon;
    } else {
      continue;
    }

    reminders.add(
      BorrowReminder(
        borrowId: borrow.id,
        fromAccountId: borrow.fromAccountId,
        toAccountId: borrow.toAccountId,
        externalParty: borrow.externalParty,
        outstandingCents: borrow.outstandingCents,
        dueAt: dueAt,
        kind: kind,
        days: days,
      ),
    );
  }

  reminders.sort((a, b) => a.dueAt.compareTo(b.dueAt));
  return reminders;
}
