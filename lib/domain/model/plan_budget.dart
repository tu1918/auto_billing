/// 计划与预算是一一对应的同一节点，区别只在读取时关注行为还是额度。
enum PlanBudgetDirection { inflow, outflow }

DateTime planBudgetDay(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// 计划预算的有效期间，首尾两天都包含在内。
///
/// [end] 为空表示不设结束日：从 [start] 起一直有效，直到计划被封存。
final class PlanBudgetPeriod {
  PlanBudgetPeriod({required DateTime start, DateTime? end})
    : start = planBudgetDay(start),
      end = end == null ? null : planBudgetDay(end) {
    final endDay = this.end;
    if (endDay != null && endDay.isBefore(this.start)) {
      throw ArgumentError('计划结束日期不能早于开始日期');
    }
  }

  final DateTime start;

  /// 最后一天（含当天）；空 = 不设结束日。
  final DateTime? end;

  bool get isOpenEnded => end == null;

  bool containsDay(DateTime day) {
    final value = planBudgetDay(day);
    if (value.isBefore(start)) return false;
    final endDay = end;
    return endDay == null || !value.isAfter(endDay);
  }

  bool contains(PlanBudgetPeriod other) {
    if (other.start.isBefore(start)) return false;
    final endDay = end;
    if (endDay == null) return true;
    final otherEnd = other.end;
    return otherEnd != null && !otherEnd.isAfter(endDay);
  }

  Map<String, Object?> toJson() => {
    'start': start.toIso8601String(),
    if (end != null) 'end': end!.toIso8601String(),
  };

  factory PlanBudgetPeriod.fromJson(Map<String, Object?> json) =>
      PlanBudgetPeriod(
        start: DateTime.parse(json['start']! as String),
        end: json['end'] == null
            ? null
            : DateTime.parse(json['end']! as String),
      );
}

/// 某个具体日期的金额。相同日期在一个投影里只能出现一次。
final class PlanBudgetAmountOnDay {
  const PlanBudgetAmountOnDay({required this.day, required this.amountCents});

  final DateTime day;
  final int amountCents;

  Map<String, Object?> toJson() => {
    'day': day.toIso8601String(),
    'amountCents': amountCents,
  };

  factory PlanBudgetAmountOnDay.fromJson(Map<String, Object?> json) =>
      PlanBudgetAmountOnDay(
        day: DateTime.parse(json['day']! as String),
        amountCents: json['amountCents']! as int,
      );
}

/// 把预算金额投影为每日计划的规则。
///
/// 平摊规则与金额无关，可以被子节点继承；逐日金额属于具体额度，不能原样继承。
sealed class PlanBudgetProjection {
  const PlanBudgetProjection();

  Map<String, Object?> toJson();

  factory PlanBudgetProjection.fromJson(Map<String, Object?> json) =>
      switch (json['kind']) {
        'straightLine' => const PlanBudgetStraightLineProjection(),
        'byDay' => PlanBudgetByDayProjection(
          entries: (json['entries']! as List<Object?>)
              .map(
                (entry) => PlanBudgetAmountOnDay.fromJson(
                  entry! as Map<String, Object?>,
                ),
              )
              .toList(growable: false),
        ),
        final kind => throw FormatException('未知的计划预算投影：$kind'),
      };
}

/// 把预算在该预算自身的有效日期上平均摊开。
final class PlanBudgetStraightLineProjection extends PlanBudgetProjection {
  const PlanBudgetStraightLineProjection();

  @override
  Map<String, Object?> toJson() => {'kind': 'straightLine'};
}

/// 明确指定每一天的金额；具体事项和自定义日程都用这一种表达。
final class PlanBudgetByDayProjection extends PlanBudgetProjection {
  const PlanBudgetByDayProjection({required this.entries});

  final List<PlanBudgetAmountOnDay> entries;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'byDay',
    'entries': entries.map((entry) => entry.toJson()).toList(),
  };
}

/// 一个计划预算节点。计划与预算共用 [id]，不另设预算身份。
final class PlanBudgetNode {
  const PlanBudgetNode({
    required this.id,
    required this.title,
    required this.direction,
    required this.amountCents,
    this.ownAmountCents,
    required this.period,
    this.parentId,
    this.projection,
  });

  final String id;
  final String? parentId;
  final String title;
  final PlanBudgetDirection direction;

