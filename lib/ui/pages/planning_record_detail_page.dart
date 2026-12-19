// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/planning.dart';
import '../../core/money.dart';
import '../../domain/model/planning.dart';
import '../account_tracking_scope.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/planning_entry_dialog.dart';
import '../widgets/recurring_params_dialog.dart';

/// 规划记录详情。一次性收支可以修改或删除；周期记录按期次或整条规则查看，
/// 删除只移除规划记录和后续生成，不会删除任何真实流水。
final class PlanningRecordDetailPage extends StatefulWidget {
  const PlanningRecordDetailPage({
    super.key,
    required this.session,
    required this.flowId,
    this.showRecurringRule = false,
    this.onChanged,
  });

  final LedgerSession session;
  final String flowId;
  final bool showRecurringRule;
  final VoidCallback? onChanged;

  @override
  State<PlanningRecordDetailPage> createState() =>
      _PlanningRecordDetailPageState();
}

class _PlanningRecordDetailPageState extends State<PlanningRecordDetailPage> {
  String? _ruleId;

  bool get _accountTrackingEnabled => AccountTrackingScope.enabledOf(
    context,
    fallback: widget.session.config.accountTrackingEnabled,
  );

  @override
  void initState() {
    super.initState();
    for (final flow in widget.session.planning.flows) {
      if (flow.spec.id == widget.flowId) {
        _ruleId = flow.spec.sourceRuleId;
        break;
      }
    }
  }

  PlanningUseCase get _usecase => PlanningUseCase(session: widget.session);

  FutureFlow? get _flow {
    final flows = widget.session.planning.flows;
    for (final flow in flows) {
      if (flow.spec.id == widget.flowId) return flow;
    }
    if (!widget.showRecurringRule) return null;
    for (final flow in flows) {
      if (flow.spec.sourceRuleId != null && flow.spec.sourceRuleId == _ruleId) {
        return flow;
      }
    }
    return null;
  }

  RecurringRule? get _rule {
    final ruleId = _ruleId;
    return ruleId == null ? null : widget.session.planning.ruleById(ruleId);
  }

