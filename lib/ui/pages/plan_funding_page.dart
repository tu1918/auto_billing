// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/queries/plan_queries.dart';
import '../../application/session/ledger_session.dart';
import '../../application/usecases/plan_funding.dart';
import '../../application/usecases/internal_loan.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_funding.dart';
import '../../domain/model/internal_loan.dart';

final class PlanFundingPage extends StatefulWidget {
  const PlanFundingPage({super.key, required this.session});

  final LedgerSession session;

  @override
  State<PlanFundingPage> createState() => _PlanFundingPageState();
}

class _PlanFundingPageState extends State<PlanFundingPage> {
  PlanFundingUseCase get _commands =>
      PlanFundingUseCase(session: widget.session);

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

  List<Account> get _accounts => widget.session.view.accounts
      .where((account) => !account.deleted)
      .toList(growable: false);

  List<PlanBudgetNode> _nodes(PlanBudgetDirection direction) => widget
      .session
      .planBudgetView
      .nodes
      .where((node) => node.direction == direction)
      .toList(growable: false);

  Future<void> _addNeed() async {
    final nodes = _nodes(PlanBudgetDirection.outflow);
    if (nodes.isEmpty) return;
    final input = await showDialog<_NeedInput>(
      context: context,
      builder: (_) => _NeedDialog(nodes: nodes),
    );
    if (input == null) return;
    await _run(
      () => _commands
          .createNeed(
            CreatePlanFundingNeed(
              nodeId: input.nodeId,
              amountCents: input.amountCents,
              dueOn: input.dueOn,
            ),
          )
          .then((_) {}),
    );
  }

  Future<void> _reserve(PlanFundingNeed need) async {
    if (_accounts.isEmpty) return;
    final amount = await _askAmount(
      context: context,
      title: '从账户余额预留',
      initialCents: widget.session.planFunding
          .progressOf(need.id)
          .unbackedGapCents,
      accounts: _accounts,
    );
    if (amount == null) return;
    await _run(
      () => _commands
          .reserve(
            ReserveAccountFunds(
              needId: need.id,
              accountId: amount.id,
              amountCents: amount.cents,
              reservedOn: widget.session.now,
            ),
          )
          .then((_) {}),
    );
  }

  Future<void> _cover(PlanFundingNeed need) async {
    final incoming = _nodes(PlanBudgetDirection.inflow);
    if (incoming.isEmpty) return;
    final input = await showDialog<_CoverInput>(
      context: context,
      builder: (_) => _CoverDialog(
        nodes: incoming,
        initialCents: widget.session.planFunding
            .progressOf(need.id)
            .unbackedGapCents,
        initialDay: widget.session.now.isAfter(need.dueOn)
            ? need.dueOn
            : widget.session.now,
      ),
    );
    if (input == null) return;
    await _run(
      () => _commands
          .coverWithIncome(
            CoverPlanFundingNeed(
              needId: need.id,
              inflowNodeId: input.nodeId,
              amountCents: input.amountCents,
              expectedOn: input.expectedOn,
            ),
          )
          .then((_) {}),
    );
  }

  Future<void> _pay(PlanFundingNeed need) async {
    if (_accounts.isEmpty) return;
    final result = await _askAmount(
      context: context,
      title: '确认实际付款',
      initialCents: widget.session.planFunding
          .progressOf(need.id)
          .confirmedGapCents,
      accounts: _accounts,
    );
    if (result == null) return;
    await _run(
      () => _commands
          .confirmExpensePaid(
            ConfirmPlanExpensePaid(
              nodeId: need.nodeId,
              accountId: result.id,
              amountCents: result.cents,
              occurredOn: widget.session.now,
              needId: need.id,
            ),
          )
          .then((_) {}),
    );
  }

  Future<void> _receiveIncome() async {
    final incoming = _nodes(PlanBudgetDirection.inflow);
    if (incoming.isEmpty || _accounts.isEmpty) return;
    final input = await showDialog<_SettlementInput>(
      context: context,
      builder: (_) => _SettlementDialog(
        title: '确认计划收入到账',
        nodes: incoming,
        accounts: _accounts,
        amount: 0,
      ),
    );
    if (input == null) return;
    await _run(
      () => _commands
          .confirmIncomeReceived(
            ConfirmPlanIncomeReceived(
              nodeId: input.nodeId,
              accountId: input.accountId,
              amountCents: input.amountCents,
              occurredOn: widget.session.now,
            ),
          )
          .then((_) {}),
    );
  }

