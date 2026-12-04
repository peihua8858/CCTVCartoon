import 'dart:async';

import 'package:cctv_animation/player/hls_player.dart';
import 'package:flutter/foundation.dart';

/// 提前预热“下一个要看的视频”，同时寄存“刚刚看过的视频”。
///
/// 原生播放器在后台完成 prepare（不播放、不出声），切到下一集/下一个视频时
/// 直接接管，减少黑屏等待；页面被销毁时把还活着的播放器寄存进来，回看上一集
/// 时同样直接接管。最多保留两路（前一条 + 后一条），低端设备上同时解码多路
/// 视频容易卡顿，因此这里刻意不扩大数量。
class VideoPreloadPool {
  VideoPreloadPool._();

  static final VideoPreloadPool instance = VideoPreloadPool._();

  /// 预热迟迟准备不好就释放，避免白占解码器。
  static const _readyTimeout = Duration(seconds: 25);

  /// 准备好后长时间没人看，就释放。
  static const _idleTimeout = Duration(minutes: 2);

  /// 最多同时保留的播放器数量：前一条 + 后一条。
  static const _capacity = 2;

  final _entries = <String, _WarmPlayer>{};

  bool get hasWarmPlayer => _entries.values.any((entry) => entry.ready);

  /// 池子里是否还有播放器（含尚在 prepare 中的）。
  bool get isEmpty => _entries.isEmpty;

  /// 开始预热 [url]。同一地址重复调用会复用现有预热。
  void warm(String url) {
    if (url.isEmpty) return;
    if (_entries.containsKey(url)) return;
    if (_entries.length >= _capacity) _evictForInsert();
    final controller = HlsVideoController(url);
    final entry = _WarmPlayer(url, controller, parked: false);
    entry.timer = Timer(_readyTimeout, () {
      if (!entry.ready) _removeEntry(entry);
    });
    entry.listener = () => _onEntryChanged(entry);
    controller.addListener(entry.listener!);
    _entries[url] = entry;
    unawaited(controller.initialize(autoPlay: false));
  }

  /// 页面销毁时把还活着的播放器寄存在池子里，滑动回来时直接接管。
  ///
  /// 播放器会先暂停，避免页面不可见时仍有声音；长时间没人接管会被释放。
  void park(HlsVideoController controller, String url) {
    final value = controller.value;
    if (url.isEmpty || value.error != null) {
      controller.dispose();
      return;
    }
    if (value.isPlaying) controller.pause();
    // 同地址已有预热/寄存的播放器时，保留这一份最新的。
    final existing = _entries.remove(url);
    existing?.disposePoolEntry();
    if (_entries.length >= _capacity) _evictForInsert();
    final entry = _WarmPlayer(url, controller, parked: true);
    entry.ready = value.initialized;
    if (entry.ready) {
      entry.timer = Timer(_idleTimeout, () => _removeEntry(entry));
    } else {
      // 还没准备好就继续等，超时仍没准备好就丢弃。
      entry.timer = Timer(_readyTimeout, () {
        if (!entry.ready) _removeEntry(entry);
      });
      entry.listener = () => _onEntryChanged(entry);
      controller.addListener(entry.listener!);
    }
    _entries[url] = entry;
  }

  /// 取走地址为 [url] 的播放器（预热中或寄存的都可以）。
  ///
  /// 即使还没 prepared 也直接交给播放器继续等：用户往往在预热刚开始的
  /// 一两秒内就滑走了，这时丢掉重来只会更慢。只有预热报错才丢弃。
  HlsVideoController? take(String url) {
    final entry = _entries.remove(url);
    if (entry == null) return null;
    if (entry.controller.value.error != null) {
      entry.disposePoolEntry();
      return null;
    }
    entry.detach();
    return entry.controller;
  }

  /// 释放池子里所有播放器（退出应用、退到后台、预热失败时）。
  void release() {
    final entries = _entries.values.toList();
    _entries.clear();
    for (final entry in entries) {
      entry.disposePoolEntry();
    }
  }

  void _onEntryChanged(_WarmPlayer entry) {
    if (entry.ready) return;
    final value = entry.controller.value;
    if (value.error != null) {
      // 不能在通知回调里同步 dispose，推迟到下一轮事件循环。
      scheduleMicrotask(() => _removeEntry(entry));
      return;
    }
    if (!value.initialized) return;
    entry.ready = true;
    entry.timer?.cancel();
    entry.timer = Timer(_idleTimeout, () => _removeEntry(entry));
  }

  void _removeEntry(_WarmPlayer entry) {
    if (!identical(_entries[entry.url], entry)) return;
    _entries.remove(entry.url);
    entry.disposePoolEntry();
  }

  /// 池满时腾位置：优先淘汰纯预热的（切走时可以重新预热），
  /// 再淘汰最旧的寄存播放器。
  void _evictForInsert() {
    if (_entries.isEmpty) return;
    String? victim;
    for (final entry in _entries.values) {
      if (!entry.parked) {
        victim = entry.url;
        break;
      }
    }
    victim ??= _entries.keys.first;
    final entry = _entries.remove(victim)!;
    entry.disposePoolEntry();
  }
}

class _WarmPlayer {
  _WarmPlayer(this.url, this.controller, {required this.parked});

  final String url;
  final HlsVideoController controller;

  /// true 表示是从页面销毁时寄存的播放器（通常已 prepared）。
  final bool parked;
  VoidCallback? listener;
  Timer? timer;
  bool ready = false;

  /// 被 take 走时解除监听与计时，但不销毁播放器。
  void detach() {
    timer?.cancel();
    timer = null;
    final callback = listener;
    if (callback != null) {
      controller.removeListener(callback);
      listener = null;
    }
  }

  void disposePoolEntry() {
    detach();
    controller.dispose();
  }
}
