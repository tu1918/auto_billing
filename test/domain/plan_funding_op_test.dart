import 'package:flowledger/domain/model/op.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('计划归属撤销记录可以持久化往返', () {
    final op = PlanFundingSettlementRevoked(
      id: 'revoke',
      deviceId: 'test-device',
      recordedAt: DateTime(2026, 12, 19, 15, 30),
      settlementId: 'settlement',
    );

    final decoded = Op.fromJson(op.toJson());

    expect(decoded, isA<PlanFundingSettlementRevoked>());
    expect(
      (decoded as PlanFundingSettlementRevoked).settlementId,
      'settlement',
    );
    expect(decoded.toJson(), op.toJson());
  });
}
