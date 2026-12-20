import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/replay_parses.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/parser/notify.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/payment_page.dart';
import 'package:flowledger/domain/parser/sms.dart';
import 'package:flowledger/infra/store/memory_store.dart';

/// 真机样本只在本地存在（test/fixtures/real/ 已 gitignore）。
/// 用 `flutter test test/regression/real_ledger_test.dart` 在开发机跑。
final fixture = File('test/fixtures/real/op_log.jsonl');

/// 内置适配文件直接从仓库读，和打包进 App 的是同一份 JSON。
List<PageExtension> builtinExtensions() => [
  for (final file in Directory('assets/pages').listSync().whereType<File>())
    PageExtension.fromJsonString(file.readAsStringSync()),
];

final _pageVersion = paymentPageParserVersion * 1000000000000 + 1;

final class FixedClock implements Clock {
  @override
  DateTime now() => DateTime(2026, 11, 10, 22);
}

final class SeqIdGen implements IdGen {
  int _next = 0;
  @override
  String newId() => 'replay-${_next++}';
}

Future<LedgerSession> realSession() async {
  final ops = <Op>[];
  for (final line in fixture.readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    final batch = jsonDecode(line) as Map<String, Object?>;
    for (final raw in batch['ops']! as List<Object?>) {
      ops.add(Op.fromJson((raw! as Map).cast<String, Object?>()));
    }
  }
  final store = MemoryStore();
  await store.append(ops, base: 0);
  final session = LedgerSession(
    store: store,
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  final extensions = builtinExtensions();
  await ReplayParsedUseCase(
    session: session,
    parsers: {
      TxnSource.notify: const ReplaySpec(
        version: notifyParserVersion,
        parse: parseNotifyEvent,
      ),
      TxnSource.sms: const ReplaySpec(
        version: smsParserVersion,
        parse: parseSmsEvent,
      ),
      TxnSource.page: ReplaySpec(
        version: _pageVersion,
        parse: (event) => parsePaymentPageEvent(event, extensions: extensions),
      ),
    },
  )();
  return session;
}

List<Txn> between(LedgerView view, DateTime start, DateTime end, int cents) =>
    view.txnsOf()
        .where(
          (txn) =>
              txn.amountCents == cents &&
              !txn.occurredAt.isBefore(start) &&
              txn.occurredAt.isBefore(end),
        )
        .toList();

void main() {
  final skip = !fixture.existsSync();

  test('REAL-01 旧支付宝的不计收支商户消费现在算支出', () async {
    final session = await realSession();
    final txn = between(
      session.view,
      DateTime(2026, 10, 29, 12, 8),
      DateTime(2026, 10, 29, 12, 9),
      1500,
    ).single;

    expect(txn.description, '公共服务平台餐厅');
    expect(txn.flow, FlowKind.expense);
    expect(txn.direction, Direction.outflow);
  }, skip: skip);

  test('REAL-02 10-29 的 100 / 268 认出小荷包↔余额↔银行卡，提现与微信转账各自独立', () async {
    final session = await realSession();
    for (final cents in [10000, 26800]) {
      final chain = between(
        session.view,
        DateTime(2026, 10, 29, 12, 10),
        DateTime(2026, 10, 29, 12, 20),
        cents,
      );
      expect(chain, hasLength(5), reason: '$cents 应识别出五条腿');

      final pouch = chain.singleWhere(
        (txn) => txn.accountId?.contains('小荷包') ?? false,
      );
      final balanceIn = chain.singleWhere(
        (txn) =>
            txn.accountId == 'acct:支付宝余额' && txn.direction == Direction.inflow,
      );
      final withdraw = chain.singleWhere(
        (txn) =>
            txn.accountId == 'acct:支付宝余额' && txn.description.contains('提现'),
      );
      final bankIn = chain.singleWhere(
        (txn) =>
            (txn.accountId?.contains('浙江农商') ?? false) &&
            txn.direction == Direction.inflow &&
            txn.description.contains('提现'),
      );
      final wechat = chain.singleWhere(
        (txn) => txn.description.contains('微信转账'),
      );

      // 小荷包、余额与银行卡是同一笔转账的四条腿，中间经过余额。
      expect(pouch.groupId, isNotNull);
      expect(balanceIn.groupId, pouch.groupId);
      expect(withdraw.groupId, pouch.groupId);
      expect(bankIn.groupId, pouch.groupId);
      expect(pouch.flow, FlowKind.transfer);
      expect(balanceIn.flow, FlowKind.transfer);
      expect(withdraw.flow, FlowKind.transfer);
      expect(bankIn.flow, FlowKind.transfer);
      expect(pouch.counterparty, contains('浙江农商'));
      expect(bankIn.counterparty, contains('小荷包'));

      // 银行卡的微信转账是对外一笔，单独保留。
      expect(wechat.direction, Direction.outflow);
      expect(wechat.accountId, contains('浙江农商'));
      expect(wechat.groupId, isNull);
    }
  }, skip: skip);

  test('REAL-02b 10-17 小荷包→小荷包识别为一次过路转账，余额两条保留', () async {
    final session = await realSession();
    final legs = between(
      session.view,
      DateTime(2026, 10, 17, 7, 37, 28),
      DateTime(2026, 10, 17, 7, 37, 29),
      20000,
    );
    expect(legs, hasLength(4));

    final group = session.view.groups.singleWhere(
      (item) => item.txnIds.toSet().containsAll(legs.map((txn) => txn.id)),
    );
    expect(group.fromAccountId, contains('生活费'));
    expect(group.toAccountId, contains('小猫基金'));

    final source = legs.singleWhere(
      (txn) => txn.accountId?.contains('生活费') ?? false,
    );
    final target = legs.singleWhere(
      (txn) => txn.accountId?.contains('小猫基金') ?? false,
    );
    expect(source.counterparty, contains('小猫基金'));
    expect(target.counterparty, contains('生活费'));

    // 经过支付宝余额的两条腿仍在组内，作为路径证据。
    final balance = legs.where((txn) => txn.accountId == 'acct:支付宝余额');
    expect(balance, hasLength(2));
    expect(balance.every((txn) => txn.groupId == group.id), isTrue);
  }, skip: skip);

  test('REAL-03 支付页面重复采集与账单合并为一笔', () async {
    final session = await realSession();

    final lunch = between(
      session.view,
      DateTime(2026, 11, 9, 12, 6),
      DateTime(2026, 11, 9, 12, 7),
      1500,
    ).single;
    expect(lunch.sources, {TxnSource.csv, TxnSource.page});

    final grocery = between(
      session.view,
      DateTime(2026, 11, 9, 18, 8),
      DateTime(2026, 11, 9, 18, 9),
      2480,
    ).single;
    expect(grocery.sources, {TxnSource.csv, TxnSource.page});

    final withdraw = between(
      session.view,
      DateTime(2026, 11, 7, 13, 32),
      DateTime(2026, 11, 7, 13, 33),
      4000,
    );
    expect(withdraw, hasLength(1));
    expect(withdraw.single.sources, {TxnSource.csv, TxnSource.page});

    // 11-10 的页面采集只剩真实支付：12:05 的 15.00（结果页与详情页合并后
    // 一笔）、08:21 的 2.00、15:27 的 49.92；首页消息卡不再生成流水。
    final nov10 = session.view.txnsOf()
        .where(
          (txn) =>
              !txn.occurredAt.isBefore(DateTime(2026, 11, 10)) &&
              txn.occurredAt.isBefore(DateTime(2026, 11, 11)) &&
              txn.sources.contains(TxnSource.page),
        )
        .toList();
    final amounts = [for (final txn in nov10) txn.amountCents];
    expect(amounts.toSet(), {1500, 200, 4992});

    // 15:30 是采集侧去重修复前对同一张结果页的再次读取，间隔超过 60 秒，
    // 账本不自动合并同额页面流水，而是按「疑似同一笔」交给用户确认。
    final repeated = nov10.where((txn) => txn.amountCents == 4992).toList();
    expect(repeated, hasLength(3));
    expect(
      session.view.pending.any(
        (item) =>
            item.kind == PendingKind.mergeCandidate &&
            item.candidateTxnIds.toSet().containsAll(
              repeated.map((txn) => txn.id),
            ),
      ),
      isTrue,
    );
  }, skip: skip);

  test('REAL-04 真机 1548.92 结果页按成功词同行金额记账', () async {
    final session = await realSession();
    final txn = between(
      session.view,
      DateTime(2026, 11, 11, 20, 47),
      DateTime(2026, 11, 11, 20, 48),
      154892,
    ).single;

    expect(txn.direction, Direction.outflow);
    expect(txn.accountId, contains('工商银行储蓄卡'));
    expect(txn.sources, {TxnSource.page});
  }, skip: skip);

  test('REAL-05 真机 500 元转账收款页不再记成一条反向支出', () async {
    final session = await realSession();
    final rows = between(
      session.view,
      DateTime(2026, 11, 7, 19, 34, 29),
      DateTime(2026, 11, 7, 19, 34, 30),
      500,
    );

    expect(rows, hasLength(1));
    expect(rows.single.direction, Direction.inflow);
    expect(rows.single.sources, {TxnSource.csv, TxnSource.page});
    expect(rows.single.counterparty, 't*********5');
    expect(rows.single.description, '淘宝评价奖励');
    expect(rows.single.flow, FlowKind.income);
  }, skip: skip);

  test('REAL-06 真机提现页补上收款银行，和账单合并为一笔', () async {
    final session = await realSession();
    final rows = between(
      session.view,
      DateTime(2026, 11, 7, 13, 32, 7),
      DateTime(2026, 11, 7, 13, 32, 8),
      4000,
    );

    expect(rows, hasLength(1));
    expect(rows.single.counterparty, contains('中国工商银行'));
    expect(rows.single.sources, {TxnSource.csv, TxnSource.page});
  }, skip: skip);

  test('REAL-07 真机收银台 1548.92 页读出商户与付款卡', () async {
    final session = await realSession();
    final txn = between(
      session.view,
      DateTime(2026, 11, 11, 20, 47),
      DateTime(2026, 11, 11, 20, 48),
      154892,
    ).single;

    expect(txn.counterparty, '北京八斗学院');
    expect(txn.accountId, contains('工商银行储蓄卡'));
    expect(txn.sources, {TxnSource.page});
  }, skip: skip);
}
