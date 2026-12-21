import 'model/draft.dart';
import 'model/evidence.dart';
import 'model/ledger_view.dart';
import 'model/op.dart';
import 'model/smart_repayment_plan.dart';

/// 从负债账户的真实交易和用户配置投影出规划页所见的智能还款计划。
///
/// 计划不是另一份账：金额始终由账户交易归集而来，还款只冲减计划。没有
/// 交易和未还金额的期次不会生成，因此预算为 0 的期次天然不可见。
SmartRepaymentPlanView deriveSmartRepaymentPlanView({
  required Evidence evidence,
  required LedgerView ledger,
  required DateTime now,
  StatementCutoffRegistry registry = const StatementCutoffRegistry(),
}) {
  // 只有用户显式创建/启用的计划才进入管理列表；内置身份只是配置时的
  // 稳定锚点，不能在用户尚未创建前预先铺满列表。
  final byId = <String, SmartRepaymentPlanProfile>{};
  final paymentRecordsByProfile = <String, List<SmartRepaymentPayment>>{};
  final assignedAccountByTxn = <String, String>{};
  final statementOverrideByTxn = <String, DateTime?>{};

  for (final decision in evidence.decisions) {
    switch (decision) {
      case SmartRepaymentPlanConfigured():
        final existing = byId[decision.profileId];
        byId[decision.profileId] = SmartRepaymentPlanProfile(
          id: decision.profileId,
          accountId: existing?.accountId ?? decision.accountId,
          title: decision.title,
          providerId: decision.providerId,
          direction: decision.direction,
          handlerId: decision.handlerId,
          statementDay: decision.statementDay,
          dueDay: decision.dueDay,
          archived: decision.archived,
          builtIn:
              existing?.builtIn ??
              (builtInSmartRepaymentPlanProfileById(decision.profileId) !=
                      null ||
                  builtInSmartRepaymentPlanProfiles.any(
                    (item) => item.providerId == decision.providerId,
                  )),
        );
      case SmartRepaymentRecorded():
        (paymentRecordsByProfile[decision.profileId] ??= []).add(
          SmartRepaymentPayment(
            opId: decision.id,
            amountCents: decision.amountCents,
            occurredOn: decision.occurredOn,
            transferId: decision.transferId,
          ),
        );
      case SmartRepaymentChargeMoved():
        statementOverrideByTxn[decision.txnId] = decision.statementDate;
      case FieldLocked():
        if (decision.field == 'accountId' && decision.value is String) {
          assignedAccountByTxn[decision.txnId] = decision.value! as String;
        }
      default:
        break;
    }
  }

  final profiles = byId.values.toList()
    ..sort((left, right) {
      if (left.builtIn != right.builtIn) return left.builtIn ? -1 : 1;
      return left.title.compareTo(right.title);
    });
  final today = _day(now);
  final occurrences = <SmartRepaymentOccurrence>[];

  for (final profile in profiles) {
    final charges = [
      for (final txn in ledger.txnsOf())
        if (txn.isEffective &&
            txn.flow == FlowKind.expense &&
            txn.direction == Direction.outflow &&
            (txn.accountId == profile.accountId ||
                assignedAccountByTxn[txn.id] == profile.accountId) &&
            txn.amountCents > 0)
          txn,
    ];
    if (charges.isEmpty) continue;

    final handler = registry.contains(profile.handlerId)
        ? registry.require(profile.handlerId)
        : registry.require(defaultStatementCutoffRuleId);
    final grouped = <DateTime?, List<Txn>>{};
    for (final txn in charges) {
      final statementDay = profile.statementDay;
      // 手动改期优先；改期记录为空表示恢复按交易发生时间自动归期。
      final override = statementOverrideByTxn[txn.id];
      final statementDate = override != null
          ? override
          : statementDay == null
          ? null
          : _day(handler.statementDateFor(txn.occurredAt, statementDay));
      (grouped[statementDate] ??= []).add(txn);
    }

    // 还款按期次先后冲抵（先出账的先还），不绑死记账时的那一期：
    // 补绑历史消费后，之前记的还款会自动落到更早的期次上。
    final payments = <SmartRepaymentPayment>[
      ...(paymentRecordsByProfile[profile.id] ?? const []),
    ]..sort((a, b) => a.occurredOn.compareTo(b.occurredOn));
    final periodKeys = grouped.keys.toList()
      ..sort((a, b) {
        if (a == null && b == null) return 0;
        if (a == null) return 1;
        if (b == null) return -1;
        return a.compareTo(b);
      });
    final paidByKey = <DateTime?, int>{};
    final recordsByKey = <DateTime?, List<SmartRepaymentPayment>>{};
    for (final payment in payments) {
      var left = payment.amountCents;
      for (final key in periodKeys) {
        if (left <= 0) break;
        final total = grouped[key]!.fold<int>(
          0,
          (sum, txn) => sum + txn.amountCents,
        );
        final capacity = total - (paidByKey[key] ?? 0);
        if (capacity <= 0) continue;
        final take = left < capacity ? left : capacity;
        paidByKey[key] = (paidByKey[key] ?? 0) + take;
        (recordsByKey[key] ??= []).add(
          take == payment.amountCents
              ? payment
              : SmartRepaymentPayment(
                  opId: payment.opId,
                  amountCents: take,
                  occurredOn: payment.occurredOn,
                  transferId: payment.transferId,
                ),
        );
        left -= take;
      }
    }

    final profileOccurrences = <SmartRepaymentOccurrence>[];
    for (final entry in grouped.entries) {
      final statementDate = entry.key;
      final txns = entry.value;
      final total = txns.fold<int>(0, (sum, txn) => sum + txn.amountCents);
      final paid = (paidByKey[statementDate] ?? 0).clamp(0, total);
      final records = recordsByKey[statementDate] ?? const [];
      // 累计还款达到应还总额的那一天就是实际结清日。
      DateTime? settledAt;
      var cumulative = 0;
      for (final record in records) {
        cumulative += record.amountCents;
        if (settledAt == null && cumulative >= total) {
          settledAt = _day(record.occurredOn);
        }
      }
      final dueDate = _dueDate(
        statementDate: statementDate,
        dueDay: profile.dueDay,
        today: today,
      );
      final state = paid >= total
          ? SmartRepaymentOccurrenceState.settled
          : dueDate != null && dueDate.isBefore(today)
          ? SmartRepaymentOccurrenceState.overdue
          : statementDate != null && statementDate.isBefore(today)
          ? SmartRepaymentOccurrenceState.frozen
          : SmartRepaymentOccurrenceState.accumulating;
      DateTime? impactStart;
      for (final txn in txns) {
        final day = _day(txn.occurredAt);
        if (impactStart == null || day.isBefore(impactStart)) {
          impactStart = day;
        }
      }
      profileOccurrences.add(
        SmartRepaymentOccurrence(
          id:
              'smart-repayment:${profile.id}:'
              '${statementDate?.toIso8601String() ?? 'undated'}',
          profileId: profile.id,
          accountId: profile.accountId,
          title: profile.title,
          direction: profile.direction,
          statementDate: statementDate,
          dueDate: dueDate,
          totalCents: total,
          paidCents: paid,
          chargeTxnIds: List.unmodifiable([for (final txn in txns) txn.id]),
          state: state,
          payments: List.unmodifiable(records),
          impactStart: impactStart,
          settledAt: settledAt,
        ),
      );
    }
    profileOccurrences.sort(_compareOccurrences);

    // 普通账期不预铺没有发生额的未来月份；有真实消费的历史或未来账期
    // 则按事实保留。这里不能做全局数量截断：分期等明确计划可以合法地
    // 产生任意多个期次，普通账户也可能同时留下多期未结金额。
    occurrences.addAll(profileOccurrences);
  }

  occurrences.sort(_compareOccurrences);
  return SmartRepaymentPlanView(
    profiles: List.unmodifiable(profiles),
    occurrences: List.unmodifiable(occurrences),
  );
}

