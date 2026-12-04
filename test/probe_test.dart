import 'dart:convert';

import 'package:cctv_animation/data/probe.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';

http.Response _html(String body, {int status = 200}) => http.Response(
      body,
      status,
      headers: {'content-type': 'text/html; charset=utf-8'},
    );

http.Response _json(String body, {int status = 200}) => http.Response(
      body,
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

SourceProber _prober(Future<http.Response> Function(http.Request) handler) {
  return SourceProber(client: MockClient(handler));
}

void main() {
  group('直链', () {
    test('m3u8 直接生成一个条目', () async {
      final result = await _prober((_) async => _html('')).probe(
        'https://cdn.example.com/path/demo.m3u8?token=1',
      );
      expect(result.kind, ProbeKind.media);
      expect(result.items, hasLength(1));
      expect(result.items.single.title, 'demo');
      expect(result.items.single.pageUrl,
          'https://cdn.example.com/path/demo.m3u8?token=1');
      expect(result.warnings, isEmpty);
    });

    test('http 直链提示明文风险', () async {
      final result = await _prober((_) async => _html('')).probe(
        'http://cdn.example.com/demo.mp4',
      );
      expect(result.kind, ProbeKind.media);
      expect(result.warnings.join(), contains('http 明文'));
    });
  });

  group('JSON 接口', () {
    test('嵌套 data.list 自动识别为接口', () async {
      final body = jsonEncode({
        'data': {
          'total': 2,
          'list': [
            {'title': '甲', 'url': 'https://cdn.example.com/a.m3u8'},
            {'title': '乙', 'url': 'https://cdn.example.com/b.m3u8'},
          ],
        },
      });
      final result = await _prober((_) async => _json(body)).probe(
        'https://api.example.com/videos',
      );
      expect(result.kind, ProbeKind.api);
      expect(result.items.map((item) => item.title), ['甲', '乙']);
    });

    test('vod_play_url 拆成多集', () async {
      final body = jsonEncode({
        'data': [
          {
            'vod_name': '小猫汤米',
            'vod_play_url':
                '第1集\$https://cdn.example.com/1.m3u8#第2集\$https://cdn.example.com/2.m3u8',
          },
        ],
      });
      final result = await _prober((_) async => _json(body)).probe(
        'https://api.example.com/vod',
      );
      expect(result.items, hasLength(2));
      expect(result.items.first.title, '小猫汤米 第1集');
      expect(result.items.last.pageUrl, 'https://cdn.example.com/2.m3u8');
    });

    test('接口返回空列表时给出可读提示', () async {
      final body = jsonEncode({'code': 0, 'data': []});
      await expectLater(
        _prober((_) async => _json(body)).probe('https://api.example.com/v'),
        throwsA(isA<ProbeException>()),
      );
    });
  });

  group('网页列表', () {
    test('JSON-LD ItemList', () async {
      const body = '''
<html><head><meta property="og:site_name" content="示例站"></head>
<body><script type="application/ld+json">
{"@type":"ItemList","itemListElement":[
 {"item":{"name":"甲","url":"/v/1"}},
 {"item":{"name":"乙","url":"/v/2"}},
 {"item":{"name":"丙","url":"/v/3"}}
]}
</script></body></html>''';
      final result = await _prober((_) async => _html(body)).probe(
        'https://site.example.com/list.html',
      );
      expect(result.kind, ProbeKind.web);
      expect(result.siteTitle, '示例站');
      expect(result.items, hasLength(3));
      expect(result.items.first.pageUrl, 'https://site.example.com/v/1');
    });

    test('脚本里的内嵌 JSON 列表', () async {
      const body = '''
<html><body>
<script>
window.__INITIAL_STATE__ = {"data":{"list":[
 {"title":"甲","url":"/v/1"},
 {"title":"乙","url":"/v/2"},
 {"title":"丙","url":"/v/3"}
]}};
</script>
</body></html>''';
      final result = await _prober((_) async => _html(body)).probe(
        'https://site.example.com/',
      );
      expect(result.kind, ProbeKind.web);
      expect(result.items.map((item) => item.title), ['甲', '乙', '丙']);
    });

    test('普通 DOM 列表按同站链接提取', () async {
      const body = '''
<html><body>
<div class="video-list">
 <a href="/v/1"><img src="/covers/1.jpg">甲</a>
 <a href="/v/2"><img src="/covers/2.jpg">乙</a>
 <a href="/v/3"><img src="/covers/3.jpg">丙</a>
 <a href="https://other.example.net/x">站外</a>
 <a href="/login">登录</a>
</div>
</body></html>''';
      final result = await _prober((_) async => _html(body)).probe(
        'https://site.example.com/list',
      );
      expect(result.kind, ProbeKind.web);
      expect(result.items, hasLength(3));
      expect(result.items.first.coverUrl,
          'https://site.example.com/covers/1.jpg');
      expect(result.items.any((item) => item.title == '站外'), isFalse);
    });

    test('没有视频列表时给出提示', () async {
      await expectLater(
        _prober((_) async => _html('<html><body><p>空白</p></body></html>'))
            .probe('https://site.example.com/empty'),
        throwsA(isA<ProbeException>()),
      );
    });

    test('央视视频页直接作为单条来源，不混入导航链接', () async {
      const body = '''
<html><head>
<meta property="og:title" content="有趣的成语故事">
<meta property="og:image" content="https://p1.img.cctvpic.com/a.jpg">
<title>有趣的成语故事_CCTV节目官网</title>
</head><body>
<nav><a href="/">首页</a><a href="/live">直播</a></nav>
<div class="video-list">
 <a href="/v/1"><img src="/covers/1.jpg">甲</a>
 <a href="/v/2"><img src="/covers/2.jpg">乙</a>
</div>
</body></html>''';
      final result = await _prober((_) async => _html(body)).probe(
        'https://tv.cctv.com/2025/03/29/VIDAJL5xnv4tNKNR8wgIIcjW250329.shtml',
      );
      expect(result.kind, ProbeKind.web);
      expect(result.items, hasLength(1));
      expect(result.items.single.title, '有趣的成语故事');
      expect(
        result.items.single.pageUrl,
        'https://tv.cctv.com/2025/03/29/VIDAJL5xnv4tNKNR8wgIIcjW250329.shtml',
      );
      expect(result.items.single.coverUrl,
          'https://p1.img.cctvpic.com/a.jpg');
    });
  });

  group('详情页播放', () {
    test('直链地址直接返回一集', () async {
      final page = await _prober((_) async => _html('')).probeDetail(
        'https://cdn.example.com/movie.mp4',
      );
      expect(page.isPlayable, isTrue);
      expect(page.episodes.single.mediaUrl,
          'https://cdn.example.com/movie.mp4');
    });

    test('脚本里的播放地址', () async {
      const body = '''
<html><head><meta property="og:title" content="示例视频"></head>
<body><script>var player = {"url":"https://cdn.example.com/main.m3u8"};</script></body>
</html>''';
      final page = await _prober((_) async => _html(body)).probeDetail(
        'https://site.example.com/video/1',
      );
      expect(page.title, '示例视频');
      expect(page.episodes.single.mediaUrl,
          'https://cdn.example.com/main.m3u8');
    });

    test('分集链接按集数排序', () async {
      const body = '''
<html><head><title>合集</title></head><body>
<a href="/play/2">第2集</a>
<a href="/play/1">第1集</a>
<a href="/play/3">第3集</a>
</body></html>''';
      final page = await _prober((_) async => _html(body)).probeDetail(
        'https://site.example.com/album/1',
      );
      expect(page.episodes.map((episode) => episode.title),
          ['第1集', '第2集', '第3集']);
    });

    test('站点 403 时提示可能需要登录', () async {
      await expectLater(
        _prober((_) async => _html('no', status: 403)).probeDetail(
          'https://site.example.com/video/1',
        ),
        throwsA(
          isA<ProbeException>().having(
            (error) => error.hint,
            'hint',
            contains('登录'),
          ),
        ),
      );
    });

    test('GBK 编码暂不支持', () async {
      final response = http.Response.bytes(
        utf8.encode('<html><meta charset="gbk"></html>'),
        200,
        headers: {'content-type': 'text/html; charset=gbk'},
      );
      await expectLater(
        _prober((_) async => response).probe('https://site.example.com/'),
        throwsA(
          isA<ProbeException>().having(
            (error) => error.message,
            'message',
            contains('编码'),
          ),
        ),
      );
    });
  });

  group('工具函数', () {
    test('地址规范化补 https 并去掉片段', () {
      expect(
        normalizeSourceUrl('example.com/list#top').toString(),
        'https://example.com/list',
      );
      expect(
        normalizeSourceUrl('http://example.com/list').toString(),
        'http://example.com/list',
      );
    });

    test('拒绝非法协议与账号信息', () {
      expect(
        () => normalizeSourceUrl('file:///tmp/a.m3u8'),
        throwsA(isA<ProbeException>()),
      );
      expect(
        () => normalizeSourceUrl('https://user:pass@example.com/a'),
        throwsA(isA<ProbeException>()),
      );
      expect(
        () => normalizeSourceUrl('   '),
        throwsA(isA<ProbeException>()),
      );
    });

    test('同站判断包含子域', () {
      final base = Uri.parse('https://site.example.com/list');
      expect(sameSite(Uri.parse('https://www.example.com/v'), base), isTrue);
      expect(sameSite(Uri.parse('https://example.com.cn/v'), base), isFalse);
    });

    test('直链识别与稳定 GUID', () {
      expect(isDirectMediaUrl('https://a/b.M3U8'), isTrue);
      expect(isDirectMediaUrl('https://a/b.mp4?x=1'), isTrue);
      expect(isDirectMediaUrl('https://a/b.html'), isFalse);

      final one = stableMediaGuid('https://cdn/a.m3u8');
      final two = stableMediaGuid('https://cdn/b.m3u8');
      expect(one, hasLength(32));
      expect(one, stableMediaGuid('https://cdn/a.m3u8'));
      expect(one, isNot(two));
    });
  });
}
