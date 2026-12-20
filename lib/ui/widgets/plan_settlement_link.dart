// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_funding.dart';
import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_budget.dart';

/// 选一条已有流水，占用其中一部分金额到 [node]。
///
/// 关联只写结算记录：不写新流水，也不改变余额。返回是否真的关联了一笔。
Future<bool> linkExistingTxnToNode({
  required BuildContext context,
  required LedgerSession session,
  required PlanBudgetNode node,
}) async {
  final candidates = _linkCandidates(session);
  if (candidates.isEmpty) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('没有可以关联的流水')));
    return false;
  }
  final result = await showDialog<({String txnId, int amountCents})>(
    context: context,
    builder: (context) => _LinkTxnDialog(candidates: candidates),
  );
  if (result == null) return false;
  final txn = session.view.txnsOf()
      .where((value) => value.id == result.txnId)
      .firstOrNull;
  if (txn == null) return false;
  final funding = PlanFundingUseCase(session: session);
  try {
    if (txn.flow == FlowKind.income) {
      await funding.linkExistingIncome(
        nodeId: node.id,
        txnId: result.txnId,
        amountCents: result.amountCents,
      );
    } else if (txn.flow == FlowKind.expense) {
      await funding.linkExistingExpense(
        nodeId: node.id,
        txnId: result.txnId,
        amountCents: result.amountCents,
      );
    } else {
      throw ArgumentError('这笔流水不能关联计划');
    }
  } on Object catch (error) {
    if (!context.mounted) return false;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('关联失败：$error')));
    return false;
  }
  return true;
}

/// 账本里还有金额没被计划占用的真实收支流水。
///
/// 方向不限：收入可以扩充支出计划，支出也可以占用收入计划。
List<({Txn txn, int remainingCents})> _linkCandidates(LedgerSession session) {
  final linked = <String, int>{};
  for (final settlement in session.planFunding.settlements) {
    linked.update(
      settlement.ledgerTxnId,
      (value) => value + settlement.amountCents,
      ifAbsent: () => settlement.amountCents,
    );
  }
  final candidates = <({Txn txn, int remainingCents})>[];
  for (final txn in session.view.txnsOf()) {
    final income =
        txn.flow == FlowKind.income && txn.direction == Direction.inflow;
    final expense =
        txn.flow == FlowKind.expense && txn.direction == Direction.outflow;
    if (!income && !expense) continue;
    final remaining = txn.amountCents - (linked[txn.id] ?? 0);
    if (remaining <= 0) continue;
    candidates.add((txn: txn, remainingCents: remaining));
  }
  candidates.sort((a, b) => b.txn.occurredAt.compareTo(a.txn.occurredAt));
  return candidates;
}

class _LinkTxnDialog extends StatefulWidget {
  const _LinkTxnDialog({required this.candidates});

  final List<({Txn txn, int remainingCents})> candidates;

  @override
  State<_LinkTxnDialog> createState() => _LinkTxnDialogState();
}

class _LinkTxnDialogState extends State<_LinkTxnDialog> {
  late String _txnId = widget.candidates.first.txn.id;
  late final TextEditingController _amount = TextEditingController(
    text: (widget.candidates.first.remainingCents / 100).toStringAsFixed(2),
  );

  int get _remaining => widget.candidates
      .firstWhere((candidate) => candidate.txn.id == _txnId)
      .remainingCents;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('关联已有流水'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final candidate in widget.candidates)
                    ListTile(
                      key: ValueKey('plan-node-link-txn:${candidate.txn.id}'),
                      selected: candidate.txn.id == _txnId,
                      title: Text(_label(candidate.txn)),
                      subtitle: Text(
                        '可关联 ¥ ${Money(candidate.remainingCents)}',
                      ),
                      onTap: () => setState(() {
                        _txnId = candidate.txn.id;
                        _amount.text = (candidate.remainingCents / 100)
                            .toStringAsFixed(2);
                      }),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('plan-node-link-amount'),
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: '占用金额（元）'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          key: const ValueKey('plan-node-link-confirm'),
          onPressed: () {
            final cents = ((double.tryParse(_amount.text.trim()) ?? 0) * 100)
                .round();
            if (cents <= 0 || cents > _remaining) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('金额要在 0 和 ¥ ${Money(_remaining)} 之间')),
              );
              return;
            }
            Navigator.of(context).pop((txnId: _txnId, amountCents: cents));
          },
          child: const Text('关联'),
        ),
      ],
    );
  }

  String _label(Txn txn) {
    final day =
        '${txn.occurredAt.year}.${txn.occurredAt.month.toString().padLeft(2, '0')}'
        '.${txn.occurredAt.day.toString().padLeft(2, '0')}';
    final title = txn.counterparty.trim().isEmpty
        ? txn.description.trim()
        : txn.counterparty.trim();
    final type = txn.flow == FlowKind.income ? '收入' : '支出';
    return title.isEmpty ? '$day · $type' : '$day · $type · $title';
  }
}
