import '../domain/model/op.dart';

final class AppendOutcome {
  const AppendOutcome({required this.version, required this.opIds});

  final int version;
  final List<String> opIds;
}

sealed class AppendResult {
  const AppendResult();
}

final class AppendAccepted extends AppendResult {
  const AppendAccepted(this.outcome);

  final AppendOutcome outcome;
}

final class AppendRejected extends AppendResult {
  const AppendRejected(this.currentVersion);

  final int currentVersion;
}

final class StoreFailure implements Exception {
  const StoreFailure(this.message);

  final String message;

  @override
  String toString() => 'StoreFailure: $message';
}

/// 证据的唯一写入方。append 必须在同一个事务里落盘，失败即整批不生效。
abstract interface class LedgerStore {
  Future<int> version();

  Future<List<Op>> readAll();

  Future<AppendResult> append(List<Op> ops, {required int base});
}
