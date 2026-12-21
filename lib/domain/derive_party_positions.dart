// lib/domain/derive_party_positions.dart

import 'model/ledger_view.dart';

/// 往来对象当前的净头寸方向。
///
/// 对象本身不再区分待收 / 待还：方向由名下欠条的净金额正负决定。
/// 净额为 0（两清或从没有未结欠条）时是「无债」。
enum PartyDirection { receivable, payable, settled }

/// 一个往来对象名下的净头寸：待收与待还合并成一条。
final class PartyPosition {
  const PartyPosition({
    required this.name,
    required this.receivableCents,
    required this.payableCents,
    required this.receivableBorrows,
    required this.payableBorrows,
    this.settledBorrows = const [],
    this.registered = false,
    this.hasHistory = false,
    this.note = '',
  });

  final String name;

  /// 名下未结待收欠条的名义金额合计。
  final int receivableCents;

  /// 名下未结待还欠条的金额合计。
  final int payableCents;

  /// 未结的对外待收欠条。
  final List<Borrow> receivableBorrows;

  /// 未结的对外待还欠条。
  final List<Borrow> payableBorrows;

  /// 已结清的历史欠条（不含取消）：日历的影响区间要用它们的发生与结清日。
  final List<Borrow> settledBorrows;

  /// 是否在对象簿里登记过；只登记、没有欠条的对象也保留一条。
  final bool registered;

  /// 名下出现过欠条（含已结清的历史名称）。
  final bool hasHistory;
  final String note;

  /// 净头寸：正数对方欠我（待收），负数我欠对方（待还）。
  int get netCents => receivableCents - payableCents;

  PartyDirection get direction => netCents > 0
      ? PartyDirection.receivable
      : netCents < 0
      ? PartyDirection.payable
      : PartyDirection.settled;

  /// 预计可收回口径的待收金额（扣掉预计损失）。
  int get recoverableCents =>
      receivableBorrows.fold(0, (sum, borrow) => sum + borrow.recoverableCents);

  List<Borrow> get openBorrows => [...receivableBorrows, ...payableBorrows];

  bool get hasOpenBorrows =>
      receivableBorrows.isNotEmpty || payableBorrows.isNotEmpty;
}

/// 按对象名归集全部对外欠条，得到每个对象的净头寸。
///
/// - 待收与待还同名合并为一条，方向由净额正负决定；
/// - 登记过、或名下欠条已全部结清的对象也会出现，方向为「无债」；
/// - 内部账户间往来（isInternal）不属于对外对象，不进来。
List<PartyPosition> derivePartyPositions(LedgerView view) {
  final byName = <String, _PartyAccumulator>{};

  _PartyAccumulator accumulatorFor(String name) =>
      byName.putIfAbsent(name, _PartyAccumulator.new);

  // 登记过的对象即使没有欠条也保留；名称在对象簿内唯一。
  for (final party in view.parties.parties) {
    if (party.archived) continue;
    final accumulator = accumulatorFor(party.name);
    accumulator.registered = true;
    if (party.note.trim().isNotEmpty) accumulator.note = party.note;
  }

  for (final borrow in view.borrows) {
    final external = borrow.isPayable || borrow.isExternalReceivable;
    if (!external) continue;
    final name = borrow.externalParty?.trim() ?? '';
    if (name.isEmpty) continue;
    final accumulator = accumulatorFor(name);
    accumulator.hasHistory = true;
    // 已取消的欠条当作没发生；已结清的只留历史（无债分组与日历
    // 影响区间要用），不再计金额。
    if (borrow.cancelled) continue;
    if (borrow.isSettled) {
      accumulator.settled.add(borrow);
      continue;
    }
    if (borrow.outstandingCents <= 0) continue;
    if (borrow.isPayable) {
      accumulator.payables.add(borrow);
    } else {
      accumulator.receivables.add(borrow);
    }
  }

  final positions = [
    for (final entry in byName.entries)
      PartyPosition(
        name: entry.key,
        receivableCents: entry.value.receivables.fold(
          0,
          (sum, borrow) => sum + borrow.outstandingCents,
        ),
        payableCents: entry.value.payables.fold(
          0,
          (sum, borrow) => sum + borrow.outstandingCents,
        ),
        receivableBorrows: List.unmodifiable(entry.value.receivables),
        payableBorrows: List.unmodifiable(entry.value.payables),
        settledBorrows: List.unmodifiable(entry.value.settled),
        registered: entry.value.registered,
        hasHistory: entry.value.hasHistory,
        note: entry.value.note,
      ),
  ];
  positions.sort((a, b) {
    final byAbsNet = b.netCents.abs().compareTo(a.netCents.abs());
    return byAbsNet != 0 ? byAbsNet : a.name.compareTo(b.name);
  });
  return positions;
}

final class _PartyAccumulator {
  final List<Borrow> receivables = [];
  final List<Borrow> payables = [];
  final List<Borrow> settled = [];
  bool registered = false;
  bool hasHistory = false;
  String note = '';
}
