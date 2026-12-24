import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/model/smart_repayment_plan.dart';
import '../session/ledger_session.dart';
import 'edit_txn.dart';

/// 规划页的智能还款计划入口。
///
/// 写操作仍落在统一账户上：把消费归入计划就是改记到对应的负债账户，记还款
/// 则可在有关联资金账户时同时写一笔内部转移。产品界面不需要暴露这些账户。
final class SmartRepaymentPlanUseCase {
  const SmartRepaymentPlanUseCase({required this.session});

  final LedgerSession session;

  Future<String> configure({
    String? profileId,
    required String title,
    int? statementDay,
    int? dueDay,
    String handlerId = defaultStatementCutoffRuleId,
    String? accountId,

    /// 新建计划时的内置类型标识；已有计划保留原 providerId。
    String? providerId,
    bool archived = false,
  }) async {
    final name = title.trim();
    if (name.isEmpty) throw ArgumentError('还款计划名称不能为空');
    _checkDay(statementDay, '出账日');
    _checkDay(dueDay, '还款日');
    if (!session.repaymentRuleRegistry.contains(handlerId)) {
      throw ArgumentError('未知的账期处理规则：$handlerId');
    }
    final existing = profileId == null
        ? null
        : session.smartRepaymentPlans.profileById(profileId) ??
              builtInSmartRepaymentPlanProfileById(profileId);
    if (profileId != null && existing == null) {
      throw ArgumentError('智能还款计划不存在');
    }
    late String configuredId;
    final targetAccountId =
        existing?.accountId ??
        (accountId?.trim().isEmpty ?? true ? null : accountId!.trim());
    // 内置身份保留历史虚拟账户，可以先配置账期；新建计划如果要关联
    // 已有信用卡，则必须确认目标确实是可用负债账户且没有被别的计划占用。
    if (existing == null && targetAccountId != null) {
      final account = session.view.accounts
          .where((item) => item.id == targetAccountId)
          .firstOrNull;
      if (account == null || account.deleted || !account.isLiability) {
        throw ArgumentError('关联位置必须是可用的信用卡负债账户');
      }
      if (session.smartRepaymentPlans.profiles.any(
        (item) => !item.archived && item.accountId == targetAccountId,
      )) {
        throw ArgumentError('这个账户已经有还款计划');
      }
    }

    await session.run((tx) async {
      tx.append((opId, now) {
        configuredId = existing?.id ?? opId;
        return SmartRepaymentPlanConfigured(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          profileId: configuredId,
          accountId: targetAccountId ?? 'acct:smart-repayment:$configuredId',
          title: name,
          providerId: existing?.providerId ?? providerId ?? 'custom',
          direction: existing?.direction ?? SmartRepaymentDirection.payable,
          handlerId: handlerId,
          statementDay: statementDay,
          dueDay: dueDay,
          archived: archived,
        );
      });
      if (existing == null) {
        final linkedAccount = targetAccountId == null
            ? null
            : session.view.accounts
                  .where((item) => item.id == targetAccountId)
                  .firstOrNull;
        if (linkedAccount == null || !linkedAccount.claimed) {
          tx.append(
            (opId, now) => AccountClaimed(
              id: opId,
              deviceId: tx.deviceId,
              recordedAt: now,
              accountId:
                  targetAccountId ?? 'acct:smart-repayment:$configuredId',
              name: name,
              type: AccountType.creditCard,
              openingBalanceCents: 0,
            ),
          );
        }
      }
    });
    return configuredId;
  }

  /// 停用计划。事件账本不抹历史；列表与选择器随后都不可见。
  Future<void> archive(String profileId) async {
    final profile =
        session.smartRepaymentPlans.profileById(profileId) ??
        builtInSmartRepaymentPlanProfileById(profileId);
    if (profile == null) throw ArgumentError('智能还款计划不存在');
    if (profile.archived) return;
    await session.run((tx) async {
      tx.append(
        (opId, now) => SmartRepaymentPlanConfigured(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          profileId: profile.id,
          accountId: profile.accountId,
          title: profile.title,
          providerId: profile.providerId,
          direction: profile.direction,
          handlerId: profile.handlerId,
          statementDay: profile.statementDay,
          dueDay: profile.dueDay,
          archived: true,
        ),
      );
    });
  }

