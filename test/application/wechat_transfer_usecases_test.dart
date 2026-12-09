import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/wechat_transfers.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/op.dart';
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

Future<LedgerSession> emptySession() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

void main() {
  test('U-01 三个决定各写一条 op', () async {
    final session = await emptySession();

    await AssignWechatTransferAccountUseCase(session: session)(
      transferId: 'raw:init',
      accountHint: '零钱通',
    );
    await MatchWechatTransferUseCase(session: session)(
      sourceRawId: 'raw:confirm',
      transferId: 'raw:init',
    );
    await IgnoreWechatTransferUseCase(session: session)(
      sourceRawId: 'raw:other',
    );

    expect(
      session.evidence.decisions
          .whereType<WechatTransferAccountAssigned>()
          .single
          .accountHint,
      '零钱通',
    );
    expect(
      session.evidence.decisions
          .whereType<WechatTransferMatched>()
          .single
          .transferId,
      'raw:init',
    );
    expect(
      session.evidence.decisions
          .whereType<WechatTransferIgnored>()
          .single
          .sourceRawId,
      'raw:other',
    );
  });

  test('U-02 添加流水后记录整组来源与流水 id', () async {
    final session = await emptySession();

    await HandleWechatTransferUseCase(session: session)(
      sourceRawIds: const ['raw:a', 'raw:b'],
      txnId: 'txn:manual:1',
    );

    final handled = session.evidence.decisions
        .whereType<WechatTransferHandled>()
        .single;
    expect(handled.sourceRawIds, ['raw:a', 'raw:b']);
    expect(handled.txnId, 'txn:manual:1');
  });
}
