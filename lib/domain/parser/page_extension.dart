import 'dart:convert';

import '../model/draft.dart';
import '../model/page_text.dart';

/// 页面适配扩展的加载/校验错误。坏文件整份拒绝，不带着半份规则上线。
final class PageExtensionError implements Exception {
  const PageExtensionError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 扩展匹配条件。只允许字面量，不写正则：扩展数据由应用侧导入，
/// 正则回溯会同时卡住采集与界面。
/// 例外是 `amount.regex` 与 `counterparty.regex`：加载期校验、
/// 禁嵌套量词，解析时单页共享 50ms 预算。
final class PageExtensionMatch {
  const PageExtensionMatch({
    required this.packageName,
    this.sources = const [],
    this.pageKinds = const [],
    this.activityContains = const [],
    this.anyLineContains = const [],
    this.noLineContains = const [],
    this.ocrActivityContains = const [],
  });

  final String packageName;

  /// 来源 key 列表。Android 是包名，iOS 是 `ios.wechat` 这类适配层 key；
  /// 空表示只匹配 [packageName]。旧文件不带这个字段，行为不变。
  final List<String> sources;

  /// 只匹配这些页面类型；空表示不限制。页面类型由适配层判定。
  final List<PageKind> pageKinds;

  /// Activity 子串，空表示整个包都匹配。
  final List<String> activityContains;

  /// 页面文字里至少出现其中一个词才匹配。
  final List<String> anyLineContains;

  /// 页面文字里出现任意一个词就不匹配。
  final List<String> noLineContains;

  /// 无障碍读不到文字的页面：对这些 Activity 截图 OCR。识别出的文字仍要
  /// 过传输层粗筛（成功词 + 数字）才入队，避免把容器的其它页面写进账本。
  final List<String> ocrActivityContains;

  bool matches(PaymentPageText page, List<String> lines) {
    final sourceMatch = sources.isEmpty
        ? page.packageName == packageName
        : sources.contains(page.packageName) || page.packageName == packageName;
    if (!sourceMatch) return false;
    if (pageKinds.isNotEmpty &&
        (page.pageKind == null || !pageKinds.contains(page.pageKind))) {
      return false;
    }
    if (activityContains.isNotEmpty &&
        !activityContains.any(page.activity.contains)) {
      return false;
    }
    if (anyLineContains.isNotEmpty &&
        !anyLineContains.any(
          (word) => lines.any((line) => line.contains(word)),
        )) {
      return false;
    }
    return !noLineContains.any(
      (word) => lines.any((line) => line.contains(word)),
    );
  }

  /// 两份规则是否在描述同一页。只看决定页面身份的字段（来源、页面类型、
  /// Activity 与页面文字约束），金额、方向等读法不同仍算同一页；
  /// 用于导入时提示重复。
  bool targetsSamePage(PageExtensionMatch other) {
    final left = sources.isEmpty ? {packageName} : {...sources, packageName};
    final right = other.sources.isEmpty
        ? {other.packageName}
        : {...other.sources, other.packageName};
    if (left.intersection(right).isEmpty) return false;
    if (pageKinds.isNotEmpty &&
        other.pageKinds.isNotEmpty &&
        !pageKinds.any(other.pageKinds.contains)) {
      return false;
    }
    if (!_intervalsOverlap(activityContains, other.activityContains)) {
      return false;
    }
    if (_excludes(other)) return false;
    return _intervalsOverlap(anyLineContains, other.anyLineContains);
  }

  static bool _intervalsOverlap(List<String> left, List<String> right) {
    if (left.isEmpty || right.isEmpty) return true;
    return left.any((a) => right.any((b) => a.contains(b) || b.contains(a)));
  }

  /// 一方要求出现的词被另一方禁止时，两份规则不可能命中同一页。
  bool _excludes(PageExtensionMatch other) {
    for (final word in noLineContains) {
      if (other.anyLineContains.any(
        (required) => word.contains(required) || required.contains(word),
      )) {
        return true;
      }
    }
    for (final word in other.noLineContains) {
      if (anyLineContains.any(
        (required) => word.contains(required) || required.contains(word),
      )) {
        return true;
      }
    }
    return false;
  }

