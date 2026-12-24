import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/page_themes.dart';
import 'ledger_form_dialog.dart';
import 'ledger_list_tile.dart';

/// 记一笔收回 / 还款的结果：实际记入的金额与可选绑定的真实还款流水。
final class SettleOpenItemInput {
  const SettleOpenItemInput({required this.amountCents, this.txnId});

  final int amountCents;
  final String? txnId;
}

/// 记一笔收回 / 还款：默认填未结金额，返回金额与绑定流水；取消返回 null。
///
/// 记还款（对外借入）可以绑定一笔实际还款流水；不绑定直接填金额也允许，
/// 但会先二次确认。记收回沿用按金额记录，不强制绑定。
Future<SettleOpenItemInput?> showSettleOpenItemDialog(
  BuildContext context, {
  required Borrow borrow,
  required LedgerView view,
}) {
  return showLedgerDialog<SettleOpenItemInput>(
    context: context,
    builder: (_) => _SettleOpenItemDialog(borrow: borrow, view: view),
  );
}

class _SettleOpenItemDialog extends StatefulWidget {
  const _SettleOpenItemDialog({required this.borrow, required this.view});

  final Borrow borrow;
  final LedgerView view;

  @override
  State<_SettleOpenItemDialog> createState() => _SettleOpenItemDialogState();
}

class _SettleOpenItemDialogState extends State<_SettleOpenItemDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: Money(widget.borrow.outstandingCents).toString(),
  );
  String? _txnId;
  String? _error;

  bool get _payable => widget.borrow.isPayable;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_clearError);
  }

  @override
  void dispose() {
    _controller.removeListener(_clearError);
    _controller.dispose();
    super.dispose();
  }

  void _clearError() {
    if (!mounted) return;
    setState(() => _error = null);
  }

  List<Txn> get _repaymentCandidates =>
      widget.view
          .txnsOf()
          .where(
            (txn) =>
                txn.isEffective &&
                txn.direction == Direction.outflow &&
                txn.advanceId == null &&
                txn.amountCents > 0,
          )
          .toList()
        ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));

  int? get _enteredCents => Money.tryParse(_controller.text)?.cents;

  /// 超出未结金额的部分不记入这笔还款（归零）。
  int get _appliedCents {
    final entered = _enteredCents;
    if (entered == null || entered <= 0) return 0;
    final outstanding = widget.borrow.outstandingCents;
    return entered > outstanding ? outstanding : entered;
  }

  int get _excessCents {
    final entered = _enteredCents;
    if (entered == null) return 0;
    final outstanding = widget.borrow.outstandingCents;
    return entered > outstanding ? entered - outstanding : 0;
  }

  Future<void> _pickTxn() async {
    final candidates = _repaymentCandidates;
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
                      key: const ValueKey('settle-repay-unbound'),
                      title: const Text('不绑定实际还款流水'),
                      subtitle: const Text('直接按金额记还款，需要二次确认'),
                      onTap: () => Navigator.of(sheetContext).pop(''),
                    ),
                    for (final txn in candidates.take(50))
                      LedgerListTile(
                        key: ValueKey('settle-repay-txn-${txn.id}'),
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
      _txnId = picked.isEmpty ? null : picked;
      if (_txnId != null) {
        final txn = candidates.where((item) => item.id == _txnId).firstOrNull;
        if (txn != null) {
          _controller.text = Money(txn.amountCents).toString();
        }
      }
    });
  }

  Future<void> _submit() async {
    final entered = _enteredCents;
    if (entered == null || entered <= 0) {
      setState(() => _error = _payable ? '还款金额需要大于 0' : '收回金额需要大于 0');
      return;
    }
    final applied = _appliedCents;
    if (_payable && _txnId == null) {
      final confirmed = await showLedgerDialog<bool>(
        context: context,
        builder: (dialogContext) => LedgerFormDialog(
          title: const Text('未绑定实际还款流水'),
          confirmLabel: '仍然记还款',
          confirmKey: const ValueKey('settle-repay-confirm'),
          onConfirm: () => Navigator.of(dialogContext).pop(true),
          child: Text('这笔还款没有关联实际支出流水，确认直接按 ¥ ${Money(applied)} 记还款？'),
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    Navigator.of(context)
        .pop(SettleOpenItemInput(amountCents: applied, txnId: _txnId));
  }

  String _dateText(DateTime at) => '${at.month}月${at.day}日';

  @override
  Widget build(BuildContext context) {
    final borrow = widget.borrow;
    final party = borrow.externalParty?.trim() ?? '';
    final selected = _txnId == null
        ? null
        : widget.view.txnsOf().where((item) => item.id == _txnId).firstOrNull;
    final excess = _excessCents;
    return LedgerFormDialog(
      title: Text(_payable ? '记还款' : '记收回'),
      confirmLabel: _payable ? '记还款' : '记收回',
      onConfirm: _submit,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${party.isEmpty ? '对方' : party} · 未结 ¥ ${Money(borrow.outstandingCents)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('settle-open-item-amount'),
            controller: _controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: _payable ? '还款金额（元）' : '收回金额（元）',
              prefixText: '¥ ',
              errorText: _error,
              helperText: _payable && excess > 0
                  ? '超出欠款部分 ¥ ${Money(excess)} 按归零处理，不计入还款'
                  : null,
            ),
            onSubmitted: (_) => _submit(),
          ),
          if (_payable) ...[
            const SizedBox(height: 8),
            LedgerListTile(
              key: const ValueKey('settle-repay-txn-picker'),
              contentPadding: EdgeInsets.zero,
              title: const Text('关联实际还款流水'),
              subtitle: Text(
                selected == null
                    ? '未绑定，直接按金额记还款'
                    : '${selected.displayTitle} · ¥ ${Money(selected.amountCents)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickTxn,
            ),
          ],
        ],
      ),
    );
  }
}
