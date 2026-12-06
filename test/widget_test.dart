import 'dart:convert';

import 'package:cctv_animation/data/cctv_resolver.dart';
import 'package:cctv_animation/data/favorites.dart';
import 'package:cctv_animation/player/hls_player.dart';
import 'package:cctv_animation/player/preload_pool.dart';
import 'package:cctv_animation/player/resume_positions.dart';
import 'package:cctv_animation/player/video_player_view.dart';
import 'package:cctv_animation/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _channel = MethodChannel('cn.qorder.animation/hls_player');
const _guid = '061027cbbcad4837ab5cb1055c123944';
const _episodeUrl =
    'https://donghua.cctv.com/2020/06/02/VIDEEmce4HT6HQ5YMdW6S8y1200602.shtml';
const _hlsUrl =
    'https://newcntv.qcloudcdn.com/asp/hls/main/0303000a/3/default/$_guid/main.m3u8?maxbr=2048';
const _dailyGuid = 'abc123abc123abc123abc123abc12345';
const _dailyUrl =
    'https://tv.cctv.com/2026/11/26/VIDEWKnu5Hby2VnBkeJUEg9J261126.shtml';
const _dailyHls =
    'https://newcntv.qcloudcdn.com/asp/hls/main/0303000a/3/default/$_dailyGuid/main.m3u8?maxbr=2048';

String _catalogHtml({String title = '小猫汤米'}) => '''
<html><body><div class="image_list_box"><ul><li>
<div class="image"><a href="$_episodeUrl"></a></div>
<div class="text"><h3><a href="$_episodeUrl">$title</a></h3><p>汤米的魔法书</p></div>
</li></ul></div></body></html>''';

http.Response _respond(String body, {int status = 200}) {
  return http.Response.bytes(utf8.encode(body), status);
}

CctvResolver _catalogResolver(String html) {
  return CctvResolver(client: MockClient((request) async => _respond(html)));
}

CctvResolver _playbackResolver() {
  return CctvResolver(
    client: MockClient((request) async {
      if (request.url.host == 'donghua.cctv.com' && request.url.path == '/') {
        return _respond(_catalogHtml());
      }
      if (request.url.host == 'donghua.cctv.com') {
        return _respond(
          '<html><title>小猫汤米_央视网</title>'
          '<script>var guid="$_guid";</script></html>',
        );
      }
      if (request.url.host == 'api.cntv.cn') {
        return _respond(
          jsonEncode({
            'vid': _guid,
            'title': '第1集 汤米的魔法书',
            'vset_title': '小猫汤米',
            'len': '00:06:21',
          }),
        );
      }
      if (request.url.host == 'vdn.apps.cntv.cn') {
        return _respond(
          jsonEncode({
            'ack': 'yes',
            'play': '1',
            'is_invalid_copyright': '0',
            'hls_url': _hlsUrl,
          }),
        );
      }
      fail('Unexpected request ${request.url}');
    }),
  );
}

CctvResolver _sourceSwitchResolver() {
  return CctvResolver(
    client: MockClient((request) async {
      if (request.url.path == '/NewVideo/getVideoListByColumn') {
        expect(request.url.queryParameters['id'], 'TOPC1451378857272262');
        return _respond(
          jsonEncode({
            'data': {
              'total': 1,
              'list': [
                {
                  'title': '《第1动画乐园（下午版）》 20261126',
                  'url': _dailyUrl,
                  'image': 'https://p4.img.cctvpic.com/fmspic/a.jpg',
                  'brief': '小小围棋少年',
                },
              ],
            },
          }),
        );
      }
      if (request.url.host == 'donghua.cctv.com' && request.url.path == '/') {
        return _respond(_catalogHtml());
      }
      if (request.url.host == 'tv.cctv.com' &&
          request.url.toString() == _dailyUrl) {
        return _respond(
            '<html><script>var guid="$_dailyGuid";</script></html>');
      }
      if (request.url.host == 'donghua.cctv.com') {
        return _respond(
          '<html><title>小猫汤米_央视网</title>'
          '<script>var guid="$_guid";</script></html>',
        );
      }
      if (request.url.host == 'api.cntv.cn') {
        final daily = request.url.queryParameters['guid'] == _dailyGuid;
        return _respond(
          jsonEncode({
            'vid': daily ? _dailyGuid : _guid,
            'title': daily ? '第1集 围棋少年' : '第1集 汤米的魔法书',
            'vset_title': daily ? '第一动画乐园' : '小猫汤米',
            'len': daily ? '00:28:00' : '00:06:21',
          }),
        );
      }
      if (request.url.host == 'vdn.apps.cntv.cn') {
        final daily = request.url.queryParameters['pid'] == _dailyGuid;
        return _respond(
          jsonEncode({
            'ack': 'yes',
            'play': '1',
            'is_invalid_copyright': '0',
            'hls_url': daily ? _dailyHls : _hlsUrl,
          }),
        );
      }
      fail('Unexpected request ${request.url}');
    }),
  );
}

