// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/parties.dart';
import '../../application/usecases/smart_repayment_plans.dart';
import '../../domain/model/smart_repayment_plan.dart';
import '../theme/ledger_theme.dart';
import '../widgets/ledger_dropdown.dart';
import '../widgets/ledger_glass_button.dart';
import '../widgets/ledger_glass_card.dart';
import '../widgets/ledger_page_shell.dart';
import '../widgets/page_toolbar.dart';

/// 新增对象：普通往来对象，或从内置债务账户里选一种创建智能还款计划。
///
/// 内置债务账户（花呗 / 抖音月付 / 京东白条 / 信用卡）各自对应一个智能还款
/// 计划；信用卡允许多张，用卡号后四位区分。
final class PartyCreatePage extends StatefulWidget {
  const PartyCreatePage({super.key, required this.session});

  final LedgerSession session;

  @override
  State<PartyCreatePage> createState() => _PartyCreatePageState();
}

class _PartyCreatePageState extends State<PartyCreatePage> {
  static const _plainKind = 'plain';

  final _nameController = TextEditingController();
  final _noteController = TextEditingController();
  final _last4Controller = TextEditingController();
  final _statementController = TextEditingController();
  final _dueController = TextEditingController();
  String _kind = _plainKind;
  String _handlerId = defaultStatementCutoffRuleId;
  bool _busy = false;

  @override
  void dispose() {
    _nameController.dispose();
    _noteController.dispose();
    _last4Controller.dispose();
    _statementController.dispose();
    _dueController.dispose();
    super.dispose();
  }

  bool _isTaken(SmartRepaymentPlanProfile template) => widget
      .session
      .smartRepaymentPlans
      .profiles
      .any((profile) => !profile.archived && profile.id == template.id);

