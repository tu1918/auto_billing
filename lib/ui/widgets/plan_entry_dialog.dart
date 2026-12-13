// lib/ui/widgets/plan_entry_dialog.dart
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/plan.dart';
import '../theme/page_themes.dart';
import 'ledger_controls.dart';
import 'ledger_form_dialog.dart';

enum PlanEntryKind { spending, saving }

final class PlanEntryInput {
  const PlanEntryInput({
    required this.title,
    required this.kind,
    this.targetCents,
    this.startAt,
    this.endAt,
    this.sinkingMode = false,
    this.periodicSaveCents,
    this.initialSavedCents = 0,
  });

  final String title;
  final PlanEntryKind kind;
  final int? targetCents;
  final DateTime? startAt;
  final DateTime? endAt;
  final bool sinkingMode;

  /// 没有截止日的攒钱型：每月计划留存。
  final int? periodicSaveCents;

  /// 已经攒下的钱，作为第一笔逻辑留存；不动任何账户。
  final int initialSavedCents;

  bool get accumulates => kind == PlanEntryKind.saving || sinkingMode;

  PlanSpec get spec => PlanSpec(
    title: title,
    startAt: startAt,
    endAt: endAt,
    targetCents: targetCents,
    targetDirection: targetCents == null
        ? null
        : (kind == PlanEntryKind.saving
              ? PlanTargetDirection.inflow
              : PlanTargetDirection.outflow),
    sinkingMode: sinkingMode,
    periodicSaveCents: periodicSaveCents,
  );
}

Future<PlanEntryInput?> showPlanEntryDialog(
  BuildContext context, {
  required DateTime now,
}) => showLedgerDialog<PlanEntryInput>(
  context: context,
  builder: (_) => _PlanEntryDialog(now: now),
);

class _PlanEntryDialog extends StatefulWidget {
  const _PlanEntryDialog({required this.now});

  final DateTime now;

  @override
  State<_PlanEntryDialog> createState() => _PlanEntryDialogState();
}

