import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/home_strips.dart';

void main() {
  test('HS-01 默认只开本月待收待还', () {
    const settings = HomeStripsSettings.fallback();
    expect(settings.monthReceivable, isTrue);
    expect(settings.monthPayable, isTrue);
    expect(settings.monthPlannedTransfer, isFalse);
    expect(settings.upcomingDues, isFalse);
    expect(settings.upcomingDays, 7);
  });

  test('HS-02 JSON 往返保持字段', () {
    const settings = HomeStripsSettings(
      monthReceivable: false,
      monthPayable: true,
      monthPlannedTransfer: true,
      upcomingDues: true,
      upcomingDays: 14,
    );
    final restored = HomeStripsSettings.fromJsonString(settings.toJsonString());
    expect(restored.monthReceivable, isFalse);
    expect(restored.monthPayable, isTrue);
    expect(restored.monthPlannedTransfer, isTrue);
    expect(restored.upcomingDues, isTrue);
    expect(restored.upcomingDays, 14);
  });

  test('HS-05 旧偏好里的首页日历与流水范围字段被忽略', () {
    final restored = HomeStripsSettings.fromJsonString(
      '{"showCalendar": true, "flowPeriod": "year"}',
    );
    expect(restored.monthReceivable, isTrue);
    expect(restored.monthPayable, isTrue);
    expect(restored.upcomingDays, 7);
    expect(
      restored.toJsonString(),
      const HomeStripsSettings.fallback().toJsonString(),
    );
  });

  test('HS-03 缺字段与越界值回落', () {
    // 缺字段：按默认配置。
    final missing = HomeStripsSettings.fromJsonString('{}');
    expect(missing.upcomingDays, 7);
    expect(missing.upcomingDues, isFalse);

    // 字段越界：夹回取值范围。
    final tooSmall = HomeStripsSettings.fromJsonString('{"upcomingDays": 0}');
    expect(tooSmall.upcomingDays, 1);

    final clamped = HomeStripsSettings.fromJsonString('{"upcomingDays": 9999}');
    expect(clamped.upcomingDays, 365);
  });

  test('HS-04 非法 JSON 回落到默认配置', () {
    final restored = HomeStripsSettings.fromJsonString('not-json');
    expect(restored.monthReceivable, isTrue);
    expect(restored.monthPayable, isTrue);
    expect(restored.upcomingDays, 7);
    expect(
      restored.toJsonString(),
      const HomeStripsSettings.fallback().toJsonString(),
    );
  });
}
