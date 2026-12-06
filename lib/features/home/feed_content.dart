import 'dart:async';
import 'dart:math' as math;

import 'package:cctv_animation/data/favorites.dart';
import 'package:cctv_animation/data/media_service.dart';
import 'package:cctv_animation/features/collection/collection_models.dart';
import 'package:cctv_animation/features/collection/collection_player.dart';
import 'package:cctv_animation/models/catalog.dart';
import 'package:cctv_animation/player/fullscreen_player.dart';
import 'package:cctv_animation/player/video_placeholder.dart';
import 'package:cctv_animation/player/video_player_view.dart';
import 'package:cctv_animation/util/app_form.dart';
import 'package:cctv_animation/util/format.dart';
import 'package:cctv_animation/util/tv_remote.dart';
import 'package:flutter/material.dart';

/// 一个页签的竖向节目列表。每个页签各有一份，互不影响播放状态。
class FeedContent extends StatefulWidget {
  const FeedContent({
    super.key,
    required this.entries,
    required this.media,
    required this.favorites,
    required this.active,
    this.loading = false,
    this.error,
    this.onRetry,
    required this.cacheKey,
  });

  final List<CctvCatalogEntry> entries;
  final MediaService media;
  final FavoritesStore favorites;
  final bool active;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;
  final String cacheKey;

  @override
  State<FeedContent> createState() => FeedContentState();
}

