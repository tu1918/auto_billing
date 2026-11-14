import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';

/// 账户类型的默认图标。账单不会告诉我们品牌图标，按类型给出稳定的视觉标记。
IconData accountIconOf(AccountType type) => switch (type) {
  AccountType.wechatWallet => Icons.wechat,
  AccountType.alipayWallet => Icons.account_balance_wallet_outlined,
  AccountType.bankCard => Icons.credit_card_outlined,
  AccountType.creditCard => Icons.credit_score_outlined,
  AccountType.huabei => Icons.shopping_bag_outlined,
  AccountType.investment => Icons.trending_up,
  AccountType.savingsPouch => Icons.savings_outlined,
  AccountType.cash => Icons.payments_outlined,
  AccountType.other => Icons.account_balance_outlined,
  AccountType.jdWallet => Icons.shopping_cart_outlined,
  AccountType.meituanWallet => Icons.restaurant_outlined,
  AccountType.douyinWallet => Icons.music_note_outlined,
};

String accountTypeLabel(AccountType type) => switch (type) {
  AccountType.wechatWallet => '微信零钱',
  AccountType.alipayWallet => '支付宝余额',
  AccountType.bankCard => '银行卡',
  AccountType.creditCard => '信用卡',
  AccountType.huabei => '花呗',
  AccountType.investment => '理财',
  AccountType.savingsPouch => '小荷包',
  AccountType.cash => '现金',
  AccountType.other => '其他',
  AccountType.jdWallet => '京东余额',
  AccountType.meituanWallet => '美团余额',
  AccountType.douyinWallet => '抖音余额',
};

/// 账户余额的展示口径：负债显示为欠款，其余直接显示余额。
String accountBalanceText(Account account, int cents) {
  if (account.isLiability) {
    return cents <= 0 ? '负债 ¥ ${Money(cents.abs())}' : '余额 ¥ ${Money(cents)}';
  }
  return '¥ ${Money(cents)}';
}

/// 账户卡片副标题里的状态：校准时间、理财口径与待补回。
String accountStatusText(Account account, {int pendingCents = 0}) {
  final parts = [
    if (!account.claimed)
      '未注册 · 不计入总资产'
    else
      '校准于 ${accountDateTimeText(account.openingBalanceAt)}',
    if (account.isInvestment) '现金成本口径',
    if (pendingCents > 0)
      '需要补入 ¥ ${Money(pendingCents)}'
    else if (pendingCents < 0)
      '需要补出 ¥ ${Money(-pendingCents)}',
  ];
  return parts.join(' · ');
}

String accountDateTimeText(DateTime? date) {
  if (date == null) return '未知时间';
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  final hour = date.hour.toString().padLeft(2, '0');
  final minute = date.minute.toString().padLeft(2, '0');
  return '${date.year}-$month-$day $hour:$minute';
}
