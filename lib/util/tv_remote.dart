import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 遥控器 OK 键（OHOS KEYCODE_DPAD_CENTER）没有标准 Flutter 逻辑键，
/// 引擎按原始 keyCode 透传（0x7e0）；部分引擎版本会加 OHOS 平面前缀。
const int ohosDpadCenterKeyId = 0x7e0;
const int ohosDpadCenterPlaneKeyId = 0x019000007e0;

bool _isDpadCenter(KeyEvent event) {
  for (final id in [
    event.logicalKey.keyId,
    event.physicalKey.usbHidUsage,
  ]) {
    if (id == ohosDpadCenterKeyId || id == ohosDpadCenterPlaneKeyId) {
      return true;
    }
  }
  return false;
}

/// 电视端全局交互信号。
class TvUi {
  TvUi._();

  /// 任意遥控按键后自增，播放器据此重新显示控制条。
  static final ValueNotifier<int> activity = ValueNotifier<int>(0);

  /// 菜单键打开频道列表；由目录页注册。
  static VoidCallback? onMenu;

  static void bump() => activity.value++;
}

/// 当前正在播放、可接收遥控指令的播放器。相邻预加载页不会注册。
class TvPlayerLink {
  TvPlayerLink._();

  static Object? _owner;
  static VoidCallback? _toggle;
  static void Function(Duration delta)? _seek;

  static void attach(
    Object owner, {
    required VoidCallback toggle,
    required void Function(Duration delta) seek,
  }) {
    _owner = owner;
    _toggle = toggle;
    _seek = seek;
  }

  static void detach(Object owner) {
    if (identical(_owner, owner)) {
      _owner = null;
      _toggle = null;
      _seek = null;
    }
  }

  static void toggle() {
    TvUi.bump();
    _toggle?.call();
  }

  static void seekBy(Duration delta) {
    TvUi.bump();
    _seek?.call(delta);
  }
}

/// 电视端悬浮层：遥控或点按有操作时浮现，4 秒后淡出，让画面贴满整屏。
///
/// [enabled] 为 false（手机/平板）时忽略显隐逻辑，始终显示。
class TvAutoHide extends StatefulWidget {
  const TvAutoHide({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  State<TvAutoHide> createState() => _TvAutoHideState();
}

class _TvAutoHideState extends State<TvAutoHide> {
  bool _visible = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.enabled) {
      TvUi.activity.addListener(_show);
      _scheduleHide();
    }
  }

  @override
  void didUpdateWidget(TvAutoHide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled == oldWidget.enabled) return;
    if (widget.enabled) {
      TvUi.activity.addListener(_show);
      _show();
    } else {
      TvUi.activity.removeListener(_show);
      _timer?.cancel();
      _timer = null;
      if (!_visible) setState(() => _visible = true);
    }
  }

  void _show() {
    _timer?.cancel();
    _timer = null;
    if (!_visible) setState(() => _visible = true);
    _scheduleHide();
  }

  void _scheduleHide() {
    if (!_visible || _timer != null) return;
    _timer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      _timer = null;
      if (_visible) setState(() => _visible = false);
    });
  }

  @override
  void dispose() {
    TvUi.activity.removeListener(_show);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return IgnorePointer(
      ignoring: !_visible,
      child: AnimatedOpacity(
        opacity: _visible ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: widget.child,
      ),
    );
  }
}

/// 把遥控方向键映射为翻页、快进快退和播放暂停，并接管焦点。
///
/// 上/下切换条目，左/右 ±10 秒，OK 播放暂停，菜单键打开频道列表；
/// 返回键交给系统路由处理。
class TvPageKeys extends StatefulWidget {
  const TvPageKeys({
    super.key,
    required this.enabled,
    this.controller,
    required this.index,
    required this.itemCount,
    this.autofocus = false,
    this.onMenu,
    required this.child,
  });

  final bool enabled;

  /// 单条视频页没有翻页容器时传 null，仅保留 OK/左右键。
  final PageController? controller;
  final int index;
  final int itemCount;
  final bool autofocus;
  final VoidCallback? onMenu;
  final Widget child;

  @override
  State<TvPageKeys> createState() => _TvPageKeysState();
}

class _TvPageKeysState extends State<TvPageKeys> {
  final _focusNode = FocusNode(debugLabel: 'tv-page-keys');
  DateTime? _lastSeekAt;

  @override
  void initState() {
    super.initState();
    if (widget.enabled && widget.autofocus) _scheduleFocus();
  }

  @override
  void didUpdateWidget(TvPageKeys oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled &&
        widget.autofocus &&
        (!oldWidget.autofocus || oldWidget.index != widget.index)) {
      _scheduleFocus();
    }
  }

  void _scheduleFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.enabled && !_focusNode.hasFocus) {
        _focusNode.requestFocus();
      }
    });
  }

  void _pageTo(int target) {
    final controller = widget.controller;
    if (controller == null || !controller.hasClients) return;
    final clamped = target.clamp(0, widget.itemCount - 1);
    if (clamped == widget.index) return;
    controller.animateToPage(
      clamped,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  bool _allowSeek() {
    final now = DateTime.now();
    final last = _lastSeekAt;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 250)) {
      return false;
    }
    _lastSeekAt = now;
    return true;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!widget.enabled || event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      if (event is! KeyRepeatEvent) {
        TvUi.bump();
        _pageTo(widget.index + 1);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (event is! KeyRepeatEvent) {
        TvUi.bump();
        _pageTo(widget.index - 1);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (_allowSeek()) TvPlayerLink.seekBy(const Duration(seconds: 10));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (_allowSeek()) TvPlayerLink.seekBy(const Duration(seconds: -10));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.contextMenu) {
      if (event is! KeyRepeatEvent) widget.onMenu?.call();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.space ||
        _isDpadCenter(event)) {
      if (event is! KeyRepeatEvent) TvPlayerLink.toggle();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _onKey,
      child: widget.child,
    );
  }
}
