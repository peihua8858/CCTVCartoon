import 'package:cctv_animation/app_theme.dart';
import 'package:cctv_animation/data/favorites.dart';
import 'package:cctv_animation/data/media_service.dart';
import 'package:cctv_animation/features/collection/collection_models.dart';
import 'package:cctv_animation/features/collection/collection_player.dart';
import 'package:cctv_animation/models/catalog.dart';
import 'package:flutter/material.dart';

/// 收藏夹：点开收藏的视频或合集直接播放，合集从上次看到的剧集继续。
class FavoritesView extends StatefulWidget {
  const FavoritesView({
    super.key,
    required this.media,
    required this.favorites,
  });

  final MediaService media;
  final FavoritesStore favorites;

  @override
  State<FavoritesView> createState() => FavoritesViewState();
}

class FavoritesViewState extends State<FavoritesView> {
  final _opening = <String>{};

  Future<void> _open(FavoriteItem item) async {
    if (_opening.contains(item.pageUrl)) return;
    setState(() => _opening.add(item.pageUrl));
    try {
      final page = await widget.media.resolvePage(item.pageUrl);
      if (!mounted) return;
      var video = page.video;
      var episodes = page.episodes;
      if (video == null && episodes.isNotEmpty) {
        final fallback = await widget.media.resolvePage(
          episodes.first.pageUrl,
        );
        video = fallback.video;
        if (fallback.episodes.length > 1) episodes = fallback.episodes;
      }
      if (!mounted) return;
      final selectedVideo = video;
      if (selectedVideo == null) {
        throw const CctvException('这个收藏暂时无法播放，可能已下线。');
      }
      if (item.isCollection && episodes.length > 1) {
        final collection = Collection(
          title: item.title,
          pageUrl: item.pageUrl,
          coverUrl: item.coverUrl ?? page.coverUrl,
          episodes: episodes,
        );
        final initialIndex = _initialIndex(item, collection, selectedVideo);
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (routeContext) => CollectionPlayer(
              media: widget.media,
              favorites: widget.favorites,
              collection: collection,
              initialIndex: initialIndex,
              initialVideo: initialIndex ==
                      collection.episodes.indexWhere(
                        (episode) => episode.pageUrl == selectedVideo.pageUrl,
                      )
                  ? selectedVideo
                  : null,
            ),
          ),
        );
      } else {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (routeContext) => SingleVideoPage(
              favorites: widget.favorites,
              video: selectedVideo,
              title: item.title.isNotEmpty ? item.title : selectedVideo.title,
              seriesTitle: page.title,
              coverUrl: item.coverUrl ?? page.coverUrl,
            ),
          ),
        );
      }
    } on CctvException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('暂时无法打开，请检查网络后重试。')));
    } finally {
      if (mounted) setState(() => _opening.remove(item.pageUrl));
    }
  }

  /// 优先按实时进度恢复，其次按收藏时记录的分集。
  int _initialIndex(
    FavoriteItem item,
    Collection collection,
    CctvVideo video,
  ) {
    final progress = widget.favorites.progressFor(item.pageUrl);
    final targetUrl = progress?.episodePageUrl ?? item.episodePageUrl;
    if (targetUrl != null) {
      final matched = collection.episodes.indexWhere(
        (episode) => episode.pageUrl == targetUrl,
      );
      if (matched >= 0) return matched;
    }
    var index = progress?.index ?? item.episodeIndex;
    if (index < 0 || index >= collection.episodes.length) {
      final matched = collection.episodes.indexWhere(
        (episode) => episode.pageUrl == video.pageUrl,
      );
      index = matched >= 0 ? matched : 0;
    }
    return index;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.favorites,
      builder: (context, _) {
        final items = widget.favorites.items;
        if (items.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.star_border,
                    size: 46,
                    color: Colors.white.withValues(alpha: 0.4),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '还没有收藏。\n播放视频或剧集时点星标即可收藏，下次从这里接着看。',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      height: 1.6,
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          itemCount: items.length,
          separatorBuilder: (context, index) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final item = items[index];
            return FavoriteTile(
              item: item,
              progress: widget.favorites.progressFor(item.pageUrl),
              opening: _opening.contains(item.pageUrl),
              onTap: () => _open(item),
              onRemove: () => widget.favorites.remove(item.pageUrl),
            );
          },
        );
      },
    );
  }
}

class FavoriteTile extends StatelessWidget {
  const FavoriteTile({
    super.key,
    required this.item,
    this.progress,
    required this.opening,
    required this.onTap,
    required this.onRemove,
  });

  final FavoriteItem item;
  final WatchProgress? progress;
  final bool opening;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  String get _subtitle {
    if (!item.isCollection) return '单集视频';
    final index = progress?.index ?? item.episodeIndex;
    final episodeTitle = progress?.episodeTitle ?? item.episodeTitle;
    final label = episodeTitle != null && episodeTitle.isNotEmpty
        ? episodeTitle
        : '第 ${index + 1} 集';
    return '合集 · 上次看到 $label';
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: kPanel,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: opening ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 96,
                  height: 58,
                  child: item.coverUrl != null
                      ? Image.network(
                          item.coverUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stackTrace) =>
                              const ColoredBox(color: Colors.white10),
                        )
                      : ColoredBox(
                          color: Colors.white.withValues(alpha: 0.06),
                          child: Icon(
                            item.isCollection
                                ? Icons.video_collection_outlined
                                : Icons.movie_outlined,
                            color: Colors.white38,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.5),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (opening)
                const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: kAccent,
                  ),
                )
              else
                IconButton(
                  tooltip: '取消收藏',
                  onPressed: onRemove,
                  icon: const Icon(Icons.star, color: kAccent, size: 22),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
