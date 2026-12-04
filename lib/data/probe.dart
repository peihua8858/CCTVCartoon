import 'dart:convert';

import 'package:cctv_animation/data/sources.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

/// 探测出的列表类型。
enum ProbeKind {
  media('直链'),
  api('接口'),
  web('网页列表');

  const ProbeKind(this.label);

  final String label;

  SourceKind get sourceKind => switch (this) {
        ProbeKind.media => SourceKind.media,
        ProbeKind.api => SourceKind.api,
        ProbeKind.web => SourceKind.web,
      };
}

class ProbeResult {
  const ProbeResult({
    required this.kind,
    required this.items,
    this.siteTitle,
    this.warnings = const [],
  });

  final ProbeKind kind;
  final List<SourceItem> items;
  final String? siteTitle;
  final List<String> warnings;
}

/// 探测失败时给用户看的原因与建议。
class ProbeException implements Exception {
  const ProbeException(this.message, {this.hint});

  final String message;
  final String? hint;

  @override
  String toString() => message;
}

/// 详情页探测出的可播放页。
class ProbedEpisode {
  const ProbedEpisode({
    required this.title,
    required this.pageUrl,
    this.coverUrl,
    this.mediaUrl,
  });

  final String title;
  final String pageUrl;
  final String? coverUrl;
  final String? mediaUrl;
}

class ProbedPage {
  const ProbedPage({
    required this.title,
    required this.pageUrl,
    this.coverUrl,
    this.episodes = const [],
  });

  final String title;
  final String pageUrl;
  final String? coverUrl;
  final List<ProbedEpisode> episodes;

  bool get isPlayable => episodes.isNotEmpty;
}

const _maxBodyBytes = 3 * 1024 * 1024;
const _probeTimeout = Duration(seconds: 20);

bool isDirectMediaUrl(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null) return false;
  final path = uri.path.toLowerCase();
  return path.endsWith('.m3u8') || path.endsWith('.mp4');
}

/// 把用户输入规范成可探测的 http/https 地址。
Uri normalizeSourceUrl(String input) {
  var value = input.trim();
  if (value.isEmpty) {
    throw const ProbeException('请先输入数据源地址。');
  }
  if (!value.contains('://')) value = 'https://$value';
  final uri = Uri.tryParse(value);
  if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
    throw const ProbeException('链接格式不正确，请粘贴完整地址。');
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw const ProbeException('仅支持 http/https 地址，不支持 file、data、javascript 等本地协议。');
  }
  if (uri.userInfo.isNotEmpty) {
    throw const ProbeException('地址中不能包含账号密码信息。');
  }
  return uri.removeFragment();
}

/// 同一来源站点（含子域）判断，用于过滤站外导航链接。
bool sameSite(Uri a, Uri b) {
  String root(String host) {
    final parts = host.toLowerCase().split('.');
    if (parts.length <= 2) return parts.join('.');
    return parts.sublist(parts.length - 2).join('.');
  }

  return root(a.host) == root(b.host);
}

class _Fetched {
  const _Fetched({required this.body, required this.uri, required this.contentType});

  final String body;
  final Uri uri;
  final String contentType;

  bool get looksJson {
    final type = contentType.toLowerCase();
    if (type.contains('json')) return true;
    final text = body.trimLeft();
    return text.startsWith('{') || text.startsWith('[');
  }

  bool get looksHtml {
    final type = contentType.toLowerCase();
    if (type.contains('html') || type.contains('xml')) return true;
    final text = body.trimLeft().toLowerCase();
    return text.startsWith('<!doctype') || text.startsWith('<html');
  }
}

