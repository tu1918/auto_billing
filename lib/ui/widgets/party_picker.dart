import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/party.dart';
import '../theme/page_themes.dart';
import './ledger_list_tile.dart';

/// 选择一个往来对象。返回名称与是否需要在选择后把它存成可复用对象。
typedef PartySelection = ({String name, bool isNew});

/// 选对象时按方向分流：待还入口只列待还对象，待收入口只列待收对象。
/// 同一个公司在两个方向可以各有一条记录，互不打扰。
Future<PartySelection?> showPartyPicker(
  BuildContext context, {
  required LedgerView view,
  String? initial,
  PartyKind kind = PartyKind.receivable,
}) {
  return showLedgerModalBottomSheet<PartySelection>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _PartyPickerSheet(view: view, initial: initial, kind: kind),
  );
}

class _PartyPickerSheet extends StatefulWidget {
  const _PartyPickerSheet({
    required this.view,
    this.initial,
    this.kind = PartyKind.receivable,
  });

  final LedgerView view;
  final String? initial;
  final PartyKind kind;

  @override
  State<_PartyPickerSheet> createState() => _PartyPickerSheetState();
}

class _PartyPickerSheetState extends State<_PartyPickerSheet> {
  late final TextEditingController _query = TextEditingController(
    text: widget.initial ?? '',
  );

  bool get _payable => widget.kind == PartyKind.payable;

  String get _label => _payable ? '搜索或新建待还对象' : '搜索或新建待收对象';

  String get _hint => _payable ? '银行 / 公司 / 个人名称' : '公司 / 保险 / 项目名称';

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<({String name, String note})> get _options {
    final byName = <String, String>{};
    for (final party in widget.view.parties.selectableOf(widget.kind)) {
      byName[party.name] = party.note;
    }
    // 旧数据只有字符串：把已有往来里出现过的名称也列出来，避免重打。
    // 只列当前方向的名字，待还对象不会出现在待收选择器里。
    for (final borrow in widget.view.borrows) {
      if (!_payable && !borrow.isExternalReceivable) continue;
      if (_payable && !borrow.isPayable) continue;
      final name = borrow.externalParty?.trim() ?? '';
      if (name.isEmpty) continue;
      final outstanding = borrow.outstandingCents;
      byName.putIfAbsent(
        name,
        () => outstanding > 0
            ? '待${_payable ? '还' : '收'} ¥${Money(outstanding)}'
            : '历史名称',
      );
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
                              title: Text(
                                '新建${_payable ? '待还' : '待收'}对象「$query」',
                              ),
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
