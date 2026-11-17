import 'package:flutter/services.dart';

import '../../ports/password_ball.dart';

/// 把开关通过采集通道交给无障碍服务；服务自己再落一份 SharedPreferences，
/// 这样 Flutter 引擎没起来时重建服务也能读回上次的选择。
final class AndroidPasswordBall implements PasswordBall {
  const AndroidPasswordBall({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('flowledger/capture');

  final MethodChannel _channel;

  @override
  Future<PasswordBallIssue?> setEnabled(bool enabled) async {
    final raw = await _channel.invokeMapMethod<String, Object?>(
      'setPasswordBall',
      {'enabled': enabled},
    );
    return switch (raw?['reason']) {
      'service_not_running' => PasswordBallIssue.serviceNotRunning,
      'unsupported_sdk' => PasswordBallIssue.unsupportedSdk,
      'add_failed' => PasswordBallIssue.addFailed,
      _ => null,
    };
  }

  @override
  Future<bool?> isEnabled() =>
      _channel.invokeMethod<bool>('passwordBallEnabled');

  @override
  Future<bool> isSupported() async {
    try {
      return await _channel.invokeMethod<bool>('passwordBallSupported') ?? true;
    } on MissingPluginException {
      // 原生侧还没跟上时按支持处理，避免把开关锁死。
      return true;
    }
  }
}
