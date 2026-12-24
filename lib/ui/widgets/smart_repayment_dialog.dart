import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/smart_repayment_plans.dart';
import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/model/smart_repayment_plan.dart';
import '../account_tracking_scope.dart';
import '../theme/page_themes.dart';
import 'ledger_form_dialog.dart';
import 'ledger_list_tile.dart';

/// 还款超过剩余应还时的处理方式。
enum RepaymentOverflowMode {
  /// 超出部分记入信用账户，形成溢缴款。
  credit,

  /// 超出部分归零，不记入任何地方。
  zero,
}

/// 智能还款记还款弹窗的结果。
final class SmartRepaymentInput {
  const SmartRepaymentInput({
    required this.appliedCents,
    this.boundTxnId,
    this.fundingAccountId,
    this.overpayCents = 0,
  });

  /// 记入计划、冲减期次剩余的金额。
  final int appliedCents;

  /// 绑定的实际还款流水；为空表示直接填金额。
  final String? boundTxnId;

  /// 未绑定流水时，从哪个资金账户还。
  final String? fundingAccountId;

  /// 未绑定流水、选择记溢缴时，额外转进信用账户的金额。
  final int overpayCents;
}

/// 记一笔智能还款。默认优先绑定实际还款流水；未绑定直接填金额允许，
/// 但在返回前会二次确认。金额超过剩余应还时，由用户选择记溢缴或归零。
Future<SmartRepaymentInput?> showSmartRepaymentDialog(
  BuildContext context, {
  required LedgerSession session,
  required SmartRepaymentOccurrence occurrence,
}) async {
  final result = await showLedgerDialog<SmartRepaymentInput>(
    context: context,
    builder: (_) =>
        _SmartRepaymentDialog(session: session, occurrence: occurrence),
  );
  if (result == null || !context.mounted) return null;
  if (result.boundTxnId == null) {
    final actualCents = result.appliedCents + result.overpayCents;
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: const Text('未绑定实际还款流水'),
        confirmLabel: '仍然记还款',
        confirmKey: const ValueKey('smart-repayment-unbound-confirm'),
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: Text('这笔还款没有关联实际还款流水，确认直接按 ¥ ${Money(actualCents)} 记还款？'),
      ),
    );
    if (confirmed != true) return null;
  }
  return result;
}

/// 把弹窗结果写回计划：绑定流水走已有流水还款，未绑定按金额记还款。
Future<void> applySmartRepayment({
  required LedgerSession session,
  required SmartRepaymentOccurrence occurrence,
  required SmartRepaymentInput input,
}) {
  final usecase = SmartRepaymentPlanUseCase(session: session);
  if (input.boundTxnId != null) {
    return usecase.recordLinkedTxnRepayment(
      profileId: occurrence.profileId,
      txnId: input.boundTxnId!,
      amountCents: input.appliedCents,
    );
  }
  return usecase.recordRepayment(
    occurrenceId: occurrence.id,
    amountCents: input.appliedCents,
    transferAmountCents: input.appliedCents + input.overpayCents,
    fundingAccountId: input.fundingAccountId,
  );
}

class _SmartRepaymentDialog extends StatefulWidget {
  const _SmartRepaymentDialog({
    required this.session,
    required this.occurrence,
  });

  final LedgerSession session;
  final SmartRepaymentOccurrence occurrence;

  @override
  State<_SmartRepaymentDialog> createState() => _SmartRepaymentDialogState();
}

class _SmartRepaymentDialogState extends State<_SmartRepaymentDialog> {
  late final TextEditingController _amount = TextEditingController(
    text: Money(widget.occurrence.remainingCents).toString(),
  );
  final TextEditingController _excess = TextEditingController();
  String? _fundingId;
  String? _boundTxnId;
  RepaymentOverflowMode _overflowMode = RepaymentOverflowMode.credit;
  String? _error;
  bool _syncingExcess = false;

  @override
  void initState() {
    super.initState();
    _amount.addListener(_onAmountChanged);
    _excess.addListener(_onExcessChanged);
  }

  @override
  void dispose() {
    _amount.removeListener(_onAmountChanged);
    _excess.removeListener(_onExcessChanged);
    _amount.dispose();
    _excess.dispose();
    super.dispose();
  }

