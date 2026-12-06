import 'dart:convert';

import 'package:cctv_animation/data/cctv_resolver.dart';
import 'package:cctv_animation/data/favorites.dart';
import 'package:cctv_animation/data/media_service.dart';
import 'package:cctv_animation/features/collection/collection_models.dart';
import 'package:cctv_animation/features/collection/collection_player.dart';
import 'package:cctv_animation/features/home/catalog_feed.dart';
import 'package:cctv_animation/main.dart';
import 'package:cctv_animation/models/catalog.dart';
import 'package:cctv_animation/player/preload_pool.dart';
import 'package:cctv_animation/player/resume_positions.dart';
import 'package:cctv_animation/player/video_player_view.dart';
import 'package:cctv_animation/util/app_form.dart';
import 'package:cctv_animation/util/tv_remote.dart';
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

http.Response _respond(String body) =>
    http.Response.bytes(utf8.encode(body), 200);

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
  setUp(VideoResumePositions.clear);

  testWidgets('宽屏窗口画面铺满全宽，控制层叠加在画面上并自动隐藏', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    _mockPlayer(tester);

    await tester.pumpWidget(CctvAnimationApp(resolver: _twoProgramResolver()));
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    final player = find.byType(VideoPlayerView);
    expect(player, findsOneWidget);
    // 舞台布局：信息与控制是叠加在画面上的自动隐藏层，初始可见。
    final overlay = find
        .descendant(of: player, matching: find.byType(AnimatedOpacity))
        .first;
    expect(tester.widget<AnimatedOpacity>(overlay).opacity, 1);
    expect(
      find.descendant(of: player, matching: find.byType(Slider)),
      findsOneWidget,
    );
    expect(find.text('第1集 小猫汤米'), findsOneWidget);

    // 视频区铺满窗口全宽；画面保持 16:9 居中不裁切且贴近左右边沿；
    // 信息区与画面同宽（不再限宽 1100 居中加边距）。
    expect(tester.getSize(player).width, 1280);
    final videoRect = tester.getRect(
      find.descendant(of: player, matching: find.byType(AspectRatio)).first,
    );
    expect(videoRect.width / videoRect.height, closeTo(16 / 9, 0.01));
    expect(videoRect.width, greaterThan(1280 - 40));
    final sliderRect = tester.getRect(
      find.descendant(of: player, matching: find.byType(Slider)),
    );
    expect(sliderRect.width, closeTo(videoRect.width, 1));
    expect(sliderRect.left, closeTo(videoRect.left, 1));

    // 信息与进度条贴近画面底部；画面中间只留播放/暂停按钮。
    // （此前的 Center 会撑满高度，把信息块居中到画面中间。）
    final playerRect = tester.getRect(player);
    expect(sliderRect.center.dy, greaterThan(playerRect.bottom - 120));
    final titleCenter = tester.getCenter(find.text('第1集 小猫汤米'));
    expect(titleCenter.dy, greaterThan(playerRect.bottom - 260));
    // 文字信息有 16vp 左右间距；进度条仍与画面同宽（上面已断言）。
    expect(
      tester.getTopLeft(find.text('第1集 小猫汤米')).dx,
      closeTo(videoRect.left + 16, 1),
    );

    // 4 秒无操作后控制层自动淡出，只剩画面。
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<AnimatedOpacity>(overlay).opacity, 0);
  });

  testWidgets('电视端顶栏自动隐藏，画面与信息贴住屏幕边沿', (tester) async {
    // 复现电视窗口 987×555：顶栏作为悬浮层不占布局，舞台占满整窗，
    // 16:9 画面贴住左右边沿（不再留黑边），信息装进与画面相同的盒子、
    // 文字缩进 16vp、进度条整宽；顶栏 4 秒无操作后淡出。
    tester.view.physicalSize = const Size(987, 555);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    _mockPlayer(tester);

    await tester.pumpWidget(
      CctvAnimationApp(
        resolver: _twoProgramResolver(),
        form: const AppForm(isTv: true),
      ),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    final player = find.byType(VideoPlayerView);
    expect(player, findsOneWidget);
    final videoRect = tester.getRect(
      find.descendant(of: player, matching: find.byType(AspectRatio)).first,
    );
    expect(videoRect.width / videoRect.height, closeTo(16 / 9, 0.01));
    // 画面贴住屏幕左右边沿，只剩亚像素级空隙。
    expect(videoRect.left, lessThan(2));
    expect(videoRect.right, closeTo(987, 2));

    final sliderRect = tester.getRect(
      find.descendant(of: player, matching: find.byType(Slider)),
    );
    expect(sliderRect.width, closeTo(videoRect.width, 1));
    expect(sliderRect.left, closeTo(videoRect.left, 1));
    expect(
      tester.getTopLeft(find.text('第1集 小猫汤米')).dx,
      closeTo(videoRect.left + 16, 1),
    );

    // 顶栏悬浮：初始可见，4 秒无遥控操作后淡出，画面完整露出。
    final chrome = find.byType(TvAutoHideAppBar);
    expect(chrome, findsOneWidget);
    final chromeOpacity = find
        .descendant(of: chrome, matching: find.byType(AnimatedOpacity))
        .first;
    expect(tester.widget<AnimatedOpacity>(chromeOpacity).opacity, 1);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<AnimatedOpacity>(chromeOpacity).opacity, 0);
  });

  testWidgets('手机竖屏保持叠加式控制条', (tester) async {
    _mockPlayer(tester);

    await tester.pumpWidget(CctvAnimationApp(resolver: _twoProgramResolver()));
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    final player = find.byType(VideoPlayerView);
    expect(player, findsOneWidget);
    expect(
      find.descendant(of: player, matching: find.byType(AnimatedOpacity)),
      findsOneWidget,
    );
  });

  testWidgets('电视遥控上下键切换节目、OK 键暂停', (tester) async {
    final calls = _mockPlayer(tester);
    await tester.pumpWidget(
      CctvAnimationApp(
        resolver: _twoProgramResolver(),
        form: const AppForm(isTv: true),
      ),
    );
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await _emitPlaying(tester, true);
    await tester.pumpAndSettle();
    expect(find.text('第1集 小猫汤米'), findsOneWidget);

    // 确认键暂停当前节目。
    calls.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(calls.map((call) => call.method), contains('pause'));

    // 下键切到下一个节目。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await _pumpFeed(tester);
    await _emitPrepared(tester);
    await tester.pumpAndSettle();
    expect(find.text('第2集 熊熊乐园'), findsOneWidget);
  });

  testWidgets('电视端从列表打开的合集播放页：画面贴边，返回栏自动隐藏', (tester) async {
    tester.view.physicalSize = const Size(987, 555);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    _mockPlayer(tester);

    const video = CctvVideo(
      guid: _guid,
      title: '第1集 小猫汤米',
      seriesTitle: '小猫汤米',
      pageUrl: _episodeUrl,
      hlsUrl: _hlsUrl,
    );
    await tester.pumpWidget(
      AppFormScope(
        form: const AppForm(isTv: true),
        child: MaterialApp(
          home: CollectionPlayer(
            media: MediaService(cctv: _twoProgramResolver()),
            favorites: FavoritesStore(),
            collection: const Collection(
              title: '小猫汤米',
              pageUrl: 'https://donghua.cctv.com/2020/06/02/album.shtml',
              episodes: [
                CctvEpisode(title: '第1集 小猫汤米', pageUrl: _episodeUrl),
              ],
            ),
            initialIndex: 0,
            initialVideo: video,
          ),
        ),
      ),
    );
    await tester.pump();
    await _emitPrepared(tester);
    await tester.pumpAndSettle();

    final player = find.byType(VideoPlayerView);
    expect(player, findsOneWidget);
    // 画面 16:9 铺满整窗、贴住左右边沿（与首页 feed 一致）。
    final videoRect = tester.getRect(
      find.descendant(of: player, matching: find.byType(AspectRatio)).first,
    );
    expect(videoRect.width / videoRect.height, closeTo(16 / 9, 0.01));
    expect(videoRect.left, lessThan(2));
    expect(videoRect.right, closeTo(987, 2));
    // 遥控按键接管：上下翻集、OK 暂停/快进。
    expect(find.byType(TvPageKeys), findsOneWidget);

    // 返回栏悬浮：初始可见，4 秒无操作后淡出，画面完整露出。
    final bar = find.byType(TvAutoHide).first;
    final barOpacity = find
        .descendant(of: bar, matching: find.byType(AnimatedOpacity))
        .first;
    expect(tester.widget<AnimatedOpacity>(barOpacity).opacity, 1);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<AnimatedOpacity>(barOpacity).opacity, 0);
  });
}