  Map<String, Object?> toJson() => {
    'package': packageName,
    if (sources.isNotEmpty) 'sources': sources,
    if (pageKinds.isNotEmpty)
      'pageKinds': [for (final kind in pageKinds) kind.name],
    'activityContains': activityContains,
    'anyLineContains': anyLineContains,
    'noLineContains': noLineContains,
    if (ocrActivityContains.isNotEmpty)
      'ocrActivityContains': ocrActivityContains,
  };
}

/// 一条已编译的页面金额正则。声明文件里保存 [source]，加载规则时只编译一次，
/// 解析页面时直接复用 [pattern]。
final class PageAmountPattern {
  PageAmountPattern(this.source, this.pattern);

  final String source;
  final RegExp pattern;
}

/// 一条页面身份表征。正则命中只回答“当前 OCR 属于哪个页面类型”，
/// 不参与金额提取；它归属于所在的 [PageExtension]，因此天然只映射一个页面。
final class PageIdentityPattern {
  PageIdentityPattern(this.source, this.pattern, this.meaning);

  final String source;
  final RegExp pattern;

  /// 给规则管理页和审查矩阵阅读的语义说明，不参与解析。
  final String meaning;
}

/// 金额取数规则。声明 `regex` 时只按页面正则取数；否则按
/// 成功词同行 > 标签金额 > 成功词邻行 > 全页回退。
final class PageAmountRules {
  PageAmountRules({
    this.regex = const [],
    this.labels = const [],
    this.originalLabels = const [],
    this.noiseWords = const [],
    this.successLine = true,
  });

  /// 页面专属金额正则。在「压缩文本」上执行：每行去掉空白后用 `\n` 连接；
  /// 正则里的 `\s*` 可以跨行，但不会把两行文字拼成一个词。
  /// 每条正则必须且只能有一个捕获组，且该组只放金额文本；声明了正则后
  /// 不再回退到成功词、标签或全页金额，例如
  /// `实付款\s*[:：]?\s*¥?([0-9]+(?:\.[0-9]{1,2})?)`。
  final List<PageAmountPattern> regex;

  final List<String> labels;
  final List<String> originalLabels;
  final List<String> noiseWords;

  /// 是否信任「支付成功￥12.00」这种成功词同行金额。
  final bool successLine;

  Map<String, Object?> toJson() => {
    if (regex.isNotEmpty) 'regex': [for (final item in regex) item.source],
    'labels': labels,
    'originalLabels': originalLabels,
    'noiseWords': noiseWords,
    'successLine': successLine,
  };
}

/// 收支方向。命中 `inflowWhenAny` 的行算收入，命中 `outflowWhenAny` 算支出；
/// 都没命中时用 `fixed`。
final class PageDirectionRules {
  const PageDirectionRules({
    this.inflowWhenAny = const [],
    this.outflowWhenAny = const [],
    this.fixed = Direction.outflow,
  });

  final List<String> inflowWhenAny;
  final List<String> outflowWhenAny;
  final Direction fixed;

  Map<String, Object?> toJson() => {
    'inflowWhenAny': inflowWhenAny,
    'outflowWhenAny': outflowWhenAny,
    'fixed': fixed.name,
  };
}

/// 账户取数：先读付款方式标签的值，再找页面上的已知账户名，最后用默认账户。
final class PageAccountRules {
  const PageAccountRules({
    required this.defaultAccount,
    this.methodLabels = const [],
    this.knownTokens = const [],
    this.alipayFunding = false,
  });

  final String defaultAccount;
  final List<String> methodLabels;
  final List<String> knownTokens;

  /// 支付宝组合支付里只取第一个真实出资账户，优惠项不是账户。
  final bool alipayFunding;

