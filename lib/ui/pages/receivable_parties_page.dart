import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/parties.dart';
import '../../domain/model/receivable_party.dart';
import '../widgets/ledger_empty_state.dart';
import '../widgets/ledger_list_tile.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/ledger_dropdown.dart';

/// 待收对象维护：标记报销垫付时从这里选，也允许临时新建。
final class ReceivablePartiesPage extends StatefulWidget {
  const ReceivablePartiesPage({
    super.key,
    required this.session,
    this.onChanged,
  });

  final LedgerSession session;
  final VoidCallback? onChanged;

  @override
  State<ReceivablePartiesPage> createState() => _ReceivablePartiesPageState();
}

class _ReceivablePartiesPageState extends State<ReceivablePartiesPage> {
  late final PartyUseCase _parties = PartyUseCase(session: widget.session);
  bool _busy = false;

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      setState(() {});
      widget.onChanged?.call();
      _message(success);
    } catch (error) {
      if (mounted) _message('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<({String name, String note})?> _askName({
    required String title,
    String initial = '',
    String note = '',
  }) {
    final name = TextEditingController(text: initial);
    final noteController = TextEditingController(text: note);
    return showDialog<({String name, String note})>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              autofocus: true,
              maxLength: 20,
              decoration: const InputDecoration(labelText: '名称'),
            ),
            TextField(
              controller: noteController,
              decoration: const InputDecoration(
                labelText: '别称 / 备注',
                hintText: '可选，用来帮助搜索',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(
              dialogContext,
            ).pop((name: name.text.trim(), note: noteController.text.trim())),
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  Future<void> _add() async {
    final value = await _askName(title: '新增待收对象');
    if (value == null || value.name.isEmpty || !mounted) return;
    await _run(
      () => _parties.add(value.name, note: value.note),
      '已新增对象「${value.name}」',
    );
  }

  Future<void> _rename(ReceivableParty party) async {
    final value = await _askName(
      title: '重命名「${party.name}」',
      initial: party.name,
      note: party.note,
    );
    if (value == null ||
        value.name.isEmpty ||
        (value.name == party.name && value.note == party.note) ||
        !mounted) {
      return;
    }
    await _run(
      () => _parties.rename(
        partyId: party.id,
        name: value.name,
        note: value.note,
      ),
      '已改名为「${value.name}」',
    );
  }

  Future<void> _toggleArchived(ReceivableParty party) async {
    await _run(
      () => _parties.setArchived(partyId: party.id, archived: !party.archived),
      party.archived ? '已恢复「${party.name}」' : '已停用「${party.name}」',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final all = widget.session.view.parties.parties;
    final sorted = [
      for (final party in all)
        if (!party.archived) party,
      for (final party in all)
        if (party.archived) party,
    ];
    return Scaffold(
      appBar: LedgerAppBar(
        title: const Text('待收对象'),
        actions: [
          IconButton(
            key: const ValueKey('party-add'),
            tooltip: '新增对象',
            onPressed: _busy ? null : _add,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              '标记报销垫付时从这里选择；停用只影响选择器，已有垫付照常显示。',
              style: theme.textTheme.bodySmall,
            ),
          ),
          if (sorted.isEmpty)
            const LedgerEmptyState(
              compact: true,
              icon: Icons.badge_outlined,
              title: '还没有待收对象',
              message: '点右上角新增，或在标记垫付时临时新建。',
              padding: EdgeInsets.symmetric(vertical: 32),
            )
          else
            for (final party in sorted)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: LedgerListTile(
                  title: Text(
                    party.name,
                    style: party.archived
                        ? TextStyle(color: theme.disabledColor)
                        : null,
                  ),
                  subtitle: Text(
                    party.archived
                        ? '已停用${party.note.isEmpty ? '' : ' · ${party.note}'}'
                        : (party.note.isEmpty ? '　' : party.note),
                  ),
                  trailing: LedgerPopupMenu<String>(
                    onSelected: (action) {
                      if (action == 'rename') _rename(party);
                      if (action == 'archive') _toggleArchived(party);
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'rename', child: Text('重命名')),
                      PopupMenuItem(
                        value: 'archive',
                        child: Text(party.archived ? '恢复' : '停用'),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
