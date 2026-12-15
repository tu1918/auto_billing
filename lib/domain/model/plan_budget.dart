/// 计划与预算是一一对应的同一节点，区别只在读取时关注行为还是额度。
enum PlanBudgetDirection { inflow, outflow }

DateTime planBudgetDay(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// 计划预算的有效期间，首尾两天都包含在内。
final class PlanBudgetPeriod {
  PlanBudgetPeriod({required DateTime start, required DateTime end})
    : start = planBudgetDay(start),
      end = planBudgetDay(end) {
    if (this.end.isBefore(this.start)) {
      throw ArgumentError('计划结束日期不能早于开始日期');
    }
  }

  final DateTime start;
  final DateTime end;

  bool containsDay(DateTime day) {
    final value = planBudgetDay(day);
    return !value.isBefore(start) && !value.isAfter(end);
  }

  bool contains(PlanBudgetPeriod other) =>
      !other.start.isBefore(start) && !other.end.isAfter(end);

  Map<String, Object?> toJson() => {
    'start': start.toIso8601String(),
    'end': end.toIso8601String(),
  };

  factory PlanBudgetPeriod.fromJson(Map<String, Object?> json) =>
      PlanBudgetPeriod(
        start: DateTime.parse(json['start']! as String),
        end: DateTime.parse(json['end']! as String),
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
  final PlanBudgetPeriod period;

  /// 空表示沿用父节点的平摊规则。根节点必须明确指定投影。
  final PlanBudgetProjection? projection;

  Map<String, Object?> toJson() => {
    'id': id,
    if (parentId != null) 'parentId': parentId,
    'title': title,
    'direction': direction.name,
    'amountCents': amountCents,
    'period': period.toJson(),
    if (projection != null) 'projection': projection!.toJson(),
  };

  factory PlanBudgetNode.fromJson(Map<String, Object?> json) => PlanBudgetNode(
    id: json['id']! as String,
    parentId: json['parentId'] as String?,
    title: json['title']! as String,
    direction: PlanBudgetDirection.values.byName(json['direction']! as String),
    amountCents: json['amountCents']! as int,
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
    required this.period,
    this.parentId,
    this.projection,
  });

  final String? parentId;
  final String title;
  final PlanBudgetDirection direction;
  final int amountCents;
  final PlanBudgetPeriod period;
  final PlanBudgetProjection? projection;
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

  /// 父预算已经向直接子计划分配的总额。
  int allocatedByParent(String id) =>
      childrenOf(id).fold(0, (sum, child) => sum + child.amountCents);

  int availableAt(String id) {
    final node = byId(id);
    if (node == null) throw ArgumentError.value(id, 'id', '计划预算不存在');
    return node.amountCents - allocatedByParent(id);
  }

  bool isLeaf(String id) => childrenOf(id).isEmpty;
}

/// 指定日期由执行预算产生的计划金额。
///
/// [byNode] 包含每个节点的当日值：叶子是自己的投影，内部节点只汇总直接和间接
/// 子计划。未分配的父额度不是具体计划，不进入每日金额。
final class PlanBudgetDayView {
  PlanBudgetDayView({required this.day, required Map<String, int> byNode})
    : byNode = Map.unmodifiable(byNode);

  final DateTime day;
  final Map<String, int> byNode;

  int amountOf(String nodeId) => byNode[nodeId] ?? 0;

  int totalOf(PlanBudgetDirection direction, PlanBudgetView tree) {
    return tree.nodes
        .where((node) => node.parentId == null && node.direction == direction)
        .fold(0, (sum, node) => sum + amountOf(node.id));
  }
}