  Map<String, Object?> toJson() => {
    'default': defaultAccount,
    'methodLabels': methodLabels,
    'knownTokens': knownTokens,
    'alipayFunding': alipayFunding,
  };
}

/// 对方取数：标签 > 行正则 > 打码账号行 > 付款方式前一行 > 时间前一行 > 金额前一行。
final class PageCounterpartyRules {
  const PageCounterpartyRules({
    this.labels = const [],
    this.regex = const [],
    this.inflowLabels = const [],
    this.maskedLine = false,
    this.merchantBeforeMethodLabel = false,
    this.merchantBeforeDateTime = false,
    this.merchantBeforeAmount = false,
  });

  final List<String> labels;

  /// 从整行文本里取昵称的正则（「XX的红包」「转账给 XX」这类后缀文本）。
  /// 取第一个捕获组，没有捕获组时取整段匹配；单页共享 50ms 预算。
  final List<String> regex;

  /// 收入页可以换一份标签；为空时仍用 [labels]。
  final List<String> inflowLabels;

  /// 「t*********5」这种单独一行的打码账号。
  final bool maskedLine;

  /// 收银台结果页把商户名放在「付款方式」前一行。
  final bool merchantBeforeMethodLabel;

  /// 账单详情摘要块是「商户 / 时间 / 收单机构」。
  final bool merchantBeforeDateTime;

  /// 账单详情把商户名放在大金额上一行（抖音账单详情）。
  final bool merchantBeforeAmount;

  Map<String, Object?> toJson() => {
    'labels': labels,
    'regex': regex,
    'inflowLabels': inflowLabels,
    'maskedLine': maskedLine,
    'merchantBeforeMethodLabel': merchantBeforeMethodLabel,
    'merchantBeforeDateTime': merchantBeforeDateTime,
    'merchantBeforeAmount': merchantBeforeAmount,
  };
}

/// 说明字段取数：商品说明/转账备注 > 商户名 > 固定文案。
final class PageDescriptionRules {
  const PageDescriptionRules({
    this.labels = const [],
    this.merchantFallback = true,
    this.fallback = '支付页面',
  });

  final List<String> labels;
  final bool merchantFallback;
  final String fallback;

  Map<String, Object?> toJson() => {
    'labels': labels,
    'merchantFallback': merchantFallback,
    'fallback': fallback,
  };
}

/// 一份声明式页面适配文件。字段只描述「怎么读这一页」，
/// 不包含可执行代码，也不引用外部状态。
final class PageExtension {
  const PageExtension({
    required this.id,
    required this.name,
    required this.revision,
    required this.priority,
    required this.match,
    required this.successWords,
    required this.rejectWords,
    required this.amount,
    required this.direction,
    required this.account,
    required this.counterparty,
    required this.description,
    required this.timeLabels,
    required this.createdTimeLabels,
    required this.orderIdLabels,
    required this.transferWhenAny,
    required this.layer,
    this.identity = const [],
    this.channel,
    this.appName,
  });

  static const schemaVersion = 1;

  /// 文件大小上限；超过说明不是一份页面适配文件。
  static const maxBytes = 64 * 1024;

  final String id;
  final String name;
  final int revision;
  final int priority;
  final PageExtensionMatch match;
  final List<String> successWords;
  final List<String> rejectWords;
  final PageAmountRules amount;
  final PageDirectionRules direction;
  final PageAccountRules account;
  final PageCounterpartyRules counterparty;
  final PageDescriptionRules description;

  /// 交易时间标签：页面写的就是这笔钱动账的时刻。
  final List<String> timeLabels;

  /// 创建 / 下单时间标签：付款发生在之后，只给出时间区间的起点。
  final List<String> createdTimeLabels;
  final List<String> orderIdLabels;
  final List<String> transferWhenAny;
  final PaymentLayer layer;
  final List<PageIdentityPattern> identity;
  final String? channel;

  /// 导入文件声明的应用名，只用于管理页分组；内置文件用 page_rules 的 label。
  final String? appName;

  static PageExtension fromJsonString(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      throw PageExtensionError('不是有效的 JSON：${error.message}');
    }
    if (decoded is! Map) {
      throw const PageExtensionError('顶层必须是 JSON 对象');
    }
    return fromJson(decoded.cast<String, Object?>());
  }

