import '../model/draft.dart';
import '../model/payment_method.dart';
import '../parser/wechat_transfer.dart';

abstract interface class RecognitionResult {
  List<TxnDraft> get drafts;
  List<ParseIssue> get issues;
  int? get balanceCents;
  WechatTransferObservation? get wechatTransfer;
  PaymentMethodObservation? get paymentMethod;
  PaymentOutcomeObservation? get paymentOutcome;
}