CctvResolver _albumPlaybackResolver() {
  const albumUrl =
      'https://donghua.cctv.com/2020/07/20/VIDACN3kKCe5MhgjHDcPOFTV200720.shtml';
  const secondGuid = '061027cbbcad4837ab5cb1055c123945';
  const secondEpisodeUrl =
      'https://donghua.cctv.com/2020/06/02/VIDEi1ePBqnxPHStW7DQpd9Y200602.shtml';
  const secondHlsUrl =
      'https://newcntv.qcloudcdn.com/asp/hls/main/0303000a/3/default/$secondGuid/main.m3u8?maxbr=2048';
  return CctvResolver(
    client: MockClient((request) async {
      if (request.url.host == 'donghua.cctv.com' && request.url.path == '/') {
        return _respond('''
<html><body><div class="image_list_box"><ul><li>
<div class="image"><a href="$albumUrl"></a></div>
<div class="text"><h3><a href="$albumUrl">小猫汤米</a></h3><p>汤米的魔法书</p></div>
</li></ul></div></body></html>''');
      }
      if (request.url.toString() == albumUrl) {
        return _respond('''
<html><head><title>小猫汤米_央视网</title></head><body><script>
var jsonData2=[
 {"title":"第1集", "url":"$_episodeUrl"},
 {"title":"第2集", "url":"$secondEpisodeUrl"}
];
</script></body></html>''');
      }
      if (request.url.toString() == _episodeUrl) {
        return _respond('<html><script>var guid="$_guid";</script></html>');
      }
      if (request.url.toString() == secondEpisodeUrl) {
        return _respond(
          '<html><script>var guid="$secondGuid";</script></html>',
        );
      }
      if (request.url.host == 'api.cntv.cn') {
        final second = request.url.queryParameters['guid'] == secondGuid;
        return _respond(
          jsonEncode({
            'vid': second ? secondGuid : _guid,
            'title': second ? '第2集 新的冒险' : '第1集 汤米的魔法书',
            'vset_title': '小猫汤米',
            'len': '00:06:21',
          }),
        );
      }
      if (request.url.host == 'vdn.apps.cntv.cn') {
        final second = request.url.queryParameters['pid'] == secondGuid;
        return _respond(
          jsonEncode({
            'ack': 'yes',
            'play': '1',
            'is_invalid_copyright': '0',
            'hls_url': second ? secondHlsUrl : _hlsUrl,
          }),
        );
      }
      fail('Unexpected request ${request.url}');
    }),
  );
}

CctvResolver _twoProgramResolver() {
  const secondGuid = '061027cbbcad4837ab5cb1055c123946';
  const secondUrl =
      'https://donghua.cctv.com/2020/06/03/VIDEi1ePBqnxPHStW7DQpd9Y200603.shtml';
  return CctvResolver(
    client: MockClient((request) async {
      if (request.url.host == 'donghua.cctv.com' && request.url.path == '/') {
        return _respond('''
<html><body><div class="image_list_box"><ul>
<li><div class="image"><a href="$_episodeUrl"></a></div>
<div class="text"><h3><a href="$_episodeUrl">小猫汤米</a></h3><p>第一个节目</p></div></li>
<li><div class="image"><a href="$secondUrl"></a></div>
<div class="text"><h3><a href="$secondUrl">熊熊乐园</a></h3><p>第二个节目</p></div></li>
</ul></div></body></html>''');
      }
      if (request.url.host == 'donghua.cctv.com') {
        final second = request.url.toString() == secondUrl;
        return _respond(
          '<html><script>var guid="${second ? secondGuid : _guid}";</script></html>',
        );
      }
      if (request.url.host == 'api.cntv.cn') {
        final second = request.url.queryParameters['guid'] == secondGuid;
        return _respond(
          jsonEncode({
            'vid': second ? secondGuid : _guid,
            'title': second ? '第2集 熊熊乐园' : '第1集 小猫汤米',
            'vset_title': second ? '熊熊乐园' : '小猫汤米',
            'len': '00:06:21',
          }),
        );
      }
      if (request.url.host == 'vdn.apps.cntv.cn') {
        final second = request.url.queryParameters['pid'] == secondGuid;
        return _respond(
          jsonEncode({
            'ack': 'yes',
            'play': '1',
            'is_invalid_copyright': '0',
            'hls_url': second
                ? 'https://newcntv.qcloudcdn.com/$secondGuid/main.m3u8'
                : _hlsUrl,
          }),
        );
      }
      fail('Unexpected request ${request.url}');
    }),
  );
}

