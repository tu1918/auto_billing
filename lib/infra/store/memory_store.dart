import '../../domain/model/op.dart';
import '../../ports/ledger_store.dart';

final class MemoryStore implements LedgerStore {
  MemoryStore({this._failOn});

  final bool Function(List<Op> ops)? _failOn;
  final List<Op> _ops = [];
  int _version = 0;

  @override
  Future<int> version() async => _version;

  @override
  Future<List<Op>> readAll() async => List.unmodifiable(_ops);

  @override
  Future<AppendResult> append(List<Op> ops, {required int base}) async {
    if (base != _version) return AppendRejected(_version);
    if (_failOn?.call(ops) ?? false) {
      throw const StoreFailure('模拟写入失败');
    }
    _ops.addAll(ops);
    _version += ops.length;
    return AppendAccepted(
      AppendOutcome(
        version: _version,
        opIds: ops.map((op) => op.id).toList(),
      ),
    );
  }

  @override
  Future<void> rewrite(List<Op> ops) async {
    _ops
      ..clear()
      ..addAll(ops);
    _version = ops.length;
  }
}