  /// 把一笔支出归入智能还款计划。
  ///
  /// 当消费原先记在资金账户上时，这里只是把它的核算位置改为对应的负债账户；
  /// 支出口径不变，仍是一笔消费，不会被当成已经还款，也不会减少资金余额。
  Future<void> assignExpense({
    required String txnId,
    required String profileId,
  }) async {
    final profile = session.smartRepaymentPlans.profileById(profileId);
    if (profile == null) throw ArgumentError('智能还款计划不存在');
    if (profile.archived) throw ArgumentError('这个还款计划已经停用');
    if (profile.direction != SmartRepaymentDirection.payable) {
      throw ArgumentError('只有待还计划可以归集消费');
    }
    final txn = session.view
        .txnsOf()
        .where((item) => item.id == txnId)
        .firstOrNull;
    if (txn == null) throw ArgumentError('流水不存在');
    if (!txn.isEffective || txn.flow != FlowKind.expense) {
      throw ArgumentError('只有有效的消费支出可以加入还款计划');
    }
    if (txn.direction != Direction.outflow || txn.amountCents <= 0) {
      throw ArgumentError('只有正数流出可以加入还款计划');
    }

    final account = session.view.accounts
        .where((item) => item.id == profile.accountId)
        .firstOrNull;
    if (account?.deleted ?? false) throw ArgumentError('对应的负债账户已经删除');
    if (account != null && !account.isLiability) {
      throw ArgumentError('目标位置不是负债账户');
    }

    final now = session.now;
    await session.run((tx) async {
      if (account == null || !account.claimed) {
        final opening = _openingForAssignment(profile.accountId, txn, now);
        tx.append(
          (opId, now) => AccountClaimed(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            accountId: profile.accountId,
            name: profile.title,
            type: _accountTypeOf(profile),
            openingBalanceCents: opening,
          ),
        );
      } else {
        final openingAt = account.openingBalanceAt;
        if (txn.accountId != profile.accountId &&
            openingAt != null &&
            !txn.occurredAt.isAfter(openingAt)) {
          // 已登记账户的期初之后才收到这笔新归因，但流水本身发生在期初
          // 之前。用一笔负债调整补入，不能让期初吸收掉它。
          tx.append(
            (opId, now) => AdjustmentAdded(
              id: opId,
              deviceId: tx.deviceId,
              recordedAt: now,
              accountId: profile.accountId,
              amountCents: txn.direction == Direction.inflow
                  ? txn.amountCents
                  : -txn.amountCents,
              occurredAt: now.add(const Duration(microseconds: 1)),
              note: '消费归入${profile.title}还款计划',
            ),
          );
        }
      }
      tx.append(
        (opId, now) => FieldLocked(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          txnId: txn.id,
          field: 'accountId',
          value: profile.accountId,
        ),
      );
    });
  }

  /// 手动把一笔消费改到别的账期。
  ///
  /// 自动归期按交易发生时间算，但记错期、补录历史消费时允许人工纠正；
  /// [statementDate] 传目标账期的出账日，传 null 恢复自动归期。
  Future<void> moveCharge({
    required String txnId,
    required String profileId,
    DateTime? statementDate,
  }) async {
    final profile = session.smartRepaymentPlans.profileById(profileId);
    if (profile == null) throw ArgumentError('智能还款计划不存在');
    final txn = session.view
        .txnsOf()
        .where((item) => item.id == txnId)
        .firstOrNull;
    if (txn == null) throw ArgumentError('流水不存在');
    if (txn.accountId != profile.accountId) {
      throw ArgumentError('这笔消费不在该还款计划名下');
    }
    final moved = statementDate == null
        ? null
        : DateTime(statementDate.year, statementDate.month, statementDate.day);
    await session.run((tx) async {
      tx.append(
        (opId, now) => SmartRepaymentChargeMoved(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          txnId: txnId,
          profileId: profileId,
          statementDate: moved,
        ),
      );
    });
  }

