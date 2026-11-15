import '../../domain/model/ledger_view.dart';

String sourceLabel(TxnSource source) => _labels[source] ?? source.name;

const _labels = <TxnSource, String>{
  TxnSource.page: '支付页面记账',
  TxnSource.notify: '通知自动记账',
  TxnSource.sms: '短信自动记账',
  TxnSource.csv: '账单导入',
  TxnSource.pouch: '小荷包导入',
  TxnSource.marketplace: '平台订单',
  TxnSource.manual: '手动记账',
};

/// 只影响列表里的显示顺序，不参与合并或去重。
const _displayRanks = <TxnSource, int>{
  TxnSource.manual: 60,
  TxnSource.csv: 50,
  TxnSource.page: 40,
  TxnSource.notify: 30,
  TxnSource.sms: 20,
  TxnSource.pouch: 10,
  TxnSource.marketplace: 10,
};

int sourceDisplayRank(TxnSource source) => _displayRanks[source] ?? 0;

const _visibleSourceCount = 3;

/// 按显示优先级降序排列，不折叠。
String fullSourcesLabel(Set<TxnSource> sources) =>
    _orderedSources(sources).map(sourceLabel).join('+');

/// 按显示优先级降序排列，超过三条的来源折叠成 `+N`。
String sourcesLabel(Set<TxnSource> sources) {
  if (sources.isEmpty) return '';
  final ordered = _orderedSources(sources);
  final hidden = ordered.length - _visibleSourceCount;
  return [
    ...ordered.take(_visibleSourceCount).map(sourceLabel),
    if (hidden > 0) '$hidden',
  ].join('+');
}

List<TxnSource> _orderedSources(Set<TxnSource> sources) =>
    sources.toList()..sort((a, b) {
      final byRank = sourceDisplayRank(b).compareTo(sourceDisplayRank(a));
      return byRank != 0 ? byRank : a.index.compareTo(b.index);
    });
