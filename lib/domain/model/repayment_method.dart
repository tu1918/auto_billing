/// 还款方式。
///
/// 金额等于实际欠款时直接核销，不需要选还款方式；只有金额小于欠款金额时
/// 才按对象支持的还款方式记录：
/// - 部分还款：只冲减本次金额，剩余欠款留在待还里；
/// - 分期：本次先核销，剩余未结金额在对象名下生成还款排期（期次）。
enum RepaymentMethod { partial, installment }

extension RepaymentMethodLabel on RepaymentMethod {
  String get label => switch (this) {
    RepaymentMethod.partial => '部分还款',
    RepaymentMethod.installment => '分期',
  };
}