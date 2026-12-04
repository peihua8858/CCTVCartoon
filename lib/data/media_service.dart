import 'package:cctv_animation/data/cctv_resolver.dart';
import 'package:cctv_animation/data/probe.dart';

/// 统一的播放页解析：央视页面仍走 [CctvResolver]，
/// 其他站点走静态探测，直链媒体直接构造播放信息。
class MediaService {
  MediaService({required this.cctv, SourceProber? prober})
      : prober = prober ?? SourceProber();

  final CctvResolver cctv;
  final SourceProber prober;

  void dispose() => prober.dispose();

  bool isCctvHost(Uri uri) {
    final host = uri.host.toLowerCase();
    return host == 'cctv.com' ||
        host.endsWith('.cctv.com') ||
        host == 'cntv.cn' ||
        host.endsWith('.cntv.cn');
  }

  Future<CctvPage> resolvePage(String input) async {
    final value = input.trim();
    if (value.isEmpty) {
      throw const CctvException('链接为空，无法播放。');
    }
    final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
    if (uri == null || uri.host.isEmpty) {
      throw const CctvException('链接格式不正确，无法播放。');
    }
    if (isCctvHost(uri)) {
      return cctv.resolvePage(value);
    }
    if (isDirectMediaUrl(uri.toString())) {
      return mediaPage(
        mediaUrl: uri.toString(),
        title: '自定义 HLS 视频',
        seriesTitle: '直接播放',
        pageUrl: uri.toString(),
      );
    }

    final ProbedPage page;
    try {
      page = await prober.probeDetail(uri.toString());
    } on ProbeException catch (error) {
      throw CctvException(
        error.hint == null ? error.message : '${error.message} ${error.hint}',
      );
    }
    if (!page.isPlayable) {
      throw const CctvException('这个页面没有找到可播放的视频。');
    }

    final episodes = <CctvEpisode>[];
    for (final episode in page.episodes) {
      episodes.add(
        CctvEpisode(
          title: episode.title,
          pageUrl: episode.mediaUrl ?? episode.pageUrl,
          coverUrl: episode.coverUrl,
        ),
      );
    }

    final first = page.episodes.first;
    final firstUrl = first.mediaUrl ?? first.pageUrl;
    if (isDirectMediaUrl(firstUrl)) {
      return CctvPage(
        pageUrl: page.pageUrl,
        title: page.title,
        coverUrl: page.coverUrl ?? first.coverUrl,
        video: _video(
          mediaUrl: firstUrl,
          title: first.title,
          seriesTitle: page.title,
          pageUrl: page.pageUrl,
          coverUrl: page.coverUrl ?? first.coverUrl,
        ),
        episodes: episodes,
      );
    }

    // 分集页还需要再解析一层时，先只返回分集列表。
    return CctvPage(
      pageUrl: page.pageUrl,
      title: page.title,
      coverUrl: page.coverUrl,
      episodes: episodes,
    );
  }

  CctvPage mediaPage({
    required String mediaUrl,
    required String title,
    String? seriesTitle,
    String? coverUrl,
    String? pageUrl,
  }) {
    final video = _video(
      mediaUrl: mediaUrl,
      title: title,
      seriesTitle: seriesTitle ?? title,
      pageUrl: pageUrl ?? mediaUrl,
      coverUrl: coverUrl,
    );
    return CctvPage(
      pageUrl: video.pageUrl,
      title: video.seriesTitle,
      coverUrl: coverUrl,
      video: video,
    );
  }

  CctvVideo _video({
    required String mediaUrl,
    required String title,
    required String seriesTitle,
    required String pageUrl,
    String? coverUrl,
  }) {
    return CctvVideo(
      guid: stableMediaGuid(mediaUrl),
      title: title,
      seriesTitle: seriesTitle,
      pageUrl: pageUrl,
      hlsUrl: mediaUrl,
      coverUrl: coverUrl,
    );
  }
}
