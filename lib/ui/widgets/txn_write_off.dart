import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/parties.dart';
import '../../application/usecases/write_off.dart';
import '../../core/money.dart';
import '../../domain/model/repayment_method.dart';
import '../adapters/party_schedule_plan_adapter.dart';
import '../theme/page_themes.dart';
import 'party_schedule_dialog.dart';

/// 流水上点「核销」后的完整流程（待入账卡片与流水详情共用）：
/// 选对象 → 按金额自动匹配对象名下的待还 / 待收 → 可手动多选 → 校验金额 →
/// 金额小于欠款时按对象支持的还款方式选 → 写入核销。
///
/// 收入核销待收：不区分超出 / 不足，按未收余额封顶记收回，差额留在对象页
/// 手动结清；支出核销待还：金额等于实际欠款直接核销；金额小于欠款才需要选
/// 部分还款或分期；超出待还金额直接拒绝。计划期次 / 待收待还节点同样走这里，
/// 只写计划结算记录。
Future<bool> runTxnWriteOff(
  BuildContext context, {
  required LedgerSession session,
  required String txnId,
  required bool income,
  required int amountCents,
}) async {
  final objects = writeOffObjects(
    session,
    direction: income
        ? WriteOffDirection.receivable
        : WriteOffDirection.payable,
  );
  if (objects.isEmpty) {
    _snack(context, income ? '没有可核销的待收对象' : '没有可核销的待还对象');
    return false;
  }
  final picked = await showWriteOffObjectPicker(
    context,
    income: income,
    objects: objects,
    amountCents: amountCents,
  );
  if (picked == null || picked.isEmpty || !context.mounted) return false;

  final shares = allocateWriteOffShares(picked, amountCents, income: income);
  if (shares == null) {
    final total = picked.fold(0, (sum, item) => sum + item.outstandingCents);
    _snack(context, '超出待还金额 ¥ ${Money(total)}，不能核销');
    return false;
  }

  // 只有没被全额结清的条目才需要选还款方式。
  final partials = [
    for (final share in shares)
      if (share.amountCents < share.item.outstandingCents) share,
  ];
  var method = RepaymentMethod.partial;
  if (partials.isNotEmpty) {
    final methods = _repaymentMethodsOf(partials);
    if (methods.isEmpty) {
      _snack(context, '这个对象没有可用的还款方式');
      return false;
    }
    if (methods.length == 1) {
      method = methods.first;
    } else {
      final pickedMethod = await showRepaymentMethodPicker(
        context,
        methods: methods,
        amountCents: partials.fold(0, (sum, share) => sum + share.amountCents),
        outstandingCents: partials.fold(
          0,
          (sum, share) => sum + share.item.outstandingCents,
        ),
      );
      if (pickedMethod == null || !context.mounted) return false;
      method = pickedMethod;
    }
  }

  PartyScheduleDraft? schedule;
  String? schedulePartyId;
  if (method == RepaymentMethod.installment && partials.length == 1) {
    final share = partials.single;
    final target = share.item.target;
    if (target is WriteOffBorrowTarget) {
      final remaining = share.item.outstandingCents - share.amountCents;
      final draft = await showPartyScheduleDialog(
        context,
        receivable: false,
        today: session.now,
        initialStart: _nextMonthSameDay(session.now),
        initialAmountCents: remaining,
        helperText:
            '本次先核销 ¥ ${Money(share.amountCents)}，剩余未结 ¥ ${Money(remaining)} '
            '会按下面的排期在「${target.title}」名下生成还款期次。',
      );
      if (draft == null || !context.mounted) return false;
      schedule = draft;
      final partyName = target.borrow.externalParty?.trim() ?? '';
      if (partyName.isNotEmpty) {
        schedulePartyId = await _ensurePartyId(session: session, name: partyName);
      }
      if (!context.mounted) return false;
      if (schedulePartyId == null) {
        _snack(context, '这笔待还没有往来对象，无法生成还款排期');
        return false;
      }
    }
  }

  try {
    await applyTxnWriteOffs(
      session: session,
      txnId: txnId,
      shares: shares,
      method: method,
    );
    if (schedule != null && schedulePartyId != null) {
      await createPartySchedule(
        session: session,
        partyId: schedulePartyId,
        receivable: false,
        draft: schedule,
      );
    }
  } catch (error) {
    if (context.mounted) _snack(context, '核销失败：$error');
    return false;
  }
  final applied = shares.fold(0, (sum, share) => sum + share.amountCents);
  if (context.mounted) {
    _snack(context, '已核销${income ? '待收' : '待还'} ¥ ${Money(applied)}');
  }
  return true;
}