  static PageExtension fromJson(Map<String, Object?> json) {
    _rejectUnknown(json, _topKeys, '顶层');
    if (_int(json, 'schema') != schemaVersion) {
      throw PageExtensionError('不支持的 schema：${json['schema']}');
    }
    final id = _string(json, 'id');
    if (!RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$').hasMatch(id)) {
      throw PageExtensionError('id 只能用小写字母、数字、点、下划线和短横线：$id');
    }
    final priority = _int(json, 'priority');
    if (priority < 0 || priority > 10000) {
      throw const PageExtensionError('priority 必须在 0 到 10000 之间');
    }
    final revision = json.containsKey('revision') ? _int(json, 'revision') : 1;
    if (revision < 1) {
      throw const PageExtensionError('revision 必须大于 0');
    }

    final matchJson = _map(json, 'match', required: true);
    _rejectUnknown(matchJson, _matchKeys, 'match');
    final match = PageExtensionMatch(
      packageName: _string(matchJson, 'package'),
      sources: _strings(matchJson, 'sources'),
      pageKinds: _pageKinds(matchJson),
      activityContains: _strings(matchJson, 'activityContains'),
      anyLineContains: _strings(matchJson, 'anyLineContains'),
      noLineContains: _strings(matchJson, 'noLineContains'),
      ocrActivityContains: _strings(matchJson, 'ocrActivityContains'),
    );
    final identity = _identityPatterns(json);

    final successWords = _strings(json, 'successWords');
    if (successWords.isEmpty) {
      throw const PageExtensionError('successWords 不能为空');
    }

    final amountJson = _map(json, 'amount');
    _rejectUnknown(amountJson, _amountKeys, 'amount');
    final amount = PageAmountRules(
      regex: _amountRegexes(amountJson, 'regex'),
      labels: _strings(amountJson, 'labels'),
      originalLabels: _strings(amountJson, 'originalLabels'),
      noiseWords: _strings(amountJson, 'noiseWords'),
      successLine: amountJson.containsKey('successLine')
          ? _bool(amountJson, 'successLine')
          : true,
    );

    final directionJson = _map(json, 'direction');
    _rejectUnknown(directionJson, _directionKeys, 'direction');
    final fixed = directionJson.containsKey('fixed')
        ? _direction(directionJson, 'fixed')
        : Direction.outflow;
    final direction = PageDirectionRules(
      inflowWhenAny: _strings(directionJson, 'inflowWhenAny'),
      outflowWhenAny: _strings(directionJson, 'outflowWhenAny'),
      fixed: fixed,
    );

    final accountJson = _map(json, 'account', required: true);
    _rejectUnknown(accountJson, _accountKeys, 'account');
    final account = PageAccountRules(
      defaultAccount: _string(accountJson, 'default'),
      methodLabels: _strings(accountJson, 'methodLabels'),
      knownTokens: _strings(accountJson, 'knownTokens'),
      alipayFunding:
          accountJson.containsKey('alipayFunding') &&
          _bool(accountJson, 'alipayFunding'),
    );

    final counterpartyJson = _map(json, 'counterparty');
    _rejectUnknown(counterpartyJson, _counterpartyKeys, 'counterparty');
    final counterparty = PageCounterpartyRules(
      labels: _strings(counterpartyJson, 'labels'),
      regex: _regexes(counterpartyJson, 'regex'),
      inflowLabels: _strings(counterpartyJson, 'inflowLabels'),
      maskedLine:
          counterpartyJson.containsKey('maskedLine') &&
          _bool(counterpartyJson, 'maskedLine'),
      merchantBeforeMethodLabel:
          counterpartyJson.containsKey('merchantBeforeMethodLabel') &&
          _bool(counterpartyJson, 'merchantBeforeMethodLabel'),
      merchantBeforeDateTime:
          counterpartyJson.containsKey('merchantBeforeDateTime') &&
          _bool(counterpartyJson, 'merchantBeforeDateTime'),
      merchantBeforeAmount:
          counterpartyJson.containsKey('merchantBeforeAmount') &&
          _bool(counterpartyJson, 'merchantBeforeAmount'),
    );

    final descriptionJson = _map(json, 'description');
    _rejectUnknown(descriptionJson, _descriptionKeys, 'description');
    final description = PageDescriptionRules(
      labels: _strings(descriptionJson, 'labels'),
      merchantFallback: descriptionJson.containsKey('merchantFallback')
          ? _bool(descriptionJson, 'merchantFallback')
          : true,
      fallback: descriptionJson.containsKey('fallback')
          ? _string(descriptionJson, 'fallback')
          : '支付页面',
    );

    final timeJson = _map(json, 'time');
    _rejectUnknown(timeJson, const {'labels', 'createdLabels'}, 'time');

    final orderIdJson = _map(json, 'orderId');
    _rejectUnknown(orderIdJson, const {'labels'}, 'orderId');

    final flowJson = _map(json, 'flow');
    _rejectUnknown(flowJson, const {'transferWhenAny'}, 'flow');

    final outputJson = _map(json, 'output');
    _rejectUnknown(outputJson, const {'layer', 'channel'}, 'output');
    final layerName = outputJson.containsKey('layer')
        ? _string(outputJson, 'layer')
        : PaymentLayer.payment.name;
    final layer = PaymentLayer.values.asNameMap()[layerName];
    if (layer == null) {
      throw const PageExtensionError('layer 只能是 order、payment 或 leg');
    }
    final channel = outputJson.containsKey('channel')
        ? _string(outputJson, 'channel')
        : null;

    return PageExtension(
      id: id,
      name: _string(json, 'name'),
      appName: json.containsKey('appName') ? _string(json, 'appName') : null,
      revision: revision,
      priority: priority,
      match: match,
      successWords: successWords,
      rejectWords: _strings(json, 'rejectWords'),
      amount: amount,
      direction: direction,
      account: account,
      counterparty: counterparty,
      description: description,
      timeLabels: _strings(timeJson, 'labels'),
      createdTimeLabels: _strings(timeJson, 'createdLabels'),
      orderIdLabels: _strings(orderIdJson, 'labels'),
      transferWhenAny: _strings(flowJson, 'transferWhenAny'),
      layer: layer,
      channel: channel,
      identity: identity,
    );
  }

