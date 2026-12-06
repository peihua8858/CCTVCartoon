import 'package:cctv_animation/models/catalog.dart';
import 'package:cctv_animation/player/video_placeholder.dart';
import 'package:cctv_animation/player/video_player_view.dart';
import 'package:cctv_animation/util/app_form.dart';
import 'package:cctv_animation/util/tv_remote.dart';
import 'package:flutter/material.dart';

/// 全屏里可上下滑动切换的一列视频（合集剧集或信息流节目）。
class FullscreenPlaylist {
  const FullscreenPlaylist({
    required this.entries,
    required this.initialIndex,
    required this.resolve,
    required this.onExit,
  });

  final List<FullscreenEntry> entries;
  final int initialIndex;

  /// 解析某一项对应的视频；失败时抛异常或返回 null。
  final Future<CctvVideo?> Function(int index) resolve;

  /// 退出全屏时通知外层把列表定位到最后观看的一集。
  final ValueChanged<int> onExit;
}

class FullscreenEntry {
  const FullscreenEntry({
    required this.title,
    this.seriesTitle,
    this.episodeStatus,
    this.coverUrl,
    this.video,
  });

  final String title;
  final String? seriesTitle;
  final String? episodeStatus;
  final String? coverUrl;

  /// 打开全屏时已经解析过的视频；未解析的项由 FullscreenPlaylist.resolve 补齐。
  final CctvVideo? video;
}

/// 全屏横屏播放页：上下滑动切换剧集，播完自动播放下一集。
class FullscreenVideoPage extends StatefulWidget {
  const FullscreenVideoPage({super.key, required this.playlist});

  final FullscreenPlaylist playlist;

  @override
  State<FullscreenVideoPage> createState() => FullscreenVideoPageState();
}

class FullscreenVideoPageState extends State<FullscreenVideoPage> {
  late final PageController _controller;
  final _resolved = <int, CctvVideo>{};
  final _errors = <int, String>{};
  final _resolving = <int>{};
  final _playerKeys = <int, GlobalKey<VideoPlayerViewState>>{};
  late int _index;

  List<FullscreenEntry> get _entries => widget.playlist.entries;

  @override
  void initState() {
    super.initState();
    _index = _entries.isEmpty
        ? 0
        : widget.playlist.initialIndex.clamp(0, _entries.length - 1);
    _controller = PageController(initialPage: _index);
    for (var i = 0; i < _entries.length; i++) {
      final video = _entries[i].video;
      if (video != null) _resolved[i] = video;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensure(_index);
      _ensure(_index + 1);
    });
  }

  Future<void> _ensure(int index) async {
    if (!mounted || index < 0 || index >= _entries.length) return;
    if (_resolved.containsKey(index) ||
        _errors.containsKey(index) ||
        _resolving.contains(index)) {
      return;
    }
    setState(() => _resolving.add(index));
    try {
      final video = await widget.playlist.resolve(index);
      if (!mounted) return;
      setState(() {
        _resolving.remove(index);
        if (video == null) {
          _errors[index] = '这个视频暂时无法播放，可能已下线。';
        } else {
          _resolved[index] = video;
        }
      });
    } on CctvException catch (error) {
      if (!mounted) return;
      setState(() {
        _resolving.remove(index);
        _errors[index] = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _resolving.remove(index);
        _errors[index] = '暂时无法播放，请检查网络后重试。';
      });
    }
  }

  /// 当前这一集播完后自动滑到下一集。
  void _advance() {
    if (!_controller.hasClients || _index >= _entries.length - 1) return;
    _controller.nextPage(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOut,
    );
  }

  void _exit() {
    _playerKeys[_index]?.currentState?.pausePlayback();
    Navigator.of(context).pop(_index);
  }

  GlobalKey<VideoPlayerViewState> _keyFor(int index) => _playerKeys.putIfAbsent(
        index,
        () => GlobalKey<VideoPlayerViewState>(debugLabel: 'fullscreen:$index'),
      );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_entries.isEmpty) {
      return const Scaffold(backgroundColor: Colors.black);
    }
    return PopScope<int>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _exit();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: TvPageKeys(
          enabled: AppForm.of(context).isTv,
          autofocus: true,
          controller: _controller,
          index: _index,
          itemCount: _entries.length,
          child: PageView.builder(
            controller: _controller,
            scrollDirection: Axis.vertical,
            physics: const PageScrollPhysics(),
            // 前后各保留一集：上下滑动/自动连播切换时直接续播不转圈。
            allowImplicitScrolling: true,
            itemCount: _entries.length,
            onPageChanged: (index) {
              setState(() => _index = index);
              _ensure(index);
              _ensure(index + 1);
            },
            itemBuilder: (context, index) {
              final entry = _entries[index];
              final video = _resolved[index];
              if (video == null) {
                return VideoPlaceholder(
                  title: entry.title,
                  seriesTitle: entry.seriesTitle ?? '',
                  coverUrl: entry.coverUrl,
                  loading: _resolving.contains(index),
                  error: _errors[index],
                  onRetry: () {
                    setState(() => _errors.remove(index));
                    _ensure(index);
                  },
                );
              }
              return VideoPlayerView(
                key: _keyFor(index),
                video: video,
                active: index == _index,
                title: video.title,
                seriesTitle: entry.seriesTitle ?? video.seriesTitle,
                episodeStatus: entry.episodeStatus,
                fullscreenMode: true,
                onExitFullscreen: _exit,
                onPlaybackCompleted: _advance,
                nextVideoUrl: index + 1 < _entries.length
                    ? _resolved[index + 1]?.hlsUrl
                    : null,
              );
            },
          ),
        ),
      ),
    );
  }
}