  Future<void> _editRule(RecurringRule rule) async {
    final version = rule.versions.last;
    final input = await showPlanningEntryDialog(
      context,
      view: widget.session.view,
      now: widget.session.now,
      accountTrackingEnabled: _accountTrackingEnabled,
      initial: PlanningEntryInput(
        kind: version.kind,
        title: version.title,
        amountCents: version.amount.expectedCents,
        firstDueAt: version.effectiveFrom,
        repeat: true,
        recurrence: version.recurrence,
        endDate: version.endDate,
        windowDays: version.windowDays,
        categoryId: version.categoryId,
        accountId: version.accountId,
        fromAccountId: version.fromAccountId,
        toAccountId: version.toAccountId,
        advanceId: version.advanceId,
        principalCents: version.principalCents,
        committed: version.commitment == CommitmentKind.committed,
      ),
    );
    if (input == null) return;
    try {
      await _usecase.reviseRecurring(
        ruleId: rule.id,
        effectiveFrom: input.firstDueAt,
        kind: input.kind,
        title: input.title,
        amountCents: input.amountCents,
        recurrence: input.recurrence,
        endDate: input.endDate,
        windowDays: input.windowDays,
        categoryId: input.categoryId,
        accountId: input.accountId,
        fromAccountId: input.fromAccountId,
        toAccountId: input.toAccountId,
        advanceId: input.advanceId,
        principalCents: input.principalCents,
        counterparty: version.counterparty,
        autoDebit: version.autoDebit,
        timingCertainty: version.timingCertainty,
        commitment: version.commitment,
        sourceTxnId: version.sourceTxnId,
      );
      if (!mounted) return;
      setState(() {});
      widget.onChanged?.call();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存失败：$error')));
      }
    }
  }

  Future<void> _editOccurrence(FutureFlow flow) async {
    final spec = flow.spec;
    final input = await showPlanningEntryDialog(
      context,
      view: widget.session.view,
      now: widget.session.now,
      accountTrackingEnabled: _accountTrackingEnabled,
      initial: PlanningEntryInput(
        kind: spec.kind,
        title: spec.title,
        amountCents: spec.amount.expectedCents,
        firstDueAt: spec.expectedAt ?? spec.expectedWindow!.from,
        repeat: false,
        recurrence: const RecurrenceSpec(
          interval: 1,
          unit: RecurrenceUnit.month,
        ),
        windowDays: _windowDays(spec),
        categoryId: spec.categoryId,
        accountId: spec.accountId,
        fromAccountId: spec.fromAccountId,
        toAccountId: spec.toAccountId,
        advanceId: spec.advanceId,
        principalCents: spec.principalCents,
        committed: spec.commitment == CommitmentKind.committed,
      ),
    );
    if (input == null) return;
    try {
      await _usecase.reviseFutureFlow(
        futureFlowId: flow.spec.id,
        kind: input.kind,
        title: input.title,
        amountCents: input.amountCents,
        expectedAt: input.firstDueAt,
        windowDays: input.windowDays,
        categoryId: input.categoryId,
        accountId: input.accountId,
        fromAccountId: input.fromAccountId,
        toAccountId: input.toAccountId,
        advanceId: input.advanceId,
        principalCents: input.principalCents,
        commitment: input.committed
            ? CommitmentKind.committed
            : CommitmentKind.discretionary,
      );
      if (!mounted) return;
      widget.onChanged?.call();
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存失败：$error')));
      }
    }
  }

  Future<void> _deleteRule(RecurringRule rule) async {
    final confirmed = await _confirmDelete(
      title: '删除整条周期计划？',
      message: '未发生结算的期次记录会从规划中删除，之后也不再生成新期次。已经结算的记录和真实流水会保留。',
      confirmKey: const ValueKey('planning-rule-delete-confirm'),
    );
    if (!confirmed) return;
    await _delete(
      () => _usecase.deleteRecurringRule(rule.id),
      success: '已删除周期计划',
    );
  }

  Future<void> _deleteOccurrence(FutureFlow flow) async {
    final confirmed = await _confirmDelete(
      title: '删除这条规划记录？',
      message: _accountTrackingEnabled
          ? '删除后，这条计划收支不会补回，也不会影响真实流水和账户余额。是否确认删除？'
          : '删除后，这条计划收支不会补回，也不会影响真实流水。是否确认删除？',
      confirmKey: const ValueKey('planning-flow-delete-confirm'),
    );
    if (!confirmed) return;
    await _delete(
      () => _usecase.deleteFutureFlow(flow.spec.id),
      success: '已删除规划记录',
    );
  }

  Future<void> _undoSkip(FutureFlow flow) async {
    try {
      await _usecase.undoSkipFutureFlow(flow.spec.id);
      if (!mounted) return;
      widget.onChanged?.call();
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('撤销失败：$error')));
      }
    }
  }

  Future<bool> _confirmDelete({
    required String title,
    required String message,
    required Key confirmKey,
  }) async {
    final result = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: Text(title),
        confirmLabel: '删除',
        confirmKey: confirmKey,
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: Text(message),
      ),
    );
    return result == true;
  }

  Future<void> _delete(
    Future<void> Function() action, {
    required String success,
  }) async {
    try {
      await action();
      if (!mounted) return;
      widget.onChanged?.call();
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('删除失败：$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final flow = _flow;
    final rule = _rule;
    final version = rule?.versions.last;
    final spec = flow?.spec;
    final title = version?.title ?? spec?.title ?? '规划记录';
    final amount =
        version?.amount.expectedCents ?? spec?.amount.expectedCents ?? 0;
    final kind = version?.kind ?? spec?.kind;
    final date = spec == null
        ? null
        : spec.expectedAt ?? spec.expectedWindow?.from;
    final accountNames = {
      for (final account in widget.session.view.accounts)
        account.id: account.displayName,
    };
    final category = spec?.categoryId == null
        ? null
        : widget.session.view.categories.pathOf(spec!.categoryId);
    final canDeleteOccurrence =
        flow != null &&
        flow.settledCents == 0 &&
        flow.state != FutureFlowState.settled &&
        flow.state != FutureFlowState.partiallySettled;
    final isRecurringDetail =
        widget.showRecurringRule && rule != null && version != null;
    final isRecurringOccurrence =
        rule != null && flow?.spec.sourceRuleId != null;

    return Scaffold(
      key: const ValueKey('planning-record-detail'),
      appBar: LedgerAppBar(
        title: Text(isRecurringDetail ? '周期计划详情' : '规划记录详情'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(title, style: theme.textTheme.titleLarge),
                      ),
                      Text(
                        '¥ ${Money(amount)}',
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: kind == PlanKind.income
                              ? theme.colorScheme.primary
                              : theme.colorScheme.error,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (kind != null)
                    _DetailLine(label: '类型', value: _kindLabel(kind)),
                  if (isRecurringDetail)
                    _DetailLine(
                      label: '重复',
                      value: recurringRuleLabel(version),
                    ),
                  if (date != null)
                    _DetailLine(label: '日期', value: _dateText(date)),
                  if (flow != null)
                    _DetailLine(label: '状态', value: _stateLabel(flow)),
                  if (_accountTrackingEnabled)
                    if (spec?.accountId case final accountId?)
                      _DetailLine(
                        label: '账户',
                        value:
                            accountNames[accountId] ??
                            accountId.replaceFirst('acct:', ''),
                      ),
                  if (category != null)
                    _DetailLine(label: '分类', value: category),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          if (!isRecurringDetail && flow?.state == FutureFlowState.skipped) ...[
            FilledButton.icon(
              key: const ValueKey('planning-detail-undo-skip'),
              onPressed: () => _undoSkip(flow!),
              icon: const Icon(Icons.undo),
              label: const Text('撤销跳过'),
            ),
            const SizedBox(height: 10),
          ],
          if (isRecurringDetail) ...[
            FilledButton.icon(
              key: const ValueKey('planning-detail-edit'),
              onPressed: () => _editRule(rule),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('编辑周期计划'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('planning-detail-delete'),
              onPressed: () => _deleteRule(rule),
              icon: const Icon(Icons.delete_outline),
              label: const Text('删除周期计划'),
              style: OutlinedButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
              ),
            ),
          ] else if (isRecurringOccurrence) ...[
            FilledButton.icon(
              key: const ValueKey('planning-detail-edit'),
              onPressed: () => _editRule(rule),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('编辑整条周期'),
            ),
            if (canDeleteOccurrence) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: const ValueKey('planning-detail-delete'),
                onPressed: () => _deleteOccurrence(flow),
                icon: const Icon(Icons.delete_outline),
                label: const Text('删除这条记录'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: theme.colorScheme.error,
                ),
              ),
            ],
          ] else if (flow != null) ...[
            FilledButton.icon(
              key: const ValueKey('planning-detail-edit'),
              onPressed: canDeleteOccurrence
                  ? () => _editOccurrence(flow)
                  : null,
              icon: const Icon(Icons.edit_outlined),
              label: const Text('编辑计划'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('planning-detail-delete'),
              onPressed: canDeleteOccurrence
                  ? () => _deleteOccurrence(flow)
                  : null,
              icon: const Icon(Icons.delete_outline),
              label: const Text('删除计划'),
              style: OutlinedButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 18),
          Text(
            _accountTrackingEnabled
                ? '删除只影响规划记录，不会修改真实流水或账户余额。'
                : '删除只影响规划记录，不会修改真实流水。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 52,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

String _kindLabel(PlanKind kind) => switch (kind) {
  PlanKind.income => '收入',
  PlanKind.expense => '支出',
  PlanKind.transfer => '资金转移',
  PlanKind.receivable => '应收归还',
  PlanKind.payable => '应付归还',
};

String _stateLabel(FutureFlow flow) => switch (flow.state) {
  FutureFlowState.planned => '即将发生',
  FutureFlowState.due => '到期',
  FutureFlowState.overdue => '待确认',
  FutureFlowState.partiallySettled => '部分结算',
  FutureFlowState.settled => '已结算',
  FutureFlowState.skipped => '已跳过',
  FutureFlowState.cancelled => '已取消',
  FutureFlowState.superseded => '已替换',
};

String _dateText(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

int _windowDays(PlannedFlowSpec spec) {
  final window = spec.expectedWindow;
  if (window == null) return 0;
  final first = spec.expectedAt ?? window.from;
  final firstDay = DateTime(first.year, first.month, first.day);
  final days = window.to.difference(firstDay).inDays - 1;
  return days < 0 ? 0 : days;
}
