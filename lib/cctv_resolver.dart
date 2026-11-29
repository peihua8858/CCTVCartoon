import 'dart:convert';

import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

class CctvException implements Exception {
  const CctvException(this.message);

  final String message;

  @override
  String toString() => message;
}

class CctvEpisode {
  const CctvEpisode({
    required this.title,
    required this.pageUrl,
    this.coverUrl,
  });

  final String title;
  final String pageUrl;
  final String? coverUrl;
}

class CctvCatalogEntry {
  const CctvCatalogEntry({
    required this.title,
    required this.pageUrl,
    required this.coverUrl,
    this.description,
  });

  final String title;
  final String pageUrl;
  final String? coverUrl;
  final String? description;
}

class CctvVideo {
  const CctvVideo({
    required this.guid,
    required this.title,
    required this.seriesTitle,
    required this.pageUrl,
    required this.hlsUrl,
    this.coverUrl,
    this.duration,
  });

  final String guid;
  final String title;
  final String seriesTitle;
  final String pageUrl;
  final String hlsUrl;
  final String? coverUrl;
  final Duration? duration;
}

class CctvPage {
  const CctvPage({
    required this.pageUrl,
    required this.title,
    this.coverUrl,
    this.video,
    this.episodes = const [],
  });

  final String pageUrl;
  final String title;
  final String? coverUrl;
  final CctvVideo? video;
  final List<CctvEpisode> episodes;
}

class CctvResolver {
  CctvResolver({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static final _guidPattern = RegExp(
    r'''\bguid\s*=\s*["']([0-9a-fA-F]{32})["']''',
  );
  static final _arrayPattern = RegExp(r'''\bjsonData[12]?\s*=\s*(\[)''');
  static final _metadataUri = Uri.https(
    'api.cntv.cn',
    '/video/videoInfoByGuid',
  );
  static final _playbackUri = Uri.https(
    'vdn.apps.cntv.cn',
    '/api/getHttpVideoInfo.do',
  );

  Future<CctvPage> resolvePage(String input) async {
    final hlsUrl = parseDirectHlsUrl(input)?.toString();
    if (hlsUrl != null) {
      return CctvPage(
        pageUrl: hlsUrl,
        title: '自定义 HLS 视频',
        video: CctvVideo(
          guid: 'direct:$hlsUrl',
          title: '自定义 HLS 视频',
          seriesTitle: '直接播放',
          pageUrl: hlsUrl,
          hlsUrl: hlsUrl,
        ),
      );
    }

    final pageUri = validatePageUrl(input);
    final page = await _fetchPage(pageUri);
    final document = html_parser.parse(page);
    final guid = _guidPattern.firstMatch(page)?.group(1)?.toLowerCase();
    final episodes = _extractEpisodes(page, pageUri);
    final pageTitle =
        _metaContent(document, 'og:title') ??
        document.querySelector('title')?.text.trim() ??
        '央视动画';
    final cover = _metaContent(document, 'og:image');

    if (guid == null) {
      if (episodes.isEmpty) {
        throw const CctvException('这个页面没有找到可播放的视频。请粘贴具体分集页或专辑页链接。');
      }
      return CctvPage(
        pageUrl: pageUri.toString(),
        title: _cleanTitle(pageTitle),
        coverUrl: _normalizeImage(cover ?? '', pageUri),
        episodes: episodes,
      );
    }

    final video = await _resolveVideo(
      guid: guid,
      pageUri: pageUri,
      fallbackTitle: _cleanTitle(pageTitle),
      fallbackCover: _normalizeImage(cover ?? '', pageUri),
    );
    return CctvPage(
      pageUrl: pageUri.toString(),
      title: video.seriesTitle,
      coverUrl: video.coverUrl,
      video: video,
      episodes: episodes,
    );
  }

  Future<List<CctvCatalogEntry>> fetchCatalog() async {
    final homepageUri = Uri.https('donghua.cctv.com', '/');
    final source = await _fetchPage(homepageUri);
    final document = html_parser.parse(source);
    final entries = <String, CctvCatalogEntry>{};
    for (final item in document.querySelectorAll('.image_list_box li')) {
      final titleElement = item.querySelector('.text h3 a');
      final linkElement = item.querySelector('.image a');
      final title = _cleanTitle(titleElement?.text ?? '');
      final rawUrl = linkElement?.attributes['href'] ?? '';
      if (title.isEmpty || rawUrl.isEmpty) {
        continue;
      }
      final Uri pageUri;
      try {
        pageUri = validatePageUrl(homepageUri.resolve(rawUrl).toString());
      } on CctvException {
        continue;
      }
      final path = pageUri.path.toLowerCase();
      if (!(path.endsWith('.shtml') ||
          path.contains('/video/') ||
          path.startsWith('/special/'))) {
        continue;
      }
      final image = item.querySelector('.image img');
      final rawCover =
          image?.attributes['lazy'] ??
          image?.attributes['name'] ??
          image?.attributes['src'] ??
          '';
      final normalized = pageUri.toString();
      entries.putIfAbsent(
        normalized,
        () => CctvCatalogEntry(
          title: title,
          pageUrl: normalized,
          coverUrl: _normalizeImage(rawCover, pageUri),
          description: _cleanTitle(item.querySelector('.text p')?.text ?? ''),
        ),
      );
    }
    return entries.values.toList();
  }

  static Uri? parseDirectHlsUrl(String input) {
    var value = input.trim();
    if (value.isEmpty) return null;
    if (!value.contains('://')) {
      value = 'https://$value';
    }
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.path.toLowerCase().endsWith('.m3u8')) {
      return null;
    }
    if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      throw const CctvException('仅支持有效的 HTTPS HLS 播放地址（.m3u8）。');
    }
    return uri.removeFragment();
  }

