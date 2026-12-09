import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/wechat_transfer.dart';

final t0 = DateTime(2026, 11, 14, 10, 30);

void main() {
  test('O-01 事件 op 可往返 JSON', () {
    final op = WechatTransferEvent(
      id: 'op1',
      deviceId: 'dev',
      recordedAt: t0,
      eventKind: WechatTransferEventKind.initiated,
      direction: WechatTransferDirection.outgoing,
      amountCents: 100,
      counterparty: '方晶',
      occurredAt: DateTime(2026, 11, 14, 10, 5),
      accountHint: '零钱',
      accountInferred: true,
      timeInferred: true,
      receivedAt: DateTime(2026, 11, 14, 10, 8),
      sourceRawId: 'raw:r1',
      parserVersion: 1,
    );
    final back = Op.fromJson(op.toJson()) as WechatTransferEvent;
    expect(back.eventKind, WechatTransferEventKind.initiated);
    expect(back.amountCents, 100);
    expect(back.accountInferred, isTrue);
    expect(back.timeInferred, isTrue);
    expect(back.receivedAt, DateTime(2026, 11, 14, 10, 8));
    expect(back.sourceRawId, 'raw:r1');
  });

  test('O-02 事件进 decisions，不覆盖 Parsed', () {
    final evidence = fold([
      RawCaptured(
        id: 'r',
        deviceId: 'dev',
        recordedAt: t0,
        source: CaptureKind.wechatPage,
        payload: '',
        occurredAt: t0,
        meta: const {},
      ),
      Parsed(
        id: 'p',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r',
        parserVersion: 1,
        drafts: const [],
        issues: const [],
      ),
      WechatTransferEvent(
        id: 'e',
        deviceId: 'dev',
        recordedAt: t0,
        eventKind: WechatTransferEventKind.initiated,
        direction: WechatTransferDirection.outgoing,
        amountCents: 100,
        counterparty: '方晶',
        occurredAt: t0,
        sourceRawId: 'r',
        parserVersion: 1,
      ),
    ]);
    expect(evidence.decisions.single, isA<WechatTransferEvent>());
    expect(evidence.parsedByRaw['r']!.drafts, isEmpty);
  });

  test('O-03 三种用户决定都能往返', () {
    for (final op in <Op>[
      WechatTransferMatched(
        id: 'm',
        deviceId: 'dev',
        recordedAt: t0,
        sourceRawId: 'r2',
        transferId: '100005',
      ),
      WechatTransferAccountAssigned(
        id: 'a',
        deviceId: 'dev',
        recordedAt: t0,
        transferId: '100005',
        accountHint: '工商银行储蓄卡(5590)',
      ),
      WechatTransferIgnored(
        id: 'i',
        deviceId: 'dev',
        recordedAt: t0,
        sourceRawId: 'r2',
      ),
    ]) {
      expect(Op.fromJson(op.toJson()).kind, op.kind);
    }
  });

  test('O-04 添加流水后的处理关联可往返', () {
    final op = WechatTransferHandled(
      id: 'h',
      deviceId: 'dev',
      recordedAt: t0,
      sourceRawIds: const ['raw:a', 'raw:b'],
      txnId: 'txn:manual:1',
    );
    final back = Op.fromJson(op.toJson()) as WechatTransferHandled;
    expect(back.sourceRawIds, ['raw:a', 'raw:b']);
    expect(back.txnId, 'txn:manual:1');
  });
}
