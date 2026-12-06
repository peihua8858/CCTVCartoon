import 'dart:math' as math;

import 'package:cctv_animation/data/favorites.dart';
import 'package:cctv_animation/data/media_service.dart';
import 'package:cctv_animation/features/collection/collection_models.dart';
import 'package:cctv_animation/features/collection/collection_sheet.dart';
import 'package:cctv_animation/models/catalog.dart';
import 'package:cctv_animation/player/fullscreen_player.dart';
import 'package:cctv_animation/player/video_placeholder.dart';
import 'package:cctv_animation/player/video_player_view.dart';
import 'package:cctv_animation/util/app_form.dart';
import 'package:cctv_animation/util/format.dart';
import 'package:cctv_animation/util/tv_remote.dart';
import 'package:flutter/material.dart';

/// 单个视频的播放页（从收藏夹打开，或没有合集可切换时使用）。
class SingleVideoPage extends StatelessWidget {
  const SingleVideoPage({
    super.key,
    required this.favorites,
    required this.video,
    required this.title,
    this.seriesTitle,
    this.coverUrl,
  });

  final FavoritesStore favorites;
  final CctvVideo video;
  final String title;
  final String? seriesTitle;
  final String? coverUrl;

  @override
  Widget build(BuildContext context) {
    final tv = AppForm.of(context).isTv;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // 单条视频没有翻页容器：遥控仍可暂停/继续和快进快退。
          TvPageKeys(
            enabled: tv,
            autofocus: true,
            index: 0,
            itemCount: 1,
            child: VideoPlayerView(
              video: video,
              active: true,
              title: video.title,
              seriesTitle: seriesTitle ?? video.seriesTitle,
              favorites: favorites,
              buildFavorite: () => FavoriteItem(
                pageUrl: video.pageUrl,
                title: video.title,
                coverUrl: coverUrl,
                savedAt: DateTime.now().millisecondsSinceEpoch,
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            // 电视端返回栏悬浮在画面上：遥控有操作时浮现，4 秒后淡出。
            child: TvAutoHide(
              enabled: AppForm.of(context).isTv,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 12, 0),
                  child: Row(
                    children: [
                      IconButton.filledTonal(
                        tooltip: '返回',
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 合集播放页：上下滑动只在这一季剧集之间切换。
class CollectionPlayer extends StatefulWidget {
  const CollectionPlayer({
    super.key,
    required this.media,
    required this.favorites,
    required this.collection,
    required this.initialIndex,
    this.initialVideo,
  });

  final MediaService media;
  final FavoritesStore favorites;
  final Collection collection;
  final int initialIndex;
  final CctvVideo? initialVideo;

  @override
  State<CollectionPlayer> createState() => CollectionPlayerState();
}

class CollectionPlayerState extends State<CollectionPlayer> {
  late final PageController _controller;
  final _resolved = <String, CctvPage>{};
  final _errors = <String, String>{};
  final _resolving = <String>{};
  late int _index;
  bool _sheetOpen = false;

  @override
  void initState() {
    super.initState();
    final episodes = widget.collection.episodes;
    _index = math.max(0, math.min(widget.initialIndex, episodes.length - 1));
    _controller = PageController(initialPage: _index);
    final initialVideo = widget.initialVideo;
    if (initialVideo != null) {
      final episode = episodes[_index];
      _resolved[episode.pageUrl] = CctvPage(
        pageUrl: episode.pageUrl,
        title: widget.collection.title,
        coverUrl: episode.coverUrl,
        video: initialVideo,
        episodes: episodes,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureIndex(_index);
      _ensureIndex(_index + 1);
      _recordProgress();
    });
  }

  /// 记住看到第几集，收藏夹据此续播。
  void _recordProgress() {
    final episodes = widget.collection.episodes;
    if (episodes.isEmpty) return;
    final index = _index.clamp(0, episodes.length - 1);
    widget.favorites.updateProgress(
      collectionPageUrl: widget.collection.pageUrl,
      episodeIndex: index,
      episodePageUrl: episodes[index].pageUrl,
      episodeTitle: episodeLabel(episodes[index], index),
    );
  }

  Future<void> _ensureIndex(int index) async {
    final episodes = widget.collection.episodes;
    if (!mounted || index < 0 || index >= episodes.length) return;
    final url = episodes[index].pageUrl;
    if (_resolved.containsKey(url) ||
        _errors.containsKey(url) ||
        _resolving.contains(url)) {
      return;
    }
    setState(() => _resolving.add(url));
    try {
      final page = await widget.media.resolvePage(url);
      if (!mounted) return;
      setState(() {
        _resolving.remove(url);
        if (page.video == null) {
          _errors[url] = '这一集暂时无法播放。';
        } else {
          _resolved[url] = page;
        }
      });
    } on CctvException catch (error) {
      if (!mounted) return;
      setState(() {
        _resolving.remove(url);
        _errors[url] = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _resolving.remove(url);
        _errors[url] = '暂时无法播放，请检查网络后重试。';
      });
    }
  }

  Future<void> _goToIndex(int index) async {
    final episodes = widget.collection.episodes;
    if (index < 0 || index >= episodes.length || !_controller.hasClients) {
      return;
    }
    await _controller.animateTo(
      index * _controller.position.viewportDimension,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  /// 全屏退出后回到全屏里最后看到的那一集。
  void _jumpToIndex(int index) {
    final episodes = widget.collection.episodes;
    if (index < 0 || index >= episodes.length || !_controller.hasClients) {
      return;
    }
    _controller.jumpToPage(index);
  }

  FullscreenPlaylist _buildFullscreenPlaylist() {
    final episodes = widget.collection.episodes;
    return FullscreenPlaylist(
      entries: [
        for (var i = 0; i < episodes.length; i++)
          FullscreenEntry(
            title: episodeLabel(episodes[i], i),
            seriesTitle: widget.collection.title,
            episodeStatus: '第 ${i + 1} / ${episodes.length} 集',
            coverUrl: episodes[i].coverUrl ?? widget.collection.coverUrl,
            video: _resolved[episodes[i].pageUrl]?.video,
          ),
      ],
      initialIndex: _index,
      resolve: (index) async {
        final page = await widget.media.resolvePage(episodes[index].pageUrl);
        return page.video;
      },
      onExit: _jumpToIndex,
    );
  }

  Future<void> _openCollection(int index) async {
    setState(() => _sheetOpen = true);
    final selection = await showCollectionSheet(
      context: context,
      collection: widget.collection,
      currentIndex: index,
      favorites: widget.favorites,
    );
    if (!mounted) return;
    setState(() => _sheetOpen = false);
    if (selection != null && selection != _index) {
      await _goToIndex(selection);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final episodes = widget.collection.episodes;
    final tv = AppForm.of(context).isTv;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          TvPageKeys(
            enabled: tv,
            autofocus: true,
            controller: _controller,
            index: _index,
            itemCount: episodes.length,
            child: PageView.builder(
              controller: _controller,
              scrollDirection: Axis.vertical,
              physics: const PageScrollPhysics(),
              // 前后各保留一集：回看上一集时播放器还在，直接续播不转圈。
              allowImplicitScrolling: true,
              itemCount: episodes.length,
              onPageChanged: (index) {
                setState(() => _index = index);
                _ensureIndex(index);
                _ensureIndex(index + 1);
                _recordProgress();
              },
              itemBuilder: (context, index) {
                final episode = episodes[index];
                final page = _resolved[episode.pageUrl];
                final video = page?.video;
                if (video == null) {
                  return VideoPlaceholder(
                    title: episodeLabel(episode, index),
                    seriesTitle: widget.collection.title,
                    coverUrl: episode.coverUrl ?? widget.collection.coverUrl,
                    loading: _resolving.contains(episode.pageUrl),
                    error: _errors[episode.pageUrl],
                    onRetry: () {
                      setState(() => _errors.remove(episode.pageUrl));
                      _ensureIndex(index);
                    },
                  );
                }
                return VideoPlayerView(
                  key: ValueKey('collection:${video.guid}'),
                  video: video,
                  active: index == _index && !_sheetOpen,
                  title: video.title,
                  seriesTitle: video.seriesTitle.isNotEmpty
                      ? video.seriesTitle
                      : widget.collection.title,
                  episodeStatus: '第 ${index + 1} / ${episodes.length} 集',
                  collection: widget.collection,
                  onOpenCollection: () => _openCollection(index),
                  favorites: widget.favorites,
                  // 一集播完自动滑到下一集，与全屏连播保持一致。
                  onPlaybackCompleted: index + 1 < episodes.length
                      ? () => _goToIndex(index + 1)
                      : null,
                  fullscreenPlaylist: _buildFullscreenPlaylist,
                  nextVideoUrl: index + 1 < episodes.length
                      ? _resolved[episodes[index + 1].pageUrl]?.video?.hlsUrl
                      : null,
                  buildFavorite: () => FavoriteItem(
                    pageUrl: widget.collection.pageUrl,
                    title: widget.collection.title,
                    coverUrl: widget.collection.coverUrl ?? episode.coverUrl,
                    isCollection: true,
                    episodeIndex: index,
                    episodePageUrl: episode.pageUrl,
                    episodeTitle: episodeLabel(episode, index),
                    savedAt: DateTime.now().millisecondsSinceEpoch,
                  ),
                );
              },
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            // 电视端返回栏悬浮在画面上：遥控有操作时浮现，4 秒后淡出。
            child: TvAutoHide(
              enabled: tv,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 12, 0),
                  child: Row(
                    children: [
                      IconButton.filledTonal(
                        tooltip: '返回',
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.collection.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
