import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/repayment_method.dart';
import '../../domain/model/smart_repayment_plan.dart';
import '../session/ledger_session.dart';
import 'advances.dart';
import 'edit_txn.dart';
import 'smart_repayment_plans.dart';

/// 待入账核销的方向：收入核销待收，支出核销待还。
enum WriteOffDirection { receivable, payable }

/// 一笔待入账可以核销的对象：一条未结的待收 / 待还欠条，或一个信贷产品。
sealed class WriteOffTarget {
  const WriteOffTarget();

  String get id;
  String get title;
  int get outstandingCents;

  /// 这个对象支持的还款方式。金额等于未结金额时直接核销，不看这里。
  List<RepaymentMethod> get methods;
}

/// 往来对象名下的一笔未结欠条。
final class WriteOffBorrowTarget extends WriteOffTarget {
  const WriteOffBorrowTarget({required this.borrow, required this.receivable});

  final Borrow borrow;
  final bool receivable;

  @override
  String get id => borrow.id;

  @override
  String get title {
    final party = borrow.externalParty?.trim() ?? '';
    if (party.isNotEmpty) return party;
    final reason = borrow.reason.trim();
    return reason.isEmpty ? (receivable ? '待收对象' : '待还对象') : reason;
  }

  @override
  int get outstandingCents => borrow.outstandingCents;

  /// 往来对象没有信贷产品的账单分期：待收只能记收回；待还支持部分还款，
  /// 也可以把剩余欠款排成对象名下的还款排期（分期）。
  @override
  List<RepaymentMethod> get methods => receivable
      ? const [RepaymentMethod.partial]
      : const [RepaymentMethod.partial, RepaymentMethod.installment];
}

/// 一个还有未结期次的信贷产品（智能还款计划）。
final class WriteOffCreditProductTarget extends WriteOffTarget {
  const WriteOffCreditProductTarget({
    required this.profile,
    required this.outstandingCents,
    required this.openOccurrences,
  });

  final SmartRepaymentPlanProfile profile;
  @override
  final int outstandingCents;
  final int openOccurrences;

  @override
  String get id => profile.id;

  @override
  String get title => profile.title;

  @override
  List<RepaymentMethod> get methods => creditProductRepaymentMethods(profile);
}

/// 当前可以核销的对象。待收只列对外待收；待还列未结的信贷产品与对外借入。
List<WriteOffTarget> writeOffTargets(
  LedgerSession session, {
  required WriteOffDirection direction,
}) {
  if (direction == WriteOffDirection.receivable) {
    final borrows = [
      for (final borrow in session.view.borrows)
        if (borrow.isExternalReceivable &&
            !borrow.cancelled &&
            borrow.outstandingCents > 0)
          borrow,
    ]..sort(_byBorrowedAtDesc);
    return [
      for (final borrow in borrows)
        WriteOffBorrowTarget(borrow: borrow, receivable: true),
    ];
  }

  final plans = session.smartRepaymentPlans;
  final products = <WriteOffCreditProductTarget>[];
  for (final profile in plans.profiles) {
    if (profile.archived) continue;
    if (profile.direction != SmartRepaymentDirection.payable) continue;
    final open = plans
        .occurrencesOf(profile.id)
        .where((item) => !item.isSettled)
        .toList();
    final remaining = open.fold<int>(
      0,
      (sum, item) => sum + item.remainingCents,
    );
    if (remaining <= 0) continue;
    products.add(
      WriteOffCreditProductTarget(
        profile: profile,
        outstandingCents: remaining,
        openOccurrences: open.length,
      ),
    );
  }
  products.sort((a, b) => a.title.compareTo(b.title));

  final borrows = [
    for (final borrow in session.view.borrows)
      if (borrow.isPayable && !borrow.cancelled && borrow.outstandingCents > 0)
        borrow,
  ]..sort(_byBorrowedAtDesc);

  return [
    ...products,
    for (final borrow in borrows)
      WriteOffBorrowTarget(borrow: borrow, receivable: false),
  ];
}

