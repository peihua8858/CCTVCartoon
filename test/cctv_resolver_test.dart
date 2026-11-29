import 'dart:convert';

import 'package:cctv_animation/cctv_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _guid = '061027cbbcad4837ab5cb1055c123944';
const _episodeUrl =
    'https://donghua.cctv.com/2020/06/02/VIDEEmce4HT6HQ5YMdW6S8y1200602.shtml';
const _hlsUrl =
    'https://newcntv.qcloudcdn.com/asp/hls/main/0303000a/3/default/$_guid/main.m3u8?maxbr=2048';

http.Response _json(Map<String, dynamic> value) => http.Response(
  jsonEncode(value),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  group('official URL validation', () {
    test('accepts official hosts and upgrades HTTP', () {
      expect(
        CctvResolver.validatePageUrl(
          'donghua.cctv.com/2020/06/02/a.shtml',
        ).toString(),
        'https://donghua.cctv.com/2020/06/02/a.shtml',
      );
      expect(
        CctvResolver.validatePageUrl('http://tv.cctv.com/a.shtml').scheme,
        'https',
      );
    });

    test('rejects lookalike domains, userinfo and empty links', () {
      for (final link in [
        '',
        'https://donghua.cctv.com.evil.example/a',
        'https://cctv.com@evil.example/a',
        'file:///donghua.cctv.com/a',
      ]) {
        expect(
          () => CctvResolver.validatePageUrl(link),
          throwsA(isA<CctvException>()),
        );
      }
    });
  });

  test('loads the official animation catalog from homepage cards', () async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      expect(request.url, Uri.https('donghua.cctv.com', '/'));
      return http.Response.bytes(
        utf8.encode('''
<html><body>
<div class="image_list_box"><ul>
<li><div class="image"><a href="http://tv.cctv.com/2020/06/02/VIDEEmce4HT6HQ5YMdW6S8y1200602.shtml">
<img src="//p5.img.cctvpic.com/placeholder.gif" name="//p1.img.cctvpic.com/cover.jpg"></a></div>
<div class="text"><h3><a href="http://tv.cctv.com/2020/06/02/VIDEEmce4HT6HQ5YMdW6S8y1200602.shtml"><b>小猫汤米</b></a></h3>
<p>汤米的<b>魔法书</b></p></div></li>
<li><div class="image"><a href="http://tv.cctv.com/2020/06/02/VIDEEmce4HT6HQ5YMdW6S8y1200602.shtml"><img lazy="//p1.img.cctvpic.com/cover.jpg"></a></div>
<div class="text"><h3><a href="http://tv.cctv.com/2020/06/02/VIDEEmce4HT6HQ5YMdW6S8y1200602.shtml">小猫汤米</a></h3><p>重复条目</p></div></li>
<li><div class="image"><a href="https://evil.example/video.shtml"><img src="/evil.jpg"></a></div>
<div class="text"><h3><a href="https://evil.example/video.shtml">外部链接</a></h3></div></li>
<li><div class="image"><a href="/list/all/"><img src="/list.jpg"></a></div>
<div class="text"><h3><a href="/list/all/">动画片库</a></h3></div></li>
<li><div class="image"><a href="/special/example/shouye/"><img src="//p1.img.cctvpic.com/special.jpg"></a></div>
<div class="text"><h3><a href="/special/example/shouye/">动画专辑</a></h3><p>专辑介绍</p></div></li>
</ul></div>
</body></html>'''),
        200,
      );
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    final entries = await resolver.fetchCatalog();

    expect(requests, hasLength(1));
    expect(entries, hasLength(2));
    expect(entries.first.title, '小猫汤米');
    expect(
      entries.first.pageUrl,
      'https://tv.cctv.com/2020/06/02/VIDEEmce4HT6HQ5YMdW6S8y1200602.shtml',
    );
    expect(entries.first.coverUrl, 'https://p1.img.cctvpic.com/cover.jpg');
    expect(entries.first.description, '汤米的魔法书');
    expect(
      entries.last.pageUrl,
      'https://donghua.cctv.com/special/example/shouye/',
    );
  });

  test('reports an unavailable official catalog', () async {
    final client = MockClient((request) async => http.Response('', 503));
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    await expectLater(
      resolver.fetchCatalog(),
      throwsA(
        isA<CctvException>().having(
          (error) => error.message,
          'message',
          contains('HTTP 503'),
        ),
      ),
    );
  });

  test('resolves a real episode shape through the public metadata APIs', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'donghua.cctv.com') {
        return http.Response.bytes(
          utf8.encode(
            '<html><head><meta property="og:title" content="小猫汤米_央视网(cctv.com)">'
            '<meta property="og:image" content="//p1.img.cctvpic.com/cover.jpg"></head>'
            '<body><script>var guid = "$_guid";</script></body></html>',
          ),
          200,
        );
      }
      if (request.url.host == 'api.cntv.cn') {
        expect(request.url.queryParameters['guid'], _guid);
        expect(request.url.queryParameters['serviceId'], 'tvcctv');
        return _json({
          'vid': _guid,
          'title': '《小猫汤米》 第1集 汤米的魔法书',
          'vset_title': '小猫汤米',
          'img': 'https://p1.img.cctvpic.com/fmspic/cover.jpg',
          'len': '00:06:21',
        });
      }
      if (request.url.host == 'vdn.apps.cntv.cn') {
        expect(request.url.queryParameters['pid'], _guid);
        return _json({
          'ack': 'yes',
          'play': '1',
          'is_invalid_copyright': '0',
          'hls_url': _hlsUrl,
          'hls_enc_url': 'https://example.invalid/encrypted.m3u8',
        });
      }
      fail('Unexpected host ${request.url.host}');
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    final result = await resolver.resolvePage(_episodeUrl);
    expect(result.video!.guid, _guid);
    expect(result.video!.title, '《小猫汤米》 第1集 汤米的魔法书');
    expect(result.video!.seriesTitle, '小猫汤米');
    expect(result.video!.hlsUrl, _hlsUrl);
    expect(result.video!.duration, const Duration(minutes: 6, seconds: 21));
    expect(result.coverUrl, 'https://p1.img.cctvpic.com/fmspic/cover.jpg');
  });

  test('extracts episodes from album JavaScript arrays', () async {
    const albumUrl =
        'https://donghua.cctv.com/2020/07/20/VIDACN3kKCe5MhgjHDcPOFTV200720.shtml';
    final client = MockClient((request) async {
      expect(request.url.toString(), albumUrl);
      return http.Response.bytes(
        utf8.encode('''
<html><head><title>小猫汤米_央视网(cctv.com)</title></head><body>
<script>
var jsonData1=[];
var jsonData2=[
 {"title":"第1集 [预告]", "img":"//p1.img.cctvpic.com/1.jpg", "url":"$_episodeUrl"},
 {"title":"第2集", "img":"//p1.img.cctvpic.com/2.jpg", "url":"/2020/06/02/VIDEi1ePBqnxPHStW7DQpd9Y200602.shtml"},
 {"title":"外部链接", "url":"https://evil.example/2.shtml"}
];
</script></body></html>'''),
        200,
      );
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    final result = await resolver.resolvePage(albumUrl);
    expect(result.video, isNull);
    expect(result.title, '小猫汤米');
    expect(result.episodes, hasLength(2));
    expect(result.episodes.first.title, '第1集 [预告]');
    expect(result.episodes.first.coverUrl, 'https://p1.img.cctvpic.com/1.jpg');
    expect(
      result.episodes.last.pageUrl,
      'https://donghua.cctv.com/2020/06/02/VIDEi1ePBqnxPHStW7DQpd9Y200602.shtml',
    );
  });

  test(
    'extracts episodes from legacy single-quoted JavaScript arrays',
    () async {
      const albumUrl =
          'https://tv.cctv.com/2017/04/19/VIDAn6e1InvUg51kpkQLHIHK170419.shtml';
      final client = MockClient((request) async {
        expect(request.url.toString(), albumUrl);
        return http.Response.bytes(
          utf8.encode('''
<html><head><title>熊熊乐园_央视网</title></head><body><script>
var jsonData2=[{
  'title':'第1集 It\\'s "魔法书"',
  'img':'//p5.img.cctvpic.com/episode.jpg',
  'url':'$_episodeUrl',
}, // legacy trailing comma
];
</script></body></html>'''),
          200,
        );
      });
      final resolver = CctvResolver(client: client);
      addTearDown(resolver.dispose);

      final result = await resolver.resolvePage(albumUrl);

      expect(result.episodes, hasLength(1));
      expect(result.episodes.single.title, '第1集 It\'s "魔法书"');
      expect(result.episodes.single.pageUrl, _episodeUrl);
      expect(
        result.episodes.single.coverUrl,
        'https://p5.img.cctvpic.com/episode.jpg',
      );
    },
  );

  test('plays a known HTTPS HLS URL without fetching a page', () async {
    final client = MockClient((request) async {
      fail('Direct HLS playback must not request ${request.url}');
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    final result = await resolver.resolvePage(
      'newcntv.qcloudcdn.com/video/main.m3u8?maxbr=2048#chapter',
    );

    expect(
      result.video!.hlsUrl,
      'https://newcntv.qcloudcdn.com/video/main.m3u8?maxbr=2048',
    );
    expect(result.video!.title, '自定义 HLS 视频');
    expect(result.video!.seriesTitle, '直接播放');
  });

  test('rejects invalid direct HLS URLs', () {
    for (final link in [
      'http://newcntv.qcloudcdn.com/main.m3u8',
      'https://user:password@example.com/main.m3u8',
      'file:///video/main.m3u8',
    ]) {
      expect(
        () => CctvResolver.parseDirectHlsUrl(link),
        throwsA(isA<CctvException>()),
      );
    }
    expect(
      CctvResolver.parseDirectHlsUrl('https://example.com/video.mp4'),
      isNull,
    );
  });

  test('rejects copyright-restricted playback', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'donghua.cctv.com') {
        return http.Response('<script>var guid="$_guid";</script>', 200);
      }
      if (request.url.host == 'api.cntv.cn') {
        return _json({'vid': _guid, 'title': '测试视频'});
      }
      return _json({
        'ack': 'yes',
        'play': '0',
        'is_invalid_copyright': '1',
        'hls_url': _hlsUrl,
      });
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    await expectLater(
      resolver.resolvePage(_episodeUrl),
      throwsA(
        isA<CctvException>().having(
          (error) => error.message,
          'message',
          contains('版权限制'),
        ),
      ),
    );
  });

  test('rejects non-HTTPS playback URLs', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'donghua.cctv.com') {
        return http.Response('<script>var guid="$_guid";</script>', 200);
      }
      if (request.url.host == 'api.cntv.cn') {
        return _json({'vid': _guid, 'title': '测试视频'});
      }
      return _json({
        'ack': 'yes',
        'play': '1',
        'is_invalid_copyright': '0',
        'hls_url': 'http://example.invalid/main.m3u8',
      });
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    await expectLater(
      resolver.resolvePage(_episodeUrl),
      throwsA(
        isA<CctvException>().having(
          (error) => error.message,
          'message',
          contains('HTTPS'),
        ),
      ),
    );
  });
}