  /// 记一笔计划还款。没有选择资金账户时只结清计划，适合关闭账户功能时
  /// 先维护未来现金流；选择资金账户时同时写内部转移，使账户余额一致。
  Future<void> recordRepayment({
    required String occurrenceId,
    required int amountCents,
    int? transferAmountCents,
    String? fundingAccountId,
    DateTime? occurredOn,
    String? note,
  }) async {
    if (amountCents <= 0) throw ArgumentError('还款金额必须大于 0');
    final transferCents = transferAmountCents ?? amountCents;
    if (transferCents < amountCents) {
      throw ArgumentError('实际转账金额不能小于记入还款的金额');
    }
    final view = session.smartRepaymentPlans;
    final occurrence = view.occurrences
        .where((item) => item.id == occurrenceId)
        .firstOrNull;
    if (occurrence == null) throw ArgumentError('还款计划不存在或已经结清');
    if (occurrence.direction != SmartRepaymentDirection.payable) {
      throw ArgumentError('只有待还计划可以记还款');
    }
    if (amountCents > occurrence.remainingCents) {
      throw ArgumentError('还款金额不能超过当前剩余应还');
    }
    final profile = view.profileById(occurrence.profileId)!;
    final funding = fundingAccountId?.trim();
    if (funding != null && funding.isNotEmpty) {
      final account = session.view.accounts
          .where((item) => item.id == funding)
          .firstOrNull;
      if (account == null ||
          account.deleted ||
          account.kind != AccountKind.funds) {
        throw ArgumentError('请选择有效的资金账户');
      }
    }

    final now = session.now;
    final picked = occurredOn;
    final day = picked == null
        ? now.add(const Duration(seconds: 1))
        : picked.year == now.year &&
              picked.month == now.month &&
              picked.day == now.day
        ? now.add(const Duration(seconds: 1))
        : DateTime(picked.year, picked.month, picked.day, 12);
    await session.run((tx) async {
      String? transferId;
      if (funding != null && funding.isNotEmpty) {
        transferId = '';
        tx.append((opId, now) {
          transferId = opId;
          return TransferAdded(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            fromAccountHint: _hintOfAccountId(funding),
            toAccountHint: _hintOfAccountId(profile.accountId),
            amountCents: transferCents,
            occurredAt: day,
          );
        });
      }
      tx.append(
        (opId, now) => SmartRepaymentRecorded(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          profileId: profile.id,
          statementDate: occurrence.statementDate,
          amountCents: amountCents,
          occurredOn: day,
          transferId: transferId,
        ),
      );
    });
  }

  /// 用一条已经存在的流水记一次计划还款。
  ///
  /// 调用方已经把流水改成还款形态（资金转移或不计入），这里只按金额冲到
  /// 未结期次上，不再额外写账户流水，避免同一次还款被记两遍。
  Future<void> recordTxnRepayment({
    required String profileId,
    required String txnId,
    required int amountCents,
    required DateTime occurredOn,
  }) async {
    if (amountCents <= 0) throw ArgumentError('还款金额必须大于 0');
    final view = session.smartRepaymentPlans;
    final profile =
        view.profileById(profileId) ??
        builtInSmartRepaymentPlanProfileById(profileId);
    if (profile == null) throw ArgumentError('还款计划不存在');
    if (profile.direction != SmartRepaymentDirection.payable) {
      throw ArgumentError('只有待还计划可以记还款');
    }
    final remaining = view
        .occurrencesOf(profile.id)
        .where((item) => !item.isSettled)
        .fold<int>(0, (sum, item) => sum + item.remainingCents);
    if (remaining <= 0) throw ArgumentError('这个信贷产品没有待还金额');
    if (amountCents > remaining) {
      throw ArgumentError('还款金额不能超过当前剩余应还');
    }
    await session.run((tx) async {
      tx.append(
        (opId, now) => SmartRepaymentRecorded(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          profileId: profile.id,
          statementDate: null,
          amountCents: amountCents,
          occurredOn: occurredOn,
          transferId: txnId,
        ),
      );
    });
  }

