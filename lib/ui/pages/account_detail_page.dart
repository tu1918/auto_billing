import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../adapters/planning_entry_plan_adapter.dart';
import '../../application/usecases/claim_account.dart';
import '../../application/usecases/advances.dart';
import '../../application/usecases/delete_txn.dart';
import '../../application/usecases/edit_txn.dart';
import '../../application/usecases/planning.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/planning.dart';
import '../advance_labels.dart';
import '../theme/ledger_theme.dart';
import '../widgets/account_visuals.dart';
import '../widgets/advance_budget_picker.dart';
import '../widgets/balance_dialog.dart';
import '../widgets/ledger_empty_state.dart';
import '../widgets/txn_day_section.dart';
import '../widgets/txn_detail_sheet.dart';
import '../widgets/txn_write_off.dart';
import '../widgets/txn_edit_sheets.dart';
import '../widgets/txn_month_section.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_section_header.dart';
import '../widgets/recurring_params_dialog.dart';
import '../widgets/transfer_mark_dialog.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_form_dialog.dart';

/// 账户视图：余额与校准时间、待补回、理财口径，以及这个账户的流水。
final class AccountDetailPage extends StatefulWidget {
  const AccountDetailPage({
    super.key,
    required this.session,
    required this.claim,
    required this.accountId,
  });

  final LedgerSession session;
  final ClaimAccountUseCase claim;
  final String accountId;

  @override
  State<AccountDetailPage> createState() => _AccountDetailPageState();
}

class _AccountDetailPageState extends State<AccountDetailPage> {
  bool _busy = false;
  String? _error;
  final Set<DateTime> _collapsedMonths = {};

  void _toggleMonth(DateTime month) {
    setState(() {
      if (!_collapsedMonths.remove(month)) _collapsedMonths.add(month);
    });
  }