String _occurrenceKey(String profileId, DateTime? statementDate) =>
    '$profileId@${statementDate?.toIso8601String() ?? 'undated'}';

DateTime? _dueDate({
  required DateTime? statementDate,
  required int? dueDay,
  required DateTime today,
}) {
  if (dueDay == null) return null;
  if (statementDate == null) {
    var candidate = _dayInMonth(today.year, today.month, dueDay);
    if (candidate.isBefore(today)) {
      candidate = _dayInMonth(today.year, today.month + 1, dueDay);
    }
    return candidate;
  }
  final sameMonth = dueDay >= statementDate.day
      ? _dayInMonth(statementDate.year, statementDate.month, dueDay)
      : _dayInMonth(statementDate.year, statementDate.month + 1, dueDay);
  return sameMonth;
}

int _compareOccurrences(
  SmartRepaymentOccurrence left,
  SmartRepaymentOccurrence right,
) {
  final leftDay = left.dueDate ?? left.statementDate;
  final rightDay = right.dueDate ?? right.statementDate;
  if (leftDay == null && rightDay == null) return left.id.compareTo(right.id);
  if (leftDay == null) return 1;
  if (rightDay == null) return -1;
  final byDay = leftDay.compareTo(rightDay);
  return byDay != 0 ? byDay : left.id.compareTo(right.id);
}

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

DateTime _dayInMonth(int year, int month, int day) {
  final lastDay = DateTime(year, month + 1, 0).day;
  final clamped = day < 1 ? 1 : (day > lastDay ? lastDay : day);
  return DateTime(year, month, clamped);
}