  /// 支出时是可用额度，收入时是收入目标；两种方向使用同一个字段。
  final int amountCents;

  /// 这个节点自己直接负责的部分。
  ///
  /// 父节点没有子项时，二者通常相等；作为分配容器时可以是 0。旧事件没有这个
  /// 字段，读取时由 [PlanBudgetView.ownAmountAt] 按旧叶子规则解释。
  final int? ownAmountCents;
  final PlanBudgetPeriod period;

  /// 空表示沿用父节点的平摊规则。根节点必须明确指定投影。
  final PlanBudgetProjection? projection;

  Map<String, Object?> toJson() => {
    'id': id,
    if (parentId != null) 'parentId': parentId,
    'title': title,
    'direction': direction.name,
    'amountCents': amountCents,
    if (ownAmountCents != null) 'ownAmountCents': ownAmountCents,
    'period': period.toJson(),
    if (projection != null) 'projection': projection!.toJson(),
  };

  factory PlanBudgetNode.fromJson(Map<String, Object?> json) => PlanBudgetNode(
    id: json['id']! as String,
    parentId: json['parentId'] as String?,
    title: json['title']! as String,
    direction: PlanBudgetDirection.values.byName(json['direction']! as String),
    amountCents: json['amountCents']! as int,
    ownAmountCents: json['ownAmountCents'] as int?,
    period: PlanBudgetPeriod.fromJson(json['period']! as Map<String, Object?>),
    projection: switch (json['projection']) {
      null => null,
      final value => PlanBudgetProjection.fromJson(
        value as Map<String, Object?>,
      ),
    },
  );
}

/// 所有界面共用的创建请求。界面来源不属于模型输入。
final class CreatePlanBudget {
  const CreatePlanBudget({
    required this.title,
    required this.direction,
    required this.amountCents,
    this.ownAmountCents,
    required this.period,
    this.parentId,
    this.projection,
    this.fundFromAncestors = false,
  });

  final String? parentId;
  final String title;
  final PlanBudgetDirection direction;
  final int amountCents;

  /// 创建后由节点自己直接负责的额度，其余额度留给以后分配。
  ///
  /// 未提供时整笔额度都由自己负责。要创建只负责分配的容器，应明确传 0。
  final int? ownAmountCents;
  final PlanBudgetPeriod period;
  final PlanBudgetProjection? projection;

  /// 父计划未分配额度不足时，是否沿父链向上借用未分配额度。
  final bool fundFromAncestors;
}

/// 一次创建一棵计划预算树：根节点加上已经确定好的直接子项。
///
/// 动态预算先由明细汇总出总额，再由这个命令把根和明细放进同一个事务。
final class CreatePlanBudgetTree {
  const CreatePlanBudgetTree({required this.root, this.children = const []});

  final CreatePlanBudget root;
  final List<CreatePlanBudget> children;
}

/// 修订节点的名称、总额、期间和投影，不暗中改动自己负责的额度。
///
/// [projection] 是修订后的完整投影；`null` 明确表示改为继承父级平摊规则。
final class RevisePlanBudget {
  const RevisePlanBudget({
    required this.nodeId,
    required this.title,
    required this.amountCents,
    required this.period,
    required this.projection,
    this.ownAmountCents,
    this.effectiveOn,
  });

  final String nodeId;
  final String title;
  final int amountCents;
  final PlanBudgetPeriod period;
  final PlanBudgetProjection? projection;

  /// 同时调整自己负责的额度；空表示保持现状。
  ///
  /// 逐日投影的合计必须等于自己负责的额度，所以从父计划让出额度时必须
  /// 和投影在同一次修订里一起改，中间状态才不会违反不变量。
  final int? ownAmountCents;

  /// 修订从哪一天开始生效；空表示决定发生的当天。
  final DateTime? effectiveOn;
}

/// 在自己直接负责和未分配之间调整额度。
final class SetPlanBudgetOwnShare {
  const SetPlanBudgetOwnShare({
    required this.nodeId,
    required this.ownAmountCents,
    this.effectiveOn,
  });

  final String nodeId;
  final int ownAmountCents;
  final DateTime? effectiveOn;
}