  Future<void> _transfer() async {
    if (_accounts.length < 2) return;
    final input = await showDialog<_TransferInput>(
      context: context,
      builder: (_) => _TransferDialog(accounts: _accounts),
    );
    if (input == null) return;
    await _run(
      () => _commands.transferBetweenOwnAccounts(
        fromAccountId: input.from,
        toAccountId: input.to,
        amountCents: input.amountCents,
        occurredOn: widget.session.now,
      ),
    );
  }

  Future<void> _lend() async {
    final nodes = widget.session.planBudgetView.nodes
        .where(
          (node) =>
              node.direction == PlanBudgetDirection.outflow &&
              node.parentId != null,
        )
        .toList(growable: false);
    if (nodes.length < 2) return;
    final input = await showDialog<_LoanInput>(
      context: context,
      builder: (_) => _LoanDialog(nodes: nodes),
    );
    if (input == null) return;
    await _run(
      () => InternalLoanUseCase(session: widget.session)
          .lend(
            LendBudgetCapacity(
              lenderNodeId: input.lender,
              borrowerNodeId: input.borrower,
              amountCents: input.amountCents,
              repayBy: input.repayBy,
              issuedOn: widget.session.now,
            ),
          )
          .then((_) {}),
    );
  }

  Future<void> _repayLoan(InternalLoan loan) async {
    final amount = await _askSimpleAmount(
      context: context,
      title: '归还预算容量',
      initialCents: widget.session.internalLoans.outstandingOf(loan.id),
    );
    if (amount == null) return;
    await _run(
      () => InternalLoanUseCase(session: widget.session).repay(
        RepayBorrowedCapacity(
          loanId: loan.id,
          amountCents: amount,
          repaidOn: widget.session.now,
        ),
      ),
    );
  }