  Map<String, Object?> toJson() => {
    'schema': schemaVersion,
    'id': id,
    'name': name,
    if (appName != null) 'appName': appName,
    'revision': revision,
    'priority': priority,
    'match': match.toJson(),
    if (identity.isNotEmpty)
      'identity': [
        for (final item in identity)
          {'regex': item.source, 'meaning': item.meaning},
      ],
    'successWords': successWords,
    'rejectWords': rejectWords,
    'amount': amount.toJson(),
    'direction': direction.toJson(),
    'account': account.toJson(),
    'counterparty': counterparty.toJson(),
    'description': description.toJson(),
    'time': {
      'labels': timeLabels,
      if (createdTimeLabels.isNotEmpty) 'createdLabels': createdTimeLabels,
    },
    'orderId': {'labels': orderIdLabels},
    'flow': {'transferWhenAny': transferWhenAny},
    'output': {'layer': layer.name, if (channel != null) 'channel': channel},
  };
}

/// 页面适配的来源。内置文件随包发，导入文件落在应用私有目录，两者在
/// 管理页里操作方式不同：内置只能启停，导入可以编辑和删除。
enum PageExtensionOrigin { builtin, imported }

/// 页面实际使用的识别方式：读无障碍节点，或空树页截图 OCR。
enum PageMethod { tree, ocr }

/// 管理页需要的一份文件视图。[source] 是内部定位标识（资源路径或私有
/// 目录里的文件路径），只用于回传操作，不展示给用户。
final class PageExtensionEntry {
  const PageExtensionEntry({
    required this.source,
    required this.origin,
    required this.label,
    required this.text,
    this.enabled = true,
    this.active = false,
    this.extension,
    this.error,
    this.note,
    this.packageName = '',
    this.method,
  });

