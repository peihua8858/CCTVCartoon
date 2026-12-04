/// 央视页面与接口解析中使用的纯数据模型。
/// 与 UI、网络层解耦，供播放器与各功能模块直接引用。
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

/// 片库筛选结果的一页：条目加上接口返回的总数，用于分页加载。
class CctvAlbumPage {
  const CctvAlbumPage({required this.entries, required this.total});

  final List<CctvCatalogEntry> entries;
  final int total;
}

/// 应用内可切换的央视动画来源。
enum CctvCatalogSource {
  /// 央视片库“动画片”频道里的专辑（当前仍在更新的动画合集）。
  library('片库动画'),

  /// 央视栏目「第一动画乐园」每天一期的完整节目。
  firstAnimationPark('第一动画乐园'),

  /// 固定加入的《有趣的成语故事》专辑：在片库列表里排在很后面，
  /// 单独做成来源页签，打开即可看到这部动画的全部分集。
  idiomStories('成语故事');

  const CctvCatalogSource(this.label);

  final String label;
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
