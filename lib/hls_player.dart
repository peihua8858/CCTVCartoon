import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

@immutable
class HlsVideoValue {
  const HlsVideoValue({
    this.textureId,
    this.width = 0,
    this.height = 0,
    this.duration = Duration.zero,
    this.position = Duration.zero,
    this.buffered = 0,
    this.isPlaying = false,
    this.isBuffering = false,
    this.completed = false,
    this.error,
  });

  final int? textureId;
  final int width;
  final int height;
  final Duration duration;
  final Duration position;
  final double buffered;
  final bool isPlaying;
  final bool isBuffering;
  final bool completed;
  final String? error;

  bool get initialized =>
      textureId != null && duration > Duration.zero && error == null;
  double get aspectRatio => width > 0 && height > 0 ? width / height : 16 / 9;

  HlsVideoValue copyWith({
    int? textureId,
    int? width,
    int? height,
    Duration? duration,
    Duration? position,
    double? buffered,
    bool? isPlaying,
    bool? isBuffering,
    bool? completed,
    String? error,
    bool clearError = false,
  }) {
    return HlsVideoValue(
      textureId: textureId ?? this.textureId,
      width: width ?? this.width,
      height: height ?? this.height,
      duration: duration ?? this.duration,
      position: position ?? this.position,
      buffered: buffered ?? this.buffered,
      isPlaying: isPlaying ?? this.isPlaying,
      isBuffering: isBuffering ?? this.isBuffering,
      completed: completed ?? this.completed,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class HlsVideoController extends ChangeNotifier {
  HlsVideoController(this.url);

  final String url;
  static const _channel = MethodChannel('cn.qorder.animation/hls_player');

  /// 所有存活的播放器。列表页和合集页会同时各有一个，
  /// 原生事件按 textureId 分发给对应的播放器，避免返回列表后进度不再刷新。
  static final Set<HlsVideoController> _controllers = {};
  HlsVideoValue _value = const HlsVideoValue();
  bool _disposed = false;
  bool _initialized = false;
  Completer<void>? _preparedCompleter;

  HlsVideoValue get value => _value;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    _preparedCompleter = Completer<void>();
    _controllers.add(this);
    _channel.setMethodCallHandler(_handleNativeCall);
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'initialize',
        {'url': url},
      );
      if (_disposed) {
        await _channel.invokeMethod<void>('dispose', {
          'textureId': result?['textureId'],
        });
        return;
      }
      _value = _value.copyWith(textureId: result?['textureId']);
      notifyListeners();
      await _preparedCompleter!.future.timeout(const Duration(seconds: 30));
      if (!_disposed && _value.error == null) {
        await play();
      }
    } on PlatformException catch (error) {
      _value = _value.copyWith(error: error.message ?? '播放器初始化失败');
      notifyListeners();
    } on TimeoutException {
      _value = _value.copyWith(error: '视频准备超时，请检查网络后重试。');
      notifyListeners();
    } on StateError catch (error) {
      _value = _value.copyWith(error: error.message);
      notifyListeners();
    } on MissingPluginException {
      _value = _value.copyWith(error: '当前平台尚未实现视频播放器');
      notifyListeners();
    }
  }

  static Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method != 'event') return null;
    final args = call.arguments is Map ? call.arguments as Map : const {};
    final textureId = (args['textureId'] as num?)?.toInt();
    final targets = textureId == null
        ? _controllers.toList(growable: false)
        : _controllers
            .where((controller) => controller._value.textureId == textureId)
            .toList(growable: false);
    for (final controller in targets) {
      controller._applyEvent(Map<String, dynamic>.from(args));
    }
    return null;
  }

  void _applyEvent(Map<String, dynamic> event) {
    final type = event['type'];
    switch (type) {
      case 'prepared':
        final duration = (event['duration'] as num?)?.toInt() ?? 0;
        _value = _value.copyWith(
          width: (event['width'] as num?)?.toInt(),
          height: (event['height'] as num?)?.toInt(),
          duration: Duration(milliseconds: duration),
          position: Duration.zero,
          completed: false,
        );
        if (!(_preparedCompleter?.isCompleted ?? true)) {
          _preparedCompleter!.complete();
        }
      case 'videoSize':
        _value = _value.copyWith(
          width: (event['width'] as num?)?.toInt(),
          height: (event['height'] as num?)?.toInt(),
        );
      case 'progress':
        _value = _value.copyWith(
          position: Duration(
            milliseconds: (event['position'] as num?)?.toInt() ?? 0,
          ),
          buffered: ((event['buffered'] as num?) ?? 0).toDouble(),
        );
      case 'playingChanged':
        _value = _value.copyWith(
          isPlaying: event['playing'] == true,
          completed: false,
        );
      case 'bufferingChanged':
        _value = _value.copyWith(isBuffering: event['buffering'] == true);
      case 'completed':
        _value = _value.copyWith(isPlaying: false, completed: true);
      case 'error':
        final message = '${event['message'] ?? '视频播放失败，请检查网络或尝试其他分集。'}';
        _value = _value.copyWith(
          error: message,
          isPlaying: false,
          isBuffering: false,
        );
        if (!(_preparedCompleter?.isCompleted ?? true)) {
          _preparedCompleter!.completeError(StateError(message));
        }
    }
    notifyListeners();
  }

  Future<void> play() async {
    if (!_value.initialized || _value.error != null) return;
    try {
      if (_value.completed) {
        await seekTo(Duration.zero);
      }
      await _channel.invokeMethod<void>('play', {
        'textureId': _value.textureId,
      });
    } on PlatformException catch (error) {
      _value = _value.copyWith(error: error.message);
      notifyListeners();
    }
  }

  Future<void> pause() async {
    if (_value.textureId == null) return;
    try {
      await _channel.invokeMethod<void>('pause', {
        'textureId': _value.textureId,
      });
    } on PlatformException {
      // The native completion/dispose event remains authoritative.
    }
  }

  Future<void> seekTo(Duration position) async {
    if (_value.textureId == null) return;
    final milliseconds = position.inMilliseconds.clamp(
      0,
      _value.duration.inMilliseconds,
    );
    try {
      await _channel.invokeMethod<void>('seekTo', {
        'textureId': _value.textureId,
        'position': milliseconds,
      });
      _value = _value.copyWith(
        position: Duration(milliseconds: milliseconds),
        completed: false,
      );
      notifyListeners();
    } on PlatformException catch (error) {
      _value = _value.copyWith(error: error.message);
      notifyListeners();
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _controllers.remove(this);
    if (_controllers.isEmpty) {
      _channel.setMethodCallHandler(null);
    }
    final textureId = _value.textureId;
    if (textureId != null) {
      try {
        await _channel.invokeMethod<void>('dispose', {'textureId': textureId});
      } on PlatformException {
        // Native detach also releases all active players.
      }
    }
    super.dispose();
  }
}

class HlsVideoView extends StatelessWidget {
  const HlsVideoView(this.controller, {super.key});

  final HlsVideoController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final textureId = controller.value.textureId;
        if (textureId == null) return const SizedBox.shrink();
        return Texture(textureId: textureId);
      },
    );
  }
}

bool get supportsNativeHlsPlayer =>
    !kIsWeb && (Platform.isAndroid || Platform.operatingSystem == 'ohos');
