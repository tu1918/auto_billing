import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../adapters/planning_entry_plan_adapter.dart';
import '../adapters/party_schedule_plan_adapter.dart';
import '../adapters/plan_lifecycle_adapter.dart';
import '../adapters/recurring_event_plan_adapter.dart';
import '../../domain/rules/report.dart';
import '../../application/usecases/advances.dart';
import '../../application/usecases/delete_txn.dart';
import '../../application/usecases/edit_txn.dart';
import '../../application/usecases/parties.dart';
import '../../application/usecases/planning.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_recurrence.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';
import '../advance_labels.dart';
import '../widgets/add_open_item_dialog.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_empty_state.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/advance_budget_picker.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/ledger_form_dialog.dart';
import '../theme/page_themes.dart';
import '../widgets/party_schedule_dialog.dart';
import '../widgets/recurring_params_dialog.dart';
import '../widgets/recoverable_estimate_dialog.dart';
import '../widgets/settle_open_item_dialog.dart';
import '../widgets/txn_day_section.dart';
import '../widgets/txn_detail_sheet.dart';
import '../widgets/txn_write_off.dart';
import '../widgets/txn_edit_sheets.dart';
import '../widgets/txn_month_section.dart';
import '../widgets/transfer_mark_dialog.dart';
import 'plan_node_detail_page.dart';
import 'recurring_event_editor_page.dart';

/// 往来对象：像账户一样有自己的净头寸、记录与流水。
/// 对象不分待收 / 待还，方向由名下欠条的净金额正负决定；
/// 流水由对象名下的欠条（垫付、借出、借入）及其收付记录派生。
final class PartyDetailPage extends StatefulWidget {
  const PartyDetailPage({
    super.key,
    required this.session,
    required this.partyName,
    this.onChanged,
  });

  final LedgerSession session;
  final String partyName;
  final VoidCallback? onChanged;

  @override
  State<PartyDetailPage> createState() => _PartyDetailPageState();
}

class _PartyDetailPageState extends State<PartyDetailPage> {
  bool _busy = false;
  final Set<DateTime> _collapsedMonths = {};

  AdvanceUseCase get _advances => AdvanceUseCase(session: widget.session);

  void _toggleMonth(DateTime month) {
    setState(() {
      if (!_collapsedMonths.remove(month)) _collapsedMonths.add(month);
    });
  }

