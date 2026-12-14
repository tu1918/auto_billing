import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/recognition/recognition_result.dart';

void main() {
  test('CsvParseResult 通过通用识别结果契约暴露草稿和问题', () {
    final at = DateTime(2026, 12, 14, 10);
    final draft = TxnDraft(
      accountHint: '零钱',
      occurredAt: at,
      amountCents: 1200,
      direction: Direction.outflow,
      counterparty: '便利店',
      description: '微信支付页面',
      externalId: null,
      status: TxnStatus.ok,
      flowHint: FlowHint.none,
      rowIndex: 0,
    );
    final RecognitionResult result = CsvParseResult(drafts: [draft]);

    expect(result.drafts.single.amountCents, 1200);
    expect(result.issues, isEmpty);
  });
}