  /// 绑定一条已有流水记还款：先把流水改成还款形态，再按不超过剩余应还
  /// 的金额冲到未结期次上。流水金额超出剩余应还的部分留在负债账户里，
  /// 表现为溢缴款；计划层只记实际冲减的金额。
  Future<void> recordLinkedTxnRepayment({
    required String profileId,
    required String txnId,
    required int amountCents,
  }) async {
    if (amountCents <= 0) throw ArgumentError('还款金额必须大于 0');
    final view = session.smartRepaymentPlans;
    final profile =
        view.profileById(profileId) ??
        builtInSmartRepaymentPlanProfileById(profileId);
    if (profile == null) throw ArgumentError('还款计划不存在');
    if (profile.direction != SmartRepaymentDirection.payable) {
      throw ArgumentError('只有待还计划可以记还款');
    }
    final txn = session.view
        .txnsOf()
        .where((item) => item.id == txnId)
        .firstOrNull;
    if (txn == null) throw ArgumentError('流水不存在');
    if (!txn.isEffective || txn.direction != Direction.outflow) {
      throw ArgumentError('还款只能绑定有效的出账流水');
    }
    if (txn.accountId == profile.accountId) {
      throw ArgumentError('这笔流水记在该信贷产品的账户上，不能核销它自己的待还');
    }
    if (txn.advanceId != null) {
      throw ArgumentError('这笔流水已经关联到其他往来');
    }
    if (session.evidence.decisions.whereType<SmartRepaymentRecorded>().any(
      (decision) => decision.transferId == txn.id,
    )) {
      throw ArgumentError('这笔流水已经记过还款');
    }
    if (txn.amountCents < amountCents) {
      throw ArgumentError('关联流水金额不能小于记入还款的金额');
    }
    final accountId = txn.accountId;
    final canTransfer =
        accountId != null &&
        accountId.isNotEmpty &&
        session.view.accounts.any((account) => account.id == accountId);
    final edit = EditTxnUseCase(session: session);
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
    await recordTxnRepayment(
      profileId: profile.id,
      txnId: txn.id,
      amountCents: amountCents,
      occurredOn: txn.occurredAt,
    );
  }

  int _openingForAssignment(String accountId, Txn current, DateTime now) {
    var signed = 0;
    for (final item in session.view.txnsOf()) {
      if (!item.isEffective || item.isAccountUnread || !item.affectsBalance) {
        continue;
      }
      if (item.accountId == accountId &&
          item.id != current.id &&
          !item.occurredAt.isAfter(now)) {
        signed += item.direction == Direction.inflow
            ? item.amountCents
            : -item.amountCents;
      }
    }
    if (!current.occurredAt.isAfter(now)) {
      signed += current.direction == Direction.inflow
          ? current.amountCents
          : -current.amountCents;
    }
    return signed;
  }

  AccountType _accountTypeOf(SmartRepaymentPlanProfile profile) =>
      profile.id == huabeiRepaymentPlanId
      ? AccountType.huabei
      : AccountType.creditCard;

  void _checkDay(int? value, String label) {
    if (value != null && (value < 1 || value > 31)) {
      throw ArgumentError('$label必须是每月 1 至 31 日');
    }
  }
}

String _hintOfAccountId(String accountId) => accountId.startsWith('acct:')
    ? accountId.substring('acct:'.length)
    : accountId;
