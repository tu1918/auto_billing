import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/replay_parses.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/time_window.dart';
import 'package:flowledger/domain/parser/payment_page.dart';
import 'package:flowledger/infra/store/memory_store.dart';

final t0 = DateTime(2026, 11, 10, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

const _captureAt = '2026-11-10T07:41:36.481';

const _detailLines = [
  '账单详情',
  '支出15元',
  '交易成功',
  '支付时间',
  '2026-11-09 12:06:14',
  '付款方式',
  '花呗 查看扣款顺序',
  '商品说明',
  '公共服务平台餐厅',
  '收款方全称',
  '南京麒麟创智生活服务有限公司',
];

const _homeLines = ['首页', '苏果生活超市(中海国际社区店) 付款成功￥24.80  13小时前', '扫一扫'];

List<Op> csvBillOps() => [
  RawCaptured(
    id: 'raw:bill',
    deviceId: 'dev',
    recordedAt: DateTime(2026, 11, 9, 20),
    source: CaptureKind.csvAlipay,
    payload: 'csv:alipayCsv:sha256=test:rows=1',
    occurredAt: DateTime(2026, 11, 9),
    meta: const {},
  ),
  Parsed(
    id: 'parsed:bill',
    deviceId: 'dev',
    recordedAt: DateTime(2026, 11, 9, 20),
    rawId: 'raw:bill',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '花呗',
        occurredAt: DateTime(2026, 11, 9, 12, 6, 13),
        amountCents: 1500,
        direction: Direction.outflow,
        counterparty: '南京麒麟创智生活服务有限公司',
        description: '公共服务平台餐厅',
        externalId: '2026110923001496371429032916',
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 12,
      ),
    ],
    issues: const [],
  ),
];

List<Op> legacyOps() => [
  RawCaptured(
    id: 'raw:detail',
    deviceId: 'dev',
    recordedAt: DateTime.parse(_captureAt),
    source: CaptureKind.alipayPage,
    payload: _detailLines.join('\n'),
    occurredAt: DateTime.parse(_captureAt),
    meta: const {
      'package': 'com.eg.android.AlipayGphone',
      'activity': 'com.alipay.mobile.nebulax.xriver.activity.XRiverActivity',
    },
  ),
  Parsed(
    id: 'parsed:detail',
    deviceId: 'dev',
    recordedAt: DateTime.parse(_captureAt),
    rawId: 'raw:detail',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '支付宝余额',
        occurredAt: DateTime.parse(_captureAt),
        amountCents: 1500,
        direction: Direction.outflow,
        counterparty: '式',
        description: '支付宝页面',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 0,
      ),
    ],
    issues: const [],
  ),
  RawCaptured(
    id: 'raw:home',
    deviceId: 'dev',
    recordedAt: DateTime.parse(_captureAt),
    source: CaptureKind.alipayPage,
    payload: _homeLines.join('\n'),
    occurredAt: DateTime.parse(_captureAt),
    meta: const {
      'package': 'com.eg.android.AlipayGphone',
      'activity': 'com.eg.android.AlipayGphone.AlipayLogin',
    },
  ),
  Parsed(
    id: 'parsed:home',
    deviceId: 'dev',
    recordedAt: DateTime.parse(_captureAt),
    rawId: 'raw:home',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '支付宝余额',
        occurredAt: DateTime.parse(_captureAt),
        amountCents: 2480,
        direction: Direction.outflow,
        counterparty: '',
        description: '支付宝页面',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 0,
      ),
    ],
    issues: const [],
  ),
];

ReplayParsedUseCase replayUseCase(LedgerSession session) => ReplayParsedUseCase(
  session: session,
  parsers: {
    TxnSource.page: const ReplaySpec(
      version: paymentPageParserVersion,
      parse: parsePaymentPageEvent,
    ),
  },
);