  static Uri validatePageUrl(String input) {
    var value = input.trim();
    if (value.isEmpty) {
      throw const CctvException('请先粘贴央视网视频页面链接。');
    }
    if (!value.contains('://')) {
      value = 'https://$value';
    }
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      throw const CctvException('链接格式不正确，请粘贴完整的央视网页面链接。');
    }
    final host = uri.host.toLowerCase();
    final official =
        host == 'cctv.com' ||
        host.endsWith('.cctv.com') ||
        host == 'cntv.cn' ||
        host.endsWith('.cntv.cn');
    if (uri.scheme != 'https' && uri.scheme != 'http') {
      throw const CctvException('仅支持央视网的 HTTP 或 HTTPS 页面链接。');
    }
    if (!official || uri.userInfo.isNotEmpty) {
      throw const CctvException('为保护隐私，仅支持 cctv.com 和 cntv.cn 官方页面。');
    }
    return uri.replace(scheme: 'https').removeFragment();
  }

  Future<CctvVideo> _resolveVideo({
    required String guid,
    required Uri pageUri,
    required String fallbackTitle,
    required String? fallbackCover,
  }) async {
    final metadata = await _getJson(
      _metadataUri.replace(
        queryParameters: {'guid': guid, 'serviceId': 'tvcctv'},
      ),
    );
    if (metadata['vid'] == null || metadata['title'] == null) {
      throw const CctvException('央视视频信息接口返回异常，可能已更改页面结构。');
    }

    final playback = await _getJson(
      _playbackUri.replace(queryParameters: {'pid': guid}),
    );
    final invalid = '${playback['is_invalid_copyright'] ?? ''}';
    final play = '${playback['play'] ?? ''}';
    final hls = playback['hls_url'];
    if (invalid == '1' || play != '1' || playback['ack'] != 'yes') {
      throw CctvException(
        invalid == '1' ? '该视频当前受版权限制，无法在应用内播放。' : '该视频暂不可播放，可能已下线或链接已失效。',
      );
    }
    final hlsUri = hls is String ? Uri.tryParse(hls) : null;
    if (hlsUri == null || hlsUri.scheme != 'https' || hlsUri.host.isEmpty) {
      throw const CctvException('央视未返回有效的 HTTPS 播放地址。');
    }

    final title = '${metadata['title']}'.trim();
    final series = '${metadata['vset_title'] ?? ''}'.trim();
    final cover = '${metadata['img'] ?? ''}'.trim();
    return CctvVideo(
      guid: guid,
      title: title.isEmpty ? fallbackTitle : title,
      seriesTitle: series.isEmpty ? fallbackTitle : series,
      pageUrl: pageUri.toString(),
      hlsUrl: hlsUri.toString(),
      coverUrl: cover.isEmpty ? fallbackCover : _normalizeImage(cover, pageUri),
      duration: _parseDuration('${metadata['len'] ?? ''}'),
    );
  }

  Future<String> _fetchPage(Uri uri) async {
    final response = await _client
        .get(uri, headers: const {'Accept': 'text/html'})
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw CctvException('页面读取失败（HTTP ${response.statusCode}）。');
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final response = await _client
        .get(uri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw CctvException('央视接口请求失败（HTTP ${response.statusCode}）。');
    }
    try {
      final value = jsonDecode(utf8.decode(response.bodyBytes));
      if (value is Map<String, dynamic>) {
        return value;
      }
    } on FormatException {
      // Fall through to the same actionable API-change error.
    }
    throw const CctvException('央视接口返回格式异常，可能已更改服务。');
  }

  List<CctvEpisode> _extractEpisodes(String source, Uri pageUri) {
    final episodes = <String, CctvEpisode>{};
    for (final match in _arrayPattern.allMatches(source)) {
      final arraySource = _balancedArray(
        source,
        match.start + match.group(0)!.length - 1,
      );
      if (arraySource == null) {
        continue;
      }
      dynamic decoded;
      try {
        decoded = jsonDecode(arraySource);
      } on FormatException {
        try {
          decoded = jsonDecode(_javaScriptToJson(arraySource));
        } on FormatException {
          continue;
        }
      }
      if (decoded is! List) {
        continue;
      }
      for (final item in decoded) {
        if (item is! Map) {
          continue;
        }
        final rawUrl = item['url'];
        final title = item['title'];
        if (rawUrl is! String || title is! String) {
          continue;
        }
        Uri episodeUri;
        try {
          final rawEpisodeUrl = rawUrl.startsWith('//')
              ? 'https:$rawUrl'
              : rawUrl;
          episodeUri = validatePageUrl(
            pageUri.resolve(rawEpisodeUrl).toString(),
          );
        } on CctvException {
          continue;
        }
        episodeUri = pageUri.resolveUri(episodeUri);
        final normalized = episodeUri.toString();
        episodes[normalized] = CctvEpisode(
          title: _cleanTitle(title),
          pageUrl: normalized,
          coverUrl: _normalizeImage('${item['img'] ?? ''}', episodeUri),
        );
      }
    }
    return episodes.values.toList();
  }

  static String _javaScriptToJson(String source) {
    final output = StringBuffer();
    String? quote;
    var escaped = false;
    for (var i = 0; i < source.length; i++) {
      final char = source[i];
      if (quote != null) {
        if (escaped) {
          if (char == "'") {
            output.write("'");
          } else if (quote == "'" && char == '"') {
            output.write(r'\"');
          } else {
            output.write('\\$char');
          }
          escaped = false;
        } else if (char == r'\') {
          escaped = true;
        } else if (char == quote) {
          output.write('"');
          quote = null;
        } else if (quote == "'" && char == '"') {
          output.write(r'\"');
        } else {
          output.write(char);
        }
        continue;
      }
      if (char == '"' || char == "'") {
        quote = char;
        output.write('"');
      } else if (char == '/' && i + 1 < source.length && source[i + 1] == '/') {
        i += 2;
        while (i < source.length && source[i] != '\n') {
          i++;
        }
        output.write('\n');
      } else if (char == '/' && i + 1 < source.length && source[i + 1] == '*') {
        i += 2;
        while (i + 1 < source.length &&
            !(source[i] == '*' && source[i + 1] == '/')) {
          i++;
        }
        i++;
        output.write(' ');
      } else if (char == ',') {
        var next = i + 1;
        while (next < source.length) {
          while (next < source.length &&
              _arrayWhitespace.contains(source[next])) {
            next++;
          }
          if (next + 1 < source.length &&
              source[next] == '/' &&
              source[next + 1] == '/') {
            next += 2;
            while (next < source.length && source[next] != '\n') {
              next++;
            }
            continue;
          }
          if (next + 1 < source.length &&
              source[next] == '/' &&
              source[next + 1] == '*') {
            next += 2;
            while (next + 1 < source.length &&
                !(source[next] == '*' && source[next + 1] == '/')) {
              next++;
            }
            next += 2;
            continue;
          }
          break;
        }
        if (next < source.length &&
            source[next] != ']' &&
            source[next] != '}') {
          output.write(char);
        }
      } else {
        output.write(char);
      }
    }
    return output.toString();
  }

  static const _arrayWhitespace = ' \t\r\n';

  static String? _balancedArray(String source, int openIndex) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = openIndex; i < source.length; i++) {
      final char = source[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (char == r'\') {
          escaped = true;
        } else if (char == '"' || char == "'") {
          inString = false;
        }
        continue;
      }
      if (char == '"' || char == "'") {
        inString = true;
      } else if (char == '[') {
        depth++;
      } else if (char == ']' && --depth == 0) {
        return source.substring(openIndex, i + 1);
      }
    }
    return null;
  }

  static String? _metaContent(dynamic document, String property) {
    final element =
        document.querySelector('meta[property="$property"]') ??
        document.querySelector('meta[name="$property"]');
    return element?.attributes['content']?.trim();
  }

  static String? _normalizeImage(String value, Uri pageUri) {
    if (value.isEmpty) {
      return null;
    }
    final normalized = value.startsWith('//') ? 'https:$value' : value;
    final uri = Uri.tryParse(pageUri.resolve(normalized).toString());
    return uri?.scheme == 'https' ? uri.toString() : null;
  }

  static String _cleanTitle(String title) {
    return title
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .split('_央视网')
        .first
        .trim();
  }

  static Duration? _parseDuration(String value) {
    final parts = value.split(':').map(int.tryParse).toList();
    if (parts.isEmpty || parts.any((part) => part == null)) {
      return null;
    }
    if (parts.length == 3) {
      return Duration(hours: parts[0]!, minutes: parts[1]!, seconds: parts[2]!);
    }
    if (parts.length == 2) {
      return Duration(minutes: parts[0]!, seconds: parts[1]!);
    }
    return Duration(seconds: parts.single!);
  }

  void dispose() => _client.close();
}