  final String source;
  final PageExtensionOrigin origin;

  /// 界面展示名：校验通过时用文件里的 `name`，否则用兜底名称。
  final String label;

  /// 原始 JSON，供编辑页回填；内置文件不提供编辑。
  final String text;

  /// 内置文件的启停状态；导入文件校验失败时为 false。
  final bool enabled;

  /// 是否参与当前解析。导入或启停后通常要重启才会变成 true。
  final bool active;

  final PageExtension? extension;

  /// 硬错误：文件读不了、JSON 不合法、id 冲突或同优先级冲突。
  final String? error;

  /// 未生效但不是错误，例如被更高优先级覆盖或用户主动停用。
  final String? note;

  /// 所属应用包名；校验失败的文件为空。
  final String packageName;

  /// 这一页实际使用的识别方式；校验失败的文件为空。
  final PageMethod? method;

  String? get id => extension?.id;

  bool get editable => origin == PageExtensionOrigin.imported;
}

/// 一次加载的结果。坏文件只影响自己，不会让其它扩展或通用解析失效。
final class PageExtensionCatalog {
  const PageExtensionCatalog({
    required this.extensions,
    required this.errors,
    required this.revision,
    this.entries = const [],
    this.disabledTree = const {},
    this.disabledOcr = const {},
  });

  /// 当前生效的规则。
  final List<PageExtension> extensions;

  /// 所有内置与导入文件的管理视图，包括未生效与校验失败的。
  final List<PageExtensionEntry> entries;

  final List<String> errors;

  /// 内容指纹变化时递增，用于让旧原文重新解析。
  final int revision;

  /// 页面文字识别被停用的页面键。
  final Set<String> disabledTree;

  /// 截图识别被停用的页面键。
  final Set<String> disabledOcr;
}

/// 导入一份适配文件的结果；失败时 [catalog] 仍是当前可用的规则。
final class PageExtensionImport {
  const PageExtensionImport({
    required this.catalog,
    this.id,
    this.error,
    this.warning,
    this.duplicates = const [],
    this.requiresRestart = false,
  });

  final PageExtensionCatalog catalog;
  final String? id;
  final String? error;

  /// 文件已保存；可能包含未生效说明，或包名未登记时按包名显示的提示。
  final String? warning;

  /// 已有规则处理同一页面时的说明；非空表示还要用户确认是否继续导入。
  final List<String> duplicates;

  /// 是否已经写盘、需要重启应用才会加载新规则。
  final bool requiresRestart;

  bool get needsConfirmation => error == null && duplicates.isNotEmpty;
}

const _topKeys = {
  'schema',
  'id',
  'name',
  'appName',
  'revision',
  'priority',
  'match',
  'identity',
  'successWords',
  'rejectWords',
  'amount',
  'direction',
  'account',
  'counterparty',
  'description',
  'time',
  'orderId',
  'flow',
  'output',
};

const _identityKeys = {'regex', 'meaning'};

const _matchKeys = {
  'package',
  'sources',
  'pageKinds',
  'activityContains',
  'anyLineContains',
  'noLineContains',
  'ocrActivityContains',
};

const _amountKeys = {
  'regex',
  'labels',
  'originalLabels',
  'noiseWords',
  'successLine',
};
const _directionKeys = {'inflowWhenAny', 'outflowWhenAny', 'fixed'};
const _accountKeys = {
  'default',
  'methodLabels',
  'knownTokens',
  'alipayFunding',
};
const _counterpartyKeys = {
  'labels',
  'regex',
  'inflowLabels',
  'maskedLine',
  'merchantBeforeMethodLabel',
  'merchantBeforeDateTime',
  'merchantBeforeAmount',
};
const _descriptionKeys = {'labels', 'merchantFallback', 'fallback'};

void _rejectUnknown(
  Map<String, Object?> json,
  Set<String> allowed,
  String where,
) {
  final unknown = json.keys.where((key) => !allowed.contains(key)).toList();
  if (unknown.isNotEmpty) {
    throw PageExtensionError('$where 出现未知字段：${unknown.join('、')}');
  }
}

