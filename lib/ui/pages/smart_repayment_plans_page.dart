// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/smart_repayment_plans.dart';
import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/smart_repayment_plan.dart';
import '../account_tracking_scope.dart';
import '../theme/ledger_theme.dart';
import '../theme/page_themes.dart';
import '../widgets/ledger_form_dialog.dart';
import '../widgets/ledger_glass_button.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';
import 'smart_repayment_occurrence_page.dart';

/// 规划页里的智能还款计划入口。
///
/// 页面刻意不出现“负债账户”“账户余额”等词：内部核算对象对用户不可见，
/// 用户管理的是会按账单周期自动归集消费并安排还款的智能计划。
final class SmartRepaymentPlansPage extends StatefulWidget {
  const SmartRepaymentPlansPage({
    super.key,
    required this.session,
    this.initialProfileId,
    this.onChanged,
  });

  final LedgerSession session;
  final String? initialProfileId;
  final VoidCallback? onChanged;

  @override
  State<SmartRepaymentPlansPage> createState() =>
      _SmartRepaymentPlansPageState();
}

class _SmartRepaymentPlansPageState extends State<SmartRepaymentPlansPage> {
  bool _busy = false;
  String? _linkedAccountId;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      setState(() {});
      widget.onChanged?.call();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存失败：$error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editProfile([SmartRepaymentPlanProfile? profile]) async {
    _linkedAccountId = null;
    final title = TextEditingController(text: profile?.title ?? '');
    final statement = TextEditingController(
      text: profile?.statementDay?.toString() ?? '',
    );
    final due = TextEditingController(text: profile?.dueDay?.toString() ?? '');
    var handlerId = profile?.handlerId ?? defaultStatementCutoffRuleId;
    final saved = await showLedgerDialog<bool>(
      context: context,
      builder: (dialogContext) => LedgerFormDialog(
        title: Text(profile == null ? '新建智能还款计划' : '设置智能还款计划'),
        confirmLabel: '保存',
        onConfirm: () => Navigator.of(dialogContext).pop(true),
        child: StatefulBuilder(
          builder: (context, setDialogState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('smart-repayment-title'),
                controller: title,
                enabled: !(profile?.builtIn ?? false),
                decoration: const InputDecoration(
                  labelText: '计划名称',
                  hintText: '例如 招商银行信用卡',
                ),
              ),
              if (profile == null) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  key: const ValueKey('smart-repayment-account'),
                  initialValue: _linkedAccountId,
                  decoration: const InputDecoration(
                    labelText: '关联信用卡（可选）',
                    helperText: '选择后这张卡的消费会自动归入计划',
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('先不关联已有卡'),
                    ),
                    for (final account in widget.session.view.accounts)
                      if (!account.deleted &&
                          account.type == AccountType.creditCard)
                        DropdownMenuItem<String?>(
                          value: account.id,
                          enabled: !widget.session.smartRepaymentPlans.profiles
                              .any(
                                (item) =>
                                    !item.archived &&
                                    item.accountId == account.id,
                              ),
                          child: Text(account.displayName),
                        ),
                  ],
                  onChanged: (value) =>
                      setDialogState(() => _linkedAccountId = value),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('smart-repayment-statement-day'),
                      controller: statement,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '出账日',
                        hintText: '可留空',
                        suffixText: '日',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('smart-repayment-due-day'),
                      controller: due,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '还款日',
                        hintText: '可留空',
                        suffixText: '日',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: handlerId,
                // 选项文案比下拉默认宽度长，展开铺满同时单行截断，避免溢出。
                isExpanded: true,
                decoration: const InputDecoration(labelText: '出账日归期'),
                items: const [
                  DropdownMenuItem(
                    value: defaultStatementCutoffRuleId,
                    child: Text(
                      '出账日当天计入下期（默认）',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: currentCycleStatementCutoffRuleId,
                    child: Text('出账日当天计入当期', overflow: TextOverflow.ellipsis),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(() => handlerId = value);
                  }
                },
              ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '发行机构的规则不同，可以通过注册表接入专属处理逻辑。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved != true || !mounted) return;
    await _run(
      () => SmartRepaymentPlanUseCase(session: widget.session).configure(
        profileId: profile?.id,
        title: profile?.builtIn == true ? profile!.title : title.text,
        statementDay: _optionalDay(statement.text),
        dueDay: _optionalDay(due.text),
        handlerId: handlerId,
        accountId: _linkedAccountId,
      ),
    );
  }

  Future<void> _archiveProfile(SmartRepaymentPlanProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('停用这个还款计划？'),
        content: Text('「${profile.title}」会从计划和选择器中移除，历史流水与已还记录保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey('smart-repayment-archive-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('停用'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final plans = SmartRepaymentPlanUseCase(session: widget.session);
    await _run(() => plans.archive(profile.id));
  }

  /// 期次详情：消费来源、还款流水与手动改期都在这里。
  Future<void> _openOccurrence(SmartRepaymentOccurrence occurrence) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => SmartRepaymentOccurrencePage(
          session: widget.session,
          occurrenceId: occurrence.id,
          onChanged: widget.onChanged,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call();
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
                  helperText: '当前剩余应还 ¥ ${Money(occurrence.remainingCents)}',
                ),
              ),
              if (funds.isNotEmpty) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<String?>(
                  initialValue: fundingId,
                  decoration: const InputDecoration(labelText: '从哪个资金账户还'),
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
                  onChanged: (value) {
                    setDialogState(() => fundingId = value);
                  },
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请输入正确的还款金额')));
      return;
    }
    await _run(
      () => SmartRepaymentPlanUseCase(session: widget.session).recordRepayment(
        occurrenceId: occurrence.id,
        amountCents: money.cents,
        fundingAccountId: fundingId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.session.smartRepaymentPlans;
    final active = view.profiles.where((profile) => !profile.archived).toList();
    final focusedId = widget.initialProfileId;
    final profiles = focusedId == null
        ? active
        : active.where((profile) => profile.id == focusedId).toList();
    final single = focusedId != null && profiles.length == 1
        ? profiles.first
        : null;
    final theme = Theme.of(context);
    final pagePadding = context.ledgerSpacing.pagePadding;
    return LedgerPageShell(
      title: single?.title ?? '智能还款计划',
      toolbar: focusedId != null
          ? null
          : LedgerGlassButton(
              key: const ValueKey('smart-repayment-add'),
              width: PageToolbar.itemExtentOf(context),
              height: PageToolbar.itemExtentOf(context),
              tooltip: '新建智能还款计划',
              semanticLabel: '新建智能还款计划',
              onPressed: _busy ? null : () => _editProfile(),
              child: const Icon(Icons.add),
            ),
      body: (context, contentTopInset) => profiles.isEmpty
          ? Padding(
              padding: EdgeInsets.fromLTRB(
                pagePadding,
                contentTopInset + 24,
                pagePadding,
                LedgerPageShell.bottomInsetOf(context),
              ),
              child: Column(
                children: [
                  Icon(
                    focusedId == null
                        ? Icons.event_repeat_outlined
                        : Icons.search_off_rounded,
                    size: 40,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(focusedId == null ? '还没有还款计划' : '找不到这个还款计划'),
                  if (focusedId == null) ...[
                    const SizedBox(height: 6),
                    Text(
                      '先创建计划并设置账期；可以关联不同信用卡，分别归集消费和记录还款。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            )
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(
                pagePadding,
                contentTopInset + 12,
                pagePadding,
                LedgerPageShell.bottomInsetOf(context),
              ),
              itemCount: profiles.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final profile = profiles[index];
                final occurrences = view.occurrencesOf(profile.id).toList();
                final linkedAccountName = widget.session.view.accounts
                    .where((account) => account.id == profile.accountId)
                    .firstOrNull
                    ?.displayName;
                return LedgerGlassCard(
                  key: ValueKey('smart-repayment-plan-${profile.id}'),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                profile.title,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            IconButton(
                              key: ValueKey(
                                'smart-repayment-edit-${profile.id}',
                              ),
                              tooltip: '设置账期',
                              onPressed: _busy
                                  ? null
                                  : () => _editProfile(profile),
                              icon: const Icon(Icons.tune),
                            ),
                            IconButton(
                              key: ValueKey(
                                'smart-repayment-archive-${profile.id}',
                              ),
                              tooltip: '停用计划',
                              onPressed: _busy
                                  ? null
                                  : () => _archiveProfile(profile),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                        Text(_scheduleText(profile)),
                        if (linkedAccountName != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            '关联信用卡：$linkedAccountName',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                        if (occurrences.isEmpty) ...[
                          const SizedBox(height: 12),
                          Text(
                            '目前没有待还金额',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                        for (final occurrence in occurrences) ...[
                          const Divider(height: 24),
                          InkWell(
                            key: ValueKey(
                              'smart-repayment-open-${occurrence.id}',
                            ),
                            borderRadius: context.ledgerShapes.circular(8),
                            onTap: () => _openOccurrence(occurrence),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        occurrence.isSettled
                                            ? '已结清 ¥ ${Money(occurrence.totalCents)}'
                                            : '应还 ¥ ${Money(occurrence.remainingCents)}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall,
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        _occurrenceText(occurrence),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                if (!occurrence.isSettled)
                                  TextButton(
                                    key: ValueKey(
                                      'smart-repayment-pay-${occurrence.id}',
                                    ),
                                    onPressed: _busy
                                        ? null
                                        : () => _repay(occurrence),
                                    child: const Text('记还款'),
                                  )
                                else
                                  const Icon(Icons.chevron_right, size: 20),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

int? _optionalDay(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final day = int.tryParse(text);
  if (day == null || day < 1 || day > 31) {
    throw ArgumentError('日期需要填写每月 1 至 31 日');
  }
  return day;
}

String _scheduleText(SmartRepaymentPlanProfile profile) {
  final statement = profile.statementDay == null
      ? '出账日未设置'
      : '每月 ${profile.statementDay} 日出账';
  final due = profile.dueDay == null ? '还款日未设置' : '每月 ${profile.dueDay} 日还款';
  return '$statement · $due';
}

String _occurrenceText(SmartRepaymentOccurrence occurrence) {
  final due = occurrence.dueDate;
  final dueText = due == null ? '还款日未设置' : '${due.month}月${due.day}日应还';
  final phase = switch (occurrence.state) {
    SmartRepaymentOccurrenceState.accumulating => '正在累计',
    SmartRepaymentOccurrenceState.frozen => '已出账并冻结',
    SmartRepaymentOccurrenceState.overdue => '已逾期',
    SmartRepaymentOccurrenceState.settled => '已结清',
  };
  return '$dueText · $phase';
}
