// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/smart_repayment_plans.dart';
import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/smart_repayment_plan.dart';
import '../account_tracking_scope.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/txn_detail_sheet.dart';

/// 智能还款计划的一期详情：这期的钱从哪些消费来、还过哪些款、
/// 影响收支规划的时间区间，以及把某笔消费改到别的账期。
final class SmartRepaymentOccurrencePage extends StatefulWidget {
  const SmartRepaymentOccurrencePage({
    super.key,
    required this.session,
    required this.occurrenceId,
    this.onChanged,
  });

  final LedgerSession session;
  final String occurrenceId;
  final VoidCallback? onChanged;

  @override
  State<SmartRepaymentOccurrencePage> createState() =>
      _SmartRepaymentOccurrencePageState();
}

class _SmartRepaymentOccurrencePageState
    extends State<SmartRepaymentOccurrencePage> {
  bool _busy = false;

  SmartRepaymentPlanUseCase get _plans =>
      SmartRepaymentPlanUseCase(session: widget.session);

  SmartRepaymentOccurrence? get _occurrence => widget
      .session
      .smartRepaymentPlans
      .occurrences
      .where((item) => item.id == widget.occurrenceId)
      .firstOrNull;

  void _refresh() {
    if (mounted) setState(() {});
    widget.onChanged?.call();
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  String _dateText(DateTime at) =>
      '${at.year}-${at.month.toString().padLeft(2, '0')}-'
      '${at.day.toString().padLeft(2, '0')}';

  String _shortDay(DateTime at) =>
      '${at.month}月${at.day}日';

  /// 资金转移在流水层的两条腿：out 是资金池流出，in 是负债账户流入。
  /// 核销待入账写进来的还款直接引用那条流水本身，不再包一层资金转移。
  Txn? _fundingLegOf(SmartRepaymentPayment payment) {
    final transferId = payment.transferId;
    if (transferId == null) return null;
    final txns = widget.session.view.txnsOf();
    return txns
            .where(
              (txn) =>
                  txn.id == transferId || txn.id == 'transfer:$transferId:out',
            )
            .firstOrNull ??
        txns
            .where(
              (txn) =>
                  txn.id == 'transfer:$transferId:in' ||
                  txn.id == 'transferMark:$transferId:other',
            )
            .firstOrNull;
  }

  Future<void> _openTxn(Txn txn) async {
    await showTxnDetailSheet(
      context,
      txn: txn,
      view: widget.session.view,
    );
    if (mounted) setState(() {});
  }

  /// 手动改期：列出现有账期、恢复自动归期与自定义日期三个入口。
  Future<void> _moveCharge(Txn txn) async {
    final occurrence = _occurrence;
    if (occurrence == null || _busy) return;
    final profile = widget.session.smartRepaymentPlans.profileById(
      occurrence.profileId,
    );
    if (profile == null) return;
    final periods = <DateTime?>{
      for (final item in widget.session.smartRepaymentPlans.occurrencesOf(
        occurrence.profileId,
      ))
        item.statementDate,
    }.toList()
      ..sort((a, b) {
        if (a == null && b == null) return 0;
        if (a == null) return 1;
        if (b == null) return -1;
        return a.compareTo(b);
      });
    final picked = await showLedgerDialog<DateTime?>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('把 ${_dateText(txn.occurredAt)} 的消费改到哪期？'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                key: const ValueKey('charge-move-auto'),
                title: const Text('按交易时间自动归期'),
                subtitle: Text(
                  profile.statementDay == null
                      ? '未设置出账日，自动归期会落在未定账期'
                      : '每月 ${profile.statementDay} 日出账',
                ),
                onTap: () => Navigator.of(dialogContext).pop(_autoStatement),
              ),
              for (final period in periods)
                ListTile(
                  key: ValueKey(
                    'charge-move-${period?.toIso8601String() ?? 'undated'}',
                  ),
                  title: Text(
                    period == null ? '未定账期' : '${_dateText(period)} 出账',
                  ),
                  onTap: () => Navigator.of(dialogContext).pop(period),
                ),
              ListTile(
                key: const ValueKey('charge-move-custom'),
                title: const Text('自定义出账日…'),
                onTap: () => Navigator.of(dialogContext).pop(_pickCustom),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    DateTime? statementDate = picked;
    if (identical(picked, _pickCustom)) {
      final day = await showDatePicker(
        context: context,
        initialDate: txn.occurredAt,
        firstDate: DateTime(2000),
        lastDate: widget.session.now.add(const Duration(days: 3650)),
        helpText: '选择目标账期里的任意一天',
      );
      if (day == null || !mounted) return;
      statementDate = _statementDateFor(day, profile);
    } else if (identical(picked, _autoStatement)) {
      statementDate = _statementDateFor(txn.occurredAt, profile);
    }
    setState(() => _busy = true);
    try {
      await _plans.moveCharge(
        txnId: txn.id,
        profileId: occurrence.profileId,
        statementDate: statementDate,
      );
      if (!mounted) return;
      _refresh();
      _message('已调整账期');
    } catch (error) {
      if (mounted) _message('调整失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 与派生层同一套账期算法：按目标日算出它落在哪个出账日。
  DateTime? _statementDateFor(
    DateTime day,
    SmartRepaymentPlanProfile profile,
  ) {
    final statementDay = profile.statementDay;
    if (statementDay == null) return null;
    final handler = widget.session.repaymentRuleRegistry.contains(
      profile.handlerId,
    )
        ? widget.session.repaymentRuleRegistry.require(profile.handlerId)
        : widget.session.repaymentRuleRegistry.require(
            defaultStatementCutoffRuleId,
          );
    final statement = handler.statementDateFor(day, statementDay);
    return DateTime(statement.year, statement.month, statement.day);
  }

  Future<void> _repay(SmartRepaymentOccurrence occurrence) async {
    final amount = TextEditingController(
      text: (occurrence.remainingCents / 100).toStringAsFixed(2),
    );
    String? fundingId;
    final accountTrackingEnabled = AccountTrackingScope.enabledOf(
      context,
      fallback: widget.session.config.accountTrackingEnabled,
    );
    final funds = accountTrackingEnabled
        ? widget.session.view.accounts
              .where(
                (account) =>
                    !account.deleted &&
                    account.claimed &&
                    account.kind == AccountKind.funds,
              )
              .toList()
        : const <Account>[];
    final confirmed = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: Text('记一笔${occurrence.title}还款'),
        confirmLabel: '记还款',
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: StatefulBuilder(
          builder: (context, setDialogState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('smart-repayment-amount'),
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: '还款金额',
                  prefixText: '¥ ',
                  helperText:
                      '当前剩余应还 ¥ ${Money(occurrence.remainingCents)}',
                ),
              ),
              if (funds.isNotEmpty) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<String?>(
                  initialValue: fundingId,
                  decoration: const InputDecoration(
                    labelText: '从哪个资金账户还',
                  ),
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
                  onChanged: (value) =>
                      setDialogState(() => fundingId = value),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final money = Money.tryParse(amount.text);
    if (money == null || money.cents <= 0) {
      _message('还款金额需要大于 0');
      return;
    }
    setState(() => _busy = true);
    try {
      await _plans.recordRepayment(
        occurrenceId: occurrence.id,
        amountCents: money.cents,
        fundingAccountId: fundingId,
      );
      if (!mounted) return;
      _refresh();
      _message('已记还款');
    } catch (error) {
      if (mounted) _message('记还款失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final occurrence = _occurrence;
    if (occurrence == null) {
      return Scaffold(
        appBar: LedgerAppBar(title: const Text('还款计划期次')),
        body: const Center(child: Text('这一期已经不存在了')),
      );
    }
    final profile = widget.session.smartRepaymentPlans.profileById(
      occurrence.profileId,
    );
    final txnsById = {
      for (final txn in widget.session.view.txnsOf()) txn.id: txn,
    };
    final charges = [
      for (final id in occurrence.chargeTxnIds)
        if (txnsById[id] != null) txnsById[id]!,
    ]..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    final settle = occurrence.expectedSettleDate;
    final phase = switch (occurrence.state) {
      SmartRepaymentOccurrenceState.accumulating => '正在累计',
      SmartRepaymentOccurrenceState.frozen => '已出账',
      SmartRepaymentOccurrenceState.overdue => '已逾期',
      SmartRepaymentOccurrenceState.settled => '已结清',
    };

    return Scaffold(
      appBar: LedgerAppBar(
        title: Text(
          occurrence.statementDate == null
              ? '${occurrence.title} · 未定账期'
              : '${occurrence.title} · '
                    '${_dateText(occurrence.statementDate!)} 出账',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          if (_busy) const LinearProgressIndicator(),
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('剩余应还', style: theme.textTheme.labelLarge),
                  const SizedBox(height: 4),
                  Text(
                    '¥ ${Money(occurrence.remainingCents)}',
                    key: const ValueKey('occurrence-remaining'),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      '应还 ¥ ${Money(occurrence.totalCents)}',
                      '已还 ¥ ${Money(occurrence.paidCents)}',
                      phase,
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    [
                      if (occurrence.impactStart != null)
                        '影响区间 ${_dateText(occurrence.impactStart!)} – '
                            '${settle == null ? '现在' : _dateText(settle)}',
                      if (occurrence.dueDate != null &&
                          !occurrence.isSettled)
                        '${_shortDay(occurrence.dueDate!)} 应还',
                      if (occurrence.settledAt != null)
                        '${_dateText(occurrence.settledAt!)} 实际结清',
                      if (profile?.statementDay == null) '出账日未设置',
                    ].join(' · '),
                    key: const ValueKey('occurrence-impact'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (profile?.statementDay == null) ...[
                    const SizedBox(height: 6),
                    Text(
                      '没设出账日时所有消费会落在同一个未定账期；'
                      '在计划列表里设置出账日后会按交易时间自动分期。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Text('消费来源', style: theme.textTheme.titleMedium),
              const Spacer(),
              Text('${charges.length} 笔', style: theme.textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 8),
          if (charges.isEmpty)
            Text(
              '这一期还没有消费来源。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          for (final txn in charges)
            Card(
              key: ValueKey('occurrence-charge-${txn.id}'),
              margin: const EdgeInsets.only(bottom: 8),
              child: LedgerListTile(
                leading: const Icon(Icons.shopping_bag_outlined),
                title: Text(txn.displayTitle),
                subtitle: Text(
                  [
                    _dateText(txn.occurredAt),
                    if (txn.counterparty.trim().isNotEmpty) txn.counterparty,
                  ].join(' · '),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '¥ ${Money(txn.amountCents)}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    IconButton(
                      key: ValueKey('occurrence-move-${txn.id}'),
                      tooltip: '调整期次',
                      onPressed: _busy ? null : () => _moveCharge(txn),
                      icon: const Icon(Icons.calendar_month_outlined, size: 20),
                    ),
                  ],
                ),
                onTap: _busy ? null : () => _openTxn(txn),
              ),
            ),
          const SizedBox(height: 20),
          Row(
            children: [
              Text('还款记录', style: theme.textTheme.titleMedium),
              const Spacer(),
              Text(
                '${occurrence.payments.length} 笔',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '还款对负债账户是进入的流水（冲减欠款），对资金池是指出的流水。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          if (occurrence.payments.isEmpty)
            Text(
              '这一期还没有还款记录。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          for (final payment in occurrence.payments)
            Card(
              key: ValueKey('occurrence-payment-${payment.opId}'),
              margin: const EdgeInsets.only(bottom: 8),
              child: LedgerListTile(
                leading: const Icon(Icons.payments_outlined),
                title: Text('还款 ¥ ${Money(payment.amountCents)}'),
                subtitle: Text(
                  [
                    _dateText(payment.occurredOn),
                    payment.transferId == null
                        ? '未关联资金账户'
                        : '资金池流出 → 冲减${occurrence.title}欠款',
                  ].join(' · '),
                ),
                trailing: payment.transferId == null
                    ? null
                    : const Icon(Icons.chevron_right),
                onTap: () {
                  final funding = _fundingLegOf(payment);
                  if (funding == null) {
                    _message('关联的资金转移流水不存在或已删除');
                    return;
                  }
                  _openTxn(funding);
                },
              ),
            ),
        ],
      ),
      floatingActionButton: occurrence.isSettled
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey('occurrence-repay'),
              onPressed: _busy ? null : () => _repay(occurrence),
              icon: const Icon(Icons.payments_outlined),
              label: const Text('记还款'),
            ),
    );
  }
}

/// 哨兵值：改期对话框里选「按交易时间自动归期」。
final Object _autoStatement = Object();

/// 哨兵值：改期对话框里选「自定义出账日」。
final Object _pickCustom = Object();