  int get _remaining => widget.occurrence.remainingCents;

  int? get _enteredCents => Money.tryParse(_amount.text)?.cents;

  int get _excessMaxCents {
    final entered = _enteredCents;
    if (entered == null || entered <= _remaining) return 0;
    return entered - _remaining;
  }

  void _onAmountChanged() {
    if (!mounted || _syncingExcess) return;
    final max = _excessMaxCents;
    if (_boundTxnId == null && max > 0) {
      _syncingExcess = true;
      _excess.text = Money(max).toString();
      _syncingExcess = false;
    }
    if (max <= 0 && _excess.text.isNotEmpty) {
      _syncingExcess = true;
      _excess.clear();
      _syncingExcess = false;
    }
    setState(() => _error = null);
  }

  void _onExcessChanged() {
    if (_syncingExcess || !mounted) return;
    setState(() => _error = null);
  }

  List<Account> get _funds {
    final enabled = AccountTrackingScope.enabledOf(
      context,
      fallback: widget.session.config.accountTrackingEnabled,
    );
    if (!enabled) return const [];
    return widget.session.view.accounts
        .where(
          (account) =>
              !account.deleted &&
              account.claimed &&
              account.kind == AccountKind.funds,
        )
        .toList();
  }

  List<Txn> get _bindCandidates {
    final linked = {
      for (final decision in widget.session.evidence.decisions)
        if (decision is SmartRepaymentRecorded && decision.transferId != null)
          decision.transferId!,
    };
    return widget.session.view
        .txnsOf()
        .where(
          (txn) =>
              txn.isEffective &&
              txn.direction == Direction.outflow &&
              txn.amountCents > 0 &&
              txn.accountId != widget.occurrence.accountId &&
              txn.advanceId == null &&
              (txn.flow == FlowKind.expense || txn.flow == FlowKind.excluded) &&
              !linked.contains(txn.id),
        )
        .toList()
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  }