CctvResolver _idiomSourceResolver() {
  const albumUrl =
      'https://tv.cctv.com/2025/03/29/VIDAJL5xnv4tNKNR8wgIIcjW250329.shtml';
  const episodeUrl =
      'https://tv.cctv.com/2025/03/28/VIDEphaq7ugvmC7ZVGRrxD7X250328.shtml';
  const secondUrl =
      'https://tv.cctv.com/2025/03/28/VIDEYw4MrRxMXI9RLuF57RDr250328.shtml';
  const idiomGuid = '9b27ba60af3b407d9ca28efbb1f39aaf';
  const secondGuid = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';
  const idiomHls =
      'https://hls.cntv.lxdns.com/asp/hls/main/0303000a/3/default/$idiomGuid/main.m3u8?maxbr=2048';
  return CctvResolver(
    client: MockClient((request) async {
      if (request.url.host == 'donghua.cctv.com' && request.url.path == '/') {
        return _respond(_catalogHtml());
      }
      if (request.url.host == 'donghua.cctv.com') {
        return _respond(
          '<html><title>小猫汤米_央视网</title>'
          '<script>var guid="$_guid";</script></html>',
        );
      }
      if (request.url.toString() == albumUrl) {
        return _respond('''
<html><head><title>有趣的成语故事_央视网</title></head><body><script>
var jsonData2=[
 {"title":"《有趣的成语故事》 第1集 入乡随俗", "url":"$episodeUrl"},
 {"title":"《有趣的成语故事》 第2集 迷途知返", "url":"$secondUrl"}
];
</script></body></html>''');
      }
      if (request.url.toString() == episodeUrl) {
        return _respond('<html><script>var guid="$idiomGuid";</script></html>');
      }
      if (request.url.toString() == secondUrl) {
        return _respond(
            '<html><script>var guid="$secondGuid";</script></html>');
      }
      if (request.url.host == 'api.cntv.cn') {
        final guid = request.url.queryParameters['guid'];
        final idiom = guid == idiomGuid || guid == secondGuid;
        return _respond(
          jsonEncode({
            'vid': guid ?? _guid,
            'title': idiom
                ? (guid == secondGuid ? '第2集 迷途知返' : '第1集 入乡随俗')
                : '第1集 汤米的魔法书',
            'vset_title': idiom ? '有趣的成语故事' : '小猫汤米',
            'len': '00:10:00',
          }),
        );
      }
      if (request.url.host == 'vdn.apps.cntv.cn') {
        final idiom = request.url.queryParameters['pid'] == idiomGuid;
        return _respond(
          jsonEncode({
            'ack': 'yes',
            'play': '1',
            'is_invalid_copyright': '0',
            'hls_url': idiom ? idiomHls : _hlsUrl,
          }),
        );
      }
      fail('Unexpected request ${request.url}');
    }),
  );
}

CctvResolver _libraryResolver(List<Uri> albumRequests) {
  const albumUrl =
      'https://tv.cctv.com/2026/11/20/VIDEabc1234567890abcdef261120.shtml';
  const episodeUrl =
      'https://tv.cctv.com/2025/03/28/VIDEphaq7ugvmC7ZVGRrxD7X250328.shtml';
  const secondUrl =
      'https://tv.cctv.com/2025/03/28/VIDEYw4MrRxMXI9RLuF57RDr250328.shtml';
  const firstGuid = '9b27ba60af3b407d9ca28efbb1f39aaf';
  const secondGuid = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';
  return CctvResolver(
    client: MockClient((request) async {
      if (request.url.host == 'donghua.cctv.com' && request.url.path == '/') {
        return _respond(_catalogHtml());
      }
      if (request.url.host == 'donghua.cctv.com') {
        return _respond(
          '<html><title>小猫汤米_央视网</title>'
          '<script>var guid="$_guid";</script></html>',
        );
      }
      if (request.url.host == 'api.cntv.cn' &&
          request.url.path == '/list/getVideoAlbumList') {
        albumRequests.add(request.url);
        return _respond(
          jsonEncode({
            'data': {
              'total': 1,
              'list': [
                {
                  'title': '《小福星》',
                  'url': albumUrl,
                  'image': '//p1.img.cctvpic.com/x.jpg',
                  'brief': '亲子动画',
                },
              ],
            },
          }),
        );
      }
      if (request.url.toString() == albumUrl) {
        return _respond('''
<html><head><title>小福星_央视网</title></head><body><script>
var jsonData2=[
 {"title":"第1集", "url":"$episodeUrl"},
 {"title":"第2集", "url":"$secondUrl"}
];
</script></body></html>''');
      }
      if (request.url.toString() == episodeUrl) {
        return _respond('<html><script>var guid="$firstGuid";</script></html>');
      }
      if (request.url.toString() == secondUrl) {
        return _respond(
            '<html><script>var guid="$secondGuid";</script></html>');
      }
      if (request.url.host == 'api.cntv.cn') {
        final guid = request.url.queryParameters['guid'];
        final second = guid == secondGuid;
        return _respond(
          jsonEncode({
            'vid': guid ?? _guid,
            'title': second ? '第2集 新朋友' : '第1集 小福星',
            'vset_title': '小福星',
            'len': '00:06:21',
          }),
        );
      }
      if (request.url.host == 'vdn.apps.cntv.cn') {
        return _respond(
          jsonEncode({
            'ack': 'yes',
            'play': '1',
            'is_invalid_copyright': '0',
            'hls_url': _hlsUrl,
          }),
        );
      }
      fail('Unexpected request ${request.url}');
    }),
  );
}

