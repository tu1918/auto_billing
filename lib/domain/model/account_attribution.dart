enum AccountAttributionRole { funding, destination, liability }

enum AccountAttributionStatus { candidate, confirmed, rejected }

/// 流水与资金位置之间的独立归因。自动识别结果只是候选，不是 op。
final class AccountAttribution {
  const AccountAttribution({
    required this.id,
    required this.txnId,
    required this.accountId,
    required this.role,
    required this.status,
    required this.origin,
    required this.confidence,
  });

  final String id;
  final String txnId;
  final String accountId;
  final AccountAttributionRole role;
  final AccountAttributionStatus status;
  final String origin;
  final double confidence;
}
