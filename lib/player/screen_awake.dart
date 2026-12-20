import 'dart:async';

import 'package:flutter/services.dart';

/// 视频播放期间让屏幕保持常亮。
///
/// 任意一个持有者（正在播放且处于前台的播放器）持有期间屏幕不自动熄灭；
/// 暂停、切走或退到后台后释放，恢复系统原本的自动息屏时间。
class ScreenAwake {
  ScreenAwake._();

  static const _channel = MethodChannel('cn.qorder.animation/screen');
  static final _holders = <Object>{};
  static bool _applied = false;

  static void acquire(Object holder) {
    if (!_holders.add(holder)) return;
    _apply();
  }

  static void release(Object holder) {
    if (!_holders.remove(holder)) return;
    _apply();
  }

  static void _apply() {
    final want = _holders.isNotEmpty;
    if (want == _applied) return;
    _applied = want;
    // 平台未实现该通道（如桌面/测试环境）时静默忽略。
    unawaited(
      _channel
          .invokeMethod<void>('setKeepAwake', {'enabled': want})
          .catchError((Object _) {}),
    );
  }
}
