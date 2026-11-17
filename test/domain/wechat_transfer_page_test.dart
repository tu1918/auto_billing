import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/page_text.dart';
import 'package:flowledger/domain/parser/wechat_transfer.dart';

const _activity = 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI';

PaymentPageText page(List<String> lines, {String activity = _activity}) =>
    PaymentPageText(
      packageName: 'com.tencent.mm',
      activity: activity,
      lines: lines,
    );

final t0 = DateTime(2026, 11, 14, 10, 30);

void main() {
  test('W-01 出账页「待对方收款」→ initiated，转账时间与推断账户', () {
    final result = parseWechatTransferPage(
      page(const [
        '转账给 方晶',
        '1.00',
        '待对方收款',
        '零钱',
        '转账时间',
        '2026年11月14日 10:05:21',
        '账单详情',
      ]),
      recordedAt: t0,
    );
    final observation = (result as WechatTransferObserve).observation;
    expect(observation.kind, WechatTransferEventKind.initiated);
    expect(observation.direction, WechatTransferDirection.outgoing);
    expect(observation.amountCents, 100);
    expect(observation.counterparty, '方晶');
    expect(observation.occurredAt, DateTime(2026, 11, 14, 10, 5, 21));
    expect(observation.accountHint, '零钱');
    expect(observation.accountInferred, isTrue);
  });

  test('W-02 收款页（含 OCR 误字）→ 直接记一笔收入，时间用收款时间', () {
    final result = parseWechatTransferPage(
      page(const [
        '你己收款,资全已存入零钱',
        '1.00',
        '零钱余額',
        '转账时间',
        '2026年11月14日 09:47:46',
        '收款时间',
        '2026年11月14日 09:47:54',
        '账单详情',
      ]),
      recordedAt: t0,
    );
    final draft = (result as WechatTransferIncome).draft;
    expect(draft.amountCents, 100);
    expect(draft.direction, Direction.inflow);
    expect(draft.accountHint, '零钱');
    expect(draft.description, '微信转账');
    expect(draft.occurredAt, DateTime(2026, 11, 14, 9, 47, 54));
    expect(draft.timeExplicit, isTrue);
  });

  test('W-02b 真机 OCR 值排到标签上面：两条时间都读，流水用较晚的收款时间', () {
    // 22:52:52 抓到的原文：22:26:13 是转账时间，排到了「转账时间」标签上面，
    // 22:32:00 在「收款时间」下面。行序变了，判断不能跟着变。
    final result = parseWechatTransferPage(
      page(const [
        '你己收款,资金己存入零钱',
        '1.01',
        '零钱余额',
        '2026年11月14日 22:26:13',
        '转账时间',
        '收款时间',
        '2026年11月14日 22:32:00',
        '账单详情',
      ]),
      recordedAt: DateTime(2026, 11, 14, 22, 52, 51),
    );
    final draft = (result as WechatTransferIncome).draft;
    expect(draft.amountCents, 101);
    expect(draft.occurredAt, DateTime(2026, 11, 14, 22, 32, 0));
    expect(draft.timeExplicit, isTrue);
  });

  test('W-02d 适配层把收款页判成 result 时仍按收款页出收入', () {
    final result = parseWechatTransferPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: _activity,
        pageKind: PageKind.result,
        lines: [
          '你己收款,资全已存入零钱',
          '1.00',
          '零钱余額',
          '转账时间',
          '2026年11月14日 09:47:46',
          '收款时间',
          '2026年11月14日 09:47:54',
          '账单详情',
        ],
      ),
      recordedAt: t0,
    );
    final draft = (result as WechatTransferIncome).draft;
    expect(draft.direction, Direction.inflow);
    expect(draft.occurredAt, DateTime(2026, 11, 14, 9, 47, 54));
  });

  test('W-02c 只读到转账时间：用它，不拿采集时刻冒充', () {
    final result = parseWechatTransferPage(
      page(const [
        '你己收款,资金己存入零钱',
        '1.01',
        '零钱余额',
        '2026年11月14日 22:26:13',
        '转账时间',
        '收款时间',
        '账单详情',
      ]),
      recordedAt: DateTime(2026, 11, 14, 22, 52, 51),
    );
    final draft = (result as WechatTransferIncome).draft;
    expect(draft.occurredAt, DateTime(2026, 11, 14, 22, 26, 13));
    expect(draft.timeExplicit, isTrue);
  });

  test('W-02d 一条时间都没有 → 用采集时刻并标为推断', () {
    final result = parseWechatTransferPage(
      page(const ['你已收款,资金已存入零钱', '1.01', '零钱余额']),
      recordedAt: DateTime(2026, 11, 14, 22, 52, 51),
    );
    final draft = (result as WechatTransferIncome).draft;
    expect(draft.occurredAt, DateTime(2026, 11, 14, 22, 52, 51));
    expect(draft.timeExplicit, isFalse);
  });

  test('W-02e 收款页金额读不出来 → 记解析问题，不生成流水', () {
    final result = parseWechatTransferPage(
      page(const [
        '你已收款,资金已存入零钱',
        '收款时间',
        '2026年11月14日 22:32:00',
      ]),
      recordedAt: t0,
    );
    expect(result, isA<WechatTransferIssue>());
  });

  test('W-03 对方转入的待收款 / 已退还 / 已过期 → skip，不生成流水', () {
    for (final lines in [
      ['1.00', '待你收款', '24小时内未领取将退还'],
      ['1.00', '已退还', '零钱'],
      ['1.00', '已过期', '零钱'],
    ]) {
      expect(
        parseWechatTransferPage(page(lines), recordedAt: t0),
        isA<WechatTransferSkip>(),
      );
    }
  });

  test('W-03b 我方出账的退还 / 过期 → 状态事件，交给状态机生成反向流水', () {
    final refunded = parseWechatTransferPage(
      page(const [
        '转账给 方晶',
        '1.00',
        '已退还',
        '零钱',
        '转账时间',
        '2026年11月14日 10:05:21',
      ]),
      recordedAt: t0,
    ) as WechatTransferObserve;
    expect(refunded.observation.kind, WechatTransferEventKind.refunded);
    expect(refunded.observation.occurredAt, DateTime(2026, 11, 14, 10, 5, 21));
    final expired = parseWechatTransferPage(
      page(const [
        '转账给 方晶',
        '1.00',
        '已过期',
        '零钱',
        '转账时间',
        '2026年11月14日 10:05:21',
      ]),
      recordedAt: t0,
    ) as WechatTransferObserve;
    expect(expired.observation.kind, WechatTransferEventKind.expired);
  });

  test('W-04 转账前确认页 → intent，读显式付款方式', () {
    final result = parseWechatTransferPage(
      page(const ['转账给 方晶', '1.00', '付款方式', '零钱通', '添加备注']),
      recordedAt: t0,
    );
    final observation = (result as WechatTransferObserve).observation;
    expect(observation.kind, WechatTransferEventKind.intent);
    expect(observation.accountHint, '零钱通');
    expect(observation.accountInferred, isFalse);
    expect(observation.occurredAt, t0);
  });

  test('W-05 详情页没有金额也给出状态观察', () {
    final result = parseWechatTransferPage(
      page(const [
        '转账给 方晶',
        '已收款',
        '零钱',
        '转账时间',
        '2026年11月14日 10:05:21',
      ]),
      recordedAt: t0,
    );
    final observation = (result as WechatTransferObserve).observation;
    expect(observation.kind, WechatTransferEventKind.confirmed);
    expect(observation.amountCents, isNull);
  });

  test('W-06 没有账户行 / 非转账页', () {
    final noAccount = parseWechatTransferPage(
      page(const [
        '转账给 方晶',
        '1.00',
        '转账时间',
        '2026年11月14日 10:05:21',
      ]),
      recordedAt: t0,
    );
    expect((noAccount as WechatTransferObserve).observation.accountHint, isNull);
    expect(
      parseWechatTransferPage(
        page(const ['支付成功', '¥12.00']),
        recordedAt: t0,
      ),
      isA<NotWechatTransfer>(),
    );
  });

  test('W-07 终态页读不到转账时间 → skip，不拿采集时刻冒充', () {
    expect(
      parseWechatTransferPage(
        page(const ['转账给 方晶', '1.00', '已退还', '零钱']),
        recordedAt: t0,
      ),
      isA<WechatTransferSkip>(),
    );
  });

  test('W-08 「己退还 / 己过期」OCR 误字也识别为终态', () {
    final refunded = parseWechatTransferPage(
      page(const [
        '转账给 方晶',
        '1.00',
        '己退还',
        '零钱',
        '转账时间',
        '2026年11月14日 10:05:21',
      ]),
      recordedAt: t0,
    ) as WechatTransferObserve;
    expect(refunded.observation.kind, WechatTransferEventKind.refunded);
    final expired = parseWechatTransferPage(
      page(const [
        '转账给 方晶',
        '1.00',
        '己过期',
        '零钱',
        '转账时间',
        '2026年11月14日 10:05:21',
      ]),
      recordedAt: t0,
    ) as WechatTransferObserve;
    expect(expired.observation.kind, WechatTransferEventKind.expired);
  });

  test('W-09 有账单详情但没有状态词 → skip，不冒充发起页', () {
    expect(
      parseWechatTransferPage(
        page(const [
          '转账给 方晶',
          '1.00',
          '零钱',
          '转账时间',
          '2026年11月14日 10:05:21',
          '账单详情',
        ]),
        recordedAt: t0,
      ),
      isA<WechatTransferSkip>(),
    );
  });

  test('W-10 支付成功页「待 XX 确认收款」→ 发起事件，时间取观察时刻', () {
    final result = parseWechatTransferPage(
      const PaymentPageText(
        packageName: 'com.tencent.mm',
        activity: 'com.tencent.mm.framework.app.UIPageFragmentActivity',
        lines: ['支付成功', '待胡子怡确认收款', '¥1.00', '完成'],
      ),
      recordedAt: t0,
    );
    final observation = (result as WechatTransferObserve).observation;
    expect(observation.kind, WechatTransferEventKind.initiated);
    expect(observation.direction, WechatTransferDirection.outgoing);
    expect(observation.counterparty, '胡子怡');
    expect(observation.amountCents, 100);
    expect(observation.occurredAt, t0);
    expect(observation.accountHint, isNull);
    expect(observation.timeInferred, isTrue);
  });

  test('W-11 同一 Activity 的普通网页不冒充转账页', () {
    expect(
      parseWechatTransferPage(
        const PaymentPageText(
          packageName: 'com.tencent.mm',
          activity: 'com.tencent.mm.framework.app.UIPageFragmentActivity',
          lines: ['今日头条', '某篇文章标题', '阅读 1234'],
        ),
        recordedAt: t0,
      ),
      isA<NotWechatTransfer>(),
    );
  });

  test('W-12 支付成功页的「待你确认收款」是对方转入，不记支出', () {
    expect(
      parseWechatTransferPage(
        const PaymentPageText(
          packageName: 'com.tencent.mm',
          activity: 'com.tencent.mm.framework.app.UIPageFragmentActivity',
          lines: ['¥1.00', '待你确认收款'],
        ),
        recordedAt: t0,
      ),
      isA<WechatTransferSkip>(),
    );
  });

  test('W-13 真机待收款页「待胡子怡收款」→ 发起事件（无「转账给」）', () {
    final result = parseWechatTransferPage(
      page(const [
        '待胡子怡收款',
        '0.01',
        '1天內对方未收款,将退还给你。提醒对方收款',
        '转账时间',
        '2026年11月14日 22:20:44',
        '账单译情',
      ]),
      recordedAt: t0,
    );
    final observation = (result as WechatTransferObserve).observation;
    expect(observation.kind, WechatTransferEventKind.initiated);
    expect(observation.counterparty, '胡子怡');
    expect(observation.amountCents, 1);
    expect(observation.occurredAt, DateTime(2026, 11, 14, 22, 20, 44));
  });

  test('W-14 出账退还页读「已退款到零钱」作为退款账户', () {
    final result = parseWechatTransferPage(
      page(const [
        '转账给 方晶',
        '0.01',
        '已退还',
        '己退款到零钱线 详情',
        '转账时间',
        '2026年11月14日 10:01:49',
        '退款时间',
        '2026年11月14日 10:02:37',
        '账单详情',
      ]),
      recordedAt: t0,
    );
    final observation = (result as WechatTransferObserve).observation;
    expect(observation.kind, WechatTransferEventKind.refunded);
    expect(observation.accountHint, '零钱');
  });

  test('W-15 没有出账语境的退回页仍跳过，不记成收入', () {
    expect(
      parseWechatTransferPage(
        page(const [
          'LOVe',
          '“you 已退还',
          '0.01',
          '己退款到零钱线 详情',
          '2026年11月14日 10:01:49',
          '转账时间',
          '退款时间',
          '2026年11月14日 10:02:37',
          '|账单详情',
        ]),
        recordedAt: t0,
      ),
      isA<WechatTransferSkip>(),
    );
  });

  test('W-16 详情页「胡子怡已收款」→ 对方已收款', () {
    final result = parseWechatTransferPage(
      page(const [
        '胡子怡已收款',
        '0.01',
        '转账时间',
        '2026年11月14日 22:20:44',
        '账单详情',
      ]),
      recordedAt: t0,
    );
    final observation = (result as WechatTransferObserve).observation;
    expect(observation.kind, WechatTransferEventKind.confirmed);
    expect(observation.amountCents, 1);
  });

  test('W-18 对方已收款页行序打乱：转账时间取较早的那条', () {
    // 真机 OCR 的行框排序会变，收款时间可能排到转账时间前面；
    // 早的那条才是转账时间，也是和发起页对齐的键。
    final result = parseWechatTransferPage(
      page(const [
        '胡子怡已收款',
        '0.01',
        '2026年11月14日 22:23:54',
        '收款时间',
        '2026年11月14日 22:20:44',
        '转账时间',
        '账单详情',
      ]),
      recordedAt: t0,
    );
    final observation = (result as WechatTransferObserve).observation;
    expect(observation.kind, WechatTransferEventKind.confirmed);
    expect(observation.occurredAt, DateTime(2026, 11, 14, 22, 20, 44));
  });

  test('W-17 「你已收款，资金已存入零钱」不再交给 JSON，由转账线直接记收入', () {
    final result = parseWechatTransferPage(
      page(const [
        '你已收款，资金已存入零钱',
        '1.00',
        '转账时间',
        '2026年11月14日 09:47:46',
        '收款时间',
        '2026年11月14日 09:47:54',
        '账单详情',
      ]),
      recordedAt: t0,
    );
    final draft = (result as WechatTransferIncome).draft;
    expect(draft.direction, Direction.inflow);
    expect(draft.occurredAt, DateTime(2026, 11, 14, 9, 47, 54));
    // 收款页不显示汇款人，不编造对方。
    expect(draft.counterparty, '');
  });
}
