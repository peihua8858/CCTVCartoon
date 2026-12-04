import 'package:cctv_animation/data/media_service.dart';
import 'package:cctv_animation/data/probe.dart';
import 'package:cctv_animation/models/catalog.dart';

/// 一个合集：标题、分享地址与全部剧集。
class Collection {
  const Collection({
    required this.title,
    required this.pageUrl,
    required this.episodes,
    this.coverUrl,
  });

  final String title;
  final String pageUrl;
  final List<CctvEpisode> episodes;
  final String? coverUrl;
}

/// 目录里一个条目解析出的可播放信息。
class EntryMedia {
  const EntryMedia({
    required this.video,
    this.collection,
    this.episodeIndex = 0,
  });

  final CctvVideo video;
  final Collection? collection;
  final int episodeIndex;
}

/// 目录条目只对应列表里的一个视频：如果条目是专辑页，则播放它的第一集，
/// 合集本身留给底部“合集”入口，不再把整季剧集平铺进主列表。
Future<EntryMedia?> resolveEntryMedia(
  MediaService service,
  CctvCatalogEntry entry,
) async {
  // 直链条目按列表标题展示，避免所有直链都叫“自定义 HLS 视频”。
  if (isDirectMediaUrl(entry.pageUrl)) {
    final page = service.mediaPage(
      mediaUrl: entry.pageUrl,
      title: entry.title.trim().isEmpty ? '在线视频' : entry.title,
      seriesTitle: entry.title,
      coverUrl: entry.coverUrl,
      pageUrl: entry.pageUrl,
    );
    final video = page.video;
    return video == null ? null : EntryMedia(video: video);
  }
  final page = await service.resolvePage(entry.pageUrl);
  if (page.video != null) {
    final collection = page.episodes.length > 1
        ? Collection(
            title: entryCollectionTitle(page.video, page, entry),
            pageUrl: page.pageUrl,
            coverUrl: page.coverUrl ?? entry.coverUrl,
            episodes: page.episodes,
          )
        : null;
    var episodeIndex = 0;
    if (collection != null) {
      var matched = collection.episodes.indexWhere(
        (episode) => episode.pageUrl == page.video!.pageUrl,
      );
      if (matched < 0) {
        matched = collection.episodes.indexWhere(
          (episode) => episode.title.trim() == page.video!.title.trim(),
        );
      }
      if (matched >= 0) episodeIndex = matched;
    }
    return EntryMedia(
      video: page.video!,
      collection: collection,
      episodeIndex: episodeIndex,
    );
  }

  if (page.episodes.isEmpty) return null;
  final firstPage = await service.resolvePage(page.episodes.first.pageUrl);
  final video = firstPage.video;
  if (video == null) return null;
  final episodes =
      firstPage.episodes.length > 1 ? firstPage.episodes : page.episodes;
  final collection = episodes.length > 1
      ? Collection(
          title: entryCollectionTitle(video, page, entry),
          pageUrl: page.pageUrl,
          coverUrl: firstPage.coverUrl ?? page.coverUrl ?? entry.coverUrl,
          episodes: episodes,
        )
      : null;
  return EntryMedia(video: video, collection: collection);
}

String entryCollectionTitle(
  CctvVideo? video,
  CctvPage page,
  CctvCatalogEntry entry,
) {
  // 目录条目标题就是这部动画的名字；央视元数据里的 vset_title
  // 往往是“动画大放映-CCTV14”这类栏目名，不适合作为合集名。
  final entryTitle = entry.title.trim();
  if (entryTitle.isNotEmpty) return entryTitle;
  final title = page.title.trim();
  if (title.isNotEmpty) return title;
  return video?.seriesTitle.trim() ?? '';
}
