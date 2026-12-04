import 'package:cctv_animation/player/hls_player.dart';
import 'package:cctv_animation/player/preload_pool.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('cn.qorder.animation/hls_player');
const _nextUrl = 'https://example.com/next.m3u8';

void main() {
  late List<MethodCall> calls;
  var textureId = 40;

  /// 每个用例都装一份原生通道桩；结束时释放预热，
  /// 避免 2 分钟空闲定时器残留影响下一个用例。
  void mockPlayer() {
    calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      if (call.method == 'initialize') return {'textureId': textureId++};
      return null;
    });
    addTearDown(() {
      VideoPreloadPool.instance.release();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null);
    });
  }

  Future<void> emitPrepared() async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(
        const MethodCall('event', {
          'type': 'prepared',
          'duration': 60000,
          'width': 480,
          'height': 270,
        }),
      ),
      (_) {},
    );
  }

  testWidgets('预热完成后可以取走，且只会被取走一次', (tester) async {
    mockPlayer();
    VideoPreloadPool.instance.warm(_nextUrl);
    await tester.pump();
    expect(calls.where((call) => call.method == 'initialize'), hasLength(1));
    expect(VideoPreloadPool.instance.hasWarmPlayer, isFalse);

    await emitPrepared();
    await tester.pump();
    expect(VideoPreloadPool.instance.hasWarmPlayer, isTrue);

    final taken = VideoPreloadPool.instance.take(_nextUrl);
    expect(taken, isNotNull);
    expect(taken!.value.duration, const Duration(seconds: 60));
    expect(VideoPreloadPool.instance.take(_nextUrl), isNull);
    await taken.dispose();
  });

  testWidgets('预热还没准备好时也能被接管，不会重新初始化', (tester) async {
    mockPlayer();
    VideoPreloadPool.instance.warm(_nextUrl);
    await tester.pump();
    expect(VideoPreloadPool.instance.hasWarmPlayer, isFalse);
    expect(VideoPreloadPool.instance.isEmpty, isFalse);

    final taken = VideoPreloadPool.instance.take(_nextUrl);
    expect(taken, isNotNull);
    expect(VideoPreloadPool.instance.isEmpty, isTrue);
    expect(calls.where((call) => call.method == 'initialize'), hasLength(1));
    await taken!.dispose();
  });

  testWidgets('地址不匹配时保留原预热，不误取', (tester) async {
    mockPlayer();
    VideoPreloadPool.instance.warm(_nextUrl);
    await tester.pump();
    await emitPrepared();
    await tester.pump();

    expect(
      VideoPreloadPool.instance.take('https://example.com/other.m3u8'),
      isNull,
    );
    expect(VideoPreloadPool.instance.hasWarmPlayer, isTrue);
  });

  testWidgets('重复预热同一地址不会创建第二个播放器', (tester) async {
    mockPlayer();
    VideoPreloadPool.instance.warm(_nextUrl);
    await tester.pump();
    VideoPreloadPool.instance.warm(_nextUrl);
    await tester.pump();
    expect(calls.where((call) => call.method == 'initialize'), hasLength(1));
  });

  testWidgets('预热失败时自动释放，不会占用解码器', (tester) async {
    mockPlayer();
    VideoPreloadPool.instance.warm(_nextUrl);
    await tester.pump();
    final id = textureId - 1;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(
        MethodCall('event', {
          'type': 'error',
          'message': '网络错误',
          'textureId': id,
        }),
      ),
      (_) {},
    );
    await tester.pump();
    expect(VideoPreloadPool.instance.hasWarmPlayer, isFalse);
    expect(calls.where((call) => call.method == 'dispose'), hasLength(1));
  });

  testWidgets('寄存的播放器暂停后可以取回，进度不丢', (tester) async {
    mockPlayer();
    const prevUrl = 'https://example.com/prev.m3u8';
    final controller = HlsVideoController(prevUrl);
    final initializing = controller.initialize();
    await tester.pump();
    await emitPrepared();
    await tester.pump();
    await initializing;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(
        const MethodCall('event', {
          'type': 'playingChanged',
          'playing': true,
        }),
      ),
      (_) {},
    );
    await tester.pump();
    expect(controller.value.isPlaying, isTrue);

    VideoPreloadPool.instance.park(controller, prevUrl);
    await tester.pump();
    expect(calls.where((call) => call.method == 'pause'), hasLength(1));
    expect(VideoPreloadPool.instance.hasWarmPlayer, isTrue);

    final taken = VideoPreloadPool.instance.take(prevUrl);
    expect(identical(taken, controller), isTrue);
    expect(calls.where((call) => call.method == 'initialize'), hasLength(1));
    await taken!.dispose();
  });

  testWidgets('池满时优先淘汰纯预热的播放器，保留寄存的', (tester) async {
    mockPlayer();
    const prevUrl = 'https://example.com/prev.m3u8';
    const thirdUrl = 'https://example.com/third.m3u8';

    final prev = HlsVideoController(prevUrl);
    final initializing = prev.initialize();
    await tester.pump();
    await emitPrepared();
    await tester.pump();
    await initializing;
    VideoPreloadPool.instance.park(prev, prevUrl);

    VideoPreloadPool.instance.warm(_nextUrl);
    await tester.pump();
    VideoPreloadPool.instance.warm(thirdUrl);
    await tester.pump();

    // 容量 2：后加入的第三个地址会挤掉纯预热的 _nextUrl。
    expect(VideoPreloadPool.instance.take(_nextUrl), isNull);
    expect(identical(VideoPreloadPool.instance.take(prevUrl), prev), isTrue);
    final third = VideoPreloadPool.instance.take(thirdUrl);
    expect(third, isNotNull);
    await third!.dispose();
    await prev.dispose();
  });
}
