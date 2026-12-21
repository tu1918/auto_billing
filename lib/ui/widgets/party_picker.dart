import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/derive_party_positions.dart';
import '../../domain/model/ledger_view.dart';
import '../theme/page_themes.dart';
import './ledger_list_tile.dart';

/// 选择一个往来对象。返回名称与是否需要在选择后把它存成可复用对象。
typedef PartySelection = ({String name, bool isNew});

/// 往来对象不分待收 / 待还：同一个名字只有一条记录，方向由净额正负
/// 决定，所以选择器列出全部对象，备注里标出当前净头寸。
Future<PartySelection?> showPartyPicker(
  BuildContext context, {
  required LedgerView view,
  String? initial,
}) {
  return showLedgerModalBottomSheet<PartySelection>(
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

  String get _label => '搜索或新建往来对象';

  String get _hint => '公司 / 保险 / 个人名称';

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<({String name, String note})> get _options {
    // 登记过的对象与欠条里出现过的历史名称合并成一份列表；
    // 备注显示当前净头寸，帮助确认选的是同一个人。
    final positions = derivePartyPositions(widget.view);
    final byName = <String, String>{};
    for (final position in positions) {
      final net = switch (position.direction) {
        PartyDirection.receivable => '待收 ¥${Money(position.netCents)}',
        PartyDirection.payable => '待还 ¥${Money(-position.netCents)}',
        PartyDirection.settled => '无债',
      };
      byName[position.name] = position.note.trim().isNotEmpty
          ? position.note
          : net;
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
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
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
                  decoration: InputDecoration(
                    labelText: _label,
                    hintText: _hint,
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (value) {
                    final name = value.trim();
                    if (name.isEmpty) return;
                    final matched = options.any((o) => o.name == name);
                    Navigator.of(context).pop((name: name, isNew: !matched));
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
                            LedgerListTile(
                              key: const ValueKey('party-create'),
                              leading: const Icon(Icons.add_circle_outline),
                              title: Text('新建往来对象「$query」'),
                              onTap: () =>
                                  Navigator.of(context)
                                      .pop((name: query, isNew: true)),
                            ),
                          for (final option in options)
                            LedgerListTile(
                              key: ValueKey('party-option-${option.name}'),
                              leading: const Icon(Icons.badge_outlined),
                              title: Text(option.name),
                              subtitle: option.note.isEmpty
                                  ? null
                                  : Text(option.note),
                              onTap: () =>
                                  Navigator.of(context)
                                      .pop((name: option.name, isNew: false)),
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
