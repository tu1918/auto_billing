import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/wechat_transfer.dart';
import 'package:flowledger/domain/rules/wechat_transfer_state.dart';

final t0 = DateTime(2026, 11, 14, 10, 30);

WechatTransferEvent event(
  String raw,
  WechatTransferEventKind kind, {
  int? amount = 100,
  String counterparty = '方晶',
  DateTime? at,
  String? account = '零钱',
  int recordedOffsetMinutes = 0,
  int recordedOffsetSeconds = 0,
  bool timeInferred = false,
  DateTime? receivedAt,
  DateTime? recordedAt,
}) => WechatTransferEvent(
  id: raw,
  deviceId: 'dev',
  recordedAt:
      recordedAt ??
      t0.add(
        Duration(
          minutes: recordedOffsetMinutes,
          seconds: recordedOffsetSeconds,
        ),
      ),
  eventKind: kind,
  direction: WechatTransferDirection.outgoing,
  amountCents: amount,
  counterparty: counterparty,
  occurredAt: at ?? t0,
  accountHint: account,
  timeInferred: timeInferred,
  receivedAt: receivedAt,
  sourceRawId: raw,
  parserVersion: 1,
);

void main() {
  test('S-01 唯一待确认转账被唯一确认事件匹配', () {
    final state = resolveWechatTransfers([
      event('raw:init', WechatTransferEventKind.initiated, at: t0),
      event(
        'raw:confirm',
        WechatTransferEventKind.confirmed,
        amount: null,
        account: null,
        counterparty: '',
        recordedOffsetMinutes: 30,
      ),
    ]);
    expect(state.transfers.single.state, WechatTransferEventKind.confirmed);
    expect(state.received, isEmpty);
    expect(state.refunded, isEmpty);
  });

  test('S-02 同一秒多笔待确认时不自动匹配，事件留在收款桶并带候选', () {
    final state = resolveWechatTransfers([
      event('raw:a', WechatTransferEventKind.initiated, at: t0),
      event(
        'raw:b',
        WechatTransferEventKind.initiated,
        at: t0,
        counterparty: '李四',
      ),
      event(
        'raw:c',
        WechatTransferEventKind.confirmed,
        amount: null,
        account: null,
        counterparty: '方晶',
        recordedOffsetMinutes: 20,
      ),
    ]);
    expect(
      state.transfers.every(
        (t) => t.state == WechatTransferEventKind.initiated,
      ),
      isTrue,
    );
    expect(state.received.single.kind, WechatTransferEventKind.confirmed);
    expect(state.received.single.candidateTransferIds, hasLength(2));
    expect(state.refunded, isEmpty);
  });

  test('S-03 过期事件按 24 小时 + 30 秒窗口匹配，偏差太大不匹配', () {
    final near = resolveWechatTransfers([
      event('raw:init', WechatTransferEventKind.initiated, at: t0),
      event(
        'raw:exp',
        WechatTransferEventKind.expired,
        amount: null,
        account: null,
        counterparty: '',
        recordedOffsetMinutes: 24 * 60,
        recordedOffsetSeconds: 20,
      ),
    ]);
    expect(near.transfers.single.state, WechatTransferEventKind.expired);
    final far = resolveWechatTransfers([
      event('raw:init', WechatTransferEventKind.initiated, at: t0),
      event(
        'raw:exp',
        WechatTransferEventKind.expired,
        amount: null,
        account: null,
        counterparty: '',
        recordedOffsetMinutes: 12 * 60,
      ),
    ]);
    expect(far.transfers.single.state, WechatTransferEventKind.initiated);
  });

  test('S-04 退还生成退款链接；无过期事件不改状态', () {
    final refunded = resolveWechatTransfers([
      event('raw:init', WechatTransferEventKind.initiated, at: t0),
      event(
        'raw:refund',
        WechatTransferEventKind.refunded,
        amount: null,
        account: null,
        counterparty: '',
        recordedOffsetMinutes: 60,
      ),
    ]);
    final link = refunded.refunds.single;
    expect(link.originalTxnId, endsWith(':out'));
    expect(link.refundTxnId, endsWith(':refund'));
    expect(refunded.transfers.single.state, WechatTransferEventKind.refunded);
  });

  test('S-05 待确认期间可指定账户；未指定账户保留在视图里', () {
    final assigned = resolveWechatTransfers([
      event('raw:init', WechatTransferEventKind.initiated, account: null),
      WechatTransferAccountAssigned(
        id: 'a',
        deviceId: 'dev',
        recordedAt: t0,
        transferId: 'raw:init',
        accountHint: '零钱通',
      ),
    ]);
    expect(assigned.transfers.single.accountHint, '零钱通');
  });

  test('S-06 用户匹配与忽略消解桶里的终态事件', () {
    final matched = resolveWechatTransfers([
      event('raw:a', WechatTransferEventKind.initiated, at: t0),
      event(
        'raw:b',
        WechatTransferEventKind.initiated,
        at: t0.add(const Duration(minutes: 5)),
      ),
      event(
        'raw:c',
        WechatTransferEventKind.confirmed,
        amount: null,
        account: null,
        counterparty: '',
        recordedOffsetMinutes: 20,
      ),
      WechatTransferMatched(
        id: 'm',
        deviceId: 'dev',
        recordedAt: t0,
        sourceRawId: 'raw:c',
        transferId: 'raw:b',
      ),
    ]);
    expect(matched.received, isEmpty);
    expect(
      matched.transfers.firstWhere((t) => t.transferId == 'raw:b').state,
      WechatTransferEventKind.confirmed,
    );

    final ignored = resolveWechatTransfers([
      event('raw:init', WechatTransferEventKind.initiated),
      event(
        'raw:x',
        WechatTransferEventKind.confirmed,
        amount: 200,
        account: null,
        counterparty: '',
        recordedOffsetMinutes: 10,
      ),
      WechatTransferIgnored(
        id: 'i',
        deviceId: 'dev',
        recordedAt: t0,
        sourceRawId: 'raw:x',
      ),
    ]);
    expect(ignored.received, isEmpty);
    expect(ignored.transfers.single.state, WechatTransferEventKind.initiated);
  });

  test('S-07 零候选终态事件留在对应桶', () {
    final state = resolveWechatTransfers([
      event(
        'raw:refund',
        WechatTransferEventKind.refunded,
        amount: 100,
        account: null,
      ),
    ]);
    expect(state.transfers, isEmpty);
    expect(state.refunded.single.sourceRawId, 'raw:refund');
    expect(state.refunded.single.candidateTransferIds, isEmpty);
  });

  test('S-08 终态先到、发起页后到，桶里的终态自动消费', () {
    final state = resolveWechatTransfers([
      event(
        'raw:refund',
        WechatTransferEventKind.refunded,
        amount: 100,
        account: null,
      ),
      event(
        'raw:init',
        WechatTransferEventKind.initiated,
        at: t0,
        recordedOffsetMinutes: 30,
      ),
    ]);
    expect(state.refunded, isEmpty);
    expect(state.transfers.single.state, WechatTransferEventKind.refunded);
    expect(state.refunds, hasLength(1));
  });

  test('S-09 发起事件缺金额仍建视图，标记 amountMissing', () {
    final state = resolveWechatTransfers([
      event('raw:init', WechatTransferEventKind.initiated, amount: null),
    ]);
    expect(state.transfers.single.amountCents, isNull);
    expect(state.transfers.single.amountMissing, isTrue);
  });

  test('S-10 无身份过期通知在多笔待确认里按 30 秒窗口命中唯一一笔', () {
    final state = resolveWechatTransfers([
      event('raw:a', WechatTransferEventKind.initiated, at: t0),
      event(
        'raw:b',
        WechatTransferEventKind.initiated,
        at: t0.add(const Duration(hours: 1)),
      ),
      event(
        'raw:exp',
        WechatTransferEventKind.expired,
        amount: null,
        account: null,
        counterparty: '',
        recordedOffsetMinutes: 24 * 60,
        recordedOffsetSeconds: 20,
      ),
    ]);
    expect(state.refunded, isEmpty);
    expect(
      state.transfers.firstWhere((t) => t.transferId == 'raw:a').state,
      WechatTransferEventKind.expired,
    );
    expect(
      state.transfers.firstWhere((t) => t.transferId == 'raw:b').state,
      WechatTransferEventKind.initiated,
    );
  });

  test('S-11 无身份收款通知在多笔待确认时留桶', () {
    final state = resolveWechatTransfers([
      event('raw:a', WechatTransferEventKind.initiated, at: t0),
      event(
        'raw:b',
        WechatTransferEventKind.initiated,
        at: t0.add(const Duration(minutes: 5)),
      ),
      event(
        'raw:confirm',
        WechatTransferEventKind.confirmed,
        amount: null,
        account: null,
        counterparty: '',
        recordedOffsetMinutes: 20,
      ),
    ]);
    expect(state.received.single.candidateTransferIds, hasLength(2));
    expect(
      state.transfers.every(
        (t) => t.state == WechatTransferEventKind.initiated,
      ),
      isTrue,
    );
  });

  test('S-12 新过期通知优先匹配窗口内的待确认转账，而不是当作旧过期重复', () {
    final state = resolveWechatTransfers([
      event('raw:a', WechatTransferEventKind.initiated, at: t0),
      event(
        'raw:a.exp',
        WechatTransferEventKind.expired,
        amount: null,
        account: null,
        counterparty: '',
        recordedOffsetSeconds: 86402,
      ),
      event(
        'raw:b',
        WechatTransferEventKind.initiated,
        at: t0.add(const Duration(seconds: 60)),
        recordedOffsetSeconds: 60,
      ),
      event(
        'raw:b.exp',
        WechatTransferEventKind.expired,
        amount: null,
        account: null,
        counterparty: '',
        recordedOffsetSeconds: 86462,
      ),
    ]);
    expect(state.refunded, isEmpty);
    expect(
      state.transfers.firstWhere((t) => t.transferId == 'raw:a').state,
      WechatTransferEventKind.expired,
    );
    expect(
      state.transfers.firstWhere((t) => t.transferId == 'raw:b').state,
      WechatTransferEventKind.expired,
    );
  });

  test('S-13 页面匹配后剩余无身份通知不捡漏匹配另一笔', () {
    final state = resolveWechatTransfers([
      event('raw:a', WechatTransferEventKind.initiated, at: t0),
      event(
        'raw:b',
        WechatTransferEventKind.initiated,
        at: t0.add(const Duration(minutes: 5)),
        recordedOffsetMinutes: 5,
      ),
      event(
        'raw:notify',
        WechatTransferEventKind.confirmed,
        amount: null,
        account: null,
        counterparty: '',
        recordedOffsetMinutes: 10,
      ),
      event(
        'raw:page',
        WechatTransferEventKind.confirmed,
        amount: 100,
        account: null,
        at: t0,
        recordedOffsetMinutes: 20,
      ),
    ]);
    expect(
      state.transfers.firstWhere((t) => t.transferId == 'raw:a').state,
      WechatTransferEventKind.confirmed,
    );
    expect(
      state.transfers.firstWhere((t) => t.transferId == 'raw:b').state,
      WechatTransferEventKind.initiated,
    );
    expect(state.received, isEmpty);
  });

  test('S-15 支付成功页的推断时间被详情页的真实转账时间校正，只留一条', () {
    final state = resolveWechatTransfers([
      event(
        'raw:result',
        WechatTransferEventKind.initiated,
        counterparty: '胡子怡',
        account: null,
        at: t0,
        timeInferred: true,
      ),
      event(
        'raw:detail',
        WechatTransferEventKind.initiated,
        counterparty: '胡子怡(**怡)',
        account: null,
        at: t0.add(const Duration(seconds: 5)),
        recordedOffsetMinutes: 1,
      ),
      event(
        'raw:confirm',
        WechatTransferEventKind.confirmed,
        counterparty: '胡子怡',
        amount: 100,
        at: t0.add(const Duration(seconds: 5)),
        recordedOffsetMinutes: 2,
      ),
    ]);
    expect(state.transfers, hasLength(1));
    final transfer = state.transfers.single;
    expect(transfer.occurredAt, t0.add(const Duration(seconds: 5)));
    expect(transfer.timeInferred, isFalse);
    expect(transfer.state, WechatTransferEventKind.confirmed);
    expect(state.received, isEmpty);
  });

  test('S-15b 对方收款页带真实转账时间，校正支付成功页的占位时间后匹配', () {
    // 真机：支付成功页「待胡子恰确认收款 0.01」只有采集时刻（22:49:38）；
    // 详情页「胡子怡已收款」给出真实转账时间 22:49:25、收款时间 23:11:58。
    // 昵称被 OCR 读歪，但金额一致、10 分钟内只有这一笔占位转账，按同一笔处理。
    final resultAt = DateTime(2026, 11, 14, 22, 49, 38, 46);
    final state = resolveWechatTransfers([
      event(
        'raw:result',
        WechatTransferEventKind.initiated,
        amount: 1,
        counterparty: '胡子恰',
        account: null,
        at: resultAt,
        timeInferred: true,
      ),
      event(
        'raw:page',
        WechatTransferEventKind.confirmed,
        amount: 1,
        counterparty: '胡子怡',
        at: DateTime(2026, 11, 14, 22, 49, 25),
        recordedOffsetMinutes: 22,
      ),
    ]);
    expect(state.transfers, hasLength(1));
    final transfer = state.transfers.single;
    expect(transfer.state, WechatTransferEventKind.confirmed);
    expect(transfer.occurredAt, DateTime(2026, 11, 14, 22, 49, 25));
    expect(transfer.timeInferred, isFalse);
    expect(state.received, isEmpty);
  });

  test('S-15c 两笔同额占位转账都能命中时不猜，终态留收款桶', () {
    final resultAt = DateTime(2026, 11, 14, 22, 49, 38, 46);
    final state = resolveWechatTransfers([
      event(
        'raw:a',
        WechatTransferEventKind.initiated,
        amount: 1,
        counterparty: '甲',
        account: null,
        at: resultAt,
        timeInferred: true,
      ),
      event(
        'raw:b',
        WechatTransferEventKind.initiated,
        amount: 1,
        counterparty: '乙',
        account: null,
        at: resultAt.add(const Duration(seconds: 20)),
        timeInferred: true,
      ),
      event(
        'raw:page',
        WechatTransferEventKind.confirmed,
        amount: 1,
        counterparty: '丙',
        at: DateTime(2026, 11, 14, 22, 49, 25),
        recordedOffsetMinutes: 22,
      ),
    ]);
    expect(state.received, hasLength(1));
    expect(
      state.transfers.where(
        (t) => t.state == WechatTransferEventKind.confirmed,
      ),
      isEmpty,
    );
  });

  test('S-15d 真机：支付成功页未记推断标记 + 昵称读歪，仍合成一条并确认', () {
    // 22:49:38.046 抓到「支付成功 / 待胡子恰确认收款 0.01」（占位时刻，带毫秒）；
    // 22:51:51 抓到「待胡子怡收款」，转账时间 22:49:25；
    // 23:15:16 抓到「胡子怡已收款」，转账时间 22:49:25、收款时间 23:11:58。
    final resultAt = DateTime(2026, 11, 14, 22, 49, 38, 46);
    final state = resolveWechatTransfers([
      event(
        'raw:result',
        WechatTransferEventKind.initiated,
        amount: 1,
        counterparty: '胡子恰',
        account: null,
        at: resultAt,
      ),
      event(
        'raw:detail',
        WechatTransferEventKind.initiated,
        amount: 1,
        counterparty: '胡子怡',
        account: null,
        at: DateTime(2026, 11, 14, 22, 49, 25),
        recordedOffsetMinutes: 2,
      ),
      event(
        'raw:page',
        WechatTransferEventKind.confirmed,
        amount: 1,
        counterparty: '胡子怡',
        at: DateTime(2026, 11, 14, 22, 49, 25),
        recordedOffsetMinutes: 26,
      ),
    ]);
    expect(state.transfers, hasLength(1));
    final transfer = state.transfers.single;
    expect(transfer.state, WechatTransferEventKind.confirmed);
    expect(transfer.occurredAt, DateTime(2026, 11, 14, 22, 49, 25));
    expect(
      state.transfers.where(
        (t) => t.state == WechatTransferEventKind.initiated,
      ),
      isEmpty,
    );
  });

  test('S-16 同一笔详情页被重复观察只留一条', () {
    final state = resolveWechatTransfers([
      event(
        'raw:a',
        WechatTransferEventKind.initiated,
        counterparty: '胡子怡',
        amount: 100,
        at: t0,
        account: null,
      ),
      event(
        'raw:b',
        WechatTransferEventKind.initiated,
        counterparty: '胡子怡(**怡)',
        amount: 100,
        at: t0,
        account: null,
        recordedOffsetMinutes: 5,
      ),
    ]);
    expect(state.transfers, hasLength(1));
    expect(state.transfers.single.transferId, 'raw:a');
  });

  test('S-17 同一收款页重复打开只留一条，并保留实际收款时间', () {
    final transferAt = DateTime(2026, 12, 9, 20, 0, 29);
    final receivedAt = DateTime(2026, 12, 9, 20, 4, 31);
    final state = resolveWechatTransfers([
      for (final at in [
        DateTime(2026, 12, 9, 20, 10, 37),
        DateTime(2026, 12, 9, 20, 10, 38),
        DateTime(2026, 12, 9, 20, 10, 44),
      ])
        event(
          'raw:${at.second}',
          WechatTransferEventKind.confirmed,
          amount: 100,
          counterparty: '方筱艳',
          at: transferAt,
          recordedAt: at,
          receivedAt: receivedAt,
          account: null,
        ),
    ]);
    expect(state.received, hasLength(1));
    expect(state.received.single.occurredAt, transferAt);
    expect(state.received.single.receivedAt, receivedAt);
    expect(state.received.single.sourceRawIds, hasLength(3));
  });

  test('S-18 忽略重复观察中的任一 raw 会隐藏整条记录', () {
    final transferAt = DateTime(2026, 12, 9, 20, 0, 29);
    final receivedAt = DateTime(2026, 12, 9, 20, 4, 31);
    final state = resolveWechatTransfers([
      for (final second in [37, 38, 44])
        event(
          'raw:$second',
          WechatTransferEventKind.confirmed,
          amount: 100,
          counterparty: '方筱艳',
          at: transferAt,
          recordedAt: DateTime(2026, 12, 9, 20, 10, second),
          receivedAt: receivedAt,
          account: null,
        ),
      WechatTransferIgnored(
        id: 'ignored',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 12, 9, 20, 11),
        sourceRawId: 'raw:38',
      ),
    ]);
    expect(state.received, isEmpty);
  });

  test('S-19 没有明确身份证据的通知不与收款页合并', () {
    final transferAt = DateTime(2026, 12, 9, 20, 0, 29);
    final receivedAt = DateTime(2026, 12, 9, 20, 4, 31);
    final state = resolveWechatTransfers([
      event(
        'raw:page',
        WechatTransferEventKind.confirmed,
        amount: 100,
        counterparty: '方筱艳',
        at: transferAt,
        recordedAt: DateTime(2026, 12, 9, 20, 10, 37),
        receivedAt: receivedAt,
        account: null,
      ),
      event(
        'raw:notify',
        WechatTransferEventKind.confirmed,
        amount: null,
        counterparty: '',
        at: DateTime(2026, 12, 9, 20, 4, 32),
        recordedAt: DateTime(2026, 12, 9, 20, 4, 32),
        account: null,
      ),
    ]);
    expect(state.received, hasLength(2));
  });

  test('S-20 补记流水后隐藏对应逻辑通知组', () {
    final transferAt = DateTime(2026, 12, 9, 20, 0, 29);
    final receivedAt = DateTime(2026, 12, 9, 20, 4, 31);
    final state = resolveWechatTransfers([
      for (final second in [37, 38])
        event(
          'raw:$second',
          WechatTransferEventKind.confirmed,
          amount: 100,
          counterparty: '方筱艳',
          at: transferAt,
          recordedAt: DateTime(2026, 12, 9, 20, 10, second),
          receivedAt: receivedAt,
          account: null,
        ),
      WechatTransferHandled(
        id: 'handled',
        deviceId: 'dev',
        recordedAt: DateTime(2026, 12, 9, 20, 11),
        sourceRawIds: const ['raw:37', 'raw:38'],
        txnId: 'txn:manual:1',
      ),
    ]);
    expect(state.received, isEmpty);
  });
}