  Future<void> _forgiveLoan(InternalLoan loan) async {
    final amount = await _askSimpleAmount(
      context: context,
      title: '免除归还',
      initialCents: widget.session.internalLoans.outstandingOf(loan.id),
    );
    if (amount == null) return;
    await _run(
      () => InternalLoanUseCase(session: widget.session).forgive(
        ForgiveInternalLoan(
          loanId: loan.id,
          amountCents: amount,
          forgivenOn: widget.session.now,
          reason: '在预算工作台免除',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final funding = widget.session.planFunding;
    final queries = PlanQueries(session: widget.session);
    return Scaffold(
      appBar: AppBar(
        title: const Text('资金安排'),
        actions: [
          IconButton(
            tooltip: '确认收入到账',
            onPressed: _receiveIncome,
            icon: const Icon(Icons.south_west),
          ),
          IconButton(
            tooltip: '账户间划转',
            onPressed: _transfer,
            icon: const Icon(Icons.swap_horiz),
          ),
          IconButton(
            tooltip: '预算容量借用',
            onPressed: _lend,
            icon: const Icon(Icons.handshake_outlined),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addNeed,
        icon: const Icon(Icons.add),
        label: const Text('资金需求'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
        children: [
          const _SectionTitle('账户预计余额'),
          for (final account in _accounts)
            Card(
              child: ListTile(
                title: Text(account.displayName),
                subtitle: Text(
                  '预计 ${Money(queries.projectAccount(account.id, widget.session.now).expectedBalanceCents)}'
                  ' · 预留 ${Money(funding.reservedFromAccount(account.id))}'
                  ' · 可用 ${Money(queries.projectAccount(account.id, widget.session.now).availableBalanceCents)}',
                ),
              ),
            ),
          const SizedBox(height: 16),
          const _SectionTitle('支出资金需求'),
          if (funding.needs.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('支出预算产生的资金需求会列在这里'),
            ),
          for (final need in funding.needs)
            Builder(
              builder: (_) {
                final progress = funding.progressOf(need.id);
                final node = widget.session.planBudgetView.byId(need.nodeId);
                return Card(
                  child: ListTile(
                    title: Text(node?.title ?? '支出预算'),
                    subtitle: Text(
                      '需 ${Money(need.amountCents)} · '
                      '已付 ${Money(progress.paidCents)} · '
                      '预留 ${Money(progress.reservedCents)} · '
                      '确定缺口 ${Money(progress.confirmedGapCents)}\n'
                      '条件收入 ${Money(progress.conditionalIncomeCents)} · '
                      '外部缺口 ${Money(progress.unbackedGapCents)}',
                    ),
                    isThreeLine: true,
                    trailing: PopupMenuButton<String>(
                      onSelected: (action) {
                        switch (action) {
                          case 'reserve':
                            _reserve(need);
                            break;
                          case 'cover':
                            _cover(need);
                            break;
                          case 'pay':
                            _pay(need);
                            break;
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'reserve', child: Text('预留账户余额')),
                        PopupMenuItem(value: 'cover', child: Text('预计收入覆盖')),
                        PopupMenuItem(value: 'pay', child: Text('记录实际付款')),
                      ],
                    ),
                  ),
                );
              },
            ),
          if (widget.session.internalLoans.loans.isNotEmpty) ...[
            const SizedBox(height: 16),
            const _SectionTitle('内部借用'),
            for (final loan in widget.session.internalLoans.loans.values)
              Card(
                child: ListTile(
                  title: Text(
                    '${widget.session.planBudgetView.byId(loan.lenderNodeId)?.title ?? '借出'}'
                    ' → ${widget.session.planBudgetView.byId(loan.borrowerNodeId)?.title ?? '借入'}',
                  ),
                  subtitle: Text(
                    '本金 ${Money(loan.principalCents)} · '
                    '待还 ${Money(widget.session.internalLoans.outstandingOf(loan.id))} · '
                    '应还日 ${loan.repayBy.year}-${loan.repayBy.month}-${loan.repayBy.day}',
                  ),
                  trailing: PopupMenuButton<String>(
                    onSelected: (action) {
                      if (action == 'repay') _repayLoan(loan);
                      if (action == 'forgive') _forgiveLoan(loan);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'repay', child: Text('归还容量')),
                      PopupMenuItem(value: 'forgive', child: Text('免除归还')),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

final class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

final class _NeedInput {
  const _NeedInput(this.nodeId, this.amountCents, this.dueOn);
  final String nodeId;
  final int amountCents;
  final DateTime dueOn;
}

class _NeedDialog extends StatefulWidget {
  const _NeedDialog({required this.nodes});
  final List<PlanBudgetNode> nodes;
  @override
  State<_NeedDialog> createState() => _NeedDialogState();
}

class _NeedDialogState extends State<_NeedDialog> {
  late String _nodeId = widget.nodes.first.id;
  final _amount = TextEditingController();
  late DateTime _due = _day(widget.nodes.first.period.start);
  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.nodes.firstWhere((value) => value.id == _nodeId);
    return AlertDialog(
      title: const Text('新增资金需求'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _nodeId,
            items: [
              for (final value in widget.nodes)
                DropdownMenuItem(value: value.id, child: Text(value.title)),
            ],
            onChanged: (value) {
              if (value == null) return;
              setState(() {
                _nodeId = value;
                _due = _day(
                  widget.nodes.firstWhere((n) => n.id == value).period.start,
                );
              });
            },
            decoration: const InputDecoration(labelText: '支出预算'),
          ),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: '需求金额'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('需要日期'),
            subtitle: Text('${_due.year}-${_due.month}-${_due.day}'),
            onTap: () async {
              final value = await showDatePicker(
                context: context,
                initialDate: _due,
                firstDate: node.period.start,
                lastDate: node.period.end ?? DateTime(2100),
              );
              if (value != null) setState(() => _due = value);
            },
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
            if (money == null || money.cents <= 0) return;
            Navigator.pop(context, _NeedInput(_nodeId, money.cents, _due));
          },
          child: const Text('创建'),
        ),
      ],
    );
  }
}

class _AccountAmount {
  const _AccountAmount(this.id, this.cents);
  final String id;
  final int cents;
}

Future<_AccountAmount?> _askAmount({
  required BuildContext context,
  required String title,
  required int initialCents,
  required List<Account> accounts,
}) => showDialog<_AccountAmount>(
  context: context,
  builder: (_) => _AccountAmountDialog(
    title: title,
    initialCents: initialCents,
    accounts: accounts,
  ),
);

class _AccountAmountDialog extends StatefulWidget {
  const _AccountAmountDialog({
    required this.title,
    required this.initialCents,
    required this.accounts,
  });
  final String title;
  final int initialCents;
  final List<Account> accounts;
  @override
  State<_AccountAmountDialog> createState() => _AccountAmountDialogState();
}

class _AccountAmountDialogState extends State<_AccountAmountDialog> {
  late String _account = widget.accounts.first.id;
  late final _amount = TextEditingController(
    text: Money(widget.initialCents > 0 ? widget.initialCents : 0).toString(),
  );
  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _account,
          items: [
            for (final account in widget.accounts)
              DropdownMenuItem(
                value: account.id,
                child: Text(account.displayName),
              ),
          ],
          onChanged: (value) => setState(() => _account = value ?? _account),
          decoration: const InputDecoration(labelText: '账户'),
        ),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: '金额'),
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
          if (money == null || money.cents <= 0) return;
          Navigator.pop(context, _AccountAmount(_account, money.cents));
        },
        child: const Text('保存'),
      ),
    ],
  );
}

final class _CoverInput {
  const _CoverInput(this.nodeId, this.amountCents, this.expectedOn);
  final String nodeId;
  final int amountCents;
  final DateTime expectedOn;
}

class _CoverDialog extends StatefulWidget {
  const _CoverDialog({
    required this.nodes,
    required this.initialCents,
    required this.initialDay,
  });
  final List<PlanBudgetNode> nodes;
  final int initialCents;
  final DateTime initialDay;
  @override
  State<_CoverDialog> createState() => _CoverDialogState();
}

class _CoverDialogState extends State<_CoverDialog> {
  late String _node = widget.nodes.first.id;
  late final _amount = TextEditingController(
    text: Money(widget.initialCents > 0 ? widget.initialCents : 0).toString(),
  );
  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('预计收入覆盖'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _node,
          items: [
            for (final node in widget.nodes)
              DropdownMenuItem(value: node.id, child: Text(node.title)),
          ],
          onChanged: (value) => setState(() => _node = value ?? _node),
          decoration: const InputDecoration(labelText: '收入计划'),
        ),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: '覆盖金额'),
        ),
        Text(
          '按资金需求到期日之前的最早可用日安排：${widget.initialDay.year}-${widget.initialDay.month}-${widget.initialDay.day}',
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
          if (money == null || money.cents <= 0) return;
          Navigator.pop(
            context,
            _CoverInput(_node, money.cents, widget.initialDay),
          );
        },
        child: const Text('保存'),
      ),
    ],
  );
}

