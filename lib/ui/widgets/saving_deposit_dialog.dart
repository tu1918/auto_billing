// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_saving.dart';
import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../theme/page_themes.dart';
import 'ledger_dropdown.dart';
import 'ledger_form_dialog.dart';

/// 攒一笔：手动从某个支出计划的预算里调一部分到攒钱计划。
///
/// 来源计划的预算按这笔金额减少，攒钱计划记一条来源为该预算的存入明细。
/// 返回是否真的记了一笔。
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
    await PlanSavingUseCase(session: session).depositFromBudget(
      goalId: goalId,
      sourceNodeId: input.sourceNodeId,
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
  const _SavingDepositInput(this.sourceNodeId, this.amountCents, this.note);

  final String sourceNodeId;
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
  String? _sourceId;
  String? _error;

  @override
  void initState() {
    super.initState();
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
    _sourceId ??= sources.first.node.id;
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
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
    final sourceId = _sourceId;
    if (sourceId == null) {
      setState(() => _error = '先选一个来源计划');
      return;
    }
    if (money == null || money.cents <= 0) {
      setState(() => _error = '请填写大于 0 的金额');
      return;
    }
    final source = sources.where((item) => item.node.id == sourceId).firstOrNull;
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
    final note = _note.text.trim();
    Navigator.of(context).pop(
      _SavingDepositInput(sourceId, money.cents, note.isEmpty ? null : note),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sources = _sources();
    return LedgerFormDialog(
      title: const Text('攒一笔'),
      confirmLabel: '攒入',
      confirmKey: const ValueKey('saving-deposit-save'),
      onConfirm: sources.isEmpty ? null : () => _submit(sources),
      contentWidth: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '从某个计划还没花掉的预算里调一部分进攒钱计划。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          if (sources.isEmpty)
            Text(
              '还没有可以占用的支出计划预算。先建一个支出预算，再回来攒一笔。',
              key: const ValueKey('saving-deposit-empty'),
              style: theme.textTheme.bodyMedium,
            )
          else ...[
            LedgerSelect<String>(
              key: const ValueKey('saving-deposit-source'),
              initialValue: _sourceId,
              items: [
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
                labelText: '来源计划预算',
                prefixIcon: Icon(Icons.account_balance_wallet_outlined),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '这个计划还能占用 ¥ ${Money(
                  sources
                          .where((item) => item.node.id == _sourceId)
                          .firstOrNull
                          ?.consumableCents ??
                      0,
                )}',
                key: const ValueKey('saving-deposit-available'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('saving-deposit-amount'),
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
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
        ],
      ),
    );
  }
}