/// 部分还款可选的方式：一条待还时按对象本身给；多条只给部分还款，
/// 分期只能针对一笔欠款排期。
List<RepaymentMethod> _repaymentMethodsOf(List<WriteOffShare> partials) {
  final target = partials.first.item.target;
  final methods = target.methods;
  if (partials.length > 1) {
    return methods.where((method) => method != RepaymentMethod.installment).toList();
  }
  return methods;
}

Future<String?> _ensurePartyId({
  required LedgerSession session,
  required String name,
}) async {
  final existing = session.view.parties.byName(name);
  if (existing != null) return existing.id;
  try {
    return await PartyUseCase(session: session).add(name);
  } on Object {
    return session.view.parties.byName(name)?.id;
  }
}

DateTime _nextMonthSameDay(DateTime now) =>
    DateTime(now.year, now.month + 1, now.day);

void _snack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// 选要核销的对象：按对象分组列出待还 / 待收。
///
/// 点对象按金额从前到后自动匹配它名下的条目，被匹配的进入选中态；
/// 用户也可以手动勾选条目多选，最后「确定核销」。
Future<List<WriteOffItem>?> showWriteOffObjectPicker(
  BuildContext context, {
  required bool income,
  required List<WriteOffObject> objects,
  required int amountCents,
}) {
  return showLedgerModalBottomSheet<List<WriteOffItem>>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _WriteOffObjectSheet(
      income: income,
      objects: objects,
      amountCents: amountCents,
    ),
  );
}

class _WriteOffObjectSheet extends StatefulWidget {
  const _WriteOffObjectSheet({
    required this.income,
    required this.objects,
    required this.amountCents,
  });

  final bool income;
  final List<WriteOffObject> objects;
  final int amountCents;

  @override
  State<_WriteOffObjectSheet> createState() => _WriteOffObjectSheetState();
}

class _WriteOffObjectSheetState extends State<_WriteOffObjectSheet> {
  final Set<String> _selected = {};
  final Set<String> _expanded = {};

  /// 选中的条目，按对象从前到后排列。
  List<WriteOffItem> get _items => [
    for (final object in widget.objects)
      for (final item in object.items)
        if (_selected.contains(item.id)) item,
  ];

  int get _selectedTotal =>
      _items.fold(0, (sum, item) => sum + item.outstandingCents);

  /// 点对象：按金额从前到后自动匹配它名下的条目。
  void _tapObject(WriteOffObject object) {
    final matched = matchWriteOffItems(object.items, widget.amountCents);
    setState(() {
      _expanded.add(object.id);
      _selected
        ..clear()
        ..addAll(matched.map((item) => item.id));
    });
  }

  /// 手动勾选条目：可以跨对象多选。
  void _toggleItem(WriteOffItem item) {
    setState(() {
      if (_selected.contains(item.id)) {
        _selected.remove(item.id);
        return;
      }
      if (item.target is WriteOffCreditProductTarget) {
        // 信贷产品要改写流水形态，只能单独核销。
        _selected
          ..clear()
          ..add(item.id);
        return;
      }
      _selected.removeWhere(_isProductItem);
      _selected.add(item.id);
    });
  }