Map<String, Object?> _map(
  Map<String, Object?> json,
  String key, {
  bool required = false,
}) {
  final value = json[key];
  if (value == null) {
    if (required) throw PageExtensionError('缺少对象字段 $key');
    return const {};
  }
  if (value is Map<String, Object?>) return value;
  if (value is Map) return value.cast<String, Object?>();
  throw PageExtensionError('$key 必须是对象');
}

String _string(Map<String, Object?> json, String key, {int maxLength = 128}) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty) {
    throw PageExtensionError('缺少字符串字段 $key');
  }
  if (value.length > maxLength) {
    throw PageExtensionError('$key 过长');
  }
  return value;
}

int _int(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! int) throw PageExtensionError('缺少整数字段 $key');
  return value;
}

bool _bool(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! bool) throw PageExtensionError('$key 必须是布尔值');
  return value;
}

List<String> _strings(
  Map<String, Object?> json,
  String key, {
  int maxLength = 64,
}) {
  final value = json[key];
  if (value == null) return const [];
  if (value is! List) throw PageExtensionError('$key 必须是字符串数组');
  if (value.length > 64) throw PageExtensionError('$key 条目过多');
  final result = <String>[];
  for (final item in value) {
    if (item is! String || item.trim().isEmpty) {
      throw PageExtensionError('$key 只能包含非空字符串');
    }
    if (item.length > maxLength) {
      throw PageExtensionError('$key 里有字符串过长');
    }
    result.add(item);
  }
  return result;
}

List<PageKind> _pageKinds(Map<String, Object?> json) {
  final names = _strings(json, 'pageKinds');
  final result = <PageKind>[];
  for (final name in names) {
    final kind = PageKind.fromName(name);
    if (kind == null || kind == PageKind.unknown) {
      throw PageExtensionError('pageKinds 含未知页面类型：$name');
    }
    if (!result.contains(kind)) result.add(kind);
  }
  return result;
}

/// 无界量词包在另一个无界量词里（`(a+)+`、`(.*)*`）会指数回溯，
/// 短行也可能卡住；导入时直接拒绝，避免只能靠 50ms 预算兜底。
/// 普通分组里的 `[0-9]+`、`(?:...)?` 和 `{1,2}` 不算嵌套风险。
bool _hasNestedQuantifier(String pattern) {
  final containsUnbounded = <bool>[];
  var escaped = false;
  var inClass = false;
  for (var index = 0; index < pattern.length; index++) {
    final character = pattern[index];
    if (escaped) {
      escaped = false;
      continue;
    }
    if (character == '\\') {
      escaped = true;
      continue;
    }
    if (inClass) {
      if (character == ']') inClass = false;
      continue;
    }
    if (character == '[') {
      inClass = true;
      continue;
    }
    if (character == '(') {
      containsUnbounded.add(false);
      continue;
    }
    if (character == ')') {
      if (containsUnbounded.isEmpty) continue;
      final inner = containsUnbounded.removeLast();
      final outer = _unboundedQuantifierAt(pattern, index + 1);
      if (inner && outer) return true;
      if (containsUnbounded.isNotEmpty) {
        containsUnbounded[containsUnbounded.length - 1] =
            containsUnbounded.last || inner || outer;
      }
      continue;
    }
    if (_unboundedQuantifierAt(pattern, index) &&
        containsUnbounded.isNotEmpty) {
      containsUnbounded[containsUnbounded.length - 1] = true;
    }
  }
  return false;
}

bool _unboundedQuantifierAt(String pattern, int index) {
  if (index >= pattern.length) return false;
  final character = pattern[index];
  if (character == '*' || character == '+') return true;
  if (character != '{') return false;
  final close = pattern.indexOf('}', index + 1);
  if (close < 0) return false;
  final body = pattern.substring(index + 1, close);
  final comma = body.indexOf(',');
  if (comma < 0) return false;
  return comma == body.length - 1 && body.substring(0, comma).isNotEmpty;
}

