import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 手动改一笔流水的收支状态、账户或对方。每项写一条字段锁，
/// 派生层最后应用，所以能推翻自动分类与自动配对给出的结果。
///
/// 改成资金转移时还可以指定转出 / 转入账户与是否补回：这笔流水本身
/// 就是转移的一侧，补回义务由 `TxnTransferMarked` 记录；对侧流水由派生层
/// 补齐，并保留原流水的单号等信息供后续导入去重。
final class EditTxnUseCase {
  const EditTxnUseCase({required this.session});

  final LedgerSession session;

  /// 手动添加流水时可选的收支状态。
  static const manualFlows = {
    FlowKind.expense,
    FlowKind.income,
    FlowKind.excluded,
  };

  /// 修改已有流水时可选的收支状态：多出「资金转移」。
  static const editableFlows = {
    FlowKind.expense,
    FlowKind.income,
    FlowKind.excluded,
    FlowKind.transfer,
  };

  Future<void> call({
    required String txnId,
    FlowKind? flow,
    String? accountId,
    String? counterparty,
    String? title,
    int? amountCents,
    DateTime? occurredAt,
    String? description,
    String? transferFromAccountId,
    String? transferToAccountId,
    bool? transferNeedsRepay,
    String? categoryId,
    bool clearCategory = false,
    bool completeReview = false,
  }) async {
    final id = txnId.trim();
    if (id.isEmpty) throw ArgumentError('缺少流水');
    if (flow == null &&
        accountId == null &&
        counterparty == null &&
        title == null &&
        amountCents == null &&
        occurredAt == null &&
        description == null &&
        transferFromAccountId == null &&
        transferToAccountId == null &&
        transferNeedsRepay == null &&
        categoryId == null &&
        !clearCategory &&
        !completeReview) {
      throw ArgumentError('没有要修改的字段');
    }
    if (flow != null && !editableFlows.contains(flow)) {
      throw ArgumentError('状态只能是支出、收入、不计入或资金转移');
    }
    if (amountCents != null && amountCents <= 0) {
      throw ArgumentError('金额需要大于 0');
    }

    final account = accountId?.trim();
    if (accountId != null && account!.isEmpty) {
      throw ArgumentError('缺少账户');
    }
    if (account != null &&
        !session.view.accounts.any((item) => item.id == account)) {
      throw ArgumentError('账户不存在');
    }

    final from = transferFromAccountId?.trim();
    final to = transferToAccountId?.trim();
    final hasTransferAccounts = from != null || to != null;
    if (hasTransferAccounts && flow != FlowKind.transfer) {
      throw ArgumentError('只有改为资金转移时才能设置转出与转入账户');
    }
    if (transferNeedsRepay == true && flow != FlowKind.transfer) {
      throw ArgumentError('只有资金转移才能设置补回');
    }
    if (hasTransferAccounts) {
      if (from == null || from.isEmpty || to == null || to.isEmpty) {
        throw ArgumentError('资金转移需要同时选择转出与转入账户');
      }
      if (from == to) {
        throw ArgumentError('资金转移的转出与转入不能是同一个账户');
      }
      for (final target in [from, to]) {
        if (!session.view.accounts.any((item) => item.id == target)) {
          throw ArgumentError('账户不存在');
        }
      }
    }

    final party = counterparty?.trim();
    final lockedTitle = title?.trim();
    final lockedDescription = description?.trim();
    final lockedAmount = amountCents;
    final lockedOccurredAt = occurredAt;
    final lockedFlow = flow;
    final lockedAccount = account;
    final lockedParty = party;
    final lockedFrom = from;
    final lockedTo = to;
    final lockedNeedsRepay = transferNeedsRepay ?? false;
    final rawCategory = categoryId?.trim();
    final lockedCategory =
        clearCategory || (rawCategory != null && rawCategory.isEmpty)
        ? ''
        : rawCategory;

    final existing = session.view.txnsOf()
        .where((item) => item.id == id)
        .firstOrNull;
    if (completeReview && existing == null) {
      throw ArgumentError('流水不存在');
    }
    if (lockedCategory != null && lockedCategory.isNotEmpty) {
      final node = session.view.categories.byId(lockedCategory);
      if (node == null || session.view.categories.isArchived(lockedCategory)) {
        throw ArgumentError('类目不存在或已停用');
      }
      final expectedFlow = flow ?? existing?.flow;
      final expectedKind = switch (expectedFlow) {
        FlowKind.expense => CategoryKind.expense,
        FlowKind.income || FlowKind.yieldIncome => CategoryKind.income,
        _ => null,
      };
      if (expectedKind != null && node.kind != expectedKind) {
        throw ArgumentError('类目类型与收支方向不一致');
      }
    }
    if (flow != null &&
        existing != null &&
        existing.advanceRole != AdvanceRole.none &&
        flow != existing.flow) {
      throw ArgumentError('垫付流水请先结算或取消，再修改收支');
    }
    if (existing != null && existing.advanceRole != AdvanceRole.none) {
      if (amountCents != null && amountCents != existing.amountCents) {
        throw ArgumentError('垫付流水请先取消垫付，再修改金额');
      }
      if (accountId != null && accountId != existing.accountId) {
        throw ArgumentError('垫付流水请先取消垫付，再修改账户');
      }
    }
    final markedTransfer =
        lockedFlow == FlowKind.transfer &&
        (hasTransferAccounts || transferNeedsRepay != null);

    await session.run((tx) async {
      void lock(String field, Object? value) {
        tx.append(
          (opId, now) => FieldLocked(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            txnId: id,
            field: field,
            value: value,
          ),
        );
      }

      if (lockedFlow != null) lock('flow', lockedFlow.name);
      if (lockedAccount != null) lock('accountId', lockedAccount);
      if (lockedCategory != null) lock('categoryId', lockedCategory);
      if (lockedParty != null) lock('counterparty', lockedParty);
      if (lockedTitle != null) lock('title', lockedTitle);
      if (lockedAmount != null) lock('amountCents', lockedAmount);
      if (lockedOccurredAt != null) {
        lock('occurredAt', lockedOccurredAt.toIso8601String());
      }
      if (lockedDescription != null) lock('description', lockedDescription);
      if (completeReview) {
        tx.append(
          (opId, now) => TxnReviewCompleted(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            txnId: id,
          ),
        );
      }
      if (markedTransfer) {
        tx.append(
          (opId, now) => TxnTransferMarked(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            txnId: id,
            fromAccountId: lockedFrom,
            toAccountId: lockedTo,
            needsRepay: lockedNeedsRepay,
          ),
        );
      }
    });
  }
}