  Future<void> _calibrate(Account account) async {
    final view = widget.session.view;
    final initial = account.claimed ? (view.balancesCents[account.id] ?? 0) : 0;
    final cents = await showBalanceDialog(
      context,
      account: account,
      initialCents: initial,
      claiming: !account.claimed,
    );
    if (cents == null || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.claim(
        accountId: account.id,
        name: account.displayName,
        type: account.type,
        openingBalanceCents: cents,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已更新「${account.displayName}」的余额')));
    } catch (error) {
      if (mounted) setState(() => _error = '更新余额失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openTxnDetail(Txn txn) async {
    final edit = EditTxnUseCase(session: widget.session);
    final advances = AdvanceUseCase(session: widget.session);
    final view = widget.session.view;
    final txnsById = {for (final item in view.txnsOf()) item.id: item};
    final group = view.groups
        .where(
          (item) =>
              item.txnIds.contains(txn.id) &&
              item.txnIds.every(
                (id) => txnsById[id]?.flow == FlowKind.transfer,
              ),
        )
        .firstOrNull;
    final members = group == null
        ? const <Txn>[]
        : [for (final id in group.txnIds) ?txnsById[id]];

    await showTxnDetailSheet(
      context,
      txn: txn,
      view: view,
      transferGroup: group,
      transferMembers: members,
      actionsFor: (target) => (
        setFlow: (flow) => edit(txnId: target.id, flow: flow),
        setTransfer:
            ({
              String? fromAccountId,
              String? toAccountId,
              required bool needsRepay,
            }) => edit(
              txnId: target.id,
              flow: FlowKind.transfer,
              transferFromAccountId: fromAccountId,
              transferToAccountId: toAccountId,
              transferNeedsRepay: needsRepay,
            ),
        setAccount: (accountId) => edit(txnId: target.id, accountId: accountId),
        setCounterparty: (counterparty) =>
            edit(txnId: target.id, counterparty: counterparty),
        setDetails: ({String? title, int? amountCents, String? description}) =>
            edit(
              txnId: target.id,
              title: title,
              amountCents: amountCents,
              description: description,
            ),
        setCategory: (categoryId) => edit(
          txnId: target.id,
          categoryId: categoryId,
          clearCategory: categoryId == null,
        ),
        delete: () => _deleteTxnOrTransfer(target),
        onChanged: () {
          if (mounted) setState(() {});
        },
      ),
      advanceActions: AdvanceActions(
        markReimbursable:
            ({
              required txnId,
              required externalParty,
              dueAt,
              reason,
              settleToOrigin = true,
              budgetId,
            }) => advances.markReimbursable(
              txnId: txnId,
              externalParty: externalParty,
              dueAt: dueAt,
              reason: reason,
              settleToOrigin: settleToOrigin,
              budgetId: budgetId,
            ),
        markPayable:
            ({
              required txnId,
              required externalParty,
              dueAt,
              reason,
              settleToOrigin = true,
            }) => advances.markPayable(
              txnId: txnId,
              externalParty: externalParty,
              dueAt: dueAt,
              reason: reason,
              settleToOrigin: settleToOrigin,
            ),
        settle: ({required borrowId, required amountCents, txnId}) => advances
            .settle(borrowId: borrowId, amountCents: amountCents, txnId: txnId),
        close: (borrowId) => advances.close(borrowId),
        cancel: (borrowId) => advances.cancel(borrowId),
        repaymentPlans: widget.session.smartRepaymentPlans.profiles,
      ),
      recurringActions: _recurringActions(),
      planLinkActions: txnPlanLinkActionsFor(widget.session),
      onWriteOff: (target) => runTxnWriteOff(
        context,
        session: widget.session,
        txnId: target.id,
        income: target.flow == FlowKind.income,
        amountCents: target.amountCents,
      ),
      onConfirmEntry: (target) => edit(txnId: target.id, completeReview: true),
    );
    if (mounted) setState(() {});
  }

  /// 详情弹层里「记为周期性」的写操作，落到计划层的周期规则。
  RecurringActions _recurringActions() {
    final usecase = PlanningUseCase(session: widget.session);
    return RecurringActions(
      createFromTxn: (input) async {
        final unified = await createUnifiedRecurringFromTxn(
          session: widget.session,
          input: input,
        );
        if (unified != null) return unified;
        return usecase.createRecurring(
          kind: input.kind,
          title: input.title,
          amountCents: input.amountCents,
          firstDueAt: input.firstDueAt,
          recurrence: input.recurrence,
          endDate: input.endDate,
          categoryId: input.categoryId,
          accountId: input.accountId,
          fromAccountId: input.fromAccountId,
          toAccountId: input.toAccountId,
          advanceId: input.advanceId,
          principalCents: input.principalCents,
          sourceTxnId: input.sourceTxnId,
        );
      },
      revise: (ruleId, input) async {
        if (isUnifiedRecurrenceRule(widget.session, ruleId)) {
          await reviseUnifiedRecurringFromTxn(
            session: widget.session,
            ruleId: ruleId,
            input: input,
          );
          return;
        }
        await usecase.reviseRecurring(
          ruleId: ruleId,
          effectiveFrom: input.firstDueAt,
          kind: input.kind,
          title: input.title,
          amountCents: input.amountCents,
          recurrence: input.recurrence,
          endDate: input.endDate,
          categoryId: input.categoryId,
          accountId: input.accountId,
          fromAccountId: input.fromAccountId,
          toAccountId: input.toAccountId,
          advanceId: input.advanceId,
          principalCents: input.principalCents,
          sourceTxnId: input.sourceTxnId,
        );
      },
      stop: (ruleId, {required effectiveFrom}) async {
        if (isUnifiedRecurrenceRule(widget.session, ruleId)) {
          await stopUnifiedRecurrence(
            session: widget.session,
            ruleId: ruleId,
            effectiveFrom: effectiveFrom,
          );
          return;
        }
        await usecase.stopRecurring(ruleId, effectiveFrom: effectiveFrom);
      },
      ruleOf: (txn) => widget.session.planning.rules
          .where(
            (rule) =>
                rule.stoppedFrom == null &&
                rule.versions.any((version) => version.sourceTxnId == txn.id),
          )
          .firstOrNull,
    );
  }

  Future<void> _openAdvance(Borrow borrow) async {
    final view = widget.session.view;
    final origin =
        view
            .txnsOf()
            .where(
              (txn) =>
                  txn.advanceId == borrow.id &&
                  txn.advanceRole == AdvanceRole.origin,
            )
            .firstOrNull ??
        view.txnsOf().where((txn) => txn.id == borrow.originTxnId).firstOrNull;
    if (origin != null) {
      await _openTxnDetail(origin);
      return;
    }
    if (!mounted) return;
    await showLedgerDialog<void>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: Text(advanceKindLabel(borrow.advanceKind)),
        confirmLabel: '知道了',
        showCancel: false,
        onConfirm: () => Navigator.of(dialogContext).pop(),
        child: Text(
          [
            advanceStateLabel(borrow.advanceKind, borrow.state),
            '垫付 ¥ ${Money(borrow.amountCents)}',
            '未结 ¥ ${Money(borrow.outstandingCents)}',
            if (borrow.externalParty?.trim().isNotEmpty ?? false)
              '对象 ${borrow.externalParty!.trim()}',
            if (borrow.reason.trim().isNotEmpty) borrow.reason,
          ].join('\n'),
        ),
      ),
    );
  }

  /// 删除资金转移时两侧一起移除；已经拆开的流水只删自己。
  Future<void> _deleteTxnOrTransfer(Txn txn) async {
    final view = widget.session.view;
    final txnsById = {for (final item in view.txnsOf()) item.id: item};
    final group = view.groups
        .where(
          (item) =>
              item.txnIds.contains(txn.id) &&
              item.txnIds.every(
                (id) => txnsById[id]?.flow == FlowKind.transfer,
              ),
        )
        .firstOrNull;
    final delete = DeleteTxnUseCase(session: widget.session);
    for (final id in (group?.txnIds ?? [txn.id]).toSet()) {
      await delete(id);
    }
  }

  /// 这条流水已经挂的周期事件规则；徽标与「修改周期」用。
  RecurringRule? _recurringRuleOf(Txn txn) => widget.session.planning.rules
      .where(
        (rule) =>
            rule.stoppedFrom == null &&
            rule.versions.any((version) => version.sourceTxnId == txn.id),
      )
      .firstOrNull;

  AdvanceActions get _advanceActions {
    final advances = AdvanceUseCase(session: widget.session);
    return AdvanceActions(
      markReimbursable:
          ({
            required txnId,
            required externalParty,
            dueAt,
            reason,
            settleToOrigin = true,
            budgetId,
          }) => advances.markReimbursable(
            txnId: txnId,
            externalParty: externalParty,
            dueAt: dueAt,
            reason: reason,
            settleToOrigin: settleToOrigin,
            budgetId: budgetId,
          ),
      markPayable:
          ({
            required txnId,
            required externalParty,
            dueAt,
            reason,
            settleToOrigin = true,
          }) => advances.markPayable(
            txnId: txnId,
            externalParty: externalParty,
            dueAt: dueAt,
            reason: reason,
            settleToOrigin: settleToOrigin,
          ),
      settle: ({required borrowId, required amountCents, txnId}) => advances
          .settle(borrowId: borrowId, amountCents: amountCents, txnId: txnId),
      close: (borrowId) => advances.close(borrowId),
      cancel: (borrowId) => advances.cancel(borrowId),
      budgetOptions: advanceBudgetOptions(widget.session),
    );
  }

  /// 流水行的直接操作：点 icon 改类型、点金额改金额、长按待收/周期/删除。
  TxnRowActions get _rowActions {
    final edit = EditTxnUseCase(session: widget.session);
    return TxnRowActions(
      classify: (txn) async {
        await classifyTxnEntry(
          context,
          txn: txn,
          tree: widget.session.view.categories,
          setFlow: (flow) => edit(txnId: txn.id, flow: flow),
          setCategory: (categoryId) => edit(
            txnId: txn.id,
            categoryId: categoryId,
            clearCategory: categoryId == null,
          ),
          markTransfer: () => _markTransfer(txn),
          markAdvance: (payable) => markTxnAdvance(
            context,
            txn: txn,
            view: widget.session.view,
            payable: payable,
            advanceActions: _advanceActions,
            onChanged: _refresh,
          ),
        );
        _refresh();
      },
      editAmount: (txn) => editTxnAmountViaSheet(
        context,
        txn: txn,
        setDetails: ({title, amountCents, description}) => edit(
          txnId: txn.id,
          title: title,
          amountCents: amountCents,
          description: description,
        ),
        onChanged: _refresh,
      ),
      markAdvance: (txn) => markTxnAdvance(
        context,
        txn: txn,
        view: widget.session.view,
        payable: txn.flow == FlowKind.income,
        advanceActions: _advanceActions,
        onChanged: _refresh,
      ),
      recurring: (txn, group) {
        final rule = _recurringRuleOf(txn);
        return editTxnRecurring(
          context,
          txn: txn,
          transferGroup: group,
          recurringActions: _recurringActions(),
          existingRuleId: rule?.id,
          existingVersion: rule == null ? null : rule.versionAt(txn.occurredAt),
          onChanged: _refresh,
          allowInstallment: txnAllowsInstallment(widget.session.view, txn),
        );
      },
      delete: (txn, group) => confirmDeleteTxn(
        context,
        txn: txn,
        isTransfer: group != null,
        delete: () => _deleteTxnOrTransfer(txn),
        onChanged: _refresh,
      ),
      recurringRuleOf: _recurringRuleOf,
    );
  }

  /// 把流水改成资金转移；返回是否完成。
  Future<bool> _markTransfer(Txn txn) async {
    final edit = EditTxnUseCase(session: widget.session);
    final current = widget.session.view.borrows
        .where((borrow) => borrow.id == 'transferMark:${txn.id}')
        .firstOrNull;
    final input = await showTransferMarkDialog(
      context,
      txn: txn,
      accounts: widget.session.view.accounts,
      current: current,
    );
    if (input == null || !mounted) return false;
    try {
      await edit(
        txnId: txn.id,
        flow: FlowKind.transfer,
        transferFromAccountId: input.fromAccountId,
        transferToAccountId: input.toAccountId,
        transferNeedsRepay: input.needsRepay,
      );
      _refresh();
      return true;
    } catch (error) {
      if (mounted) _showMessage('修改状态失败：$error');
      return false;
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.session.view;
    final account = view.accounts
        .where((item) => item.id == widget.accountId)
        .firstOrNull;
    if (account == null) {
      return const Scaffold(
        appBar: LedgerAppBar(title: Text('账户')),
        body: Center(child: Text('账户不存在或已被合并')),
      );
    }

    final accountNames = {
      for (final item in view.accounts) item.id: item.displayName,
    };
    final txns = view
        .txnsOf()
        .where((txn) => txn.accountId == account.id && !txn.isAccountUnread)
        .toList();
    final months = groupTxnsByMonth(txns);
    final borrows = view.borrows
        .where(
          (borrow) =>
              !borrow.isSettled &&
              (borrow.fromAccountId == account.id ||
                  borrow.toAccountId == account.id),
        )
        .toList();
    final pendingIn = borrows
        .where((borrow) => borrow.fromAccountId == account.id)
        .fold(0, (sum, borrow) => sum + borrow.outstandingCents);
    final pendingOut = borrows
        .where((borrow) => borrow.toAccountId == account.id)
        .fold(0, (sum, borrow) => sum + borrow.outstandingCents);
    final netInvested = view.netInvestedCents[account.id] ?? 0;
    final totalYield = txns
        .where((txn) => txn.isEffective && txn.flow == FlowKind.yieldIncome)
        .fold(0, (sum, txn) => sum + txn.amountCents);

    return Scaffold(
      appBar: LedgerAppBar(title: Text(account.displayName)),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _ErrorCard(message: _error!),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: _BalanceCard(
                    account: account,
                    balanceCents: view.balancesCents[account.id] ?? 0,
                    netInvestedCents: netInvested,
                    totalYieldCents: totalYield,
                    busy: _busy,
                    onCalibrate: () => _calibrate(account),
                  ),
                ),
                if (borrows.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _BorrowCard(
                      account: account,
                      borrows: borrows,
                      pendingInCents: pendingIn,
                      pendingOutCents: pendingOut,
                      accountNames: accountNames,
                      onTap: _openAdvance,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: LedgerSectionHeader(
                    '这个账户的流水',
                    padding: const EdgeInsets.fromLTRB(4, 0, 0, 8),
                    actions: [
                      Text(
                        '${txns.length} 笔',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (txns.isEmpty)
                  const LedgerEmptyHint(
                    '导入账单或手动记一笔后会出现在这里。',
                    padding: EdgeInsets.fromLTRB(20, 0, 16, 8),
                  ),
              ],
            ),
          ),
          for (final month in months) ...[
            SliverPersistentHeader(
              pinned: true,
              delegate: TxnMonthHeaderDelegate(
                extent: txnMonthHeaderExtent(context),
                child: TxnMonthHeader(
                  key: ValueKey(
                    'txn-month-header-${month.month.year}-${month.month.month}',
                  ),
                  month: month.month,
                  totals: txnTotals(month.txns, includeTransfers: true),
                  dayCount: month.days.length,
                  txnCount: month.txns.length,
                  expanded: !_collapsedMonths.contains(month.month),
                  onTap: () => _toggleMonth(month.month),
                ),
              ),
            ),
            if (!_collapsedMonths.contains(month.month))
              SliverList.builder(
                itemCount: month.days.length,
                itemBuilder: (context, index) {
                  final entry = month.days[index];
                  return TxnDaySection(
                    key: ValueKey(entry.day),
                    day: entry.day,
                    txns: entry.txns,
                    accountNames: accountNames,
                    categories: widget.session.view.categories,
                    showAccountName: false,
                    includeTransfersInTotals: true,
                    onTxnTap: _openTxnDetail,
                    rowActions: _rowActions,
                  );
                },
              ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({
    required this.account,
    required this.balanceCents,
    required this.netInvestedCents,
    required this.totalYieldCents,
    required this.busy,
    required this.onCalibrate,
  });

  final Account account;
  final int balanceCents;
  final int netInvestedCents;
  final int totalYieldCents;
  final bool busy;
  final VoidCallback onCalibrate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorRoles = context.ledgerColorRoles;
    final muted = colorRoles.onTheme.withValues(alpha: 0.72);
    final amount = account.isLiability
        ? balanceCents <= 0
              ? '负债 ¥ ${Money(balanceCents.abs())}'
              : '余额 ¥ ${Money(balanceCents)}'
        : '¥ ${Money(balanceCents)}';

    return LedgerGlassCard(
      color: colorRoles.theme,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  accountIconOf(account.type),
                  size: 20,
                  color: colorRoles.onTheme,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    accountTypeLabel(account.type),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colorRoles.onTheme,
                    ),
                  ),
                ),
                if (!account.claimed)
                  Text(
                    '未注册',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colorRoles.onTheme.withValues(alpha: 0.8),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              account.isLiability ? '当前欠款' : '当前余额',
              style: theme.textTheme.labelLarge?.copyWith(color: muted),
            ),
            const SizedBox(height: 4),
            Text(
              amount,
              style: ledgerMoneyStyle(
                context,
                size: 34,
                color: colorRoles.onTheme,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _statusLine(account),
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            if (account.isInvestment) ...[
              const SizedBox(height: 8),
              Text(
                '净投入 ¥ ${Money(netInvestedCents)} · 累计收益 ¥ ${Money(totalYieldCents)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorRoles.onTheme,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '现金成本口径，不是持仓市值。',
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: busy ? null : onCalibrate,
              style: FilledButton.styleFrom(
                backgroundColor: colorRoles.onTheme,
                foregroundColor: colorRoles.theme,
              ),
              icon: const Icon(Icons.tune),
              label: Text(account.claimed ? '校准余额' : '注册并登记余额'),
            ),
          ],
        ),
      ),
    );
  }
}

class _BorrowCard extends StatelessWidget {
  const _BorrowCard({
    required this.account,
    required this.borrows,
    required this.pendingInCents,
    required this.pendingOutCents,
    required this.accountNames,
    required this.onTap,
  });

  final Account account;
  final List<Borrow> borrows;
  final int pendingInCents;
  final int pendingOutCents;
  final Map<String, String> accountNames;
  final void Function(Borrow borrow) onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LedgerSectionHeader(
          '垫付与应收',
          padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
        ),
        LedgerGlassCard(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (pendingInCents > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    '需要补入 ¥ ${Money(pendingInCents)}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                if (pendingOutCents > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    '需要补出 ¥ ${Money(pendingOutCents)}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                for (final borrow in borrows) _borrowTile(context, borrow),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _borrowTile(BuildContext context, Borrow borrow) {
    final isOut = borrow.fromAccountId == account.id;
    final otherId = isOut ? borrow.toAccountId : borrow.fromAccountId;
    final other = otherId == null ? null : accountNames[otherId];
    final party = borrow.externalParty?.trim();
    final title = borrow.isPayable
        ? '欠「${party?.isNotEmpty == true ? party : '外部'}」'
        : borrow.isReimbursement
        ? '垫付给「${party?.isNotEmpty == true ? party : '外部'}」'
        : isOut
        ? '借给「${other ?? party ?? '外部'}」'
        : '欠「${other ?? '其他账户'}」';
    final details = [
      advanceStateLabel(borrow.advanceKind, borrow.state),
      if (borrow.dueAt != null) '到期 ${_dateText(borrow.dueAt!)}',
      if (borrow.reason.trim().isNotEmpty) borrow.reason,
    ];
    return LedgerListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        borrow.isReimbursement
            ? Icons.request_quote_outlined
            : isOut
            ? Icons.call_made
            : Icons.call_received,
        color: isOut ? Theme.of(context).colorScheme.primary : null,
      ),
      title: Text(title),
      subtitle: Text(details.join(' · ')),
      trailing: Text('¥ ${Money(borrow.outstandingCents)}'),
      onTap: () => onTap(borrow),
    );
  }
}

String _statusLine(Account account) {
  final at = account.openingBalanceAt;
  final parts = [
    if (!account.claimed)
      '未登记 · 当前数字只按流水推算'
    else
      '校准于 ${_dateTimeText(at)} · 之后的流水已累加',
    if (account.isLiability) '欠款计入总负债',
    if (account.isInvestment) '现金成本口径',
  ];
  return parts.join(' · ');
}

String _dateText(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String _dateTimeText(DateTime? date) {
  if (date == null) return '未知时间';
  final hour = date.hour.toString().padLeft(2, '0');
  final minute = date.minute.toString().padLeft(2, '0');
  return '${_dateText(date)} $hour:$minute';
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return LedgerGlassCard(
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.error_outline, color: colors.onErrorContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: colors.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
