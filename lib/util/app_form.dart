import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 设备形态。电视端需要遥控器交互和 10 英尺 UI，其余形态交给宽度断点。
@immutable
class AppForm {
  const AppForm({this.isTv = false});

  final bool isTv;

  static AppForm of(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<AppFormScope>()?.form ??
        const AppForm();
  }
}

class AppFormScope extends InheritedWidget {
  const AppFormScope({super.key, required this.form, required super.child});

  final AppForm form;

  @override
  bool updateShouldNotify(AppFormScope oldWidget) =>
      form.isTv != oldWidget.form.isTv;
}

class DeviceFormDetector {
  static const _channel = MethodChannel('cn.qorder.animation/device');

  /// 读取系统设备类型。非鸿蒙平台没有对应通道，按非电视处理。
  static Future<AppForm> detect() async {
    var type = '';
    try {
      type = await _channel.invokeMethod<String>('getDeviceType') ?? '';
    } catch (_) {
      // 通道不存在时保持默认形态，由宽度断点决定布局。
    }
    if (kDebugMode) {
      const forced = String.fromEnvironment('CCTV_FORM');
      if (forced.isNotEmpty) type = forced;
    }
    return AppForm(isTv: type == 'tv');
  }
}
