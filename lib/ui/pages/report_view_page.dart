// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../application/session/ledger_session.dart';
import '../../application/usecases/edit_txn.dart';
import '../../domain/model/page_tool.dart';
import '../account_tracking_scope.dart';
import '../txn_filter.dart';
import '../widgets/ledger_app_bar.dart';
import '../widgets/page_toolbar.dart';
import '../widgets/txn_filter_panel.dart';
import 'report_page.dart';

/// 报表页：从首页右上角的「报表」独立入口进入。
///
/// 报表自己持有筛选条件（时间、平台、类目），不再依赖流水页的筛选状态。
final class ReportViewPage extends StatefulWidget {
  const ReportViewPage({
    super.key,
    required this.session,
    this.editTxn,
    this.accountTrackingEnabled = true,
  });

  final LedgerSession session;
  final EditTxnUseCase? editTxn;
  final bool accountTrackingEnabled;

  @override
  State<ReportViewPage> createState() => _ReportViewPageState();
}

class _ReportViewPageState extends State<ReportViewPage> {
  /// 报表单位固定为月：进入报表页默认先看本月，仍可在筛选里换时间范围。
  final _filter = TxnFilterController(
    initialFilter: const TxnFilter(preset: TxnRangePreset.thisMonth),
  );

  /// 展示内容（趋势 / 类目占比 / 账户占比），由顶栏更多菜单切换。
  ReportSections _sections = const ReportSections();

  @override
  void initState() {
    super.initState();
    _filter.addListener(_onFilterChanged);
  }

  @override
  void dispose() {
    _filter.removeListener(_onFilterChanged);
    _filter.dispose();
    super.dispose();
  }

  void _onFilterChanged() {
    if (mounted) setState(() {});
  }

  Widget _filterPanel(BuildContext context, VoidCallback close) =>
      TxnFilterPanel(
        controller: _filter,
        categories: widget.session.view.categories,
        now: widget.session.now,
        onClose: close,
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const ValueKey('report-view-page'),
      appBar: LedgerAppBar(
        title: const Text('报表'),
        actions: [
          PageToolbar(
            id: 'report-toolbar',
            pinned: const [PageTool.filter],
            badgeCounts: {PageTool.filter: _filter.activeCount},
            menuActions: [
              PageToolMenuItem(
                key: const ValueKey('report-section-trend'),
                label: '趋势折线图',
                icon: Icons.show_chart_rounded,
                checked: _sections.trend,
                onTap: () => setState(
                  () => _sections = _sections.copyWith(trend: !_sections.trend),
                ),
              ),
              PageToolMenuItem(
                key: const ValueKey('report-section-category'),
                label: '类目占比',
                icon: Icons.pie_chart_outline_rounded,
                checked: _sections.categoryPie,
                onTap: () => setState(
                  () => _sections = _sections.copyWith(
                    categoryPie: !_sections.categoryPie,
                  ),
                ),
              ),
              PageToolMenuItem(
                key: const ValueKey('report-section-account'),
                label: '账户占比',
                icon: Icons.account_balance_wallet_outlined,
                checked: _sections.accountPie,
                onTap: () => setState(
                  () => _sections = _sections.copyWith(
                    accountPie: !_sections.accountPie,
                  ),
                ),
              ),
            ],
            popoverItem: PageTool.filter,
            popoverContentBuilder: _filterPanel,
          ),
        ],
      ),
      body: AccountTrackingScope(
        enabled: widget.accountTrackingEnabled,
        child: TxnFilterScope(
          filter: _filter.filter,
          now: widget.session.now,
          categories: widget.session.view.categories,
          child: ReportPage(
            session: widget.session,
            editTxn: widget.editTxn,
            sections: _sections,
          ),
        ),
      ),
    );
  }
}