  Future<void> _pickTxn() async {
    final candidates = _bindCandidates;
    final picked = await showLedgerModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.55,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  '关联实际还款流水',
                  style: Theme.of(sheetContext).textTheme.titleLarge,
                ),
              ),
              Expanded(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    LedgerListTile(
                      key: const ValueKey('smart-repayment-bind-unbound'),
                      title: const Text('不绑定实际还款流水'),
                      subtitle: const Text('直接填金额，需要二次确认'),
                      onTap: () => Navigator.of(sheetContext).pop(''),
                    ),
                    for (final txn in candidates.take(50))
                      LedgerListTile(
                        key: ValueKey('smart-repayment-bind-txn-${txn.id}'),
                        title: Text(txn.displayTitle),
                        subtitle: Text(
                          '${_dateText(txn.occurredAt)} · ¥ ${Money(txn.amountCents)}'
                          '${txn.counterparty.trim().isEmpty || txn.counterparty == txn.displayTitle ? '' : ' · ${txn.counterparty.trim()}'}',
                        ),
                        onTap: () => Navigator.of(sheetContext).pop(txn.id),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _boundTxnId = picked.isEmpty ? null : picked;
      _error = null;
      _syncingExcess = true;
      if (_boundTxnId != null) {
        final txn = candidates
            .where((item) => item.id == _boundTxnId)
            .firstOrNull;
        if (txn != null) {
          _amount.text = Money(txn.amountCents).toString();
          _excess.clear();
        }
      } else {
        final entered = _enteredCents;
        if (entered != null && entered > _remaining) {
          _excess.text = Money(entered - _remaining).toString();
        } else {
          _excess.clear();
        }
      }
      _syncingExcess = false;
    });
  }

  String _dateText(DateTime at) => '${at.month}月${at.day}日';

  void _submit() {
    final boundId = _boundTxnId;
    if (boundId != null) {
      final txn = widget.session.view
          .txnsOf()
          .where((item) => item.id == boundId)
          .firstOrNull;
      if (txn == null) {
        setState(() => _error = '关联的流水已经不存在');
        return;
      }
      final applied = txn.amountCents > _remaining
          ? _remaining
          : txn.amountCents;
      Navigator.of(context)
          .pop(SmartRepaymentInput(appliedCents: applied, boundTxnId: txn.id));
      return;
    }

    final entered = _enteredCents;
    if (entered == null || entered <= 0) {
      setState(() => _error = '还款金额需要大于 0');
      return;
    }
    if (entered <= _remaining) {
      Navigator.of(context).pop(
        SmartRepaymentInput(
          appliedCents: entered,
          fundingAccountId: _fundingId,
        ),
      );
      return;
    }

    final maxExcess = entered - _remaining;
    final excessInput = Money.tryParse(_excess.text)?.cents;
    if (excessInput == null || excessInput < 0 || excessInput > maxExcess) {
      setState(() => _error = '超出欠款部分需在 0 和 ¥ ${Money(maxExcess)} 之间');
      return;
    }
    if (_overflowMode == RepaymentOverflowMode.credit && _fundingId == null) {
      setState(() => _error = '记溢缴需要选择资金账户，或改为归零');
      return;
    }
    Navigator.of(context).pop(
      SmartRepaymentInput(
        appliedCents: _remaining,
        fundingAccountId: _fundingId,
        overpayCents: _overflowMode == RepaymentOverflowMode.credit
            ? excessInput
            : 0,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final funds = _funds;
    final boundTxn = _boundTxnId == null
        ? null
        : widget.session.view
              .txnsOf()
              .where((item) => item.id == _boundTxnId)
              .firstOrNull;
    final excessMax = _excessMaxCents;
    final boundExcess = boundTxn == null
        ? 0
        : boundTxn.amountCents > _remaining
        ? boundTxn.amountCents - _remaining
        : 0;
    return LedgerFormDialog(
      title: Text('记一笔${widget.occurrence.title}还款'),
      confirmLabel: '记还款',
      onConfirm: _submit,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const ValueKey('smart-repayment-amount'),
            controller: _amount,
            readOnly: boundTxn != null,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '还款金额',
              prefixText: '¥ ',
              errorText: _error,
              helperText: '当前剩余应还 ¥ ${Money(_remaining)}',
            ),
          ),
          const SizedBox(height: 8),
          LedgerListTile(
            key: const ValueKey('smart-repayment-txn-picker'),
            contentPadding: EdgeInsets.zero,
            title: const Text('关联实际还款流水'),
            subtitle: Text(
              boundTxn == null
                  ? '未绑定，直接填金额（需二次确认）'
                  : '${boundTxn.displayTitle} · ¥ ${Money(boundTxn.amountCents)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _pickTxn,
          ),
          if (boundTxn != null && boundExcess > 0) ...[
            const SizedBox(height: 4),
            Text(
              '超出剩余应还 ¥ ${Money(boundExcess)} 会自动记为溢缴款',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (boundTxn == null && funds.isNotEmpty) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              key: const ValueKey('smart-repayment-funding'),
              initialValue: _fundingId,
              decoration: const InputDecoration(labelText: '从哪个资金账户还（可选）'),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('暂不关联资金账户'),
                ),
                for (final account in funds)
                  DropdownMenuItem<String?>(
                    value: account.id,
                    child: Text(account.displayName),
                  ),
              ],
              onChanged: (value) => setState(() => _fundingId = value),
            ),
          ],
          if (boundTxn == null && excessMax > 0) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Text('超出欠款部分'),
                const SizedBox(width: 8),
                SizedBox(
                  width: 112,
                  child: TextField(
                    key: const ValueKey('smart-repayment-excess'),
                    controller: _excess,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      isDense: true,
                      suffixText: '元',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  key: const ValueKey('smart-repayment-overflow-credit'),
                  label: const Text('记溢缴'),
                  selected: _overflowMode == RepaymentOverflowMode.credit,
                  onSelected: (_) => setState(() {
                    _overflowMode = RepaymentOverflowMode.credit;
                    _error = null;
                  }),
                ),
                ChoiceChip(
                  key: const ValueKey('smart-repayment-overflow-zero'),
                  label: const Text('归零'),
                  selected: _overflowMode == RepaymentOverflowMode.zero,
                  onSelected: (_) => setState(() {
                    _overflowMode = RepaymentOverflowMode.zero;
                    _error = null;
                  }),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              _overflowMode == RepaymentOverflowMode.credit
                  ? '超出部分记入信用账户溢缴款，需要选择资金账户'
                  : '超出部分不记入，只记剩余应还金额',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
