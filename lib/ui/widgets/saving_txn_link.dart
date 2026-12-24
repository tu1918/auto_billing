// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_saving.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';

/// 选一笔已有的收入或资金转移流水记入攒钱计划。
///
/// 不写新流水，也不动余额；只记一条带流水引用的存入明细。返回是否真的记入。
Future<bool> linkExistingTxnToSavingGoal({
  required BuildContext context,
  required LedgerSession session,
  required String goalId,
}) async {
  final candidates = _candidates(session, goalId);
  if (candidates.isEmpty) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('没有可以记入的收入或资金转移流水')));
    return false;
  }
  final txnId = await showDialog<String>(
    context: context,
    builder: (_) => _SavingTxnLinkDialog(candidates: candidates),
  );
  if (txnId == null) return false;
  try {
    await PlanSavingUseCase(
      session: session,
    ).linkExistingTxn(goalId: goalId, txnId: txnId);
    return true;
  } on Object catch (error) {
    if (!context.mounted) return false;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('关联失败：$error')));
    return false;
  }
}

List<Txn> _candidates(LedgerSession session, String goalId) {
  final linked = {
    for (final record in session.planSavingLedger.all)
      if (record.ledgerTxnId != null) record.ledgerTxnId!,
  };
  final result = <Txn>[
    for (final txn in session.view.txnsOf())
      if (txn.amountCents > 0 &&
          !linked.contains(txn.id) &&
          (txn.flow == FlowKind.income || txn.flow == FlowKind.transfer))
        txn,
  ]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  return result;
}

class _SavingTxnLinkDialog extends StatefulWidget {
  const _SavingTxnLinkDialog({required this.candidates});

  final List<Txn> candidates;

  @override
  State<_SavingTxnLinkDialog> createState() => _SavingTxnLinkDialogState();
}

class _SavingTxnLinkDialogState extends State<_SavingTxnLinkDialog> {
  late String _txnId = widget.candidates.first.id;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('关联已有流水'),
      content: SizedBox(
        width: 420,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final txn in widget.candidates)
                ListTile(
                  key: ValueKey('saving-link-txn-${txn.id}'),
                  selected: txn.id == _txnId,
                  title: Text(_label(txn)),
                  subtitle: Text(
                    '${txn.flow == FlowKind.income ? '收入' : '资金转移'} · '
                    '¥ ${Money(txn.amountCents)}',
                  ),
                  trailing: txn.id == _txnId
                      ? const Icon(Icons.check_rounded, size: 18)
                      : null,
                  onTap: () => setState(() => _txnId = txn.id),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          key: const ValueKey('saving-link-confirm'),
          onPressed: () => Navigator.of(context).pop(_txnId),
          child: const Text('记入'),
        ),
      ],
    );
  }

  String _label(Txn txn) {
    final day =
        '${txn.occurredAt.year}.${txn.occurredAt.month.toString().padLeft(2, '0')}'
        '.${txn.occurredAt.day.toString().padLeft(2, '0')}';
    final title = txn.displayTitle;
    return title.isEmpty ? day : '$day · $title';
  }
}