int _byBorrowedAtDesc(Borrow a, Borrow b) {
  final byTime = b.borrowedAt.compareTo(a.borrowedAt);
  return byTime != 0 ? byTime : a.id.compareTo(b.id);
}

/// 把一条已落账的流水核销到选中的对象上。
///
/// 流水金额与方向由调用方先固定并校验：
/// - 待收只按未收余额封顶记收回，超出 / 不足留给对象页手动结清；
/// - 待还按未结金额核销，金额小于欠款时由 [method] 决定只是部分还款，
///   还是先核销本次金额、再把剩余欠款在对象名下排期（分期由界面另写排期）。
Future<void> applyTxnWriteOff({
  required LedgerSession session,
  required String txnId,
  required WriteOffTarget target,
  required int amountCents,
  RepaymentMethod method = RepaymentMethod.partial,
}) async {
  if (amountCents <= 0) throw ArgumentError('核销金额需要大于 0');
  if (!target.methods.contains(method)) {
    throw ArgumentError('这个对象不支持${method.label}');
  }
  final txn = session.view.txnsOf()
      .where((item) => item.id == txnId)
      .firstOrNull;
  if (txn == null) throw ArgumentError('流水不存在');

  switch (target) {
    case WriteOffBorrowTarget(:final borrow, :final receivable):
      final expected = receivable ? Direction.inflow : Direction.outflow;
      if (txn.direction != expected) {
        throw ArgumentError(receivable ? '收回只能核销收入流水' : '还款只能核销支出流水');
      }
      final outstanding = borrow.outstandingCents;
      if (outstanding <= 0) throw ArgumentError('这笔往来已经结清');
      final applied = receivable && amountCents > outstanding
          ? outstanding
          : amountCents;
      if (applied > outstanding) {
        throw ArgumentError('超出未结金额 ¥ ${Money(outstanding)}');
      }
      await AdvanceUseCase(
        session: session,
      ).settle(borrowId: borrow.id, amountCents: applied, txnId: txnId);
    case WriteOffCreditProductTarget(:final profile):
      if (txn.direction != Direction.outflow) {
        throw ArgumentError('还款只能核销支出流水');
      }
      if (amountCents > target.outstandingCents) {
        throw ArgumentError('超出未结金额 ¥ ${Money(target.outstandingCents)}');
      }
      await _settleCreditProduct(
        session: session,
        profile: profile,
        txn: txn,
        amountCents: amountCents,
      );
  }
}

/// 支出流水核销到信贷产品：把流水改成还到该产品的钱，再记到计划期次上。
///
/// 有资金来源账户时改成「资金账户 → 负债账户」的资金转移，让账户余额和
/// 待还同时成立；没有账户时只把流水改为不计入，避免这笔钱继续算成消费。
Future<void> _settleCreditProduct({
  required LedgerSession session,
  required SmartRepaymentPlanProfile profile,
  required Txn txn,
  required int amountCents,
}) async {
  final accountId = txn.accountId;
  if (accountId == profile.accountId) {
    throw ArgumentError('这笔流水记在该信贷产品的账户上，不能核销它自己的待还');
  }
  final edit = EditTxnUseCase(session: session);
  final canTransfer =
      accountId != null &&
      accountId.isNotEmpty &&
      session.view.accounts.any((account) => account.id == accountId);
  if (canTransfer) {
    await edit(
      txnId: txn.id,
      flow: FlowKind.transfer,
      transferFromAccountId: accountId,
      transferToAccountId: profile.accountId,
      transferNeedsRepay: false,
      clearCategory: true,
    );
  } else {
    await edit(txnId: txn.id, flow: FlowKind.excluded, clearCategory: true);
  }
  await SmartRepaymentPlanUseCase(session: session).recordTxnRepayment(
    profileId: profile.id,
    txnId: txn.id,
    amountCents: amountCents,
    occurredOn: txn.occurredAt,
  );
}