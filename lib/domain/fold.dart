import 'model/evidence.dart';
import 'model/op.dart';

/// 折叠：把证据序列压成证据状态。必须与逐个 apply 等价。
Evidence fold(Iterable<Op> ops) =>
    ops.fold(Evidence.empty(), (evidence, op) => evidence.apply(op));
