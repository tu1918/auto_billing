import '../model/draft.dart';
import '../model/ledger_view.dart';

/// 自有资金在账户之间挪动的动词。刻意不含「转账」：
/// 「转给好友 200」是真实支出，判成内部转账会让收支同时少 200。
const _transferWords = ['提现', '转入', '转出', '还款', '充值', '定期'];

const _yieldWords = ['收益', '分红', '利息'];

const _buyWords = ['申购', '买入'];

const _sellWords = ['赎回', '卖出'];

bool _any(String text, List<String> words) =>
    words.any((word) => text.contains(word));

FlowKind classify(Txn txn) {
  if (txn.isRefunded) return FlowKind.transfer;
  if (_any(txn.description, ['退款'])) return FlowKind.transfer;
  if (_any(txn.description, _yieldWords)) return FlowKind.yieldIncome;

  final outflow = txn.direction == Direction.outflow;
  if (_any(txn.description, _buyWords)) {
    return outflow ? FlowKind.investmentOut : FlowKind.investmentIn;
  }
  if (_any(txn.description, _sellWords)) {
    return outflow ? FlowKind.investmentOut : FlowKind.investmentIn;
  }
  if (_any(txn.description, _transferWords)) return FlowKind.transfer;

  return outflow ? FlowKind.expense : FlowKind.income;
}
