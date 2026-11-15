import 'package:flutter/services.dart';

import '../../ports/password_ball.dart';

/// 把开关通过采集通道交给无障碍服务；服务自己再落一份 SharedPreferences，
/// 这样 Flutter 引擎没起来时重建服务也能读回上次的选择。
final class AndroidPasswordBall implements PasswordBall {
  const AndroidPasswordBall({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('flowledger/capture');

  final MethodChannel _channel;

  @override
  Future<void> setEnabled(bool enabled) =>
      _channel.invokeMethod<void>('setPasswordBall', {'enabled': enabled});

  @override
  Future<bool?> isEnabled() =>
      _channel.invokeMethod<bool>('passwordBallEnabled');
}
