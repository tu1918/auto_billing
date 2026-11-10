import 'package:flutter/material.dart';

import '../../domain/model/draft.dart';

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
