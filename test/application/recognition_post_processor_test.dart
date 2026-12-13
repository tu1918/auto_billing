import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/recognition/account_recognition_post_processor.dart';
import 'package:flowledger/application/recognition/recognition_post_processor.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/ports/billing_watcher.dart';

final _t0 = DateTime(2026, 12, 13, 10);

CsvParseResult _parsed(String description) => CsvParseResult(
  drafts: [
    TxnDraft(
      accountHint: '工商银行',
      occurredAt: _t0,
      amountCents: 1200,
      direction: Direction.outflow,
      counterparty: '便利店',
      description: description,
      externalId: null,
      status: TxnStatus.ok,
      flowHint: FlowHint.none,
      rowIndex: 0,
      accountInferred: true,
    ),
  ],
);

RecognitionContext _context({
  required CsvParseResult parsed,
  List<Account> accounts = const [],
  String payload = '支付成功 ¥12.00',
  CaptureKind kind = CaptureKind.wechatPage,
}) => RecognitionContext(
  event: CapturedEvent(
    id: 'event-1',
    kind: kind,
    payload: payload,
    occurredAt: _t0,
    meta: const {
      'package': 'com.tencent.mm',
      'activity': 'com.tencent.mm.ui.pay.PayResultUI',
    },
  ),
  parsed: parsed,
  accounts: accounts,
);

Account _account(String id, String name) => Account(
  id: id,
  displayName: name,
  type: AccountType.bankCard,
  claimed: true,
  openingBalanceCents: 0,
  countsAsAsset: true,
);

final class _ReplaceDescription implements RecognitionPostProcessor {
  const _ReplaceDescription(this.value);

  final String value;

  @override
  String get id => 'replace_description';

  @override
  int get version => 1;

  @override
  Future<CsvParseResult> process(RecognitionContext context) async {
    final draft = context.parsed.drafts.single;
    return CsvParseResult(
      drafts: [
        TxnDraft(
          accountHint: draft.accountHint,
          occurredAt: draft.occurredAt,
          amountCents: draft.amountCents,
          direction: draft.direction,
          counterparty: draft.counterparty,
          description: value,
          externalId: draft.externalId,
          status: draft.status,
          flowHint: draft.flowHint,
          rowIndex: draft.rowIndex,
        ),
      ],
    );
  }
}

final class _ThrowingProcessor implements RecognitionPostProcessor {
  const _ThrowingProcessor();

  @override
  String get id => 'throwing';

  @override
  int get version => 1;

  @override
  Future<CsvParseResult> process(RecognitionContext context) async {
    throw StateError('boom');
  }
}

void main() {
  test('后处理器按注册顺序执行且异常不阻断流水', () async {
    final result = await runRecognitionPostProcessors(
      processors: const [
        _ReplaceDescription('first'),
        _ThrowingProcessor(),
        _ReplaceDescription('last'),
      ],
      context: _context(parsed: _parsed('original')),
    );

    expect(result.drafts.single.description, 'last');
  });

  test('账户处理器把页面付款文本规范到已登记账户', () async {
    const processor = AccountRecognitionPostProcessor();
    final result = await processor.process(
      _context(
        parsed: _parsed('付款'),
        accounts: [_account('acct:工商银行储蓄卡(5590)', '工商银行储蓄卡(5590)')],
        payload: '付款方式\n工商银行储蓄卡(5590)',
      ),
    );

    expect(result.drafts.single.accountHint, '工商银行储蓄卡(5590)');
    expect(result.drafts.single.accountInferred, isFalse);
  });
}