  bool _isProductItem(String id) {
    for (final object in widget.objects) {
      for (final item in object.items) {
        if (item.id == id) return item.target is WriteOffCreditProductTarget;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final height = math.min(
      560.0,
      MediaQuery.sizeOf(context).height * 0.72,
    );
    final selected = _items;
    final total = _selectedTotal;
    final short = !widget.income && total < widget.amountCents;

    return SafeArea(
      child: SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.income ? '核销待收' : '核销待还',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '这笔${widget.income ? '收入' : '支出'} '
                          '¥ ${Money(widget.amountCents)} 记到哪些对象上？',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '点对象按金额自动匹配，点条目可手动多选',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('write-off-picker-close'),
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: '关闭',
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: 0.55),
            ),
            Expanded(
              child: ListView(
                key: const ValueKey('write-off-targets'),
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
                children: [
                  for (final object in widget.objects) ...[
                    ListTile(
                      key: ValueKey('write-off-object-${object.id}'),
                      leading: Icon(_objectIcon(object), color: colors.onSurfaceVariant),
                      title: Text(object.title),
                      subtitle: Text(
                        '${object.subtitle.isEmpty ? '' : '${object.subtitle} · '}'
                        '未结 ¥ ${Money(object.outstandingCents)}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '¥ ${Money(object.outstandingCents)}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                          Icon(
                            _expanded.contains(object.id)
                                ? Icons.expand_less
                                : Icons.expand_more,
                            size: 20,
                            color: colors.onSurfaceVariant,
                          ),
                        ],
                      ),
                      onTap: () => _tapObject(object),
                    ),
                    if (_expanded.contains(object.id))
                      for (final item in object.items)
                        Padding(
                          padding: const EdgeInsets.only(left: 16),
                          child: ListTile(
                            key: ValueKey('write-off-item-${item.id}'),
                            dense: true,
                            leading: Checkbox(
                              key: ValueKey('write-off-item-check-${item.id}'),
                              value: _selected.contains(item.id),
                              onChanged: (_) => _toggleItem(item),
                            ),
                            title: Text(item.title),
                            subtitle: Text(
                              item.subtitle.isEmpty
                                  ? '未结 ¥ ${Money(item.outstandingCents)}'
                                  : '${item.subtitle} · 未结 ¥ ${Money(item.outstandingCents)}',
                            ),
                            trailing: Text(
                              '¥ ${Money(item.outstandingCents)}',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                            onTap: () => _toggleItem(item),
                          ),
                        ),
                  ],
                ],
              ),
            ),
            Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: 0.55),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      selected.isEmpty
                          ? '还没有选中对象'
                          : '已选 ${selected.length} 条 · 未结 ¥ ${Money(total)}'
                                '${short ? ' · 还差 ¥ ${Money(widget.amountCents - total)}' : ''}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: short ? colors.error : colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const ValueKey('write-off-confirm'),
                    onPressed: selected.isEmpty
                        ? null
                        : () => Navigator.of(context).pop(selected),
                    child: const Text('确定核销'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _objectIcon(WriteOffObject object) => switch (object.kind) {
    WriteOffObjectKind.party => Icons.person_outline,
    WriteOffObjectKind.plan => Icons.event_note_outlined,
    WriteOffObjectKind.creditProduct => Icons.credit_card_outlined,
  };
}

/// 金额小于欠款金额时选择还款方式；选项来自对象本身（信贷产品 / 往来对象）。
Future<RepaymentMethod?> showRepaymentMethodPicker(
  BuildContext context, {
  required List<RepaymentMethod> methods,
  required int amountCents,
  required int outstandingCents,
}) {
  return showLedgerModalBottomSheet<RepaymentMethod>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final colors = theme.colorScheme;
      final remaining = outstandingCents - amountCents;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('还款方式', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      '本次 ¥ ${Money(amountCents)} · 未结 ¥ ${Money(outstandingCents)}，'
                      '金额小于欠款，选一种还款方式',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              for (final method in methods)
                ListTile(
                  key: ValueKey('write-off-method-${method.name}'),
                  leading: Icon(
                    method == RepaymentMethod.installment
                        ? Icons.view_timeline_outlined
                        : Icons.payments_outlined,
                    color: colors.onSurfaceVariant,
                  ),
                  title: Text(method.label),
                  subtitle: Text(
                    method == RepaymentMethod.installment
                        ? '本次先核销 ¥ ${Money(amountCents)}，剩余 '
                              '¥ ${Money(remaining)} 生成还款排期'
                        : '本次核销 ¥ ${Money(amountCents)}，剩余 '
                              '¥ ${Money(remaining)} 留在待还里',
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(method),
                ),
            ],
          ),
        ),
      );
    },
  );
}
