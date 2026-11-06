import 'dart:async';

import '../../core/clock.dart';
import '../../domain/derive.dart';
import '../../domain/fold.dart';
import '../../domain/model/evidence.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../ports/ledger_store.dart';

/// 一次写入里可用的上下文。append 接收构造闭包，
/// 保证 op 的 id 与时间只能来自注入的 Clock / IdGen。
final class LedgerTx {
  LedgerTx({
    required this.evidence,
    required this.view,
    required this.base,
    required this.deviceId,
  });

  final Evidence evidence;
  final LedgerView view;
  final int base;
  final String deviceId;
  final List<Op Function(String id, DateTime now)> _builders = [];

  List<Op Function(String id, DateTime now)> get builders =>
      List.unmodifiable(_builders);

  void append(Op Function(String id, DateTime now) build) {
    _builders.add(build);
  }
}

final class SessionRejected implements Exception {
  const SessionRejected(this.currentVersion);

  final int currentVersion;

  @override
  String toString() => 'SessionRejected: 版本冲突（当前 $currentVersion）';
}

/// 唯一写入口：所有变更串行执行，同一时刻只有一个写者。
final class LedgerSession {
  LedgerSession({
    required LedgerStore store,
    required Clock clock,
    required IdGen idGen,
    required String deviceId,
    DerivationConfig config = const DerivationConfig(),
  })  : _store = store,
        _clock = clock,
        _idGen = idGen,
        _deviceId = deviceId,
        _config = config;

  final LedgerStore _store;
  final Clock _clock;
  final IdGen _idGen;
  final String _deviceId;
  final DerivationConfig _config;

  Evidence _evidence = Evidence.empty();
  LedgerView _view = LedgerView.empty();
  Future<void> _tail = Future.value();

  Evidence get evidence => _evidence;

  LedgerView get view => _view;

  DateTime get now => _clock.now();

  Future<void> load() async {
    _evidence = fold(await _store.readAll());
    _view = derive(_evidence, _config);
  }

  Future<T> run<T>(Future<T> Function(LedgerTx tx) body) async {
    final previous = _tail;
    final gate = Completer<void>();
    _tail = gate.future;
    await previous;

    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        final base = await _store.version();
        final tx = LedgerTx(
          evidence: _evidence,
          view: _view,
          base: base,
          deviceId: _deviceId,
        );
        final executed = await body(tx);

        final ops = tx.builders
            .map((build) => build(_idGen.newId(), _clock.now()))
            .toList();

        if (ops.isEmpty) return executed;

        final result = await _store.append(ops, base: base);
        switch (result) {
          case AppendAccepted():
            await load();
            return executed;
          case AppendRejected():
            if (attempt == 1) throw SessionRejected(result.currentVersion);
            await load();
        }
      }
      throw StateError('unreachable');
    } finally {
      gate.complete();
    }
  }
}