class FeedContentState extends State<FeedContent> {
  final _controller = PageController();
  final _media = <String, EntryMedia>{};
  final _errors = <String, String>{};
  final _resolving = <String>{};
  String? _lastPageUrl;
  int _index = 0;
  bool _overlayOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureActive());
  }

  @override
  void didUpdateWidget(covariant FeedContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.entries, widget.entries)) {
      _errors.clear();
      _resolving.clear();
      var target = 0;
      final remembered = _lastPageUrl;
      if (remembered != null) {
        final matched = widget.entries.indexWhere(
          (entry) => entry.pageUrl == remembered,
        );
        if (matched >= 0) target = matched;
      }
      _index = widget.entries.isEmpty
          ? 0
          : target.clamp(0, widget.entries.length - 1);
      _overlayOpen = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_controller.hasClients && widget.entries.isNotEmpty) {
          _controller.jumpTo(
            _index * _controller.position.viewportDimension,
          );
        }
        _ensureActive();
      });
    } else if (widget.active && !oldWidget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureActive());
    }
  }

  Future<void> _ensureActive() async {
    if (!mounted || !widget.active || widget.entries.isEmpty) return;
    final safeIndex = math.max(0, math.min(_index, widget.entries.length - 1));
    // 当前条目先发请求，再并行解析相邻条目：滑到下一条时直接有画面，
    // 多预取一条给快速连续下滑留余量。
    final active = _loadEntry(safeIndex);
    unawaited(_loadEntry(safeIndex + 1));
    unawaited(_loadEntry(safeIndex + 2));
    unawaited(_loadEntry(safeIndex - 1));
    await active;
  }

  Future<void> _loadEntry(int index) async {
    if (!mounted || index < 0 || index >= widget.entries.length) return;
    final entry = widget.entries[index];
    if (_media.containsKey(entry.pageUrl) ||
        _errors.containsKey(entry.pageUrl) ||
        _resolving.contains(entry.pageUrl)) {
      return;
    }
    setState(() => _resolving.add(entry.pageUrl));
    try {
      final media = await resolveEntryMedia(widget.media, entry);
      if (!mounted) return;
      setState(() {
        _resolving.remove(entry.pageUrl);
        if (media == null) {
          _errors[entry.pageUrl] = '这个页面没有找到可播放的视频，可能已下线。';
        } else {
          _media[entry.pageUrl] = media;
        }
      });
    } on CctvException catch (error) {
      if (!mounted) return;
      setState(() {
        _resolving.remove(entry.pageUrl);
        _errors[entry.pageUrl] = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _resolving.remove(entry.pageUrl);
        _errors[entry.pageUrl] = '暂时无法播放，请检查网络后重试。';
      });
    }
  }

  void _retry(CctvCatalogEntry entry) {
    setState(() => _errors.remove(entry.pageUrl));
    _ensureActive();
  }

  /// 全屏退出后回到全屏里最后看到的那一条。
  void _jumpToIndex(int index) {
    if (!_controller.hasClients ||
        index < 0 ||
        index >= widget.entries.length) {
      return;
    }
    _controller.jumpToPage(index);
  }

  FullscreenPlaylist _buildFullscreenPlaylist() {
    final entries = widget.entries;
    String? statusOf(EntryMedia? media) {
      final collection = media?.collection;
      if (collection == null || collection.episodes.isEmpty) return null;
      final index =
          media!.episodeIndex.clamp(0, collection.episodes.length - 1);
      return '第 ${index + 1} / ${collection.episodes.length} 集';
    }

    return FullscreenPlaylist(
      entries: [
        for (final entry in entries)
          FullscreenEntry(
            title: _media[entry.pageUrl]?.video.title ?? entry.title,
            seriesTitle: _media[entry.pageUrl]?.collection?.title ??
                _media[entry.pageUrl]?.video.seriesTitle,
            episodeStatus: statusOf(_media[entry.pageUrl]),
            coverUrl: entry.coverUrl,
            video: _media[entry.pageUrl]?.video,
          ),
      ],
      initialIndex: _index,
      resolve: (index) async {
        final media = await resolveEntryMedia(widget.media, entries[index]);
        return media?.video;
      },
      onExit: _jumpToIndex,
    );
  }

  /// 打开合集播放页；默认进入列表里正在播的这一集，
  /// 一集播完自动连播时传入下一集的 [episodeIndex]。
  Future<void> _openCollection(EntryMedia media, {int? episodeIndex}) async {
    final collection = media.collection;
    if (collection == null || collection.episodes.isEmpty) return;
    final index = (episodeIndex ?? media.episodeIndex).clamp(
      0,
      collection.episodes.length - 1,
    );
    setState(() => _overlayOpen = true);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeContext) => CollectionPlayer(
          media: widget.media,
          favorites: widget.favorites,
          collection: collection,
          initialIndex: index,
          initialVideo: index == media.episodeIndex ? media.video : null,
        ),
      ),
    );
    if (mounted) setState(() => _overlayOpen = false);
  }

  /// 信息流里一集播完：跳到合集播放页，从下一集接着播。
  void _playNextEpisode(EntryMedia media) {
    final collection = media.collection;
    if (collection == null) return;
    final next = media.episodeIndex + 1;
    if (next >= collection.episodes.length) return;
    _openCollection(media, episodeIndex: next);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.entries.isEmpty) {
      return FeedStatus(
        loading: widget.loading,
        error: widget.error,
        onRetry: widget.onRetry,
      );
    }
    final feed = PageView.builder(
      controller: _controller,
      scrollDirection: Axis.vertical,
      physics: const PageScrollPhysics(),
      // 前后各保留一页：下滑回看已看过的视频时播放器还在，直接续播不转圈。
      allowImplicitScrolling: true,
      itemCount: widget.entries.length,
      onPageChanged: (index) {
        setState(() => _index = index);
        _lastPageUrl = widget.entries[index].pageUrl;
        _ensureActive();
      },
      itemBuilder: (context, index) {
        final entry = widget.entries[index];
        final media = _media[entry.pageUrl];
        final nextEntry = index + 1 < widget.entries.length
            ? widget.entries[index + 1]
            : null;
        final collection = media?.collection;
        final hasNextEpisode = media != null &&
            collection != null &&
            media.episodeIndex + 1 < collection.episodes.length;
        return FeedPageView(
          entry: entry,
          media: media,
          favorites: widget.favorites,
          active: index == _index && !_overlayOpen && widget.active,
          loading: _resolving.contains(entry.pageUrl),
          error: media == null ? _errors[entry.pageUrl] : null,
          nextVideoUrl: nextEntry == null
              ? null
              : _media[nextEntry.pageUrl]?.video.hlsUrl,
          onRetry: () => _retry(entry),
          onOpenCollection:
              media?.collection == null ? null : () => _openCollection(media!),
          onPlaybackCompleted:
              hasNextEpisode ? () => _playNextEpisode(media) : null,
          // 非剧集的单条视频播完循环播放。
          loop: media != null && collection == null,
          fullscreenPlaylist: _buildFullscreenPlaylist,
        );
      },
    );
    final tv = AppForm.of(context).isTv;
    return TvPageKeys(
      enabled: tv,
      autofocus: widget.active,
      controller: _controller,
      index: _index,
      itemCount: widget.entries.length,
      onMenu: TvUi.onMenu,
      child: feed,
    );
  }
}