/// 一个直接子项的新分配额；可选择在同一个决定里更新完整投影。
final class PlanBudgetAllocationChange {
  const PlanBudgetAllocationChange({
    required this.childId,
    required this.amountCents,
    this.ownAmountCents,
  }) : changesProjection = false,
       projection = null;

  const PlanBudgetAllocationChange.withProjection({
    required this.childId,
    required this.amountCents,
    this.ownAmountCents,
    required this.projection,
  }) : changesProjection = true;

  final String childId;
  final int amountCents;

  /// 同时调整自己直接负责的额度；空表示保留原职责。
  ///
  /// 收回一个叶子的额度时通常同时降低这个值，不能只减少总额而让承诺超出总额。
  final int? ownAmountCents;
  final bool changesProjection;
  final PlanBudgetProjection? projection;
}

/// 只调整一个父节点的直接子项。
///
/// 子项新额度的净增加只能使用父节点尚未分配的额度；净减少自动回到该额度。
final class RebalancePlanBudget {
  const RebalancePlanBudget({
    required this.parentId,
    required this.children,
    this.effectiveOn,
  });

  final String parentId;
  final List<PlanBudgetAllocationChange> children;
  final DateTime? effectiveOn;
}

final class SealPlanBudget {
  const SealPlanBudget({required this.nodeId, required this.effectiveOn});

  final String nodeId;
  final DateTime effectiveOn;
}

final class ReopenPlanBudget {
  const ReopenPlanBudget({required this.nodeId, required this.effectiveOn});

  final String nodeId;
  final DateTime effectiveOn;
}

final class MovePlanBudget {
  const MovePlanBudget({
    required this.nodeId,
    required this.newParentId,
    required this.effectiveOn,
  });

  final String nodeId;

  /// 空表示移动到该方向的根层。
  final String? newParentId;
  final DateTime effectiveOn;
}

/// 计划与预算共用的引用。
final class PlanBudgetRef {
  const PlanBudgetRef(this.id);

  final String id;
}

final class PlanBudgetView {
  const PlanBudgetView({required this.nodes});

  final List<PlanBudgetNode> nodes;

  PlanBudgetNode? byId(String id) {
    for (final node in nodes) {
      if (node.id == id) return node;
    }
    return null;
  }

  Iterable<PlanBudgetNode> childrenOf(String id) =>
      nodes.where((node) => node.parentId == id);

  /// 节点自己直接负责的额度。旧节点按“叶子全部负责、父节点只负责分配”解释。
  int ownAmountAt(String id) {
    final node = byId(id);
    if (node == null) throw ArgumentError.value(id, 'id', '计划预算不存在');
    return node.ownAmountCents ?? (isLeaf(id) ? node.amountCents : 0);
  }

  /// 父预算已经向直接子计划分配的总额。
  int allocatedByParent(String id) =>
      childrenOf(id).fold(0, (sum, child) => sum + child.amountCents);

  int availableAt(String id) {
    final node = byId(id);
    if (node == null) throw ArgumentError.value(id, 'id', '计划预算不存在');
    return node.amountCents - ownAmountAt(id) - allocatedByParent(id);
  }

  bool isLeaf(String id) => childrenOf(id).isEmpty;
}

/// 指定日期由执行预算产生的计划金额。
///
/// [byNode] 包含每个节点的当日值：叶子是自己的投影，内部节点只汇总直接和间接
/// 子计划。未分配的父额度不是具体计划，不进入每日金额。
final class PlanBudgetDayView {
  PlanBudgetDayView({
    required this.day,
    required Map<String, int> ownByNode,
    required Map<String, int> byNode,
  }) : ownByNode = Map.unmodifiable(ownByNode),
       byNode = Map.unmodifiable(byNode);

  final DateTime day;
  final Map<String, int> ownByNode;
  final Map<String, int> byNode;

  /// 节点自己直接负责部分在这一天的金额，不含子项。
  int ownAmountOf(String nodeId) => ownByNode[nodeId] ?? 0;

  /// 节点自己直接负责部分加全部后代在这一天的汇总额。
  int amountOf(String nodeId) => byNode[nodeId] ?? 0;

  int totalOf(PlanBudgetDirection direction, PlanBudgetView tree) {
    return tree.nodes
        .where((node) => node.parentId == null && node.direction == direction)
        .fold(0, (sum, node) => sum + amountOf(node.id));
  }
}
