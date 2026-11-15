/// 解压码按平台分桶的密码本。
///
/// 平台不会给「码属于哪份账单」的对应关系，所以只做两件事：每个平台一个桶
/// （同码去重、超出上限淘汰最旧的），以及「用过的码 ↔ 压缩包」的绑定。
enum BillPasswordPlatform { alipay, wechat, jd, meituan, douyin, pouch, other }

final class BillPassword {
  const BillPassword({
    required this.code,
    required this.platform,
    required this.capturedAt,
  });

  final String code;
  final BillPasswordPlatform platform;
  final DateTime capturedAt;

  Map<String, Object?> toJson() => {
    'code': code,
    'platform': platform.name,
    'capturedAt': capturedAt.toIso8601String(),
  };

  static BillPassword? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final code = json['code'];
    final platform = json['platform'];
    final capturedAt = json['capturedAt'];
    if (code is! String || code.isEmpty) return null;
    if (platform is! String) return null;
    final at = capturedAt is String ? DateTime.tryParse(capturedAt) : null;
    if (at == null) return null;
    final kind = BillPasswordPlatform.values.asNameMap()[platform];
    if (kind == null) return null;
    return BillPassword(code: code, platform: kind, capturedAt: at);
  }
}

/// 不可变密码本：每次变更返回新实例，方便界面和采集侧共用同一份快照。
final class BillPasswordBook {
  BillPasswordBook({
    List<BillPassword> passwords = const [],
    Map<String, String> bindings = const {},
    this.maxPerPlatform = 20,
  }) : passwords = List.unmodifiable(passwords),
       bindings = Map.unmodifiable(bindings);

  factory BillPasswordBook.empty({int maxPerPlatform = 20}) =>
      BillPasswordBook(maxPerPlatform: maxPerPlatform);

  final List<BillPassword> passwords;

  /// `压缩包键 → 用过的码`。键里带平台、文件名与体积，包被换掉就不会误用旧码。
  final Map<String, String> bindings;

  final int maxPerPlatform;

  /// 该平台可试的码，最近的在前。
  List<String> codesFor(BillPasswordPlatform platform) => [
    for (final item in _sorted(platform)) item.code,
  ];

  List<BillPassword> _sorted(BillPasswordPlatform platform) =>
      passwords.where((item) => item.platform == platform).toList()
        ..sort((a, b) {
          final byTime = b.capturedAt.compareTo(a.capturedAt);
          return byTime != 0 ? byTime : a.code.compareTo(b.code);
        });

  /// 记下一批码：同平台同码只留一条并刷新时间，每个平台只保留最新的
  /// [maxPerPlatform] 条。
  BillPasswordBook withCodes(
    BillPasswordPlatform platform,
    Iterable<String> codes, {
    required DateTime at,
  }) {
    final next = [...passwords];
    for (final raw in codes) {
      final code = raw.trim();
      if (code.length < 4) continue;
      next.removeWhere(
        (item) => item.platform == platform && item.code == code,
      );
      next.add(
        BillPassword(platform: platform, code: code, capturedAt: at),
      );
    }

    final kept = <BillPassword>[];
    for (final kind in BillPasswordPlatform.values) {
      kept.addAll(_sortedOf(next, kind).take(maxPerPlatform));
    }
    return BillPasswordBook(
      passwords: kept,
      bindings: bindings,
      maxPerPlatform: maxPerPlatform,
    );
  }

  List<BillPassword> _sortedOf(
    List<BillPassword> source,
    BillPasswordPlatform platform,
  ) => source.where((item) => item.platform == platform).toList()
    ..sort((a, b) {
      final byTime = b.capturedAt.compareTo(a.capturedAt);
      return byTime != 0 ? byTime : a.code.compareTo(b.code);
    });

  String? boundCode(String archiveKey) => bindings[archiveKey];

  BillPasswordBook withBinding(String archiveKey, String code) =>
      BillPasswordBook(
        passwords: passwords,
        bindings: {...bindings, archiveKey: code},
        maxPerPlatform: maxPerPlatform,
      );

  Map<String, Object?> toJson() => {
    'passwords': [for (final item in passwords) item.toJson()],
    'bindings': bindings,
  };

  /// 坏数据一律当空：密码本是可重建的缓存，不值得因为一行坏 JSON 让导入失败。
  static BillPasswordBook fromJson(Object? json) {
    if (json is! Map) return BillPasswordBook.empty();
    final passwords = <BillPassword>[];
    final rawPasswords = json['passwords'];
    if (rawPasswords is List) {
      for (final item in rawPasswords) {
        final parsed = BillPassword.tryFromJson(item);
        if (parsed != null) passwords.add(parsed);
      }
    }
    final bindings = <String, String>{};
    final rawBindings = json['bindings'];
    if (rawBindings is Map) {
      for (final entry in rawBindings.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && key.isNotEmpty && value is String && value.isNotEmpty) {
          bindings[key] = value;
        }
      }
    }
    return BillPasswordBook(passwords: passwords, bindings: bindings);
  }
}