class FeedStatus extends StatelessWidget {
  const FeedStatus({
    super.key,
    required this.loading,
    this.error,
    this.onRetry,
  });

  final bool loading;
  final String? error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    if (loading && error == null) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off, size: 46, color: Colors.white70),
              const SizedBox(height: 14),
              Text(error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('重新加载'),
              ),
            ],
          ),
        ),
      );
    }
    return const Center(child: Text('没有找到匹配的节目，请换个关键词。'));
  }
}

class FeedPageView extends StatelessWidget {
  const FeedPageView({
    super.key,
    required this.entry,
    required this.media,
    required this.favorites,
    required this.active,
    required this.loading,
    required this.error,
    required this.onRetry,
    required this.onOpenCollection,
    this.onPlaybackCompleted,
    this.loop = false,
    this.fullscreenPlaylist,
    this.nextVideoUrl,
  });

  final CctvCatalogEntry entry;
  final EntryMedia? media;
  final FavoritesStore favorites;
  final bool active;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback? onOpenCollection;

  /// 当前条目属于合集且还有下一集时，播完自动进合集页续播。
  final VoidCallback? onPlaybackCompleted;

  /// 单条视频（无剧集）播完循环播放。
  final bool loop;
  final FullscreenPlaylist Function()? fullscreenPlaylist;

  /// 下一条已解析视频的地址，用于尾部预缓冲。
  final String? nextVideoUrl;

  FavoriteItem _favoriteItem(EntryMedia current) {
    final collection = current.collection;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (collection == null) {
      return FavoriteItem(
        pageUrl: current.video.pageUrl,
        title: current.video.title,
        coverUrl: entry.coverUrl,
        savedAt: now,
      );
    }
    final index = current.episodeIndex.clamp(0, collection.episodes.length - 1);
    return FavoriteItem(
      pageUrl: collection.pageUrl,
      title: collection.title,
      coverUrl: collection.coverUrl ?? entry.coverUrl,
      isCollection: true,
      episodeIndex: index,
      episodePageUrl: collection.episodes[index].pageUrl,
      episodeTitle: episodeLabel(collection.episodes[index], index),
      savedAt: now,
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = media;
    if (current == null) {
      return VideoPlaceholder(
        title: entry.title,
        seriesTitle: '',
        coverUrl: entry.coverUrl,
        loading: loading,
        error: error,
        onRetry: onRetry,
      );
    }
    final collection = current.collection;
    return VideoPlayerView(
      key: ValueKey(current.video.guid),
      video: current.video,
      active: active,
      title: current.video.title,
      seriesTitle: collection?.title ?? current.video.seriesTitle,
      description: entry.description,
      episodeStatus: collection == null
          ? null
          : '第 ${current.episodeIndex + 1} / ${collection.episodes.length} 集',
      collection: collection,
      onOpenCollection: onOpenCollection,
      favorites: favorites,
      buildFavorite: () => _favoriteItem(current),
      onPlaybackCompleted: onPlaybackCompleted,
      loop: loop,
      fullscreenPlaylist: fullscreenPlaylist,
      nextVideoUrl: nextVideoUrl,
      // 信息流是快速浏览场景：开播几秒就预热下一条，随时滑动都能命中。
      preloadEarly: true,
    );
  }
}