  void _refresh() {
    if (mounted) setState(() {});
    widget.onChanged?.call();
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// 这个对象名下的全部欠条（含已结清，流水要保留历史）；
  /// 待收与待还都在同一条对象下。
  List<Borrow> _partyBorrows(LedgerView view) {
    final name = widget.partyName.trim();
    return [
      for (final borrow in view.borrows)
        if ((borrow.isPayable || borrow.isExternalReceivable) &&
            (borrow.externalParty?.trim() ?? '') == name)
          borrow,
    ];
  }

  List<Txn> _partyTxns(LedgerView view, List<Borrow> borrows) {
    final ids = {for (final borrow in borrows) borrow.id};
    return [
      for (final txn in view.txnsOf())
        if (txn.advanceId != null && ids.contains(txn.advanceId)) txn,
    ];
  }

  Future<void> _addOpenItem() async {
    // 默认方向跟着当前净头寸走，对话框里可以再切。
    final defaultPayable = _netCentsOf(widget.session.view) < 0;
    final input = await showAddOpenItemDialog(
      context,
      kind: defaultPayable ? OpenItemKind.payable : OpenItemKind.receivable,
      view: widget.session.view,
      now: widget.session.now,
      initialParty: widget.partyName,
      allowKindSwitch: true,
      budgetOptions: advanceBudgetOptions(widget.session),
    );
    if (input == null || !mounted) return;
    final payable = input.kind == OpenItemKind.payable;

    setState(() => _busy = true);
    try {
      if (input.partyIsNew) {
        try {
          await PartyUseCase(session: widget.session).add(input.party);
        } catch (_) {
          // 同名对象已经存在时不用再写一次。
        }
      }
      if (payable) {
        await _advances.createPayable(
          externalParty: input.party,
          amountCents: input.amountCents,
          borrowedAt: input.borrowedAt,
          dueAt: input.dueAt,
          reason: input.reason,
          accountId: input.accountId,
          settleToOrigin: input.settleToOrigin,
        );
      } else {
        await _advances.createReceivable(
          externalParty: input.party,
          amountCents: input.amountCents,
          borrowedAt: input.borrowedAt,
          dueAt: input.dueAt,
          reason: input.reason,
          accountId: input.accountId,
          settleToOrigin: input.settleToOrigin,
          budgetId: input.budgetId,
        );
      }
      if (!mounted) return;
      _refresh();
      _showMessage(payable ? '已添加待还' : '已添加待收');
    } catch (error) {
      if (mounted) _showMessage('添加失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _settleBorrow(Borrow borrow) async {
    if (_busy) return;
    final input = await showSettleOpenItemDialog(
      context,
      borrow: borrow,
      view: widget.session.view,
    );
    if (input == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _advances.settle(
        borrowId: borrow.id,
        amountCents: input.amountCents,
        txnId: input.txnId,
      );
      if (!mounted) return;
      _refresh();
      _showMessage(borrow.isPayable ? '已记还款' : '已记收回');
    } catch (error) {
      if (mounted) _showMessage('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _estimateRecoverable(Borrow borrow) async {
    if (_busy) return;
    final recoverable = await showRecoverableEstimateDialog(
      context,
      borrow: borrow,
    );
    if (recoverable == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await _advances.estimateLoss(
        borrowId: borrow.id,
        estimatedLossCents: borrow.outstandingCents - recoverable,
      );
      if (!mounted) return;
      _refresh();
      _showMessage('已更新预计可收回金额');
    } catch (error) {
      if (mounted) _showMessage('更新失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 这条流水已经挂的周期规则；徽标与「修改周期」用。
  RecurringRule? _recurringRuleOf(Txn txn) => widget.session.planning.rules
      .where(
        (rule) =>
            rule.stoppedFrom == null &&
            rule.versions.any((version) => version.sourceTxnId == txn.id),
      )
      .firstOrNull;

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
      ruleOf: _recurringRuleOf,
    );
  }

  AdvanceActions get _advanceActions {
    return AdvanceActions(
      markReimbursable:
          ({
            required txnId,
            required externalParty,
            dueAt,
            reason,
            settleToOrigin = true,
            budgetId,
          }) => _advances.markReimbursable(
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
          }) => _advances.markPayable(
            txnId: txnId,
            externalParty: externalParty,
            dueAt: dueAt,
            reason: reason,
            settleToOrigin: settleToOrigin,
          ),
      settle: ({required borrowId, required amountCents, txnId}) => _advances
          .settle(borrowId: borrowId, amountCents: amountCents, txnId: txnId),
      close: (borrowId) => _advances.close(borrowId),
      cancel: (borrowId) => _advances.cancel(borrowId),
      createParty: (name) => PartyUseCase(session: widget.session).add(name),
      repaymentPlans: widget.session.smartRepaymentPlans.profiles,
      budgetOptions: advanceBudgetOptions(widget.session),
    );
  }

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
          // 资金转移同样可以从这里标记；组不存在时先在候选里选两端。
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
          // 对象的流水都挂在欠条上，分期与周期都可以记。
          allowInstallment: true,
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

  Future<void> _openTxnDetail(Txn txn) async {
    final edit = EditTxnUseCase(session: widget.session);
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
        onChanged: _refresh,
      ),
      advanceActions: _advanceActions,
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

  /// 对象名下这个方向的排期：一次性 / 周期规则、以及没有挂规则的一次性期次。
  ({
    List<PlanBudgetNode> nodes,
    List<PlanRecurrenceRule> rules,
    Set<String> ruleNodeIds,
  })
  _partySchedules(String? partyId) {
    if (partyId == null) {
      return (
        nodes: const <PlanBudgetNode>[],
        rules: const <PlanRecurrenceRule>[],
        ruleNodeIds: const <String>{},
      );
    }
    final view = widget.session.planBudgetView;
    final lifecycle = widget.session.planBudgetLifecycleOn(widget.session.now);
    final nodes = <PlanBudgetNode>[];
    for (final node in view.nodes) {
      final policy = widget.session.planSemantics.of(node.id);
      if (policy?.usage != PlanUsage.due) continue;
      if (policy?.counterpartyId != partyId) continue;
      if (!lifecycle.isActive(view, node.id)) continue;
      nodes.add(node);
    }
    nodes.sort((a, b) {
      final byStart = a.period.start.compareTo(b.period.start);
      return byStart != 0 ? byStart : a.id.compareTo(b.id);
    });
    final recurrence = widget.session.planRecurrences;
    // 已停止的排期规则仍列出来：可以编辑重启或删除，不会变成管理不了的行。
    final rules = [
      for (final rule in recurrence.visibleRules)
        if (rule.defaults.usage == PlanUsage.due &&
            rule.defaults.counterpartyId == partyId)
          rule,
    ];
    final ruleNodeIds = <String>{
      for (final rule in rules)
        for (final occurrence in recurrence.occurrencesOf(rule.id))
          occurrence.nodeId,
    };
    return (nodes: nodes, rules: rules, ruleNodeIds: ruleNodeIds);
  }

  Future<void> _addSchedule({required bool receivable}) async {
    final party = widget.session.view.parties.byName(widget.partyName);
    if (party == null) {
      _showMessage('往来对象不存在，先记一笔往来再设排期');
      return;
    }
    final draft = await showPartyScheduleDialog(
      context,
      receivable: receivable,
      today: widget.session.now,
    );
    if (draft == null || !mounted) return;
    if (draft.start == null) {
      _showMessage('未排期：没有日期，只记在对象名下，不生成计划');
      return;
    }
    setState(() => _busy = true);
    try {
      await createPartySchedule(
        session: widget.session,
        partyId: party.id,
        receivable: receivable,
        draft: draft,
      );
      _refresh();
      _showMessage(receivable ? '已添加收款排期' : '已添加还款排期');
    } catch (error) {
      if (mounted) _showMessage('添加排期失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPlanNode(String nodeId) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PlanNodeDetailPage(
          session: widget.session,
          nodeId: nodeId,
          onChanged: _refresh,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _editScheduleRule(PlanRecurrenceRule rule) async {
    final period = ReportPeriod.covering(
      widget.session.now,
      ReportPeriodUnit.month,
    );
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => RecurringEventEditorPage(
          session: widget.session,
          initialPeriod: period,
          ruleId: rule.id,
          onChanged: _refresh,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _stopScheduleRule(PlanRecurrenceRule rule) async {
    await _runSchedule(
      () => stopRecurringActivity(session: widget.session, ruleId: rule.id),
    );
  }

  Future<void> _deleteScheduleRule(PlanRecurrenceRule rule) async {
    if (!await _confirmScheduleDelete('删除这条排期规则？')) return;
    await _runSchedule(
      () => deleteRecurringActivity(session: widget.session, ruleId: rule.id),
    );
  }

  Future<void> _deleteScheduleNode(PlanBudgetNode node) async {
    if (!await _confirmScheduleDelete('删除这条排期？')) return;
    await _runSchedule(
      () => deletePlanNode(session: widget.session, nodeId: node.id),
    );
  }

  Future<void> _runSchedule(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      _refresh();
    } catch (error) {
      if (mounted) _showMessage('操作失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmScheduleDelete(String title) async {
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: Text(title),
        confirmLabel: '删除',
        destructive: true,
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: const Text('之后不再生成新期次；已经发生的流水不受影响。'),
      ),
    );
    return confirmed == true;
  }

  /// 当前净头寸：正数对方欠我（待收），负数我欠对方（待还）。
  int _netCentsOf(LedgerView view) {
    var net = 0;
    for (final borrow in _partyBorrows(view)) {
      if (borrow.isSettled || borrow.cancelled) continue;
      final amount = borrow.outstandingCents;
      if (amount <= 0) continue;
      net += borrow.isPayable ? -amount : amount;
    }
    return net;
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.session.view;
    final party = view.parties.byName(widget.partyName);
    final borrows = _partyBorrows(view);
    final outstanding = [
      for (final borrow in borrows)
        if (!borrow.isSettled &&
            !borrow.cancelled &&
            borrow.outstandingCents > 0)
          borrow,
    ];
    final receivableTotal = outstanding
        .where((borrow) => !borrow.isPayable)
        .fold(0, (sum, borrow) => sum + borrow.outstandingCents);
    final payableTotal = outstanding
        .where((borrow) => borrow.isPayable)
        .fold(0, (sum, borrow) => sum + borrow.outstandingCents);
    final recoverableTotal = outstanding
        .where((borrow) => !borrow.isPayable)
        .fold(0, (sum, borrow) => sum + borrow.recoverableCents);
    final net = receivableTotal - payableTotal;
    // 排期方向跟着净头寸走：对方欠我 → 收款排期；我欠对方 → 还款排期。
    final scheduleReceivable = net >= 0;
    final schedules = _partySchedules(party?.id);
    final scheduleDirection = scheduleReceivable
        ? PlanBudgetDirection.inflow
        : PlanBudgetDirection.outflow;
    var scheduledOpen = 0;
    for (final node in schedules.nodes) {
      if (node.direction != scheduleDirection) continue;
      final settled = scheduleDirection == PlanBudgetDirection.outflow
          ? widget.session.planFunding.actualPaidByNode(node.id)
          : widget.session.planFunding.actualReceivedByNode(node.id);
      final open = node.amountCents - settled;
      if (open > 0) scheduledOpen += open;
    }
    // 规则还没物化的后续期次同样算已排期。
    for (final rule in schedules.rules) {
      if (rule.direction != scheduleDirection) continue;
      final cap = rule.maxOccurrences;
      if (cap == null) continue;
      final made = widget.session.planRecurrences.occurrencesOf(rule.id).length;
      final remaining = cap - made;
      if (remaining > 0) scheduledOpen += rule.amountCents * remaining;
    }
    final netMagnitude = net.abs();
    final unscheduled = netMagnitude - scheduledOpen < 0
        ? 0
        : netMagnitude - scheduledOpen;
    // 周期规则的期次归在规则行下面，不再单独占一条。
    final displayNodes = [
      for (final node in schedules.nodes)
        if (!schedules.ruleNodeIds.contains(node.id)) node,
    ];
    final settledNodeIds = <String>{
      for (final node in schedules.nodes)
        if ((scheduleDirection == PlanBudgetDirection.outflow
                ? widget.session.planFunding.actualPaidByNode(node.id)
                : widget.session.planFunding.actualReceivedByNode(node.id)) >=
            node.amountCents)
          node.id,
    };
    final txns = _partyTxns(view, borrows);
    final months = groupTxnsByMonth(txns);
    final accountNames = {
      for (final account in view.accounts) account.id: account.displayName,
    };

    return Scaffold(
      appBar: LedgerAppBar(title: Text(widget.partyName)),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('party-add'),
        onPressed: _busy ? null : _addOpenItem,
        icon: const Icon(Icons.add),
        label: const Text('记一笔往来'),
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_busy) const LinearProgressIndicator(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: _SummaryCard(
                    netCents: net,
                    receivableCents: receivableTotal,
                    payableCents: payableTotal,
                    recoverableCents: recoverableTotal,
                    note: party?.note ?? '',
                    openCount: outstanding.length,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: _PartySchedules(
                    receivable: scheduleReceivable,
                    nodes: displayNodes,
                    settledNodeIds: settledNodeIds,
                    rules: schedules.rules,
                    stoppedRuleIds: widget
                        .session
                        .planRecurrences
                        .stoppedOn
                        .keys
                        .toSet(),
                    unscheduledCents: unscheduled,
                    onAdd: _busy
                        ? null
                        : () => _addSchedule(receivable: scheduleReceivable),
                    onOpenNode: _openPlanNode,
                    onEditRule: _editScheduleRule,
                    onStopRule: _stopScheduleRule,
                    onDeleteRule: _deleteScheduleRule,
                    onDeleteNode: _deleteScheduleNode,
                  ),
                ),
                if (outstanding.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: _AdvanceRecords(
                      borrows: outstanding,
                      accountNames: accountNames,
                      busy: _busy,
                      onSettle: _settleBorrow,
                      onEstimate: _estimateRecoverable,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
                  child: Row(
                    children: [
                      Text(
                        '这个对象的流水',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const Spacer(),
                      Text(
                        '${txns.length} 笔',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (txns.isEmpty)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: LedgerGlassCard(
                      child: LedgerEmptyState(
                        compact: true,
                        icon: Icons.receipt_long_outlined,
                        title: '这个对象还没有流水。',
                        message: '记一笔待收或待还后会出现在这里。',
                        padding: EdgeInsets.all(20),
                      ),
                    ),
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
                    'party-txn-month-${month.month.year}-${month.month.month}',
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
                    key: ValueKey('party-day-${entry.day}'),
                    day: entry.day,
                    txns: entry.txns,
                    accountNames: accountNames,
                    categories: widget.session.view.categories,
                    showAccountName: true,
                    includeTransfersInTotals: true,
                    onTxnTap: _openTxnDetail,
                    rowActions: _rowActions,
                  );
                },
              ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.netCents,
    required this.receivableCents,
    required this.payableCents,
    required this.recoverableCents,
    required this.note,
    required this.openCount,
  });

  /// 净头寸：正数待收，负数待还，0 无债。
  final int netCents;
  final int receivableCents;
  final int payableCents;

  /// 待收侧扣除预计损失后的可收回金额。
  final int recoverableCents;
  final String note;
  final int openCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final direction = netCents > 0
        ? '净待收'
        : netCents < 0
        ? '净待还'
        : '无债';
    return LedgerGlassCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(direction, style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            Text(
              '¥ ${Money(netCents.abs())}',
              key: const ValueKey('party-net-total'),
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 4),
            if (receivableCents > 0) ...[
              Row(
                children: [
                  Text('名义金额', style: theme.textTheme.bodySmall),
                  const Spacer(),
                  Text(
                    '¥ ${Money(receivableCents)}',
                    key: const ValueKey('party-nominal-total'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text('预计可收回', style: theme.textTheme.bodySmall),
                  const Spacer(),
                  Text(
                    '¥ ${Money(recoverableCents)}',
                    key: const ValueKey('party-receivable-total'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
            if (payableCents > 0) ...[
              Row(
                children: [
                  Text('待还', style: theme.textTheme.bodySmall),
                  const Spacer(),
                  Text(
                    '¥ ${Money(payableCents)}',
                    key: const ValueKey('party-payable-total'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
            Text(
              netCents == 0
                  ? '这个对象当前没有未结往来'
                  : [
                      openCount > 0 ? '$openCount 笔未结' : null,
                      netCents > 0 ? '对方欠我，按净待收计入总资产' : '我欠对方，计入总负债',
                    ].whereType<String>().join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            if (note.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                note.trim(),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AdvanceRecords extends StatelessWidget {
  const _AdvanceRecords({
    required this.borrows,
    required this.accountNames,
    required this.busy,
    required this.onSettle,
    required this.onEstimate,
  });

  final List<Borrow> borrows;
  final Map<String, String> accountNames;
  final bool busy;
  final void Function(Borrow borrow) onSettle;
  final void Function(Borrow borrow) onEstimate;

  String _dateText(DateTime at) => '${at.month}月${at.day}日';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
          child: Text('未结往来记录', style: theme.textTheme.titleSmall),
        ),
        for (final borrow in borrows)
          Card(
            key: ValueKey('party-advance-${borrow.id}'),
            margin: const EdgeInsets.only(bottom: 8),
            child: LedgerListTile(
              leading: Icon(
                borrow.isPayable
                    ? Icons.call_received
                    : Icons.request_quote_outlined,
              ),
              title: Text(
                borrow.reason.trim().isEmpty
                    ? (borrow.isPayable ? '借入' : '借出')
                    : borrow.reason,
              ),
              subtitle: Text(
                [
                  borrow.isPayable ? '待还' : '待收',
                  advanceStateLabel(borrow.advanceKind, borrow.state),
                  if (borrow.dueAt != null) '约定 ${_dateText(borrow.dueAt!)}',
                  if (borrow.fromAccountId != null)
                    '出账 ${accountNames[borrow.fromAccountId] ?? borrow.fromAccountId}',
                  if (borrow.toAccountId != null)
                    '到账 ${accountNames[borrow.toAccountId] ?? borrow.toAccountId}',
                  if (!borrow.isPayable && borrow.appliedEstimatedLossCents > 0)
                    '名义 ¥ ${Money(borrow.outstandingCents)} · '
                        '预计损失 ¥ ${Money(borrow.appliedEstimatedLossCents)}',
                ].join(' · '),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '¥ ${Money(borrow.isPayable ? borrow.outstandingCents : borrow.recoverableCents)}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (!borrow.isPayable)
                    IconButton(
                      key: ValueKey('party-estimate-recoverable-${borrow.id}'),
                      tooltip: '设置预计可收回',
                      onPressed: busy ? null : () => onEstimate(borrow),
                      icon: const Icon(Icons.fact_check_outlined, size: 20),
                    ),
                  IconButton(
                    key: ValueKey('party-settle-${borrow.id}'),
                    tooltip: borrow.isPayable ? '记还款' : '记收回',
                    onPressed: busy ? null : () => onSettle(borrow),
                    icon: const Icon(Icons.payments_outlined, size: 20),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// 对象名下的收款 / 还款排期：由对象规则生成计划期次，没日期的部分算未排期。
class _PartySchedules extends StatelessWidget {
  const _PartySchedules({
    required this.receivable,
    required this.nodes,
    required this.rules,
    required this.stoppedRuleIds,
    required this.unscheduledCents,
    required this.settledNodeIds,
    required this.onAdd,
    required this.onOpenNode,
    required this.onEditRule,
    required this.onStopRule,
    required this.onDeleteRule,
    required this.onDeleteNode,
  });

  final bool receivable;
  final List<PlanBudgetNode> nodes;
  final Set<String> settledNodeIds;
  final List<PlanRecurrenceRule> rules;
  final Set<String> stoppedRuleIds;
  final int unscheduledCents;
  final VoidCallback? onAdd;
  final ValueChanged<String> onOpenNode;
  final ValueChanged<PlanRecurrenceRule> onEditRule;
  final ValueChanged<PlanRecurrenceRule> onStopRule;
  final ValueChanged<PlanRecurrenceRule> onDeleteRule;
  final ValueChanged<PlanBudgetNode> onDeleteNode;

  String _day(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  String _periodText(PlanBudgetNode node) {
    final start = _day(node.period.start);
    final end = node.period.end;
    if (end == null) return '$start 起';
    return start == _day(end) ? start : '$start ~ ${_day(end)}';
  }

  String _ruleText(PlanRecurrenceRule rule) {
    final every = rule.interval < 1 ? 1 : rule.interval;
    final unit = switch (rule.unit) {
      PlanRecurrenceUnit.day => every == 1 ? '每天' : '每 $every 天',
      PlanRecurrenceUnit.week => every == 1 ? '每周' : '每 $every 周',
      PlanRecurrenceUnit.month => every == 1 ? '每月' : '每 $every 个月',
      PlanRecurrenceUnit.quarter => every == 1 ? '每季度' : '每 $every 季度',
      PlanRecurrenceUnit.year => every == 1 ? '每年' : '每 $every 年',
    };
    final first = '${_day(rule.anchorDate)} 起';
    final cap = rule.maxOccurrences == null
        ? ''
        : ' · ${rule.maxOccurrences} 期';
    return '$unit · $first$cap';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = receivable ? '收款排期' : '还款排期';
    final empty = nodes.isEmpty && rules.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const Spacer(),
            TextButton.icon(
              key: const ValueKey('party-schedule-add'),
              onPressed: onAdd,
              icon: const Icon(Icons.event_repeat, size: 18),
              label: Text(receivable ? '添加收款排期' : '添加还款排期'),
            ),
          ],
        ),
        if (unscheduledCents > 0)
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 4),
            child: Text(
              '未排期 ¥ ${Money(unscheduledCents)}',
              key: const ValueKey('party-schedule-unscheduled'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          const SizedBox(height: 4),
        LedgerGlassCard(
          child: empty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    '还没有排期：记在对象名下的往来不自动生成计划，'
                    '要排期就给它加一条规则，没日期就是未排期。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (final (index, node) in nodes.indexed) ...[
                      if (index > 0)
                        Divider(
                          height: 1,
                          indent: 18,
                          endIndent: 14,
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      LedgerListTile(
                        key: ValueKey('party-schedule-node-${node.id}'),
                        contentPadding: const EdgeInsets.only(
                          left: 16,
                          right: 4,
                        ),
                        title: Text(node.title),
                        subtitle: Text(
                          settledNodeIds.contains(node.id)
                              ? '${_periodText(node)} · 已结清'
                              : _periodText(node),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '¥ ${Money(node.amountCents)}',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            LedgerPopupMenu<String>(
                              key: ValueKey(
                                'party-schedule-node-menu-${node.id}',
                              ),
                              tooltip: '排期操作',
                              icon: const Icon(Icons.more_vert_rounded),
                              iconSize: 18,
                              padding: EdgeInsets.zero,
                              onSelected: (action) => action == 'edit'
                                  ? onOpenNode(node.id)
                                  : onDeleteNode(node),
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: 'edit', child: Text('编辑')),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Text('删除'),
                                ),
                              ],
                            ),
                          ],
                        ),
                        onTap: () => onOpenNode(node.id),
                      ),
                    ],
                    for (final rule in rules) ...[
                      if (nodes.isNotEmpty)
                        Divider(
                          height: 1,
                          indent: 18,
                          endIndent: 14,
                          color: theme.colorScheme.outlineVariant.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      LedgerListTile(
                        key: ValueKey('party-schedule-rule-${rule.id}'),
                        contentPadding: const EdgeInsets.only(
                          left: 16,
                          right: 4,
                        ),
                        title: Text(rule.title),
                        subtitle: Text(
                          stoppedRuleIds.contains(rule.id)
                              ? '${_ruleText(rule)} · 已停止'
                              : _ruleText(rule),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '¥ ${Money(rule.amountCents)}',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            LedgerPopupMenu<String>(
                              key: ValueKey(
                                'party-schedule-rule-menu-${rule.id}',
                              ),
                              tooltip: '排期规则操作',
                              icon: const Icon(Icons.more_vert_rounded),
                              iconSize: 18,
                              padding: EdgeInsets.zero,
                              onSelected: (action) => switch (action) {
                                'edit' => onEditRule(rule),
                                'stop' => onStopRule(rule),
                                _ => onDeleteRule(rule),
                              },
                              itemBuilder: (_) => [
                                const PopupMenuItem(
                                  value: 'edit',
                                  child: Text('编辑'),
                                ),
                                if (!stoppedRuleIds.contains(rule.id))
                                  const PopupMenuItem(
                                    value: 'stop',
                                    child: Text('停止'),
                                  ),
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: Text('删除'),
                                ),
                              ],
                            ),
                          ],
                        ),
                        onTap: () => onEditRule(rule),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}