final class _SettlementInput {
  const _SettlementInput(this.nodeId, this.accountId, this.amountCents);
  final String nodeId;
  final String accountId;
  final int amountCents;
}

class _SettlementDialog extends StatefulWidget {
  const _SettlementDialog({
    required this.title,
    required this.nodes,
    required this.accounts,
    required this.amount,
  });
  final String title;
  final List<PlanBudgetNode> nodes;
  final List<Account> accounts;
  final int amount;
  @override
  State<_SettlementDialog> createState() => _SettlementDialogState();
}

class _SettlementDialogState extends State<_SettlementDialog> {
  late String _node = widget.nodes.first.id;
  late String _account = widget.accounts.first.id;
  final _amount = TextEditingController();
  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _node,
          items: [
            for (final node in widget.nodes)
              DropdownMenuItem(value: node.id, child: Text(node.title)),
          ],
          onChanged: (value) => setState(() => _node = value ?? _node),
          decoration: const InputDecoration(labelText: '计划'),
        ),
        DropdownButtonFormField<String>(
          initialValue: _account,
          items: [
            for (final account in widget.accounts)
              DropdownMenuItem(
                value: account.id,
                child: Text(account.displayName),
              ),
          ],
          onChanged: (value) => setState(() => _account = value ?? _account),
          decoration: const InputDecoration(labelText: '到账账户'),
        ),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: '到账金额'),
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
          if (money == null || money.cents <= 0) return;
          Navigator.pop(
            context,
            _SettlementInput(_node, _account, money.cents),
          );
        },
        child: const Text('确认到账'),
      ),
    ],
  );
}