Future<void> _pumpFeed(WidgetTester tester) async {
  for (var index = 0; index < 40; index++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _emitPrepared(WidgetTester tester) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(
      const MethodCall('event', {
        'type': 'prepared',
        'duration': 381000,
        'width': 480,
        'height': 270,
      }),
    ),
    (_) {},
  );
  await tester.pump();
}

Future<void> _emitProgress(WidgetTester tester, int positionMs) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(
      MethodCall('event', {
        'type': 'progress',
        'position': positionMs,
        'buffered': 0.5,
      }),
    ),
    (_) {},
  );
  await tester.pump();
}

Future<void> _emitCompleted(WidgetTester tester) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(
      const MethodCall('event', {'type': 'completed'}),
    ),
    (_) {},
  );
  await tester.pump();
}

Future<void> _emitPlaying(WidgetTester tester, bool playing) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(
      MethodCall('event', {'type': 'playingChanged', 'playing': playing}),
    ),
    (_) {},
  );
  await tester.pump();
}

List<MethodCall> _mockPlayer(WidgetTester tester) {
  final calls = <MethodCall>[];
  var textureId = 20;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
    call,
  ) async {
    calls.add(call);
    if (call.method == 'initialize') return {'textureId': textureId++};
    return null;
  });
  addTearDown(() {
    VideoPreloadPool.instance.release();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      null,
    );
  });
  return calls;
}