Future<LedgerSession> sessionWith(List<Op> ops) async {
  final store = MemoryStore();
  await store.append(ops, base: 0);
  final session = LedgerSession(
    store: store,
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

void main() {
  test('RP-01 旧解析版本的页面事件按当前解析器重放', () async {
    final session = await sessionWith(legacyOps());
    expect(session.view.txns, hasLength(2));

    final count = await replayUseCase(session)();

    expect(count, 2);
    final txns = session.view.txns;
    expect(txns, hasLength(1));
    expect(txns.single.occurredAt, DateTime(2026, 11, 9, 12, 6, 14));
    expect(txns.single.accountId, 'acct:花呗');
    expect(txns.single.counterparty, '南京麒麟创智生活服务有限公司');
    expect(txns.single.amountCents, 1500);
  });

  test('RP-02 已是当前版本时不重复写 op', () async {
    final session = await sessionWith(legacyOps());
    final useCase = replayUseCase(session);

    expect(await useCase(), 2);
    final seen = session.evidence.seen.length;
    expect(await useCase(), 0);
    expect(session.evidence.seen.length, seen);
    expect(
      session.evidence.parsedByRaw.values.every(
        (parsed) => parsed.parserVersion == paymentPageParserVersion,
      ),
      isTrue,
    );
  });

  test('RP-03 重放后的详情页与账单同一笔合并', () async {
    final session = await sessionWith([...legacyOps(), ...csvBillOps()]);

    await replayUseCase(session)();

    final txn = session.view.txns.single;
    expect(txn.sources, {TxnSource.csv, TxnSource.page});
    expect(txn.accountId, 'acct:花呗');
    expect(
      txn.occurredAt
          .difference(DateTime(2026, 11, 9, 12, 6, 13))
          .inSeconds
          .abs(),
      lessThanOrEqualTo(1),
    );
    expect(txn.externalId, '2026110923001496371429032916');
  });

  test('RP-03b 升级后重放同次支付的两个结果页并合并为一笔', () async {
    final cardAt = DateTime(2026, 11, 30, 9, 43, 25, 219);
    final receiptAt = DateTime(2026, 11, 30, 9, 43, 31, 528);
    final receiptTime = DateTime(2026, 11, 30, 9, 43, 3);
    final session = await sessionWith([
      RawCaptured(
        id: 'raw:card-result',
        deviceId: 'dev',
        recordedAt: cardAt,
        source: CaptureKind.alipayPage,
        payload: [
          '完成',
          '杭州深度求索',
          '¥',
          '100.00',
          '付款成功',
          '工商银行',
          '储蓄卡(5590)',
          '支付成功￥100.00',
          '杭州深度求索',
          '付款方式',
          '工商银行储蓄卡(5590)',
        ].join('\n'),
        occurredAt: cardAt,
        meta: const {
          'package': 'com.eg.android.AlipayGphone',
          'activity': 'com.alipay.android.msp.ui.views.MspContainerActivity',
          'pageKind': 'result',
        },
      ),
      Parsed(
        id: 'parsed:card-result',
        deviceId: 'dev',
        recordedAt: cardAt,
        rawId: 'raw:card-result',
        parserVersion: 13 * 1000000000000,
        drafts: [
          TxnDraft(
            accountHint: '工商银行储蓄卡(5590)',
            occurredAt: cardAt,
            amountCents: 10000,
            direction: Direction.outflow,
            counterparty: '杭州深度求索',
            description: '杭州深度求索',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 0,
          ),
        ],
        issues: const [],
      ),
      RawCaptured(
        id: 'raw:receipt',
        deviceId: 'dev',
        recordedAt: receiptAt,
        source: CaptureKind.alipayPage,
        payload: [
          '聚合收款',
          '付款成功',
          '¥',
          '100.00',
          '交易时间：',
          '2026-11-30 09:43:03',
          '支付方式：',
          '支付宝',
          '交易单号：',
          '100426113009430394631851',
        ].join('\n'),
        occurredAt: receiptAt,
        meta: const {
          'package': 'com.eg.android.AlipayGphone',
          'activity':
              'com.alipay.mobile.nebulax.xriver.activity.XRiverActivity',
          'pageKind': 'result',
          'orderId': '100426113009430394631851',
        },
      ),
      Parsed(
        id: 'parsed:receipt',
        deviceId: 'dev',
        recordedAt: receiptAt,
        rawId: 'raw:receipt',
        parserVersion: 13 * 1000000000000,
        drafts: [
          TxnDraft(
            accountHint: '支付宝',
            occurredAt: receiptTime,
            timeWindow: TimeWindow.point(receiptTime),
            amountCents: 10000,
            direction: Direction.outflow,
            counterparty: '',
            description: '支付宝页面',
            externalId: '100426113009430394631851',
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 0,
            timeExplicit: true,
          ),
        ],
        issues: const [],
      ),
    ]);
    expect(session.view.txns, hasLength(2));

    final replayed = await ReplayParsedUseCase(
      session: session,
      parsers: {
        TxnSource.page: const ReplaySpec(
          version: paymentPageParserVersion * 1000000000000,
          parse: parsePaymentPageEvent,
        ),
      },
    )();
    expect(replayed, 2);

    final txn = session.view.txns.single;
    expect(txn.accountId, 'acct:工商银行储蓄卡(5590)');
    expect(txn.externalId, '100426113009430394631851');
    expect(txn.amountCents, 10000);
  });

  test('RP-07 页面重放不覆盖微信转账 raw 的旧 JSON 结果', () async {
    final session = await sessionWith([
      RawCaptured(
        id: 'raw:transfer',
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
        meta: const {
          'package': 'com.tencent.mm',
          'activity':
              'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
        },
      ),
      Parsed(
        id: 'parsed:transfer',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'raw:transfer',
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
      ),
    ]);

    expect(await replayUseCase(session)(), 0);
    expect(session.view.txns.single.id, 'txn:raw:transfer:0');
    expect(session.evidence.parsedByRaw['raw:transfer']!.drafts, hasLength(1));
  });

  test('RP-08 微信转账收款页按当前解析器重放，时间改成收款时间', () async {
    final session = await sessionWith([
      RawCaptured(
        id: 'raw:receipt',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 14, 11, 14, 31),
        source: CaptureKind.wechatPage,
        payload: [
          '你己收款,资全已存入零钱',
          '1.00',
          '零钱余額',
          '转账时间',
          '2026年11月14日 09:47:46',
          '收款时间',
          '2026年11月14日 09:47:54',
          '账单详情',
        ].join('\n'),
        occurredAt: DateTime(2026, 11, 14, 11, 14, 31),
        meta: const {
          'package': 'com.tencent.mm',
          'activity':
              'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
          'pageKind': 'result',
          'ocr': 'true',
        },
      ),
      Parsed(
        id: 'parsed:receipt',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 14, 11, 17),
        rawId: 'raw:receipt',
        parserVersion: 1,
        drafts: [
          TxnDraft(
            accountHint: '零钱',
            occurredAt: DateTime(2026, 11, 14, 11, 14, 31),
            amountCents: 100,
            direction: Direction.inflow,
            counterparty: '',
            description: '微信转账',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 0,
          ),
        ],
        issues: const [],
      ),
    ]);

    expect(await replayUseCase(session)(), 1);
    final parsed = session.evidence.parsedByRaw['raw:receipt']!;
    expect(parsed.drafts, hasLength(1));
    expect(parsed.drafts.single.occurredAt, DateTime(2026, 11, 14, 9, 47, 54));
  });

  test('RP-09 已读到显式时间的收款页不自动重排，避免改变历史分组', () async {
    final session = await sessionWith([
      RawCaptured(
        id: 'raw:receipt2',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 14, 11, 14, 31),
        source: CaptureKind.wechatPage,
        payload: [
          '你己收款,资全已存入零钱',
          '1.00',
          '零钱余額',
          '转账时间',
          '2026年11月14日 09:47:46',
          '收款时间',
          '2026年11月14日 09:47:54',
          '账单详情',
        ].join('\n'),
        occurredAt: DateTime(2026, 11, 14, 11, 14, 31),
        meta: const {
          'package': 'com.tencent.mm',
          'activity':
              'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
          'pageKind': 'result',
          'ocr': 'true',
        },
      ),
      Parsed(
        id: 'parsed:receipt2',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 11, 14, 11, 17),
        rawId: 'raw:receipt2',
        parserVersion: 1,
        drafts: [
          TxnDraft(
            accountHint: '零钱',
            occurredAt: DateTime(2026, 11, 14, 9, 47, 46),
            amountCents: 100,
            direction: Direction.inflow,
            counterparty: '',
            description: '微信转账',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 0,
            timeExplicit: true,
          ),
        ],
        issues: const [],
      ),
    ]);

    expect(await replayUseCase(session)(), 0);
    expect(
      session.evidence.parsedByRaw['raw:receipt2']!.drafts.single.occurredAt,
      DateTime(2026, 11, 14, 9, 47, 46),
    );
  });
}
