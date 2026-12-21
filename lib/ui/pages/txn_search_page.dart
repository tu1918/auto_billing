import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/page_tool.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/txn_edit_sheets.dart';
import '../widgets/txn_search_filter_sheet.dart';
import '../widgets/txns_view.dart';

/// 流水搜索页：从首页右上角的搜索入口进入。
///
/// 搜索词与筛选条件共用一份 [TxnFilterController]，结果列表复用
/// [TxnsView]；首页不再放搜索栏，列表下方的滑动区域也不会被打扰。
final class TxnSearchPage extends StatefulWidget {
  const TxnSearchPage({
    super.key,
    required this.session,
    required this.now,
    this.basis = StatsBasis.economic,
    this.accountTrackingEnabled = true,
    this.onTxnTap,
    this.onSetFlow,
    this.onMergeTap,
    this.onPathTap,
    this.rowActions,
    this.onAddTxn,
    this.onImport,
  });

  final LedgerSession session;
  final DateTime now;
  final StatsBasis basis;
  final bool accountTrackingEnabled;
  final void Function(Txn txn)? onTxnTap;
  final void Function(Txn txn, FlowKind flow)? onSetFlow;
  final void Function(List<Txn> candidates)? onMergeTap;
  final void Function(List<List<String>> candidatePaths)? onPathTap;
  final TxnRowActions? rowActions;
  final VoidCallback? onAddTxn;
  final VoidCallback? onImport;

  @override
  State<TxnSearchPage> createState() => _TxnSearchPageState();
}

class _TxnSearchPageState extends State<TxnSearchPage> {
  final _filter = TxnFilterController();
  final _query = TextEditingController();

  @override
  void initState() {
    super.initState();
    _filter.addListener(_onFilterChanged);
  }

  @override
  void dispose() {
    _filter.removeListener(_onFilterChanged);
    _filter.dispose();
    _query.dispose();
    super.dispose();
  }

  void _onFilterChanged() {
    final query = _filter.filter.query;
    if (_query.text != query) {
      _query.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }
    if (mounted) setState(() {});
  }

  Future<void> _openFilterSheet() async {
    FocusScope.of(context).unfocus();
    await showTxnSearchFilterSheet(
      context,
      controller: _filter,
      categories: widget.session.view.categories,
      now: widget.now,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasQuery = _query.text.isNotEmpty;
    return Scaffold(
      key: const ValueKey('txn-search-page'),
      appBar: LedgerAppBar(
        title: TextField(
          key: const ValueKey('txn-search-field'),
          controller: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _filter.setQuery,
          style: theme.textTheme.titleMedium,
          decoration: InputDecoration(
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            disabledBorder: InputBorder.none,
            errorBorder: InputBorder.none,
            focusedErrorBorder: InputBorder.none,
            filled: false,
            isDense: true,
            contentPadding: EdgeInsets.zero,
            hintText: '搜索金额、分类、备注',
            suffixIcon: hasQuery
                ? IconButton(
                    key: const ValueKey('txn-search-clear'),
                    tooltip: '清空搜索',
                    onPressed: () => _filter.setQuery(''),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  )
                : null,
          ),
        ),
        actions: [
          PageToolbar(
            id: 'txn-search-toolbar',
            pinned: const [PageTool.filter],
            badgeCounts: {PageTool.filter: _filter.activeCount},
            onAction: (tool) {
              if (tool == PageTool.filter) unawaited(_openFilterSheet());
            },
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: TxnsView(
          view: widget.session.view,
          now: widget.now,
          basis: widget.basis,
          filterController: _filter,
          showFilters: true,
          showMonthHeaders: true,
          accountTrackingEnabled: widget.accountTrackingEnabled,
          onTxnTap: widget.onTxnTap,
          onSetFlow: widget.onSetFlow,
          onMergeTap: widget.onMergeTap,
          onPathTap: widget.onPathTap,
          rowActions: widget.rowActions,
          onAddTxn: widget.onAddTxn,
          onImport: widget.onImport,
        ),
      ),
    );
  }
}
