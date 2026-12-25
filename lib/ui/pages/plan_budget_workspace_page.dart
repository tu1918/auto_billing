// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_budget.dart';
import '../../core/money.dart';
import '../../domain/model/plan_budget.dart';
import '../account_tracking_scope.dart';
import 'plan_funding_page.dart';

final class PlanBudgetWorkspacePage extends StatefulWidget {
  const PlanBudgetWorkspacePage({super.key, required this.session});

  final LedgerSession session;

  @override
  State<PlanBudgetWorkspacePage> createState() =>
      _PlanBudgetWorkspacePageState();
}

class _PlanBudgetWorkspacePageState extends State<PlanBudgetWorkspacePage> {
  PlanBudgetUseCase get _commands => PlanBudgetUseCase(session: widget.session);

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存失败：$error')));
      }
    }
  }

  Future<void> _addNode({PlanBudgetNode? parent}) async {
    final input = await showDialog<_NodeInput>(
      context: context,
      builder: (_) => _NodeInputDialog(
        title: parent == null ? '新增根计划' : '新增子计划',
        initialStart: parent?.period.start ?? _today,
        initialEnd: parent?.period.end ?? _today,
        allowDirection: parent == null,
      ),
    );
    if (input == null) return;
    await _run(() async {
      await _commands.create(
        CreatePlanBudget(
          parentId: parent?.id,
          title: input.title,
          direction: parent?.direction ?? input.direction,
          amountCents: input.amountCents,
          ownAmountCents: input.ownsAmount ? input.amountCents : 0,
          period: PlanBudgetPeriod(start: input.start, end: input.end),
          projection: parent == null
              ? const PlanBudgetStraightLineProjection()
              : null,
        ),
      );
    });
  }

  Future<void> _editNode(PlanBudgetNode node) async {
    final input = await showDialog<_EditInput>(
      context: context,
      builder: (_) => _EditInputDialog(node: node),
    );
    if (input == null) return;
    await _run(
      () => _commands.revise(
        RevisePlanBudget(
          nodeId: node.id,
          title: input.title,
          amountCents: input.amountCents,
          period: node.period,
          projection: node.projection,
          effectiveOn: _today,
        ),
      ),
    );
  }

  Future<void> _changeOwn(PlanBudgetNode node) async {
    final value = await _askCents(
      title: '调整自己负责的额度',
      label: '直接负责金额',
      initialCents: widget.session.planBudgetView.ownAmountAt(node.id),
    );
    if (value == null) return;
    await _run(
      () => _commands.setOwnShare(
        SetPlanBudgetOwnShare(
          nodeId: node.id,
          ownAmountCents: value,
          effectiveOn: _today,
        ),
      ),
    );
  }

  Future<void> _allocateNode(PlanBudgetNode node) async {
    final parentId = node.parentId;
    if (parentId == null) return;
    final view = widget.session.planBudgetView;
    final input = await showDialog<_AllocationInput>(
      context: context,
      builder: (_) => _AllocationInputDialog(
        initialCents: node.amountCents,
        initialOwnCents: view.ownAmountAt(node.id),
      ),
    );
    if (input == null) return;
    await _run(
      () => _commands.rebalance(
        RebalancePlanBudget(
          parentId: parentId,
          effectiveOn: _today,
          children: [
            PlanBudgetAllocationChange(
              childId: node.id,
              amountCents: input.totalCents,
              ownAmountCents: input.ownCents,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleClosed(PlanBudgetNode node) async {
    final lifecycle = widget.session.planBudgetLifecycleOn(_today);
    final active = lifecycle.isActive(widget.session.planBudgetView, node.id);
    await _run(
      () => active
          ? _commands.seal(SealPlanBudget(nodeId: node.id, effectiveOn: _today))
          : _commands.reopen(
              ReopenPlanBudget(nodeId: node.id, effectiveOn: _today),
            ),
    );
  }

  Future<int?> _askCents({
    required String title,
    required String label,
    required int initialCents,
  }) async {
    final controller = TextEditingController(
      text: Money(initialCents).toString(),
    );
    try {
      return await showDialog<int>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            decoration: InputDecoration(labelText: label),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final money = Money.tryParse(controller.text.trim());
                if (money != null) Navigator.pop(dialogContext, money.cents);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  DateTime get _today {
    final now = widget.session.now;
    return DateTime(now.year, now.month, now.day);
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.session.planBudgetView;
    final lifecycle = widget.session.planBudgetLifecycleOn(_today);
    final ordered = <PlanBudgetNode>[];
    final visited = <String>{};

    void appendChildren(PlanBudgetNode node, int depth) {
      if (!visited.add(node.id)) return;
      ordered.add(node);
      for (final child in view.childrenOf(node.id)) {
        appendChildren(child, depth + 1);
      }
    }

    for (final root in view.nodes.where((node) => node.parentId == null)) {
      appendChildren(root, 0);
    }

    final accountTrackingEnabled = AccountTrackingScope.enabledOf(
      context,
      fallback: widget.session.config.accountTrackingEnabled,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('计划预算'),
        actions: [
          if (accountTrackingEnabled)
            IconButton(
              key: const ValueKey('plan-budget-open-funding'),
              tooltip: '资金安排',
              onPressed: () async {
                await Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => PlanFundingPage(session: widget.session),
                  ),
                );
                if (mounted) setState(() {});
              },
              icon: const Icon(Icons.account_balance_wallet_outlined),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('plan-budget-add-root'),
        onPressed: () => _addNode(),
        icon: const Icon(Icons.add),
        label: const Text('根计划'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
        children: [
          if (ordered.isEmpty)
            const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: Text('计划预算会按父子层级列在这里')),
            ),
          for (final node in ordered)
            Card(
              key: ValueKey('plan-budget-node:${node.id}'),
              child: ListTile(
                contentPadding: EdgeInsets.only(
                  left: 16 + _depth(view, node) * 18.0,
                  right: 4,
                ),
                title: Text(node.title),
                subtitle: Text(
                  '${node.direction == PlanBudgetDirection.inflow ? '收入' : '支出'} · '
                  '总额 ${Money(node.amountCents)} · '
                  '自己 ${Money(view.ownAmountAt(node.id))} · '
                  '待分 ${Money(view.availableAt(node.id))}\n'
                  '${node.period.end == null ? '${_date(node.period.start)} 起' : '${_date(node.period.start)} 至 ${_date(node.period.end!)}'}'
                  '${lifecycle.isActive(view, node.id) ? '' : ' · 已关闭'}',
                ),
                isThreeLine: true,
                trailing: PopupMenuButton<String>(
                  onSelected: (action) {
                    switch (action) {
                      case 'child':
                        _addNode(parent: node);
                        break;
                      case 'edit':
                        _editNode(node);
                        break;
                      case 'own':
                        _changeOwn(node);
                        break;
                      case 'allocate':
                        _allocateNode(node);
                        break;
                      case 'close':
                        _toggleClosed(node);
                        break;
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'child', child: Text('新增子计划')),
                    const PopupMenuItem(value: 'edit', child: Text('修改名称和总额')),
                    const PopupMenuItem(value: 'own', child: Text('调整直接负责额度')),
                    if (node.parentId != null)
                      const PopupMenuItem(
                        value: 'allocate',
                        child: Text('从父节点追加或收回'),
                      ),
                    PopupMenuItem(
                      value: 'close',
                      child: Text(
                        lifecycle.isActive(view, node.id) ? '关闭计划' : '重新打开',
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  int _depth(PlanBudgetView view, PlanBudgetNode node) {
    var depth = 0;
    var current = node;
    while (current.parentId != null) {
      final parent = view.byId(current.parentId!);
      if (parent == null) break;
      depth++;
      current = parent;
    }
    return depth;
  }
}

final class _NodeInput {
  const _NodeInput({
    required this.title,
    required this.amountCents,
    required this.direction,
    required this.start,
    required this.end,
    required this.ownsAmount,
  });

  final String title;
  final int amountCents;
  final PlanBudgetDirection direction;
  final DateTime start;
  final DateTime end;
  final bool ownsAmount;
}

class _NodeInputDialog extends StatefulWidget {
  const _NodeInputDialog({
    required this.title,
    required this.initialStart,
    required this.initialEnd,
    required this.allowDirection,
  });

  final String title;
  final DateTime initialStart;
  final DateTime initialEnd;
  final bool allowDirection;

  @override
  State<_NodeInputDialog> createState() => _NodeInputDialogState();
}

class _NodeInputDialogState extends State<_NodeInputDialog> {
  final _title = TextEditingController();
  final _amount = TextEditingController();
  late DateTime _start = widget.initialStart;
  late DateTime _end = widget.initialEnd;
  var _direction = PlanBudgetDirection.outflow;
  var _ownsAmount = true;

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: '名称'),
          ),
          TextField(
            controller: _amount,
            decoration: const InputDecoration(labelText: '总额'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
          ),
          if (widget.allowDirection)
            DropdownButtonFormField<PlanBudgetDirection>(
              initialValue: _direction,
              decoration: const InputDecoration(labelText: '方向'),
              items: const [
                DropdownMenuItem(
                  value: PlanBudgetDirection.outflow,
                  child: Text('支出额度'),
                ),
                DropdownMenuItem(
                  value: PlanBudgetDirection.inflow,
                  child: Text('收入目标'),
                ),
              ],
              onChanged: (value) =>
                  setState(() => _direction = value ?? _direction),
            ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _ownsAmount,
            title: const Text('总额中的全部由自己直接负责'),
            subtitle: const Text('取消后先建分配容器，额度留给子计划'),
            onChanged: (value) => setState(() => _ownsAmount = value ?? false),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('开始日期'),
            subtitle: Text(_date(_start)),
            onTap: () async {
              final value = await showDatePicker(
                context: context,
                initialDate: _start,
                firstDate: DateTime(2000),
                lastDate: DateTime(2200),
              );
              if (value != null) setState(() => _start = value);
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('结束日期'),
            subtitle: Text(_date(_end)),
            onTap: () async {
              final value = await showDatePicker(
                context: context,
                initialDate: _end,
                firstDate: _start,
                lastDate: DateTime(2200),
              );
              if (value != null) setState(() => _end = value);
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          final money = Money.tryParse(_amount.text.trim());
          final title = _title.text.trim();
          if (title.isEmpty ||
              money == null ||
              money.cents <= 0 ||
              _end.isBefore(_start)) {
            return;
          }
          Navigator.pop(
            context,
            _NodeInput(
              title: title,
              amountCents: money.cents,
              direction: _direction,
              start: _start,
              end: _end,
              ownsAmount: _ownsAmount,
            ),
          );
        },
        child: const Text('创建'),
      ),
    ],
  );
}

final class _EditInput {
  const _EditInput({required this.title, required this.amountCents});

  final String title;
  final int amountCents;
}

class _EditInputDialog extends StatefulWidget {
  const _EditInputDialog({required this.node});

  final PlanBudgetNode node;

  @override
  State<_EditInputDialog> createState() => _EditInputDialogState();
}

class _EditInputDialogState extends State<_EditInputDialog> {
  late final _title = TextEditingController(text: widget.node.title);
  late final _amount = TextEditingController(
    text: Money(widget.node.amountCents).toString(),
  );

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('修改计划'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _title,
          decoration: const InputDecoration(labelText: '名称'),
        ),
        TextField(
          controller: _amount,
          decoration: const InputDecoration(labelText: '总额'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          final money = Money.tryParse(_amount.text.trim());
          final title = _title.text.trim();
          if (money == null || money.cents <= 0 || title.isEmpty) return;
          Navigator.pop(
            context,
            _EditInput(title: title, amountCents: money.cents),
          );
        },
        child: const Text('保存'),
      ),
    ],
  );
}

final class _AllocationInput {
  const _AllocationInput({required this.totalCents, required this.ownCents});

  final int totalCents;
  final int ownCents;
}

class _AllocationInputDialog extends StatefulWidget {
  const _AllocationInputDialog({
    required this.initialCents,
    required this.initialOwnCents,
  });

  final int initialCents;
  final int initialOwnCents;

  @override
  State<_AllocationInputDialog> createState() => _AllocationInputDialogState();
}

class _AllocationInputDialogState extends State<_AllocationInputDialog> {
  late final _total = TextEditingController(
    text: Money(widget.initialCents).toString(),
  );
  late final _own = TextEditingController(
    text: Money(widget.initialOwnCents).toString(),
  );

  @override
  void dispose() {
    _total.dispose();
    _own.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('追加或收回额度'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _total,
          decoration: const InputDecoration(labelText: '子计划新总额'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        TextField(
          controller: _own,
          decoration: const InputDecoration(labelText: '子计划直接负责额度'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          final total = Money.tryParse(_total.text.trim());
          final own = Money.tryParse(_own.text.trim());
          if (total == null ||
              own == null ||
              total.cents <= 0 ||
              own.cents < 0) {
            return;
          }
          Navigator.pop(
            context,
            _AllocationInput(totalCents: total.cents, ownCents: own.cents),
          );
        },
        child: const Text('保存'),
      ),
    ],
  );
}

String _date(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';