  int? _parseDay(String raw, String label) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final day = int.tryParse(text);
    if (day == null || day < 1 || day > 31) {
      throw ArgumentError('$label需要填写每月 1 至 31 日');
    }
    return day;
  }

  Future<String> _createBuiltIn(SmartRepaymentPlanProfile template) async {
    final profiles = widget.session.smartRepaymentPlans.profiles;
    final isCreditCard = template.id == creditCardRepaymentPlanId;
    var title = template.title;
    String? profileId = template.id;
    if (isCreditCard) {
      final last4 = _last4Controller.text.trim();
      if (!RegExp(r'^\d{4}$').hasMatch(last4)) {
        throw ArgumentError('请填写信用卡卡号后四位');
      }
      title = '信用卡($last4)';
      profileId = null;
      if (profiles.any(
        (profile) => !profile.archived && profile.title == title,
      )) {
        throw ArgumentError('尾号 $last4 的信用卡已经存在');
      }
    } else if (_isTaken(template)) {
      throw ArgumentError('${template.title}已经存在');
    }
    final statementDay = _parseDay(_statementController.text, '出账日');
    final dueDay = _parseDay(_dueController.text, '还款日');
    await SmartRepaymentPlanUseCase(session: widget.session).configure(
      profileId: profileId,
      providerId: isCreditCard ? template.providerId : null,
      title: title,
      statementDay: statementDay,
      dueDay: dueDay,
      handlerId: _handlerId,
    );
    return title;
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final template = builtInSmartRepaymentPlanProfileById(_kind);
      final String created;
      if (template == null) {
        final name = _nameController.text.trim();
        if (name.isEmpty) throw ArgumentError('对象名称不能为空');
        await PartyUseCase(session: widget.session)
            .add(name, note: _noteController.text.trim());
        created = name;
      } else {
        created = await _createBuiltIn(template);
      }
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } catch (error) {
      if (!mounted) return;
      final message = error is ArgumentError ? '${error.message}' : '$error';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<Widget> _plainFields(ThemeData theme) => [
    TextField(
      key: const ValueKey('party-name-field'),
      controller: _nameController,
      autofocus: true,
      maxLength: 20,
      decoration: const InputDecoration(labelText: '对象名称'),
    ),
    TextField(
      key: const ValueKey('party-note-field'),
      controller: _noteController,
      maxLength: 40,
      decoration: const InputDecoration(labelText: '备注（可选）'),
    ),
    Text(
      '普通往来对象用名称区分；需要按账单周期管理还款时，从上面的内置债务账户里选一种。',
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    ),
  ];

  String _creditCardTitle() {
    final last4 = _last4Controller.text.trim();
    return last4.isEmpty ? '信用卡' : '信用卡($last4)';
  }

  List<Widget> _builtInFields(
    ThemeData theme,
    SmartRepaymentPlanProfile template,
  ) {
    final isCreditCard = template.id == creditCardRepaymentPlanId;
    return [
      if (isCreditCard) ...[
        TextField(
          key: const ValueKey('party-card-last4-field'),
          controller: _last4Controller,
          autofocus: true,
          maxLength: 4,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(4),
          ],
          decoration: const InputDecoration(
            labelText: '卡号后四位',
            hintText: '例如 1234',
            helperText: '多张信用卡按卡号后四位区分',
          ),
          onChanged: (_) => setState(() {}),
        ),
        Text('对象名称：${_creditCardTitle()}', style: theme.textTheme.titleSmall),
      ] else
        Text('内置债务账户：${template.title}', style: theme.textTheme.titleSmall),
      const SizedBox(height: 12),
      Text('还款账期（可稍后再设）', style: theme.textTheme.titleSmall),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('party-statement-day-field'),
              controller: _statementController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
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
              key: const ValueKey('party-due-day-field'),
              controller: _dueController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: '还款日',
                hintText: '可留空',
                suffixText: '日',
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      LedgerSelect<String>(
        controlKey: const ValueKey('party-cutoff-rule'),
        initialValue: _handlerId,
        decoration: const InputDecoration(labelText: '出账日归期'),
        items: const [
          LedgerSelectItem(
            value: defaultStatementCutoffRuleId,
            label: '出账日当天计入下期（默认）',
          ),
          LedgerSelectItem(
            value: currentCycleStatementCutoffRuleId,
            label: '出账日当天计入当期',
          ),
        ],
        onChanged: (value) {
          if (value != null) setState(() => _handlerId = value);
        },
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selectedTemplate = builtInSmartRepaymentPlanProfileById(_kind);
    final extent = PageToolbar.itemExtentOf(context);
    return LedgerPageShell(
      title: '新增对象',
      toolbar: LedgerGlassButton(
        key: const ValueKey('party-create-save'),
        onPressed: _busy ? null : _save,
        height: extent,
        semanticLabel: '保存',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(_busy ? '保存中' : '保存'),
        ),
      ),
      body: (context, contentTopInset) => ListView(
        padding: EdgeInsets.fromLTRB(
          context.ledgerSpacing.pagePadding,
          contentTopInset + 12,
          context.ledgerSpacing.pagePadding,
          LedgerPageShell.bottomInsetOf(context),
        ),
        children: [
          LedgerGlassCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LedgerSelect<String>(
                    controlKey: const ValueKey('party-kind-field'),
                    initialValue: _kind,
                    decoration: const InputDecoration(labelText: '对象类型'),
                    items: [
                      const LedgerSelectItem(value: _plainKind, label: '普通对象'),
                      for (final template in builtInSmartRepaymentPlanProfiles)
                        LedgerSelectItem(
                          value: template.id,
                          label:
                              _isTaken(template) &&
                                  template.id != creditCardRepaymentPlanId
                              ? '${template.title}（已创建）'
                              : template.title,
                          enabled:
                              template.id == creditCardRepaymentPlanId ||
                              !_isTaken(template),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _kind = value);
                    },
                  ),
                  const SizedBox(height: 12),
                  if (selectedTemplate == null)
                    ..._plainFields(theme)
                  else
                    ..._builtInFields(theme, selectedTemplate),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
