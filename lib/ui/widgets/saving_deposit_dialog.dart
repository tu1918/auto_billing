// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_saving.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../account_tracking_scope.dart';
import '../theme/page_themes.dart';
import 'ledger_dropdown.dart';
import 'ledger_form_dialog.dart';

/// 来源下拉里的「自由资金」；其余值都是支出计划节点 id。
const String _freeFundsSource = '__free_funds__';

/// 攒一笔：从自由资金或某个支出计划的预算里调一笔进攒钱计划。
///
/// 每次攒一笔都会写一条不计入收支、不动账户余额的调拨流水；开了账户追踪时
/// 要选这笔钱来自哪个账户。返回是否真的记了一笔。
Future<bool> showSavingDepositDialog(
  BuildContext context, {
  required LedgerSession session,
  required String goalId,
}) async {
  final input = await showLedgerDialog<_SavingDepositInput>(
    context: context,
    builder: (_) => _SavingDepositDialog(session: session, goalId: goalId),
  );
  if (input == null) return false;
  try {
    await PlanSavingUseCase(session: session).deposit(
      goalId: goalId,
      sourceNodeId: input.sourceNodeId,
      accountId: input.accountId,
      amountCents: input.amountCents,
      occurredOn: session.now,
      note: input.note,
    );
    return true;
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('攒一笔失败：$error')));
    }
    return false;
  }
}

final class _SavingDepositInput {
  const _SavingDepositInput({
    required this.sourceNodeId,
    required this.accountId,
    required this.amountCents,
    required this.note,
  });

  final String? sourceNodeId;
  final String? accountId;
  final int amountCents;
  final String? note;
}

final class _SavingSourceCandidate {
  const _SavingSourceCandidate(this.node, this.consumableCents);

  final PlanBudgetNode node;
  final int consumableCents;
}

class _SavingDepositDialog extends StatefulWidget {
  const _SavingDepositDialog({required this.session, required this.goalId});

  final LedgerSession session;
  final String goalId;

  @override
  State<_SavingDepositDialog> createState() => _SavingDepositDialogState();
}

class _SavingDepositDialogState extends State<_SavingDepositDialog> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _sourceId = _freeFundsSource;
  String? _accountId;
  String? _error;

  bool get _accountTrackingEnabled => AccountTrackingScope.enabledOf(
    context,
    fallback: widget.session.config.accountTrackingEnabled,
  );

  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final sources = _sources();
    if (sources.isEmpty) return;
    final configured = widget.session.planSemantics
        .of(widget.goalId)
        ?.savingSourceBudgets;
    for (final id in configured?.keys ?? const <String>[]) {
      if (sources.any((item) => item.node.id == id)) {
        _sourceId = id;
        break;
      }
    }
    final accounts = _accounts();
    if (accounts.isNotEmpty) {
      final preferred = widget.session.planSemantics
          .of(widget.goalId)
          ?.preferredAccountId;
      _accountId =
          preferred != null &&
              accounts.any((account) => account.id == preferred)
          ? preferred
          : accounts.first.id;
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  List<Account> _accounts() {
    if (!_accountTrackingEnabled) return const [];
    return widget.session.view.accounts
        .where((account) => !account.deleted)
        .toList();
  }

  List<_SavingSourceCandidate> _sources() {
    final view = widget.session.planBudgetView;
    final usecase = PlanSavingUseCase(session: widget.session);
    final result = <_SavingSourceCandidate>[];
    for (final node in view.nodes) {
      if (node.id == widget.goalId) continue;
      if (node.direction != PlanBudgetDirection.outflow) continue;
      if (widget.session.planSemantics.of(node.id)?.usage == PlanUsage.due) {
        continue;
      }
      final consumable = usecase.consumableBudgetCents(node.id);
      if (consumable <= 0) continue;
      result.add(_SavingSourceCandidate(node, consumable));
    }
    result.sort((a, b) => a.node.title.compareTo(b.node.title));
    return result;
  }

  void _submit(List<_SavingSourceCandidate> sources) {
    final money = Money.tryParse(_amount.text);
    if (money == null || money.cents <= 0) {
      setState(() => _error = '请填写大于 0 的金额');
      return;
    }
    String? sourceNodeId;
    if (_sourceId != _freeFundsSource) {
      final source = sources
          .where((item) => item.node.id == _sourceId)
          .firstOrNull;
      if (source == null) {
        setState(() => _error = '来源计划不存在');
        return;
      }
      if (money.cents > source.consumableCents) {
        setState(
          () => _error =
              '「${source.node.title}」还能占用的预算只有 ¥ ${Money(source.consumableCents)}',
        );
        return;
      }
      sourceNodeId = source.node.id;
    }
    final accounts = _accounts();
    if (accounts.isNotEmpty && _accountId == null) {
      setState(() => _error = '先选这笔钱来自哪个账户');
      return;
    }
    final note = _note.text.trim();
    Navigator.of(context).pop(
      _SavingDepositInput(
        sourceNodeId: sourceNodeId,
        accountId: _accountTrackingEnabled ? _accountId : null,
        amountCents: money.cents,
        note: note.isEmpty ? null : note,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sources = _sources();
    final accounts = _accounts();
    final selectedSource = sources
        .where((item) => item.node.id == _sourceId)
        .firstOrNull;
    return LedgerFormDialog(
      title: const Text('攒一笔'),
      confirmLabel: '攒入',
      confirmKey: const ValueKey('saving-deposit-save'),
      onConfirm: () => _submit(sources),
      contentWidth: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '从自由资金或某个支出计划的预算里调一笔进攒钱计划；'
            '会记一笔不计入收支的调拨流水。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          LedgerSelect<String>(
            key: const ValueKey('saving-deposit-source'),
            initialValue: _sourceId,
            items: [
              const LedgerSelectItem(
                value: _freeFundsSource,
                label: '自由资金',
              ),
              for (final source in sources)
                LedgerSelectItem(
                  value: source.node.id,
                  label: source.node.title,
                ),
            ],
            onChanged: (value) => setState(() {
              _sourceId = value ?? _sourceId;
              _error = null;
            }),
            decoration: const InputDecoration(
              labelText: '来源',
              prefixIcon: Icon(Icons.account_balance_wallet_outlined),
            ),
          ),
          if (selectedSource != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '这个计划还能占用 ¥ ${Money(selectedSource.consumableCents)}',
                key: const ValueKey('saving-deposit-available'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          if (accounts.isNotEmpty) ...[
            const SizedBox(height: 12),
            LedgerSelect<String>(
              key: const ValueKey('saving-deposit-account'),
              initialValue: _accountId,
              items: [
                for (final account in accounts)
                  LedgerSelectItem(
                    value: account.id,
                    label: account.displayName,
                  ),
              ],
              onChanged: (value) => setState(() {
                _accountId = value ?? _accountId;
                _error = null;
              }),
              decoration: const InputDecoration(
                labelText: '来自哪个账户',
                prefixIcon: Icon(Icons.account_balance_outlined),
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextFormField(
            key: const ValueKey('saving-deposit-amount'),
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: '攒入金额',
              prefixText: '¥ ',
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            key: const ValueKey('saving-deposit-note'),
            controller: _note,
            decoration: const InputDecoration(labelText: '备注（可选）'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              key: const ValueKey('saving-deposit-error'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