class SourceProber {
  SourceProber({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  void dispose() => _client.close();

  Future<ProbeResult> probe(
    String input, {
    void Function(String stage)? onStage,
  }) async {
    final uri = normalizeSourceUrl(input);
    onStage?.call('正在读取地址…');

    if (isDirectMediaUrl(uri.toString())) {
      return ProbeResult(
        kind: ProbeKind.media,
        items: [
          SourceItem(
            title: _mediaTitle(uri),
            pageUrl: uri.toString(),
          ),
        ],
        warnings: uri.scheme == 'http'
            ? const ['该直链为 http 明文，Android 9+ 可能无法播放，建议改用 https']
            : const [],
      );
    }

    final fetched = await _fetch(uri);
    onStage?.call('正在识别视频列表…');

    if (fetched.looksJson) {
      final decoded = _tryJson(fetched.body);
      final items = _itemsFromJson(decoded, fetched.uri);
      if (items.isNotEmpty) {
        return ProbeResult(
          kind: ProbeKind.api,
          items: items,
          siteTitle: _siteTitleFromJson(decoded),
        );
      }
      throw const ProbeException(
        '这个接口里没有找到视频列表。',
        hint: '请确认地址返回的是列表数据，而不是单个视频或错误信息。',
      );
    }

    if (!fetched.looksHtml) {
      throw const ProbeException(
        '该地址不是网页或接口。',
        hint: '请提供网页地址、JSON 列表接口或 .m3u8/.mp4 直链。',
      );
    }

    final document = html_parser.parse(fetched.body);
    final siteTitle =
        _metaContent(document, 'og:site_name') ??
        _cleanTitle(document.querySelector('title')?.text ?? '');

    final embedded = _itemsFromEmbeddedJson(fetched.body, fetched.uri);
    if (embedded.isNotEmpty) {
      return ProbeResult(
        kind: ProbeKind.web,
        items: embedded,
        siteTitle: siteTitle.isEmpty ? null : siteTitle,
      );
    }

    // 央视单集/专辑页本身就是一个来源：直接收录这个页面，
    // 播放时由央视解析器展开分集，避免把导航链接混进列表。
    if (_isCctvVideoPage(fetched.uri)) {
      final detailTitle = _cleanTitle(
        _metaContent(document, 'og:title') ??
            document.querySelector('h1')?.text ??
            document.querySelector('title')?.text ??
            '',
      );
      return ProbeResult(
        kind: ProbeKind.web,
        items: [
          SourceItem(
            title: detailTitle.isEmpty ? _mediaTitle(fetched.uri) : detailTitle,
            pageUrl: fetched.uri.toString(),
            coverUrl: _normalizeImage(
              _metaContent(document, 'og:image') ?? '',
              fetched.uri,
            ),
          ),
        ],
        siteTitle: siteTitle.isEmpty ? null : siteTitle,
      );
    }

    onStage?.call('正在生成预览…');
    var domItems = _itemsFromDocument(document, fetched.uri);
    final warnings = <String>[];
    if (domItems.length == 1 || (domItems.isEmpty && _looksLikeDetail(fetched.uri))) {
      final detail = await probeDetail(fetched.uri.toString());
      if (detail.episodes.length > 1) {
        domItems = [
          SourceItem(
            title: detail.title,
            pageUrl: detail.pageUrl,
            coverUrl: detail.coverUrl,
            description: '共 ${detail.episodes.length} 集',
            episodeCount: detail.episodes.length,
          ),
        ];
        warnings.add('已识别为合集：${detail.episodes.length} 集');
      } else if (detail.episodes.length == 1) {
        domItems = [
          SourceItem(
            title: detail.title,
            pageUrl: detail.episodes.first.pageUrl,
            coverUrl: detail.coverUrl,
          ),
        ];
      }
    }

    if (domItems.isEmpty) {
      throw const ProbeException(
        '没有在这个页面找到视频列表。',
        hint: '可以尝试列表页地址、JSON 接口地址，或直接粘贴单个视频的详情页。',
      );
    }

    if (domItems.length > SourceStore.maxItemsPerSource) {
      domItems = domItems.take(SourceStore.maxItemsPerSource).toList();
      warnings.add('条目过多，仅保留前 ${SourceStore.maxItemsPerSource} 条');
    }

    return ProbeResult(
      kind: ProbeKind.web,
      items: List.unmodifiable(domItems),
      siteTitle: siteTitle.isEmpty ? null : siteTitle,
      warnings: warnings,
    );
  }

  /// 播放时用：在普通网页里找媒体地址或分集列表。
  Future<ProbedPage> probeDetail(String input) async {
    final uri = normalizeSourceUrl(input);
    if (isDirectMediaUrl(uri.toString())) {
      return ProbedPage(
        title: _mediaTitle(uri),
        pageUrl: uri.toString(),
        episodes: [
          ProbedEpisode(title: _mediaTitle(uri), pageUrl: uri.toString(), mediaUrl: uri.toString()),
        ],
      );
    }

    final fetched = await _fetch(uri);
    if (fetched.looksJson) {
      final decoded = _tryJson(fetched.body);
      final media = _findMediaUrl(decoded);
      if (media != null) {
        final resolved = _resolveUrl(media, fetched.uri);
        if (resolved == null) {
          throw const ProbeException('接口里的播放地址无效。');
        }
        return ProbedPage(
          title: _siteTitleFromJson(decoded) ?? _mediaTitle(Uri.parse(resolved)),
          pageUrl: fetched.uri.toString(),
          episodes: [
            ProbedEpisode(
              title: _mediaTitle(Uri.parse(resolved)),
              pageUrl: resolved,
              mediaUrl: resolved,
            ),
          ],
        );
      }
    }

    if (!fetched.looksHtml) {
      throw const ProbeException('这个地址没有可播放的视频。');
    }

    final document = html_parser.parse(fetched.body);
    final title = _cleanTitle(
      _metaContent(document, 'og:title') ??
          document.querySelector('h1')?.text ??
          document.querySelector('title')?.text ??
          '',
    );
    final cover = _normalizeImage(
      _metaContent(document, 'og:image') ??
          document.querySelector('img[src]')?.attributes['src'] ??
          '',
      fetched.uri,
    );

    // 1. 页面/脚本里直接出现的 m3u8、mp4。
    final direct = _directMediaInText(fetched.body, fetched.uri);
    // 2. 内嵌 JSON 里的分集数组（含 vod_play_url）。
    final embeddedEpisodes = _episodesFromEmbeddedJson(fetched.body, fetched.uri);

    if (embeddedEpisodes.length > 1) {
      return ProbedPage(
        title: title.isEmpty ? _mediaTitle(fetched.uri) : title,
        pageUrl: fetched.uri.toString(),
        coverUrl: cover,
        episodes: embeddedEpisodes,
      );
    }

    // 3. 页面里的分集链接（详情页 -> 集页）。
    final linked = _episodeLinks(document, fetched.uri);
    if (linked.length > 1) {
      return ProbedPage(
        title: title.isEmpty ? _mediaTitle(fetched.uri) : title,
        pageUrl: fetched.uri.toString(),
        coverUrl: cover,
        episodes: linked,
      );
    }

    if (direct != null) {
      return ProbedPage(
        title: title.isEmpty ? _mediaTitle(fetched.uri) : title,
        pageUrl: fetched.uri.toString(),
        coverUrl: cover,
        episodes: [
          ProbedEpisode(
            title: title.isEmpty ? _mediaTitle(fetched.uri) : title,
            pageUrl: direct,
            coverUrl: cover,
            mediaUrl: direct,
          ),
        ],
      );
    }

    if (embeddedEpisodes.length == 1) {
      return ProbedPage(
        title: title.isEmpty ? embeddedEpisodes.first.title : title,
        pageUrl: fetched.uri.toString(),
        coverUrl: cover,
        episodes: embeddedEpisodes,
      );
    }

    throw const ProbeException(
      '这个页面没有找到可播放的视频。',
      hint: '可能是页面需要登录、由脚本动态播放，或已下线。',
    );
  }

  Future<_Fetched> _fetch(Uri uri) async {
    if (uri.scheme != 'https' && uri.scheme != 'http') {
      throw const ProbeException('仅支持 http/https 地址。');
    }
    http.Response response;
    try {
      response = await _client.get(
        uri,
        headers: const {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
          'Accept': 'text/html,application/json,application/xhtml+xml,*/*;q=0.8',
        },
      ).timeout(_probeTimeout);
    } on ProbeException {
      rethrow;
    } catch (_) {
      throw ProbeException(
        '读取地址失败，可能是网络不可用或站点无法访问。',
        hint: uri.scheme == 'http'
            ? '该地址是 http 明文链接，Android 9+ 可能被系统拦截，请改用 https。'
            : '请检查网络、尝试换一个地址。',
      );
    }
    if (response.statusCode >= 400) {
      throw ProbeException(
        '站点返回 HTTP ${response.statusCode}。',
        hint: response.statusCode == 403 || response.statusCode == 401
            ? '该页面可能需要登录或被站点拦截，暂不支持。'
            : '请确认地址仍然有效。',
      );
    }
    final bytes = response.bodyBytes;
    if (bytes.length > _maxBodyBytes) {
      throw const ProbeException(
        '页面内容过大（超过 3MB），暂不支持解析。',
        hint: '可以尝试该站点的 JSON 列表接口。',
      );
    }
    final contentType = response.headers['content-type'] ?? '';
    final encoding = _charsetOf(contentType);
    final charset = encoding ?? _metaCharset(bytes);
    if (charset != null &&
        !charset.contains('utf-8') &&
        !charset.contains('utf8')) {
      throw ProbeException(
        '页面使用 $charset 编码，暂不支持。',
        hint: '可以尝试该站点的 JSON 接口，或等待后续版本支持 GBK。',
      );
    }
    final body = utf8.decode(bytes, allowMalformed: true);
    return _Fetched(
      body: body,
      uri: response.request?.url ?? uri,
      contentType: contentType,
    );
  }

  String? _charsetOf(String contentType) {
    final match = RegExp(
      r"""charset\s*=\s*["']?([\w-]+)""",
      caseSensitive: false,
    ).firstMatch(contentType);
    return match?.group(1)?.toLowerCase();
  }

  String? _metaCharset(List<int> bytes) {
    final head = utf8.decode(
      bytes.take(2048).toList(),
      allowMalformed: true,
    ).toLowerCase();
    final match = RegExp(r'''<meta[^>]+charset\s*=\s*["']?([\w-]+)''')
        .firstMatch(head);
    return match?.group(1);
  }

  Object? _tryJson(String body) {
    final text = body.trim();
    if (text.isEmpty) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  String? _siteTitleFromJson(Object? json) {
    if (json is Map) {
      for (final key in ['site_name', 'sitename', 'siteTitle', 'title', 'name']) {
        final value = json[key];
        if (value is String && value.trim().isNotEmpty) {
          return _cleanTitle(value);
        }
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // JSON 列表识别
  // ---------------------------------------------------------------------------

  List<SourceItem> _itemsFromJson(Object? json, Uri base) {
    final candidates = <List<SourceItem>>[];
    _collectJsonCandidates(json, base, candidates, depth: 0);
    if (candidates.isEmpty) return const [];
    candidates.sort((a, b) => _score(b).compareTo(_score(a)));
    final best = candidates.first;
    return _dedupe(best);
  }

  void _collectJsonCandidates(
    Object? node,
    Uri base,
    List<List<SourceItem>> out, {
    required int depth,
  }) {
    if (depth > 12 || node == null) return;
    if (node is List) {
      final items = <SourceItem>[];
      for (final element in node) {
        if (element is! Map) continue;
        items.addAll(_itemsFromMap(element.cast<String, dynamic>(), base));
      }
      if (items.isNotEmpty) out.add(items);
      for (final element in node) {
        if (element is Map || element is List) {
          _collectJsonCandidates(element, base, out, depth: depth + 1);
        }
      }
      return;
    }
    if (node is Map) {
      final map = node.cast<String, dynamic>();
      final direct = _itemsFromMap(map, base);
      if (direct.isNotEmpty) out.add(direct);
      for (final value in map.values) {
        if (value is Map || value is List) {
          _collectJsonCandidates(value, base, out, depth: depth + 1);
        }
      }
    }
  }

  List<SourceItem> _itemsFromMap(Map<String, dynamic> map, Uri base) {
    final title = _firstString(map, [
      'title', 'name', 'vod_name', 'text', 'episode', 'episode_name',
    ]);
    final media = _firstMedia(map);
    final pageUrl = _firstString(map, [
      'pageUrl', 'page_url', 'detail_url', 'link', 'href', 'url', 'vod_url',
    ]);
    final cover = _normalizeImage(
      _firstString(map, [
        'image', 'img', 'pic', 'cover', 'vod_pic', 'thumbnail', 'poster',
      ]) ??
          '',
      base,
    );
    final count = _firstInt(map, ['episodeCount', 'episode_count', 'count', 'total', 'videos']);

    // 常见 CMS 的播放串：名称$地址#名称$地址
    final playUrl = _firstString(map, ['vod_play_url', 'play_url_list']);
    if (playUrl != null && playUrl.contains('#') && playUrl.contains(r'$')) {
      final items = <SourceItem>[];
      final name = title ?? '第1集';
      var index = 0;
      for (final chunk in playUrl.split('#')) {
        final parts = chunk.split(r'$');
        if (parts.isEmpty) continue;
        final episodeName = parts.length > 1 ? parts.first.trim() : '';
        final address = parts.length > 1 ? parts.last.trim() : parts.first.trim();
        if (!address.startsWith('http') && !address.startsWith('//')) continue;
        final resolved = _resolveUrl(address, base);
        if (resolved == null) continue;
        index++;
        items.add(
          SourceItem(
            title: episodeName.isEmpty ? '$name 第$index集' : '$name $episodeName',
            pageUrl: resolved,
            coverUrl: cover,
            description: title,
          ),
        );
      }
      return items;
    }

    final mediaUrl = media == null ? null : _resolveUrl(media, base);
    final resolvedPage = pageUrl == null ? null : _resolveUrl(pageUrl, base);
    final link = mediaUrl ?? resolvedPage;
    if (link == null) return const [];
    if (title == null && media == null) return const [];
    final looksPage = resolvedPage != null && !isDirectMediaUrl(resolvedPage);
    if (!looksPage && !isDirectMediaUrl(link)) {
      // 既不是媒体也不是明显的详情页，要求至少有标题+封面，避免抓到统计字段。
      if (title == null || cover.isEmpty) return const [];
    }
    return [
      SourceItem(
        title: title ?? _mediaTitle(Uri.parse(link)),
        pageUrl: link,
        coverUrl: cover,
        description: _firstString(map, ['description', 'desc', 'intro', 'vod_blurb']),
        episodeCount: count ?? 0,
      ),
    ];
  }

  String? _firstMedia(Map<String, dynamic> map) {
    for (final key in [
      'm3u8', 'hls', 'hls_url', 'hlsUrl', 'm3u8_url', 'play_url', 'video_url',
      'videoUrl', 'src', 'contentUrl',
    ]) {
      final value = map[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  String? _firstString(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  int? _firstInt(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value is int) return value;
      if (value is num) return value.toInt();
      if (value is String) {
        final parsed = int.tryParse(value.trim());
        if (parsed != null) return parsed;
      }
    }
    return null;
  }

  final _mediaPattern = RegExp(
    r'''(?:https?:)?//[^\s"'<>\\]+?\.(?:m3u8|mp4)(?:\?[^\s"'<>\\]*)?''',
    caseSensitive: false,
  );

  /// JSON 根节点里最像播放地址的字段。
  String? _findMediaUrl(Object? json) {
    String? found;
    void walk(Object? node, int depth) {
      if (found != null || depth > 12) return;
      if (node is Map) {
        for (final entry in node.entries) {
          final value = entry.value;
          if (value is String) {
            if (_mediaPattern.hasMatch(value) || isDirectMediaUrl(value)) {
              found = value;
              return;
            }
            final play = entry.key.toString().toLowerCase();
            if (play.contains('play') && value.contains('#')) {
              for (final chunk in value.split('#')) {
                final address = chunk.contains(r'$') ? chunk.split(r'$').last : chunk;
                if (_mediaPattern.hasMatch(address) || isDirectMediaUrl(address)) {
                  found = address;
                  return;
                }
              }
            }
          } else if (value is Map || value is List) {
            walk(value, depth + 1);
          }
        }
      } else if (node is List) {
        for (final value in node) {
          walk(value, depth + 1);
        }
      }
    }

    walk(json, 0);
    return found;
  }

  double _score(List<SourceItem> items) {
    if (items.isEmpty) return 0;
    var media = 0;
    var withTitle = 0;
    var withCover = 0;
    for (final item in items) {
      if (isDirectMediaUrl(item.pageUrl)) media++;
      if (item.title.trim().isNotEmpty) withTitle++;
      if (item.coverUrl != null && item.coverUrl!.isNotEmpty) withCover++;
    }
    return items.length * 1.0 +
        media * 0.4 +
        withTitle / items.length * 3 +
        withCover / items.length * 1.5;
  }

  // ---------------------------------------------------------------------------
  // 网页内嵌数据
  // ---------------------------------------------------------------------------

  List<SourceItem> _itemsFromEmbeddedJson(String html, Uri base) {
    final scripts = _scriptContents(html);
    final results = <List<SourceItem>>[];

    // JSON-LD
    final document = html_parser.parse(html);
    for (final script in document.querySelectorAll('script[type="application/ld+json"]')) {
      final decoded = _tryJson(script.text);
      if (decoded == null) continue;
      final nodes = decoded is List ? decoded : [decoded];
      for (final node in nodes) {
        if (node is! Map) continue;
        final type = '${node['@type'] ?? ''}';
        if (type.contains('ItemList')) {
          final elements = node['itemListElement'];
          if (elements is List) {
            final items = <SourceItem>[];
            for (final element in elements) {
              if (element is! Map) continue;
              final item = element['item'] is Map
                  ? (element['item'] as Map).cast<String, dynamic>()
                  : element.cast<String, dynamic>();
              items.addAll(_itemsFromMap(item, base));
            }
            if (items.isNotEmpty) results.add(_dedupe(items));
          }
        } else if (type.contains('VideoObject')) {
          final map = node.cast<String, dynamic>();
          final media = _firstMedia(map);
          final name = _firstString(map, ['name', 'headline']);
          final url = _firstString(map, ['url', 'embedUrl']);
          final target = media ?? url;
          if (target != null && name != null) {
            final resolved = _resolveUrl(target, base);
            if (resolved != null) {
              results.add([
                SourceItem(
                  title: name,
                  pageUrl: resolved,
                  coverUrl: _normalizeImage(
                    _firstString(map, ['thumbnailUrl', 'thumbnail']) ?? '',
                    base,
                  ),
                ),
              ]);
            }
          }
        }
      }
    }

    // 常见脚本变量：window.__INITIAL_STATE__ = {...} / var jsonData2 = [...]
    for (final script in scripts) {
      for (final json in _embeddedJsonBlobs(script)) {
        final decoded = _tryJson(json);
        if (decoded == null) continue;
        final items = _itemsFromJson(decoded, base);
        if (items.isNotEmpty) results.add(items);
      }
    }

    if (results.isEmpty) return const [];
    results.sort((a, b) => _score(b).compareTo(_score(a)));
    return _dedupe(results.first);
  }

  List<ProbedEpisode> _episodesFromEmbeddedJson(String html, Uri base) {
    final results = <List<ProbedEpisode>>[];
    for (final script in _scriptContents(html)) {
      for (final json in _embeddedJsonBlobs(script)) {
        final decoded = _tryJson(json);
        if (decoded == null) continue;
        final episodes = _episodesFromJson(decoded, base);
        if (episodes.isNotEmpty) results.add(episodes);
      }
    }
    if (results.isEmpty) return const [];
    results.sort((a, b) => b.length.compareTo(a.length));
    return results.first;
  }

  List<ProbedEpisode> _episodesFromJson(Object? json, Uri base) {
    final best = <ProbedEpisode>[];
    void visit(Object? node, int depth) {
      if (depth > 12) return;
      if (node is List) {
        final episodes = <ProbedEpisode>[];
        for (final element in node) {
          if (element is! Map) continue;
          episodes.addAll(_episodesFromMap(element.cast<String, dynamic>(), base));
        }
        if (episodes.length > best.length) {
          best
            ..clear()
            ..addAll(episodes);
        }
        for (final element in node) {
          visit(element, depth + 1);
        }
        return;
      }
      if (node is Map) {
        for (final value in node.values) {
          visit(value, depth + 1);
        }
      }
    }

    visit(json, 0);
    return best;
  }

  List<ProbedEpisode> _episodesFromMap(Map<String, dynamic> map, Uri base) {
    final play = _firstString(map, ['vod_play_url', 'play_url_list']);
    if (play != null && play.contains('#')) {
      final episodes = <ProbedEpisode>[];
      var index = 0;
      for (final chunk in play.split('#')) {
        final parts = chunk.split(r'$');
        final address = (parts.length > 1 ? parts.last : parts.first).trim();
        final name = parts.length > 1 ? parts.first.trim() : '';
        if (!address.startsWith('http') && !address.startsWith('//')) continue;
        final resolved = _resolveUrl(address, base);
        if (resolved == null) continue;
        index++;
        episodes.add(
          ProbedEpisode(
            title: name.isEmpty ? '第$index集' : name,
            pageUrl: resolved,
            mediaUrl: isDirectMediaUrl(resolved) ? resolved : null,
          ),
        );
      }
      return episodes;
    }
    final media = _firstMedia(map);
    if (media == null) return const [];
    final resolved = _resolveUrl(media, base);
    if (resolved == null) return const [];
    final title = _firstString(map, ['title', 'name', 'episode', 'episode_name']) ??
        _mediaTitle(Uri.parse(resolved));
    return [
      ProbedEpisode(
        title: title,
        pageUrl: resolved,
        coverUrl: _normalizeImage(
          _firstString(map, ['cover', 'pic', 'image']) ?? '',
          base,
        ),
        mediaUrl: isDirectMediaUrl(resolved) ? resolved : null,
      ),
    ];
  }

  List<String> _scriptContents(String html) {
    final document = html_parser.parse(html);
    return [
      for (final script in document.querySelectorAll('script'))
        if (script.text.trim().isNotEmpty) script.text,
    ];
  }

  /// 从脚本里提取内嵌 JSON 片段。
  Iterable<String> _embeddedJsonBlobs(String script) sync* {
    final pattern = RegExp(
      r'''(?:var|let|const)\s+[A-Za-z_$][\w$]*\s*=\s*|window\.[A-Za-z_$][\w$.]*\s*=\s*|["'][A-Za-z_$][\w$]*["']\s*:\s*''',
    );
    for (final match in pattern.allMatches(script)) {
      var index = match.end;
      while (index < script.length && script[index].trim().isEmpty) {
        index++;
      }
      if (index >= script.length) continue;
      final start = script[index];
      if (start != '{' && start != '[') continue;
      final blob = _extractBalanced(script, index);
      if (blob != null && blob.length > 32) yield blob;
    }
  }

  String? _extractBalanced(String text, int start) {
    final open = text[start];
    final close = open == '{' ? '}' : ']';
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < text.length; i++) {
      final char = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (char == '\\') {
          escaped = true;
        } else if (char == '"' || char == "'") {
          inString = false;
        }
        continue;
      }
      if (char == '"' || char == "'") {
        inString = true;
      } else if (char == open) {
        depth++;
      } else if (char == close) {
        depth--;
        if (depth == 0) return text.substring(start, i + 1);
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // DOM 列表识别
  // ---------------------------------------------------------------------------

  List<SourceItem> _itemsFromDocument(Document document, Uri base) {
    final candidates = <List<SourceItem>>[];
    final containers = <Element>{};
    const hints = [
      'list', 'video', 'item', 'card', 'grid', 'poster', 'album', 'episode',
    ];
    for (final element in document.querySelectorAll(
      'ul, ol, section, article, div, main, nav',
    )) {
      final marker = '${element.className} ${element.id}'.toLowerCase();
      if (hints.any(marker.contains)) containers.add(element);
    }
    if (containers.isEmpty) {
      final body = document.body;
      if (body != null) containers.add(body);
    }

    for (final container in containers) {
      final items = _anchorsIn(container, base);
      if (items.length >= 2) candidates.add(items);
    }

    // 兜底：全页带封面的链接，避免容器类名不按常规命名。
    if (candidates.isEmpty || candidates.every((items) => items.length < 3)) {
      final global = _anchorsIn(document, base);
      if (global.length >= 3) candidates.add(global);
    }

    if (candidates.isEmpty) return const [];
    candidates.sort((a, b) => _score(b).compareTo(_score(a)));
    final best = candidates.first;
    if (best.length < 3) return best;
    return _dedupe(best);
  }

  List<SourceItem> _anchorsIn(Node root, Uri base) {
    final Iterable<Element> anchors = switch (root) {
      Element element => element.querySelectorAll('a[href]'),
      Document document => document.querySelectorAll('a[href]'),
      _ => const <Element>[],
    };
    final items = <SourceItem>[];
    final seen = <String>{};
    for (final anchor in anchors) {
      final href = anchor.attributes['href']?.trim() ?? '';
      if (href.isEmpty) continue;
      final resolved = _resolveUrl(href, base);
      if (resolved == null) continue;
      final uri = Uri.tryParse(resolved);
      if (uri == null || !sameSite(uri, base)) continue;
      if (uri.path.toLowerCase().endsWith('.m3u8') ||
          uri.path.toLowerCase().endsWith('.mp4')) {
        continue;
      }
      if (_isNavigation(uri, base)) continue;
      final normalized = _normalizeKey(uri);
      if (!seen.add(normalized)) continue;
      final image = anchor.querySelector('img');
      final cover = image == null
          ? null
          : _normalizeImage(
              image.attributes['data-original'] ??
                  image.attributes['data-src'] ??
                  image.attributes['src'] ??
                  '',
              base,
            );
      var titleText = anchor.attributes['title']?.trim() ?? '';
      if (titleText.isEmpty) titleText = anchor.text.trim();
      if (titleText.isEmpty) titleText = image?.attributes['alt'] ?? '';
      final title = _cleanTitle(titleText);
      if (title.isEmpty && cover == null) continue;
      if (title.length < 2 && cover == null) continue;
      items.add(
        SourceItem(
          title: title.isEmpty ? _mediaTitle(uri) : title,
          pageUrl: resolved,
          coverUrl: cover,
        ),
      );
    }
    return items;
  }

  bool _isNavigation(Uri uri, Uri base) {
    if (uri.toString() == base.toString()) return true;
    final path = uri.path.toLowerCase();
    if (path.isEmpty || path == '/') return true;
    for (final marker in [
      '/login', '/register', '/about', '/help', '/search', '/tag/', '/user/',
      '/category', '/contact', '/privacy', '/terms', 'javascript:',
    ]) {
      if (path.contains(marker)) return true;
    }
    for (final ext in ['.css', '.js', '.png', '.jpg', '.jpeg', '.gif', '.svg', '.ico', '.zip']) {
      if (path.endsWith(ext)) return true;
    }
    return false;
  }

  bool _looksLikeDetail(Uri uri) {
    final path = uri.path.toLowerCase();
    const hints = ['/video/', '/play/', '/watch/', '/detail', '/episode', '/v/'];
    if (hints.any(path.contains)) return true;
    return path.endsWith('.html') || path.endsWith('.shtml');
  }

  /// 央视的视频内容页（分集/专辑），形如
  /// `https://tv.cctv.com/2025/03/29/VIDAJL5xnv4tNKNR8wgIIcjW250329.shtml`。
  bool _isCctvVideoPage(Uri uri) {
    final host = uri.host.toLowerCase();
    final isCctv = host == 'cctv.com' ||
        host.endsWith('.cctv.com') ||
        host == 'cntv.cn' ||
        host.endsWith('.cntv.cn');
    if (!isCctv) return false;
    return RegExp(r'/VID[A-Za-z0-9]+\.s?html$').hasMatch(uri.path);
  }

  List<ProbedEpisode> _episodeLinks(Document document, Uri base) {
    final episodes = <ProbedEpisode>[];
    final seen = <String>{};
    final pattern = RegExp(r'第\s*(\d+)\s*[集话期回]');
    for (final anchor in document.querySelectorAll('a[href]')) {
      final href = anchor.attributes['href']?.trim() ?? '';
      if (href.isEmpty) continue;
      final resolved = _resolveUrl(href, base);
      if (resolved == null) continue;
      final uri = Uri.tryParse(resolved);
      if (uri == null || !sameSite(uri, base)) continue;
      final text = _cleanTitle(anchor.text);
      final match = pattern.firstMatch(text);
      if (match == null && text.length > 20) continue;
      if (!seen.add(_normalizeKey(uri))) continue;
      final image = anchor.querySelector('img');
      episodes.add(
        ProbedEpisode(
          title: text.isEmpty ? _mediaTitle(uri) : text,
          pageUrl: resolved,
          coverUrl: image == null
              ? null
              : _normalizeImage(
                  image.attributes['data-original'] ??
                      image.attributes['data-src'] ??
                      image.attributes['src'] ??
                      '',
                  base,
                ),
        ),
      );
    }
    if (episodes.length < 2) return const [];
    int? number(String title) {
      final match = pattern.firstMatch(title);
      return match == null ? null : int.tryParse(match.group(1)!);
    }

    if (episodes.every((episode) => number(episode.title) != null)) {
      episodes.sort(
        (a, b) => (number(a.title) ?? 0).compareTo(number(b.title) ?? 0),
      );
    }
    return episodes;
  }

  String? _directMediaInText(String text, Uri base) {
    final normalized = text.replaceAll(r'\/', '/').replaceAll(r'\u002F', '/');
    final matches = _mediaPattern
        .allMatches(normalized)
        .map((match) => match.group(0)!)
        .toList();
    if (matches.isEmpty) return null;
    // 优先 master playlist / 完整 mp4，避免取到广告或预览片段。
    for (final match in matches) {
      final resolved = _resolveUrl(match, base);
      if (resolved != null && isDirectMediaUrl(resolved)) return resolved;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // 工具
  // ---------------------------------------------------------------------------

  List<SourceItem> _dedupe(List<SourceItem> items) {
    final seen = <String>{};
    final result = <SourceItem>[];
    for (final item in items) {
      if (item.pageUrl.isEmpty) continue;
      final key = _normalizeKey(Uri.tryParse(item.pageUrl) ?? Uri());
      if (!seen.add(key)) continue;
      result.add(item);
      if (result.length >= SourceStore.maxItemsPerSource) break;
    }
    return result;
  }

  String _normalizeKey(Uri uri) {
    final copy = uri.replace(fragment: '');
    return copy.toString();
  }

  String? _resolveUrl(String raw, Uri base) {
    var value = raw.trim();
    if (value.isEmpty) return null;
    value = value.replaceAll(r'\/', '/').replaceAll(r'\u002F', '/');
    if (value.startsWith('//')) value = '${base.scheme}:$value';
    final uri = Uri.tryParse(value);
    if (uri == null) return null;
    final resolved = uri.hasScheme ? uri : base.resolveUri(uri);
    if (resolved.scheme != 'http' && resolved.scheme != 'https') return null;
    if (resolved.host.isEmpty) return null;
    return resolved.removeFragment().toString();
  }

  String _normalizeImage(String raw, Uri base) {
    final resolved = _resolveUrl(raw, base);
    return resolved ?? '';
  }

  String? _metaContent(Document document, String property) {
    final element = document.querySelector('meta[property="$property"]') ??
        document.querySelector('meta[name="$property"]');
    final value = element?.attributes['content']?.trim() ?? '';
    return value.isEmpty ? null : value;
  }

  String _cleanTitle(String value) {
    var text = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    text = text.replaceAll(RegExp(r'^[《「『\[]+|[》」』\]]+$'), '').trim();
    return text;
  }

  String _mediaTitle(Uri uri) {
    final segments = uri.pathSegments;
    if (segments.isEmpty) return '在线视频';
    var name = segments.last;
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
    try {
      name = Uri.decodeComponent(name);
    } catch (_) {}
    return name.trim().isEmpty ? '在线视频' : name.trim();
  }
}

/// 为没有 GUID 的媒体地址生成稳定的播放标识。
String stableMediaGuid(String url) {
  var hash1 = 0x811c9dc5;
  var hash2 = 0x01000193;
  for (final code in url.codeUnits) {
    hash1 ^= code;
    hash1 = (hash1 * 0x01000193) & 0xFFFFFFFF;
    hash2 = (hash2 + code) & 0xFFFFFFFF;
    hash2 = (hash2 * 0x85ebca6b) & 0xFFFFFFFF;
  }
  final first = hash1.toRadixString(16).padLeft(8, '0');
  final second = hash2.toRadixString(16).padLeft(8, '0');
  return '$first$second$first$second';
}
