import 'dart:convert';
import 'dart:io';

import 'package:cctv_animation/data/cctv_resolver.dart';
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

  test('loads current animations from the sheet-music album API', () async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      expect(request.url.host, 'api.cntv.cn');
      expect(request.url.path, '/list/getVideoAlbumList');
      expect(request.url.queryParameters['channelid'], 'CHAL1460955899450127');
      expect(request.url.queryParameters['fc'], '动画片');
      return _json({
        'data': {
          'total': 3,
          'list': [
            {
              'title': '《征途小脚丫》',
              'url':
                  'https://tv.cctv.com/2026/11/16/VIDAWsy0PAWp1JTLiogWyDnA261116.shtml',
              'image': '//p1.img.cctvpic.com/a.jpg',
              'brief': '红军长征主题动画',
            },
            {
              'title': '《江豚先锋队》 第二季',
              'url':
                  'http://tv.cctv.com/2026/11/13/VIDALeHIdxwGyc8sQZoX3KX9261113.shtml',
              'image': 'https://p1.img.cctvpic.com/b.jpg',
              'brief': '长江江豚科普',
            },
            {
              'title': '《重复专辑》',
              'url':
                  'https://tv.cctv.com/2026/11/13/VIDALeHIdxwGyc8sQZoX3KX9261113.shtml',
            },
            {'title': '外部链接', 'url': 'https://evil.example/x.shtml'},
          ],
        },
      });
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    final entries = await resolver.fetchCatalog();

    expect(requests, hasLength(1));
    expect(entries, hasLength(2));
    expect(entries.first.title, '征途小脚丫');
    expect(
      entries.first.pageUrl,
      'https://tv.cctv.com/2026/11/16/VIDAWsy0PAWp1JTLiogWyDnA261116.shtml',
    );
    expect(entries.first.coverUrl, 'https://p1.img.cctvpic.com/a.jpg');
    expect(entries.first.description, '红军长征主题动画');
    expect(entries.last.title, '江豚先锋队 第二季');
  });

  test('loads daily programs from the first animation park column', () async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      expect(request.url.host, 'api.cntv.cn');
      expect(request.url.path, '/NewVideo/getVideoListByColumn');
      expect(request.url.queryParameters['id'], 'TOPC1451378857272262');
      expect(request.url.queryParameters['serviceId'], 'tvcctv');
      return _json({
        'data': {
          'total': 1000,
          'list': [
            {
              'title': '《第1动画乐园（下午版）》 20261126',
              'url':
                  'https://tv.cctv.com/2026/11/26/VIDEWKnu5Hby2VnBkeJUEg9J261126.shtml',
              'image': '//p4.img.cctvpic.com/fmspic/a.jpg',
              'brief': '本期节目主要内容：\n1.《小小围棋少年》 第6集',
            },
            {
              'title': '外部链接',
              'url': 'https://evil.example/x.shtml',
            },
          ],
        },
      });
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    final entries = await resolver.fetchCatalog(
      source: CctvCatalogSource.firstAnimationPark,
    );

    expect(requests, hasLength(1));
    expect(entries, hasLength(1));
    expect(entries.single.title, '《第1动画乐园（下午版）》 20261126');
    expect(
      entries.single.pageUrl,
      'https://tv.cctv.com/2026/11/26/VIDEWKnu5Hby2VnBkeJUEg9J261126.shtml',
    );
    expect(entries.single.coverUrl, 'https://p4.img.cctvpic.com/fmspic/a.jpg');
    expect(entries.single.description, '本期节目主要内容： 1.《小小围棋少年》 第6集');
  });

  test('falls back to homepage cards when the album API is unavailable',
      () async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      if (request.url.host == 'api.cntv.cn') {
        return http.Response('', 503);
      }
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

    expect(requests, hasLength(2));
    expect(requests.first.host, 'api.cntv.cn');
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

  test('resolves a real episode shape through the public metadata APIs',
      () async {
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

  test('keeps the original GUID case for legacy pages', () async {
    const upperGuid = '2A0C7841C5E44671AE8042A43FDD34CC';
    const pageUrl = 'https://tv.cctv.com/2013/09/09/VIDE1366790681852309.shtml';
    final client = MockClient((request) async {
      if (request.url.host == 'tv.cctv.com') {
        return http.Response('<script>var guid = "$upperGuid";</script>', 200);
      }
      if (request.url.host == 'api.cntv.cn') {
        expect(request.url.queryParameters['guid'], upperGuid);
        return _json({'vid': upperGuid, 'title': '饼干警长1 女王登基'});
      }
      if (request.url.host == 'vdn.apps.cntv.cn') {
        expect(request.url.queryParameters['pid'], upperGuid);
        return _json({
          'ack': 'yes',
          'play': '1',
          'is_invalid_copyright': '0',
          'hls_url':
              'https://newcntv.qcloudcdn.com/asp/hls/main/0303000a/3/default/$upperGuid/main.m3u8',
        });
      }
      fail('Unexpected host ${request.url.host}');
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    final result = await resolver.resolvePage(pageUrl);

    expect(result.video!.guid, upperGuid);
    expect(result.video!.title, '饼干警长1 女王登基');
  });

  test('retries the other GUID case when the service rejects it', () async {
    const lowerGuid = '2a0c7841c5e44671ae8042a43fdd34cc';
    const upperGuid = '2A0C7841C5E44671AE8042A43FDD34CC';
    const pageUrl = 'https://tv.cctv.com/2013/09/09/VIDE1366790681852309.shtml';
    final requestedGuids = <String>[];
    final client = MockClient((request) async {
      if (request.url.host == 'tv.cctv.com') {
        return http.Response('<script>var guid = "$lowerGuid";</script>', 200);
      }
      if (request.url.host == 'api.cntv.cn') {
        final guid = request.url.queryParameters['guid']!;
        requestedGuids.add(guid);
        if (guid != upperGuid) {
          return _json({'errcode': '1002', 'msg': 'data empty'});
        }
        return _json({'vid': upperGuid, 'title': '饼干警长1 女王登基'});
      }
      if (request.url.host == 'vdn.apps.cntv.cn') {
        if (request.url.queryParameters['pid'] != upperGuid) {
          return _json({'ack': 'no', 'play': '0', 'tip_msg': '该视频不存在'});
        }
        return _json({
          'ack': 'yes',
          'play': '1',
          'is_invalid_copyright': '0',
          'hls_url':
              'https://newcntv.qcloudcdn.com/asp/hls/main/0303000a/3/default/$upperGuid/main.m3u8',
        });
      }
      fail('Unexpected host ${request.url.host}');
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    final result = await resolver.resolvePage(pageUrl);

    expect(result.video!.guid, upperGuid);
    expect(requestedGuids, [lowerGuid, upperGuid]);
  });

  test('falls back to HTTP when a legacy host rejects HTTPS', () async {
    final attempted = <Uri>[];
    final client = MockClient((request) async {
      attempted.add(request.url);
      if (request.url.host == 'donghua.cntv.cn') {
        if (request.url.scheme == 'https') {
          throw const HandshakeException(
              'Connection terminated during handshake');
        }
        return http.Response('<script>var guid="$_guid";</script>', 200);
      }
      if (request.url.host == 'api.cntv.cn') {
        return _json({'vid': _guid, 'title': '小猪佩奇 第1集'});
      }
      if (request.url.host == 'vdn.apps.cntv.cn') {
        return _json({
          'ack': 'yes',
          'play': '1',
          'is_invalid_copyright': '0',
          'hls_url': _hlsUrl,
        });
      }
      fail('Unexpected host ${request.url.host}');
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    final result = await resolver.resolvePage(
      'https://donghua.cntv.cn/2015/06/24/VIDA1435113905230931.shtml',
    );

    expect(result.video!.title, '小猪佩奇 第1集');
    expect(attempted[0].scheme, 'https');
    expect(attempted[1].scheme, 'http');
  });

  test('reports pages replaced by the CNTV error stub', () async {
    final client = MockClient((request) async {
      return http.Response(
        "<script>window.location.href='http://www.cntv.cn/error.html';</script>",
        200,
      );
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    await expectLater(
      resolver.resolvePage(
        'https://tv.cctv.com/2016/09/07/VIDAC4CfNz4wQTSIItAlmGko160907.shtml',
      ),
      throwsA(
        isA<CctvException>().having(
          (error) => error.message,
          'message',
          contains('下线'),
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

  test('idiom stories source returns the pinned album without network',
      () async {
    final resolver = CctvResolver(
      client: MockClient(
        (request) async => fail('Unexpected request ${request.url}'),
      ),
    );
    addTearDown(resolver.dispose);

    final entries = await resolver.fetchCatalog(
      source: CctvCatalogSource.idiomStories,
    );

    expect(entries, hasLength(1));
    expect(entries.single.title, '有趣的成语故事');
    expect(
      entries.single.pageUrl,
      'https://tv.cctv.com/2025/03/29/VIDAJL5xnv4tNKNR8wgIIcjW250329.shtml',
    );
  });

  test('album filter results carry filters, paging and total', () async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      expect(request.url.host, 'api.cntv.cn');
      expect(request.url.path, '/list/getVideoAlbumList');
      final params = request.url.queryParameters;
      expect(params['channelid'], 'CHAL1460955899450127');
      expect(params['fc'], '动画片');
      expect(params['sc'], '亲子');
      expect(params['area'], '内地（大陆）');
      expect(params['letter'], 'X');
      expect(params['p'], '2');
      expect(params['n'], '24');
      return _json({
        'data': {
          'total': 1136,
          'list': [
            {
              'title': '《小福星》',
              'url':
                  'https://tv.cctv.com/2026/11/20/VIDEabc1234567890abcdef261120.shtml',
              'image': '//p1.img.cctvpic.com/x.jpg',
              'brief': '亲子动画',
            },
            {'title': '外部链接', 'url': 'https://evil.example/x.shtml'},
          ],
        },
      });
    });
    final resolver = CctvResolver(client: client);
    addTearDown(resolver.dispose);

    final page = await resolver.fetchAnimationAlbums(
      type: '亲子',
      area: '内地（大陆）',
      letter: 'X',
      page: 2,
    );

    expect(requests, hasLength(1));
    expect(page.total, 1136);
    expect(page.entries, hasLength(1));
    expect(page.entries.single.title, '小福星');
    expect(page.entries.single.coverUrl, 'https://p1.img.cctvpic.com/x.jpg');
  });
}
