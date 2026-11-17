import 'package:flutter/material.dart';

import '../../domain/model/ledger_view.dart';

/// 选择一个待收对象。返回名称与是否需要在选择后把它存成可复用对象。
typedef PartySelection = ({String name, bool isNew});

Future<PartySelection?> showPartyPicker(
  BuildContext context, {
  required LedgerView view,
  String? initial,
}) {
  return showModalBottomSheet<PartySelection>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _PartyPickerSheet(view: view, initial: initial),
  );
}

class _PartyPickerSheet extends StatefulWidget {
  const _PartyPickerSheet({required this.view, this.initial});

  final LedgerView view;
  final String? initial;

  @override
  State<_PartyPickerSheet> createState() => _PartyPickerSheetState();
}

class _PartyPickerSheetState extends State<_PartyPickerSheet> {
  late final TextEditingController _query = TextEditingController(
    text: widget.initial ?? '',
  );

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<({String name, String note})> get _options {
    final byName = <String, String>{};
    for (final party in widget.view.parties.selectable) {
      byName[party.name] = party.note;
    }
    // 旧数据只有字符串：把已有垫付里出现过的名称也列出来，避免重打。
    for (final borrow in widget.view.borrows) {
      final name = borrow.externalParty?.trim() ?? '';
      if (name.isEmpty) continue;
      byName.putIfAbsent(name, () => '历史名称');
    }
    final query = _query.text.trim();
    return [
      for (final entry in byName.entries)
        if (query.isEmpty ||
            entry.key.contains(query) ||
            entry.value.contains(query))
          (name: entry.key, note: entry.value),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final options = _options;
    final query = _query.text.trim();
    final exact = options.any((option) => option.name == query);
    final canCreate = query.isNotEmpty && !exact;

    final media = MediaQuery.of(context);
    final maxHeight =
        (media.size.height - media.viewInsets.bottom - media.padding.bottom) *
        0.85;
    final height = maxHeight < 460 ? maxHeight : 460.0;

    return Padding(
      padding: EdgeInsets.only(
        bottom: media.viewInsets.bottom,
      ),
      child: SafeArea(
        child: SizedBox(
          height: height,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: TextField(
                  controller: _query,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: '搜索或新建待收对象',
                    hintText: '公司 / 保险 / 项目名称',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (value) {
                    final name = value.trim();
                    if (name.isEmpty) return;
                    final matched = options.any((o) => o.name == name);
                    Navigator.of(context).pop((
                      name: name,
                      isNew: !matched,
                    ));
                  },
                ),
              ),
              Expanded(
                child: options.isEmpty && !canCreate
                    ? Center(
                        child: Text(
                          '输入名称即可新建对象',
                          style: theme.textTheme.bodySmall,
                        ),
                      )
                    : ListView(
                        children: [
                          if (canCreate)
                            ListTile(
                              key: const ValueKey('party-create'),
                              leading: const Icon(Icons.add_circle_outline),
                              title: Text('新建对象「$query」'),
                              onTap: () => Navigator.of(context).pop((
                                name: query,
                                isNew: true,
                              )),
                            ),
                          for (final option in options)
                            ListTile(
                              key: ValueKey('party-option-${option.name}'),
                              leading: const Icon(Icons.badge_outlined),
                              title: Text(option.name),
                              subtitle: option.note.isEmpty
                                  ? null
                                  : Text(option.note),
                              onTap: () => Navigator.of(context).pop((
                                name: option.name,
                                isNew: false,
                              )),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