final class _TransferInput {
  const _TransferInput(this.from, this.to, this.amountCents);
  final String from;
  final String to;
  final int amountCents;
}

class _TransferDialog extends StatefulWidget {
  const _TransferDialog({required this.accounts});
  final List<Account> accounts;
  @override
  State<_TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends State<_TransferDialog> {
  late String _from = widget.accounts[0].id;
  late String _to = widget.accounts[1].id;
  final _amount = TextEditingController();
  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('账户间划转'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _from,
          items: [
            for (final account in widget.accounts)
              DropdownMenuItem(
                value: account.id,
                child: Text(account.displayName),
              ),
          ],
          onChanged: (value) => setState(() => _from = value ?? _from),
          decoration: const InputDecoration(labelText: '转出账户'),
        ),
        DropdownButtonFormField<String>(
          initialValue: _to,
          items: [
            for (final account in widget.accounts)
              DropdownMenuItem(
                value: account.id,
                child: Text(account.displayName),
              ),
          ],
          onChanged: (value) => setState(() => _to = value ?? _to),
          decoration: const InputDecoration(labelText: '转入账户'),
        ),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: '划转金额'),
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
          if (_from == _to || money == null || money.cents <= 0) return;
          Navigator.pop(context, _TransferInput(_from, _to, money.cents));
        },
        child: const Text('划转'),
      ),
    ],
  );
}

final class _LoanInput {
  const _LoanInput({
    required this.lender,
    required this.borrower,
    required this.amountCents,
    required this.repayBy,
  });

  final String lender;
  final String borrower;
  final int amountCents;
  final DateTime repayBy;
}

class _LoanDialog extends StatefulWidget {
  const _LoanDialog({required this.nodes});
  final List<PlanBudgetNode> nodes;
  @override
  State<_LoanDialog> createState() => _LoanDialogState();
}

class _LoanDialogState extends State<_LoanDialog> {
  late String _lender = widget.nodes[0].id;
  late String _borrower = widget.nodes[1].id;
  final _amount = TextEditingController();
  late DateTime _repayBy = _day(DateTime.now().add(const Duration(days: 30)));

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('暂时借出预算容量'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _lender,
          items: [
            for (final node in widget.nodes)
              DropdownMenuItem(value: node.id, child: Text(node.title)),
          ],
          onChanged: (value) => setState(() => _lender = value ?? _lender),
          decoration: const InputDecoration(labelText: '借出计划'),
        ),
        DropdownButtonFormField<String>(
          initialValue: _borrower,
          items: [
            for (final node in widget.nodes)
              DropdownMenuItem(value: node.id, child: Text(node.title)),
          ],
          onChanged: (value) => setState(() => _borrower = value ?? _borrower),
          decoration: const InputDecoration(labelText: '借入计划'),
        ),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: '借用额度'),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('约定归还日'),
          subtitle: Text('${_repayBy.year}-${_repayBy.month}-${_repayBy.day}'),
          onTap: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: _repayBy,
              firstDate: DateTime.now(),
              lastDate: DateTime(2200),
            );
            if (picked != null) setState(() => _repayBy = picked);
          },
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
          if (_lender == _borrower || money == null || money.cents <= 0) return;
          Navigator.pop(
            context,
            _LoanInput(
              lender: _lender,
              borrower: _borrower,
              amountCents: money.cents,
              repayBy: _repayBy,
            ),
          );
        },
        child: const Text('借出'),
      ),
    ],
  );
}

Future<int?> _askSimpleAmount({
  required BuildContext context,
  required String title,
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
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: '金额'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final money = Money.tryParse(controller.text.trim());
              if (money != null && money.cents > 0) {
                Navigator.pop(dialogContext, money.cents);
              }
            },
            child: const Text('确认'),
          ),
        ],
      ),
    );
  } finally {
    controller.dispose();
  }
}

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
