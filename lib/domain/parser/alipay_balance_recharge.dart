const _balanceRechargeWords = ['余额充值', '充值到余额', '充值至余额', '充值成功'];

/// 话费、油卡等商户充值会消耗资金，只有余额充值才是账户间转移。
const _externalRechargeWords = [
  '话费',
  '流量',
  '加油',
  '油卡',
  '交通卡',
  '公交卡',
  '游戏',
  '会员',
  '电费',
  '水费',
  '燃气',
  '宽带',
];

bool isAlipayBalanceRecharge(String text) =>
    _balanceRechargeWords.any(text.contains) &&
    !_externalRechargeWords.any(text.contains);