class _PlanEntryDialogState extends State<_PlanEntryDialog> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _targetController = TextEditingController();
  final _periodicController = TextEditingController();
  final _savedController = TextEditingController();
  PlanEntryKind _kind = PlanEntryKind.saving;
  DateTime? _startAt;
  DateTime? _endAt;
  bool _sinkingMode = false;

  @override
  void dispose() {
    _titleController.dispose();
    _targetController.dispose();
    _periodicController.dispose();
    _savedController.dispose();
    super.dispose();
  }

  bool get _hasDeadline => _endAt != null;

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final targetText = _targetController.text.trim();
    final target = targetText.isEmpty ? null : Money.tryParse(targetText);
    if (_kind == PlanEntryKind.saving &&
        (target == null || target.cents <= 0)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('攒钱目标需要填写大于 0 的金额')));
      return;
    }
    if (targetText.isNotEmpty && (target == null || target.cents <= 0)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('上限金额必须大于 0')));
      return;
    }
    if (_kind == PlanEntryKind.spending &&
        _sinkingMode &&
        _startAt == null &&
        _endAt == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('提前留存需要填写开始日期或截止日期')));
      return;
    }
    final periodicText = _periodicController.text.trim();
    final periodic = periodicText.isEmpty
        ? null
        : Money.tryParse(periodicText)?.cents;
    if (_kind == PlanEntryKind.saving && !_hasDeadline && periodic == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没有截止日时，请填每月计划留存')));
      return;
    }
    final savedText = _savedController.text.trim();
    final saved = savedText.isEmpty
        ? 0
        : (Money.tryParse(savedText)?.cents ?? 0);
    if (saved < 0) return;
    if (!_accumulates && saved > 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('按期直付的规划不记录留存，请关闭或打开提前留存')));
      return;
    }
    Navigator.of(context).pop(
      PlanEntryInput(
        title: _titleController.text.trim(),
        kind: _kind,
        targetCents: target?.cents,
        startAt: _startAt,
        endAt: _endAt,
        sinkingMode: _sinkingMode,
        periodicSaveCents: _kind == PlanEntryKind.saving && !_hasDeadline
            ? periodic
            : null,
        initialSavedCents: saved,
      ),
    );
  }

  bool get _accumulates => _kind == PlanEntryKind.saving || _sinkingMode;

  @override
  Widget build(BuildContext context) {
    final isSaving = _kind == PlanEntryKind.saving;
    return LedgerFormDialog(
      title: const Text('新建专项目标'),
      confirmLabel: '保存',
      confirmKey: const ValueKey('plan-save'),
      onConfirm: _submit,
      contentWidth: 440,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const ValueKey('plan-title'),
                controller: _titleController,
                autofocus: true,
                decoration: const InputDecoration(labelText: '名称'),
                validator: (raw) => (raw ?? '').trim().isEmpty ? '请输入名称' : null,
              ),
              const SizedBox(height: 16),
              LedgerSegmentedButton<PlanEntryKind>(
                controlKey: const ValueKey('plan-kind'),
                segments: const [
                  ButtonSegment(value: PlanEntryKind.saving, label: Text('攒钱')),
                  ButtonSegment(
                    value: PlanEntryKind.spending,
                    label: Text('支出'),
                  ),
                ],
                selected: {_kind},
                onSelectionChanged: (value) =>
                    setState(() => _kind = value.single),
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const ValueKey('plan-target'),
                controller: _targetController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: isSaving ? '目标金额' : '支出上限（可不填，按成员汇总）',
                  prefixText: '¥ ',
                ),
              ),
              const SizedBox(height: 12),
              _DateField(
                label: '开始日期',
                controlKey: const ValueKey('plan-start'),
                value: _startAt,
                firstDate: DateTime(2020),
                lastDate: DateTime(2100),
                onChanged: (value) => setState(() => _startAt = value),
              ),
              const SizedBox(height: 12),
              _DateField(
                label: '截止日期（可不填）',
                controlKey: const ValueKey('plan-end'),
                value: _endAt,
                firstDate: _startAt ?? DateTime(2020),
                lastDate: DateTime(2100),
                onChanged: (value) => setState(() => _endAt = value),
              ),
              if (!isSaving) ...[
                const SizedBox(height: 8),
                LedgerSwitchListTile(
                  controlKey: const ValueKey('plan-sinking'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('提前从日常预算留存'),
                  subtitle: const Text('到花钱那天之前，每月从日常预算留出一部分'),
                  value: _sinkingMode,
                  onChanged: (value) => setState(() => _sinkingMode = value),
                ),
              ],
              if (isSaving && !_hasDeadline) ...[
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('plan-periodic'),
                  controller: _periodicController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: '每月计划留存',
                    prefixText: '¥ ',
                  ),
                ),
              ],
              if (_accumulates) ...[
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('plan-initial-saved'),
                  controller: _savedController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: '已经攒下（可选）',
                    helperText: '只记一笔逻辑留存，不动任何账户',
                    prefixText: '¥ ',
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({
    required this.label,
    required this.controlKey,
    required this.value,
    required this.firstDate,
    required this.lastDate,
    required this.onChanged,
  });

  final String label;
  final Key controlKey;
  final DateTime? value;
  final DateTime firstDate;
  final DateTime lastDate;
  final ValueChanged<DateTime?> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      key: controlKey,
      readOnly: false,
      decoration: InputDecoration(
        labelText: label,
        hintText: 'YYYY-MM-DD',
        suffixIcon: IconButton(
          icon: const Icon(Icons.calendar_today_outlined),
          onPressed: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: value ?? DateTime.now(),
              firstDate: firstDate,
              lastDate: lastDate,
            );
            onChanged(picked);
          },
        ),
      ),
      onChanged: (raw) {
        final text = raw.trim();
        if (text.isEmpty) {
          onChanged(null);
          return;
        }
        final parsed = DateTime.tryParse(text);
        if (parsed != null) onChanged(parsed);
      },
    );
  }
}

/// 选择要移入的进行中专项目标。
Future<String?> showMoveToPlanSheet(
  BuildContext context, {
  required List<Plan> openPlans,
}) => showLedgerDialog<String>(
  context: context,
  builder: (dialogContext) => LedgerFormDialog(
    title: const Text('移入专项目标'),
    confirmLabel: '关闭',
    showCancel: false,
    onConfirm: () => Navigator.of(dialogContext).pop(),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final plan in openPlans)
          ListTile(
            title: Text(plan.spec.title),
            onTap: () => Navigator.of(dialogContext).pop(plan.id),
          ),
      ],
    ),
  ),
);
