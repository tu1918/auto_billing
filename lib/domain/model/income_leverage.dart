/// 支出预算创建 / 调高时的收入负债比口径。
///
/// 收入负债比 = 超前金额 ÷ 预期收入。
/// - 超前金额：把待保存预算的下限放进可支配曲线后，窗口最低点跌破 0 的部分，
///   也就是这笔预算里有多少钱要花在未来还没到手的收入上；
/// - 预期收入：约束窗口（今天起约 12 个月）内的确定性收入期次合计；
///   账本里没有任何收入计划时回退为最近 12 个月实际收入合计。
///
/// 超过上限只要求二次确认或从其他预算调拨，不硬性禁止超前消费。
const int defaultIncomeLeverageLimitPercent = 20;

final class IncomeLeverageCheck {
  const IncomeLeverageCheck({
    required this.expectedIncomeCents,
    required this.gapCents,
    required this.limitPercent,
  });

  /// 窗口内预期收入基数 E。
  final int expectedIncomeCents;

  /// 超前金额 D，非负。
  final int gapCents;

  /// 生效的上限百分比。
  final int limitPercent;

  /// 收入基数缺失时的比率记为正无穷（有缺口即超限）。
  double get ratio {
    if (expectedIncomeCents > 0) {
      return gapCents / expectedIncomeCents;
    }
    return gapCents > 0 ? double.infinity : 0;
  }

  bool get hasGap => gapCents > 0;

  /// 用整数比较，避免浮点抖动。
  bool get exceeded {
    if (gapCents <= 0) return false;
    if (expectedIncomeCents <= 0) return true;
    return gapCents * 100 > expectedIncomeCents * limitPercent;
  }

  /// 本次允许的最大缺口（贴合上限）。
  int get allowedGapCents => expectedIncomeCents <= 0
      ? 0
      : expectedIncomeCents * limitPercent ~/ 100;

  /// 需要削减的缺口金额，让比率回到上限以内。
  int get overLimitCents {
    final over = gapCents - allowedGapCents;
    return over > 0 ? over : 0;
  }
}
