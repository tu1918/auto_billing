import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/backfill_wechat_transfer_received_at.dart';
import 'package:flowledger/application/usecases/replay_wechat_transfers.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/wechat_transfer.dart';
import 'package:flowledger/infra/store/memory_store.dart';

final t0 = DateTime(2026, 11, 14, 10, 30);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> sessionWith(List<Op> ops) async {
  final store = MemoryStore();
  if (ops.isNotEmpty) await store.append(ops, base: 0);
  final session = LedgerSession(
    store: store,
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

RawCaptured oldTransferPage({
  String id = 'raw:old',
  String activity = 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
  String packageName = 'com.tencent.mm',
}) => RawCaptured(
  id: id,
  deviceId: 'dev',
  recordedAt: t0,
  source: CaptureKind.wechatPage,
  payload: [
    '转账给 方晶',
    '1.00',
    '待对方收款',
    '零钱',
    '转账时间',
    '2026年11月14日 10:05:21',
  ].join('\n'),
  occurredAt: t0,
  meta: {'package': packageName, 'activity': activity},
);

Parsed oldJsonDraft({String rawId = 'raw:old'}) => Parsed(
  id: 'p-old',
  deviceId: 'dev',
  recordedAt: t0,
  rawId: rawId,
  parserVersion: 1,
  drafts: [
    TxnDraft(
      accountHint: '零钱',
      occurredAt: t0,
      amountCents: 100,
      direction: Direction.outflow,
      counterparty: '方晶',
      description: '微信转账',
      externalId: null,
      status: TxnStatus.ok,
      flowHint: FlowHint.none,
      rowIndex: 0,
    ),
  ],
  issues: const [],
);

void main() {
  test('R-01 显式重放给历史转出页补事件，旧 JSON draft 让位', () async {
    final session = await sessionWith([
      AccountClaimed(
        id: 'c',
        deviceId: 'dev',
        recordedAt: t0.subtract(const Duration(minutes: 1)),
        accountId: 'acct:零钱',
        name: '零钱',
        type: AccountType.wechatWallet,
        openingBalanceCents: 1000,
      ),
      oldTransferPage(),
      oldJsonDraft(),
    ]);

    final replayed = await ReplayWechatTransfersUseCase(session: session)();

    expect(replayed, 1);
    final event = session.evidence.decisions
        .whereType<WechatTransferEvent>()
        .single;
    expect(event.eventKind, WechatTransferEventKind.initiated);
    expect(event.sourceRawId, 'raw:old');
    expect(session.view.txnsOf().single.id, 'txn:wechat:raw:old:out');
    expect(session.view.txnsOf().single.status, TxnStatus.pending);
  });

  test('R-02 非转账页与已是最新事件版本的 raw 不重放', () async {
    final session = await sessionWith([
      oldTransferPage(
        id: 'raw:other',
        activity: 'com.tencent.mm.ui.LauncherUI',
      ),
      oldTransferPage(id: 'raw:latest'),
      WechatTransferEvent(
        id: 'op:latest',
        deviceId: 'dev',
        recordedAt: t0,
        eventKind: WechatTransferEventKind.initiated,
        direction: WechatTransferDirection.outgoing,
        amountCents: 100,
        counterparty: '方晶',
        occurredAt: t0,
        accountHint: '零钱',
        sourceRawId: 'raw:latest',
        parserVersion: wechatTransferParserVersion,
      ),
    ]);

    expect(await ReplayWechatTransfersUseCase(session: session)(), 0);
  });

  test('R-03 重放收款页保留实际收款时间', () async {
    final session = await sessionWith([
      RawCaptured(
        id: 'raw:confirm',
        deviceId: 'dev',
        recordedAt: t0,
        source: CaptureKind.wechatPage,
        payload: [
          '方筱艳已收款',
          '1.00',
          '转账时间',
          '2026年12月09日 20:00:29',
          '收款时间',
          '2026年12月09日 20:04:31',
          '账单详情',
        ].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'com.tencent.mm',
          'activity': 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
        },
      ),
    ]);

    expect(await ReplayWechatTransfersUseCase(session: session)(), 1);
    final event = session.evidence.decisions
        .whereType<WechatTransferEvent>()
        .single;
    expect(event.receivedAt, DateTime(2026, 12, 9, 20, 4, 31));
  });

  test('R-04 启动回填只补缺收款时间的旧事件，重复执行不再追加', () async {
    final session = await sessionWith([
      RawCaptured(
        id: 'raw:confirm',
        deviceId: 'dev',
        recordedAt: t0,
        source: CaptureKind.wechatPage,
        payload: [
          '方筱艳已收款',
          '1.00',
          '转账时间',
          '2026年12月09日 20:00:29',
          '收款时间',
          '2026年12月09日 20:04:31',
          '账单详情',
        ].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'com.tencent.mm',
          'activity': 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
        },
      ),
      WechatTransferEvent(
        id: 'old',
        deviceId: 'dev',
        recordedAt: t0.subtract(const Duration(minutes: 1)),
        eventKind: WechatTransferEventKind.confirmed,
        direction: WechatTransferDirection.outgoing,
        amountCents: 100,
        counterparty: '方筱艳',
        occurredAt: DateTime(2026, 12, 9, 20, 0, 29),
        sourceRawId: 'raw:confirm',
        parserVersion: 1,
      ),
    ]);

    final backfill = BackfillWechatTransferReceivedAtUseCase(session: session);
    expect(await backfill(), 1);
    final events = session.evidence.decisions
        .whereType<WechatTransferEvent>()
        .where((event) => event.sourceRawId == 'raw:confirm');
    expect(events.last.receivedAt, DateTime(2026, 12, 9, 20, 4, 31));

    expect(await backfill(), 0);
  });
}