/// 金额正则必须且只能带一个捕获组；该组只放数字，锚点文字留在组外。
List<PageAmountPattern> _amountRegexes(Map<String, Object?> json, String key) {
  final patterns = _strings(json, key, maxLength: 256);
  final result = <PageAmountPattern>[];
  for (final pattern in patterns) {
    if (_hasNestedQuantifier(pattern)) {
      throw PageExtensionError('$key 里有嵌套量词，回溯会失控：$pattern');
    }
    final RegExp compiled;
    try {
      compiled = RegExp(pattern);
    } on FormatException catch (error) {
      throw PageExtensionError('$key 里的正则无效：$pattern（${error.message}）');
    }
    if (_capturingGroupCount(pattern) != 1) {
      throw PageExtensionError('$key 每条正则必须且只能有一个捕获金额的分组：$pattern');
    }
    result.add(PageAmountPattern(pattern, compiled));
  }
  return List.unmodifiable(result);
}

List<PageIdentityPattern> _identityPatterns(Map<String, Object?> json) {
  if (!json.containsKey('identity')) return const [];
  final identity = json['identity'];
  if (identity is! List) {
    throw const PageExtensionError('identity 必须是数组');
  }
  if (identity.length > 8) {
    throw const PageExtensionError('identity 最多包含 8 条页面表征');
  }
  final result = <PageIdentityPattern>[];
  for (final raw in identity) {
    if (raw is! Map) {
      throw const PageExtensionError('identity 的每一项必须是对象');
    }
    final item = raw.cast<String, Object?>();
    _rejectUnknown(item, _identityKeys, 'identity');
    final pattern = _string(item, 'regex', maxLength: 512);
    final meaning = _string(item, 'meaning', maxLength: 160);
    if (_hasNestedQuantifier(pattern)) {
      throw PageExtensionError('identity 正则里有嵌套量词，回溯会失控：$pattern');
    }
    final RegExp compiled;
    try {
      // 页面身份通常要同时约束多个不一定相邻的字段。dotAll 让一条表达式
      // 可以用前瞻跨行表达整页结构，同时仍在固定长度预算内执行。
      compiled = RegExp(pattern, dotAll: true);
    } on FormatException catch (error) {
      throw PageExtensionError('identity 正则无效：$pattern（${error.message}）');
    }
    result.add(PageIdentityPattern(pattern, compiled, meaning));
  }
  return List.unmodifiable(result);
}

int _capturingGroupCount(String pattern) {
  var count = 0;
  var escaped = false;
  var inClass = false;
  for (var index = 0; index < pattern.length; index++) {
    final character = pattern[index];
    if (escaped) {
      escaped = false;
      continue;
    }
    if (character == '\\') {
      escaped = true;
      continue;
    }
    if (inClass) {
      if (character == ']') inClass = false;
      continue;
    }
    if (character == '[') {
      inClass = true;
      continue;
    }
    if (character != '(') continue;
    final next = index + 1 < pattern.length ? pattern[index + 1] : '';
    if (next != '?') {
      count++;
      continue;
    }
    final named = index + 2 < pattern.length ? pattern[index + 2] : '';
    if (named == '<' &&
        index + 3 < pattern.length &&
        pattern[index + 3] != '=' &&
        pattern[index + 3] != '!') {
      count++;
    }
  }
  return count;
}

List<String> _regexes(Map<String, Object?> json, String key) {
  final patterns = _strings(json, key);
  for (final pattern in patterns) {
    if (_hasNestedQuantifier(pattern)) {
      throw PageExtensionError('$key 里有嵌套量词，回溯会失控：$pattern');
    }
    try {
      RegExp(pattern);
    } on FormatException catch (error) {
      throw PageExtensionError('$key 里的正则无效：$pattern（${error.message}）');
    }
  }
  return patterns;
}

Direction _direction(Map<String, Object?> json, String key) {
  final value = _string(json, key);
  final direction = Direction.values.asNameMap()[value];
  if (direction == null) {
    throw PageExtensionError('$key 只能是 inflow 或 outflow');
  }
  return direction;
}