void main() {
  setUp(() {
    // 续播位置是全局静态缓存，用例之间清掉，避免后一个用例接着前一个的进度。
    VideoResumePositions.clear();
  });

  testWidgets('keeps the new player handler when the old player is disposed', (
    tester,
  ) async {
    final calls = <String>[];
    var nextTextureId = 7;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      calls.add(call.method);
      if (call.method == 'initialize') {
        return {'textureId': nextTextureId++};
      }
      return null;
    });
    final first = HlsVideoController('https://example.com/first.m3u8');
    final second = HlsVideoController('https://example.com/second.m3u8');
    addTearDown(() async {
      await first.dispose();
      await second.dispose();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _channel,
        null,
      );
    });

    final firstInitialized = first.initialize();
    await tester.pump();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(
        const MethodCall('event', {
          'type': 'prepared',
          'textureId': 7,
          'duration': 381000,
          'width': 480,
          'height': 270,
        }),
      ),
      (_) {},
    );
    await firstInitialized;

    final secondInitialized = second.initialize();
    await tester.pump();
    await first.dispose();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(
        const MethodCall('event', {
          'type': 'prepared',
          'textureId': 8,
          'duration': 381000,
          'width': 480,
          'height': 270,
        }),
      ),
      (_) {},
    );
    await secondInitialized;
    await tester.pump();

    expect(second.value.initialized, isTrue);
    expect(calls.where((method) => method == 'play').length, 2);
  });

  testWidgets('starts playback after the native player is prepared', (
    tester,
  ) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      calls.add(call.method);
      if (call.method == 'initialize') return {'textureId': 7};
      return null;
    });
    final controller = HlsVideoController('https://example.com/video.m3u8');
    addTearDown(() async {
      await controller.dispose();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _channel,
        null,
      );
    });

    final initialized = controller.initialize();
    await tester.pump();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(
        const MethodCall('event', {
          'type': 'prepared',
          'duration': 381000,
          'width': 480,
          'height': 270,
        }),
      ),
      (_) {},
    );
    await initialized;

    expect(calls, containsAll(['initialize', 'play']));
    expect(controller.value.duration, const Duration(minutes: 6, seconds: 21));
  });

  testWidgets('restarts from the beginning after completion', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'initialize') return {'textureId': 8};
      return null;
    });
    final controller = HlsVideoController('https://example.com/video.m3u8');
    addTearDown(() async {
      await controller.dispose();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _channel,
        null,
      );
    });

    Future<void> emit(Map<String, Object?> event) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(MethodCall('event', event)),
        (_) {},
      );
      await tester.pump();
    }

    final initialized = controller.initialize();
    await tester.pump();
    await emit({
      'type': 'prepared',
      'duration': 381000,
      'width': 480,
      'height': 270,
    });
    await initialized;
    await emit({'type': 'progress', 'position': 381000, 'buffered': 1.0});
    await emit({'type': 'completed'});
    expect(controller.value.completed, isTrue);

    calls.clear();
    await controller.play();

    expect(calls.map((call) => call.method), ['seekTo', 'play']);
    expect(calls.first.arguments, {'textureId': 8, 'position': 0});
    expect(controller.value.position, Duration.zero);
    expect(controller.value.completed, isFalse);
  });

  testWidgets('plays a direct HLS URL without an episode bar', (tester) async {
    const directHls =
        'https://newcntv.qcloudcdn.com/video/main.m3u8?maxbr=2048';
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(CctvAnimationApp(resolver: _catalogResolver('')));
    await _pumpFeed(tester);

    await tester.tap(find.text('公开 HLS'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), directHls);
    await tester.tap(find.text('解析并播放'));
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    final initialize = calls.firstWhere((call) => call.method == 'initialize');
    expect(initialize.arguments, {'url': directHls});
    expect(find.textContaining('合集'), findsNothing);
    expect(find.text('自定义 HLS 视频'), findsWidgets);
  });

  testWidgets('catalog single video autoplays without an episode bar', (
    tester,
  ) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(CctvAnimationApp(resolver: _playbackResolver()));
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.byType(PageView), findsOneWidget);
    expect(find.text('第1集 汤米的魔法书'), findsOneWidget);
    expect(find.textContaining('合集'), findsNothing);
    final initialize = calls.firstWhere((call) => call.method == 'initialize');
    expect(initialize.arguments, containsPair('url', _hlsUrl));
  });

  testWidgets('switches to the first animation park source', (tester) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(
      CctvAnimationApp(resolver: _sourceSwitchResolver()),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('第1集 汤米的魔法书'), findsOneWidget);

    await tester.tap(find.text('第一动画乐园'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('第1集 围棋少年'), findsOneWidget);
    final initializeCalls =
        calls.where((call) => call.method == 'initialize').toList();
    expect(initializeCalls.last.arguments, containsPair('url', _dailyHls));
  });

  testWidgets('idiom stories tab plays the pinned album', (tester) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(
      CctvAnimationApp(resolver: _idiomSourceResolver()),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('第1集 汤米的魔法书'), findsOneWidget);

    await tester.tap(find.text('成语故事'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    // 页签内只有固定的这部专辑，第一集可直接播放，并带合集入口。
    expect(find.textContaining('有趣的成语故事'), findsWidgets);
    expect(find.text('第1集 入乡随俗'), findsOneWidget);
    expect(find.text('合集 · 有趣的成语故事'), findsOneWidget);
    final initializeCalls =
        calls.where((call) => call.method == 'initialize').toList();
    expect(
      initializeCalls.last.arguments,
      containsPair(
        'url',
        'https://hls.cntv.lxdns.com/asp/hls/main/0303000a/3/default/'
            '9b27ba60af3b407d9ca28efbb1f39aaf/main.m3u8?maxbr=2048',
      ),
    );
  });

  testWidgets('library tab filters albums and plays the collection', (
    tester,
  ) async {
    final calls = _mockPlayer(tester);
    final albumRequests = <Uri>[];
    await tester.pumpWidget(
      CctvAnimationApp(resolver: _libraryResolver(albumRequests)),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('片库'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);

    // 三行筛选项与首批结果。
    expect(find.text('类型'), findsOneWidget);
    expect(find.text('地区'), findsOneWidget);
    expect(find.text('首字母'), findsOneWidget);
    expect(find.text('小福星'), findsOneWidget);

    await tester.tap(find.text('亲子'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    expect(albumRequests.last.queryParameters['sc'], '亲子');
    expect(albumRequests.last.queryParameters['n'], '24');

    await tester.tap(find.text('欧美'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    expect(albumRequests.last.queryParameters['area'], '欧美');
    expect(albumRequests.last.queryParameters['sc'], '亲子');

    // 点剧集直接进入合集播放页。
    await tester.tap(find.text('小福星'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('合集 · 小福星'), findsOneWidget);
    expect(find.text('第1集 小福星'), findsOneWidget);

    // 合集页内上滑切到下一集。
    await tester.drag(find.byType(PageView).last, const Offset(0, -400));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('第 2 / 2 集'), findsOneWidget);
    expect(find.text('第2集 新朋友'), findsOneWidget);
    final initializeCalls =
        calls.where((call) => call.method == 'initialize').toList();
    expect(initializeCalls, hasLength(3));
  });

  testWidgets('resumes where it left off after switching sources', (
    tester,
  ) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(
      CctvAnimationApp(resolver: _sourceSwitchResolver()),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('第1集 汤米的魔法书'), findsOneWidget);
    final libraryInitialize = calls.firstWhere(
      (call) => call.method == 'initialize',
    );
    final libraryUrl = (libraryInitialize.arguments as Map)['url'];

    // 播放到 60 秒后切到「第一动画乐园」，再切回「首页」。
    // 切换后用固定步长 pump（不用 pumpAndSettle），避免测试时钟被无限动画
    // 快进超过原生 prepared 的 30 秒超时。
    await _emitProgress(tester, 60000);
    await tester.tap(find.text('第一动画乐园'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _emitPrepared(tester);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('第1集 围棋少年'), findsOneWidget);

    await tester.tap(find.text('首页'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _emitPrepared(tester);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('第1集 汤米的魔法书'), findsOneWidget);
    // 页签切换会暂停/恢复原播放器，不再销毁重建，因此不会再次 initialize。
    final reInitializeCalls =
        calls.where((call) => call.method == 'initialize').toList();
    expect(reInitializeCalls, hasLength(2));
    expect(
      reInitializeCalls.first.arguments,
      containsPair('url', libraryUrl),
    );
    // 回到首页后继续播放（play），而不是从头初始化。
    expect(calls.where((call) => call.method == 'play'), isNotEmpty);
  });

  testWidgets('album entry stays one feed item until the collection opens', (
    tester,
  ) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(
      CctvAnimationApp(resolver: _albumPlaybackResolver()),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('合集 · 小猫汤米'), findsOneWidget);
    expect(find.text('第1集 汤米的魔法书'), findsOneWidget);
    expect(find.text('第2集 新的冒险'), findsNothing);

    final pageView = tester.widget<PageView>(find.byType(PageView));
    final delegate = pageView.childrenDelegate as SliverChildBuilderDelegate;
    expect(delegate.childCount, 1);

    await tester.drag(find.byType(PageView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);

    expect(find.text('合集 · 小猫汤米'), findsOneWidget);
    expect(find.text('第2集 新的冒险'), findsNothing);
    expect(calls.where((call) => call.method == 'initialize'), hasLength(1));
  });

  testWidgets('feed episode completion opens the next episode in collection', (
    tester,
  ) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(
      CctvAnimationApp(resolver: _albumPlaybackResolver()),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('第1集 汤米的魔法书'), findsOneWidget);

    await _emitCompleted(tester);
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    // 列表里这一集播完，自动进入合集播放页，从第 2 集接着播。
    expect(find.text('第 2 / 2 集'), findsOneWidget);
    expect(find.text('第2集 新的冒险'), findsOneWidget);
    final initializeCalls = calls
        .where((call) => call.method == 'initialize')
        .toList();
    expect(initializeCalls, hasLength(2));
    expect(
      initializeCalls.last.arguments,
      containsPair('url', contains('061027cbbcad4837ab5cb1055c123945')),
    );
  });

  testWidgets('single video loops after playback completes in the feed', (
    tester,
  ) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(CctvAnimationApp(resolver: _playbackResolver()));
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    // 单条视频没有合集，播完应从头循环。
    expect(find.textContaining('合集'), findsNothing);
    calls.clear();

    await _emitCompleted(tester);
    await tester.pump();

    final methods = calls.map((call) => call.method).toList();
    expect(methods, containsAllInOrder(['seekTo', 'play']));
    expect(
      calls.firstWhere((call) => call.method == 'seekTo').arguments,
      {'textureId': 20, 'position': 0},
    );
    expect(find.text('第1集 汤米的魔法书'), findsOneWidget);
  });

  testWidgets('tapping the video pauses and resumes playback', (tester) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(CctvAnimationApp(resolver: _playbackResolver()));
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await _emitPlaying(tester, true);
    await tester.pumpAndSettle();

    calls.clear();
    await tester.tap(find.byType(VideoPlayerView));
    await tester.pump();
    expect(calls.map((call) => call.method), contains('pause'));

    await _emitPlaying(tester, false);
    // 暂停后画面中央出现“继续播放”按钮，点它恢复播放。
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

    calls.clear();
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    expect(calls.map((call) => call.method), contains('play'));

    await _emitPlaying(tester, true);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
  });

  testWidgets('tapping the collection bar opens the episode player directly', (
    tester,
  ) async {
    _mockPlayer(tester);
    await tester.pumpWidget(
      CctvAnimationApp(resolver: _albumPlaybackResolver()),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('合集 · 小猫汤米'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    // 直接进入合集播放页，没有中间的选集弹层，从当前这一集开始播放。
    expect(find.text('分享合集'), findsNothing);
    expect(find.text('第 1 / 2 集'), findsOneWidget);
    expect(find.text('第1集 汤米的魔法书'), findsOneWidget);
    // 播放暂停按钮和“下一个”按钮都已移除。
    expect(find.byIcon(Icons.pause), findsNothing);
    expect(find.byIcon(Icons.play_arrow), findsNothing);
    expect(find.byIcon(Icons.skip_next), findsNothing);
    expect(find.byTooltip('下一个视频'), findsNothing);
  });

  testWidgets('collection page sheet jumps to the selected episode', (
    tester,
  ) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(
      CctvAnimationApp(resolver: _albumPlaybackResolver()),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('合集 · 小猫汤米'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    // 合集播放页里再点合集条，弹出选集列表，可以直接跳到某一集。
    await tester.tap(find.text('合集 · 小猫汤米').last);
    await tester.pumpAndSettle();

    expect(find.text('第1集'), findsOneWidget);
    expect(find.text('第2集'), findsOneWidget);
    expect(find.text('分享合集'), findsOneWidget);
    expect(find.text('收藏合集'), findsOneWidget);

    await tester.tap(find.text('第2集'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('第 2 / 2 集'), findsOneWidget);
    expect(find.text('第2集 新的冒险'), findsOneWidget);
    final initializeCalls =
        calls.where((call) => call.method == 'initialize').toList();
    expect(initializeCalls, hasLength(3));
    expect(
      initializeCalls.last.arguments,
      containsPair('url', contains('061027cbbcad4837ab5cb1055c123945')),
    );
  });

  testWidgets('swiping inside collection playback moves to the next episode', (
    tester,
  ) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(
      CctvAnimationApp(resolver: _albumPlaybackResolver()),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('合集 · 小猫汤米'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('第1集 汤米的魔法书'), findsOneWidget);

    await tester.drag(find.byType(PageView).last, const Offset(0, -400));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('第 2 / 2 集'), findsOneWidget);
    expect(find.text('第2集 新的冒险'), findsOneWidget);
    final initializeCalls =
        calls.where((call) => call.method == 'initialize').toList();
    expect(initializeCalls, hasLength(3));
    expect(
      initializeCalls.last.arguments,
      containsPair('url', contains('061027cbbcad4837ab5cb1055c123945')),
    );
  });

  testWidgets('collection episode completion auto-advances to next episode', (
    tester,
  ) async {
    _mockPlayer(tester);
    await tester.pumpWidget(
      CctvAnimationApp(resolver: _albumPlaybackResolver()),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('合集 · 小猫汤米'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('第 1 / 2 集'), findsOneWidget);

    await _emitCompleted(tester);
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    // 合集页里一集播完，与全屏一致：自动滑到下一集继续播。
    expect(find.text('第 2 / 2 集'), findsOneWidget);
    expect(find.text('第2集 新的冒险'), findsOneWidget);
  });

  testWidgets('vertical swipe moves to the next catalog program', (
    tester,
  ) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(CctvAnimationApp(resolver: _twoProgramResolver()));
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();
    expect(find.text('第1集 小猫汤米'), findsOneWidget);

    await tester.drag(find.byType(PageView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('第2集 熊熊乐园'), findsOneWidget);
    final initializeCalls =
        calls.where((call) => call.method == 'initialize').toList();
    expect(initializeCalls, hasLength(2));
    expect(
      initializeCalls.last.arguments,
      containsPair('url', contains('061027cbbcad4837ab5cb1055c123946')),
    );
  });

  testWidgets('信息流一开播就预热下一条', (tester) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(CctvAnimationApp(resolver: _twoProgramResolver()));
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pump();

    // 当前视频一就绪就预热下一条，用户看一两秒就下滑也能命中。
    var initializeCalls =
        calls.where((call) => call.method == 'initialize').toList();
    expect(initializeCalls, hasLength(2));
    expect(
      initializeCalls.last.arguments,
      containsPair('url', contains('061027cbbcad4837ab5cb1055c123946')),
    );

    // 后续进度事件不会重复预热同一条。
    await _emitProgress(tester, 2000);
    await tester.pump();
    initializeCalls = calls.where((call) => call.method == 'initialize').toList();
    expect(initializeCalls, hasLength(2));
  });

  testWidgets('滑到下一条时复用预热好的播放器，不再重新初始化', (tester) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(CctvAnimationApp(resolver: _twoProgramResolver()));
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pump();
    await _emitPrepared(tester);
    await tester.pump();

    final initializeCalls =
        calls.where((call) => call.method == 'initialize').toList();
    expect(initializeCalls, hasLength(2));

    // 真正滑到下一条时接管预热好的播放器，不再新建。
    await tester.drag(find.byType(PageView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    expect(find.text('第2集 熊熊乐园'), findsOneWidget);
    expect(
      calls.where((call) => call.method == 'initialize'),
      hasLength(2),
    );
  });

  testWidgets('search filters the vertical feed', (tester) async {
    _mockPlayer(tester);
    await tester.pumpWidget(CctvAnimationApp(resolver: _playbackResolver()));
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.search));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '熊熊');
    await _pumpFeed(tester);

    expect(find.text('没有找到匹配的节目，请换个关键词。'), findsOneWidget);
  });

  testWidgets('retries when the official catalog cannot be loaded', (
    tester,
  ) async {
    var albumRequests = 0;
    var homepageRequests = 0;
    final resolver = CctvResolver(
      client: MockClient((request) async {
        if (request.url.host == 'api.cntv.cn') {
          albumRequests++;
          if (albumRequests == 1) {
            return http.Response('', 503);
          }
          return _respond(
            jsonEncode({
              'data': {
                'total': 1,
                'list': [
                  {'title': '《熊熊乐园》', 'url': _episodeUrl},
                ],
              },
            }),
          );
        }
        if (request.url.host == 'donghua.cctv.com' && request.url.path == '/') {
          homepageRequests++;
          if (homepageRequests == 1) {
            return http.Response('', 503);
          }
          return _respond(_catalogHtml(title: '熊熊乐园'));
        }
        return _respond('<html><title>熊熊乐园</title></html>');
      }),
    );
    await tester.pumpWidget(CctvAnimationApp(resolver: resolver));
    await _pumpFeed(tester);

    expect(find.textContaining('央视官网目录读取失败'), findsOneWidget);
    await tester.tap(find.text('重新加载'));
    await _pumpFeed(tester);

    expect(albumRequests, 2);
    expect(homepageRequests, 1);
    expect(find.text('熊熊乐园'), findsOneWidget);
  });

  testWidgets('pastes clipboard text into the link sheet', (tester) async {
    const link =
        'https://donghua.cctv.com/2020/06/02/VIDEEmce4HT6HQ5YMdW6S8y1200602.shtml';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': link};
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    await tester.pumpWidget(CctvAnimationApp(resolver: _catalogResolver('')));
    await _pumpFeed(tester);
    await tester.tap(find.text('公开 HLS'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.content_paste_outlined));
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, link);
  });

  testWidgets('shows an error when a link cannot be parsed', (
    tester,
  ) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(CctvAnimationApp(resolver: _catalogResolver('')));
    await _pumpFeed(tester);
    await tester.tap(find.text('公开 HLS'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'https://example.com/video');
    await tester.tap(find.text('解析并播放'));
    await _pumpFeed(tester);

    expect(find.textContaining('站点返回 HTTP 400'), findsOneWidget);
    expect(calls.where((call) => call.method == 'initialize'), isEmpty);
  });

  testWidgets('favorited collection resumes at the last watched episode', (
    tester,
  ) async {
    final calls = _mockPlayer(tester);
    final store = FavoritesStore(storage: MemoryFavoritesStorage());
    await tester.pumpWidget(
      CctvAnimationApp(
        resolver: _albumPlaybackResolver(),
        favorites: store,
      ),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    // 点合集直接进入合集播放页，先收藏合集，再切到第 2 集，进度应该被记下来。
    await tester.tap(find.text('合集 · 小猫汤米'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('收藏').last);
    await tester.pumpAndSettle();
    expect(store.items, hasLength(1));
    expect(store.items.first.isCollection, isTrue);

    await tester.tap(find.text('合集 · 小猫汤米').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('第2集'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();
    expect(find.text('第 2 / 2 集'), findsOneWidget);
    expect(store.items.first.episodeIndex, 1);
    expect(
        store
            .progressFor('https://donghua.cctv.com/2020/07/20/'
                'VIDACN3kKCe5MhgjHDcPOFTV200720.shtml')
            ?.index,
        1);

    // 回到目录，从收藏 Tab 重新打开应直接接着第 2 集播放。
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();

    expect(find.text('小猫汤米'), findsOneWidget);
    expect(find.textContaining('上次看到'), findsOneWidget);

    await tester.tap(find.text('小猫汤米'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    expect(find.text('第 2 / 2 集'), findsOneWidget);
    expect(find.text('第2集 新的冒险'), findsOneWidget);
    final initializeCalls =
        calls.where((call) => call.method == 'initialize').toList();
    expect(
      initializeCalls.last.arguments,
      containsPair('url', contains('061027cbbcad4837ab5cb1055c123945')),
    );
  });

  testWidgets('favorited single video plays straight from the favorites list', (
    tester,
  ) async {
    final calls = _mockPlayer(tester);
    final store = FavoritesStore(storage: MemoryFavoritesStorage());
    await tester.pumpWidget(
      CctvAnimationApp(resolver: _playbackResolver(), favorites: store),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('收藏'));
    await tester.pumpAndSettle();
    expect(store.items, hasLength(1));
    expect(store.items.first.pageUrl, _episodeUrl);
    expect(store.items.first.isCollection, isFalse);
    expect(find.byTooltip('取消收藏'), findsOneWidget);

    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(find.text('第1集 汤米的魔法书'), findsOneWidget);
    expect(find.text('单集视频'), findsOneWidget);

    await tester.tap(find.text('第1集 汤米的魔法书'));
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    final initializeCalls =
        calls.where((call) => call.method == 'initialize').toList();
    expect(initializeCalls, hasLength(2));
    expect(initializeCalls.last.arguments, containsPair('url', _hlsUrl));
  });
}
