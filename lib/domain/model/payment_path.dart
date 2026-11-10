/// 一条支付路径的完整度。路径由订单、支付单、资金腿三层组成，
/// 三层齐全才算完整；缺层时保留已有部分，交给统计与界面降级展示。
enum PathState { complete, missingOrder, missingPayment, missingLeg, ambiguous }

/// 同一次支付的三个视角：平台订单（L0）、支付单（L1）、资金腿（L2）。
final class PaymentPath {
  const PaymentPath({
    required this.id,
    this.orderTxnId,
    this.paymentTxnId,
    this.legTxnId,
    required this.state,
    required this.confidence,
  });

  final String id;
  final String? orderTxnId;
  final String? paymentTxnId;
  final String? legTxnId;
  final PathState state;
  final double confidence;

  Iterable<String> get txnIds => [?orderTxnId, ?paymentTxnId, ?legTxnId];

  int get layers => txnIds.length;
}
