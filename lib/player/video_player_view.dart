import 'dart:async';

import 'package:cctv_animation/app_theme.dart';
import 'package:cctv_animation/data/favorites.dart';
import 'package:cctv_animation/features/collection/collection_models.dart';
import 'package:cctv_animation/models/catalog.dart';
import 'package:cctv_animation/player/fullscreen_player.dart';
import 'package:cctv_animation/player/hls_player.dart';
import 'package:cctv_animation/player/preload_pool.dart';
import 'package:cctv_animation/player/resume_positions.dart';
import 'package:cctv_animation/player/screen_awake.dart';
import 'package:cctv_animation/util/app_form.dart';
import 'package:cctv_animation/util/format.dart';
import 'package:cctv_animation/util/tv_remote.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class VideoPlayerView extends StatefulWidget {
  const VideoPlayerView({
    super.key,
    required this.video,
    required this.active,
    required this.title,
    required this.seriesTitle,
    this.description,
    this.episodeStatus,
    this.collection,
    this.onOpenCollection,
    this.favorites,
    this.buildFavorite,
    this.fullscreenPlaylist,
    this.fullscreenMode = false,
    this.onExitFullscreen,
    this.onPlaybackCompleted,
    this.loop = false,
    this.nextVideoUrl,
    this.preloadEarly = false,
  });

  final CctvVideo video;
  final bool active;
  final String title;
  final String seriesTitle;
  final String? description;
  final String? episodeStatus;
  final Collection? collection;
  final VoidCallback? onOpenCollection;
  final FavoritesStore? favorites;

  /// 当前画面要收藏的对象（单集视频或所在的合集）。
  final FavoriteItem Function()? buildFavorite;

  /// 打开全屏时可上下滑动切换的一列视频；为空则只全屏播放当前视频。
  final FullscreenPlaylist Function()? fullscreenPlaylist;

  /// 作为全屏页里的一页播放：右上角显示退出按钮。
  final bool fullscreenMode;
  final VoidCallback? onExitFullscreen;

  /// 当前视频播放完成时回调（全屏页据此自动播放下一集）。
  final VoidCallback? onPlaybackCompleted;

  /// 播完自动从头循环（信息流里的单条视频），不再触发 [onPlaybackCompleted]。
  final bool loop;

  /// 可能是紧接着要看的视频地址；快播完时提前预热，减少切换等待。
  final String? nextVideoUrl;

  /// 信息流场景为 true：一开播就预热下一条，用户随时滑动都能命中。
  /// 合集/全屏连播保持 false，只在快播完时预热，少占一路解码器。
  final bool preloadEarly;

  @override
  State<VideoPlayerView> createState() => VideoPlayerViewState();
}

class VideoPlayerViewState extends State<VideoPlayerView>
    with WidgetsBindingObserver {
  /// 平板/2in1 横屏舞台的尺寸断点；电视端始终用舞台布局，
  /// 手机竖屏（非全屏）仍然使用叠加式控制条。
  static const double _wideMinWidth = 840;
  static const double _wideMinHeight = 520;

  late HlsVideoController _controller;
  bool _started = false;
  bool _wasPlaying = true;
  bool _fullscreen = false;
  bool _completionNotified = false;
  bool _adoptedWarmPlayer = false;
  DateTime? _lastPreloadAttempt;
  double? _dragValue;
  bool _tv = false;
  bool _controlsVisible = true;
  bool _keepingAwake = false;
  Timer? _hideControlsTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 如果上一条视频快播完时已经预热了这一条，就直接接管，跳过重新 prepare。
    final warm = VideoPreloadPool.instance.take(widget.video.hlsUrl);
    _adoptedWarmPlayer = warm != null;
    _controller = (warm ?? HlsVideoController(widget.video.hlsUrl))
      ..addListener(_onControllerChanged);
    if (widget.active) _start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tv = AppForm.of(context).isTv;
    if (tv == _tv) return;
    _tv = tv;
    TvUi.activity.removeListener(_onTvActivity);
    if (tv) {
      TvUi.activity.addListener(_onTvActivity);
      if (widget.active) {
        _attachTvCommands();
        _showControls();
      }
    } else {
      _hideControlsTimer?.cancel();
      _hideControlsTimer = null;
      _detachTvCommands();
    }
  }

  /// 只有当前播放的页面接收遥控 OK/左右键，相邻预加载页不注册。
  void _attachTvCommands() {
    TvPlayerLink.attach(this, toggle: _togglePlayback, seek: _seekBy);
  }

  void _detachTvCommands() => TvPlayerLink.detach(this);

  void _onTvActivity() {
    if (_tv && widget.active) _showControls();
  }

  /// 唤出叠加控制层，并重新开始 4 秒自动隐藏计时。
  void _showControls() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = null;
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _scheduleHideControls();
  }

  /// 控制层可见时启动 4 秒自动隐藏；已隐藏或已在计时则不重复。
  void _scheduleHideControls() {
    if (!_controlsVisible || _hideControlsTimer != null) return;
    _hideControlsTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      _hideControlsTimer = null;
      if (_controlsVisible) setState(() => _controlsVisible = false);
    });
  }

  /// 点按画面：暂停/继续，并把控制层重新唤出来。
  void _togglePlaybackAndShow() {
    _togglePlayback();
    _showControls();
  }

  void _seekBy(Duration delta) {
    final value = _controller.value;
    if (!value.initialized || value.error != null) return;
    final target = value.position + delta;
    _controller.seekTo(
      target < Duration.zero
          ? Duration.zero
          : (target > value.duration ? value.duration : target),
    );
  }

  /// 只有当前页在前台播放时才保持屏幕常亮；暂停、切走、退后台立即恢复系统息屏。
  void _syncKeepAwake() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final keep = widget.active &&
        _controller.value.isPlaying &&
        _controller.value.error == null &&
        lifecycle != AppLifecycleState.hidden &&
        lifecycle != AppLifecycleState.paused &&
        lifecycle != AppLifecycleState.detached;
    if (keep == _keepingAwake) return;
    _keepingAwake = keep;
    if (keep) {
      ScreenAwake.acquire(this);
    } else {
      ScreenAwake.release(this);
    }
  }

  void _onControllerChanged() {
    _syncKeepAwake();
    _syncResumePosition();
    _maybePreloadNext();
    if (!widget.active) return;
    final value = _controller.value;
    if (value.completed) {
      if (_completionNotified) return;
      _completionNotified = true;
      if (widget.loop) {
        // play() 在播完后会先回到开头再重新播放。
        _controller.play();
      } else {
        widget.onPlaybackCompleted?.call();
      }
    } else {
      _completionNotified = false;
    }
  }

  /// 预热下一条。
  ///
  /// - 信息流（[VideoPlayerView.preloadEarly]）：一开播就预热，
  ///   因为用户经常看一两秒就往下滑，等快播完再预热根本来不及；
  /// - 合集/全屏：长视频剩 45 秒、短视频（≤90 秒）一开始就预热。
  ///
  /// 池子被取走或空闲释放后会再补一次，同地址重复调用是幂等的。
  void _maybePreloadNext() {
    final next = widget.nextVideoUrl;
    if (next == null || next.isEmpty) return;
    final value = _controller.value;
    if (!value.initialized || value.error != null) return;
    final duration = value.duration;
    if (duration <= Duration.zero) return;
    final remaining = duration - value.position;
    final nearEnd = duration <= const Duration(seconds: 90) ||
        remaining <= const Duration(seconds: 45);
    // 信息流一开播就预热：用户经常看一两秒就滑走，等 2 秒可能刚好错过。
    if (!nearEnd && !widget.preloadEarly) return;

    final now = DateTime.now();
    final last = _lastPreloadAttempt;
    if (last != null && now.difference(last) < const Duration(seconds: 10)) {
      return;
    }
    _lastPreloadAttempt = now;
    VideoPreloadPool.instance.warm(next);
  }

  /// 全屏页退出前先暂停，避免退出动画期间两路声音重叠。
  void pausePlayback() {
    if (_controller.value.isPlaying) {
      _controller.pause();
    }
  }

  /// 点按画面暂停/继续播放。
  void _togglePlayback() {
    final value = _controller.value;
    if (!value.initialized || value.error != null) return;
    if (value.isPlaying) {
      _controller.pause();
    } else {
      _controller.play();
    }
  }

  /// 播完即清空续播位置，下次从头开始；播放中则实时跟随最新进度，
  /// 这样进入合集页/返回列表时都能接着原位置继续。
  void _syncResumePosition() {
    final value = _controller.value;
    if (value.completed) {
      VideoResumePositions.remove(widget.video.guid);
      return;
    }
    if (!value.initialized || value.error != null) return;
    final ms = value.position.inMilliseconds;
    if (ms <= 0) return;
    VideoResumePositions.save(widget.video.guid, ms);
  }

  /// 组件销毁（切换来源/标签导致播放器重建）时再记一次最新进度，
  /// 重建后 [_start] 会回到这个位置继续播放。
  void _rememberPosition() => _syncResumePosition();

  /// 若之前记住过进度（例如刚从别的来源切回来），先跳回原位置再播放。
  Future<void> _seekToRememberedPosition() async {
    if (!mounted) return;
    final remembered = VideoResumePositions.of(widget.video.guid);
    if (remembered == null || remembered < 3000) return;
    final durationMs = _controller.value.duration.inMilliseconds;
    if (durationMs <= 0) return;
    // 接管寄存的播放器时位置本来就对得上，没必要再 seek 触发一次缓冲。
    final diff = (remembered - _controller.value.position.inMilliseconds).abs();
    if (diff < 3000) return;
    await _controller.seekTo(Duration(milliseconds: remembered));
  }

  /// 切到后台（回到桌面、多任务、锁屏）时暂停播放，
  /// 避免画面不可见时仍有声音；回到前台且原本在播放时继续播放。
  /// 下拉通知栏只会触发 inactive（界面仍可见），不暂停。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_started) return;
    if (state == AppLifecycleState.resumed) {
      if (widget.active &&
          _wasPlaying &&
          !_controller.value.isPlaying &&
          _controller.value.error == null) {
        _controller.play();
      }
      _syncKeepAwake();
      return;
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if (_controller.value.isPlaying) {
        _wasPlaying = true;
        _controller.pause();
      }
      // 退到后台后不再需要预热，释放原生解码器。
      VideoPreloadPool.instance.release();
      _syncKeepAwake();
    }
  }

  @override
  void didUpdateWidget(covariant VideoPlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.nextVideoUrl != oldWidget.nextVideoUrl) {
      _lastPreloadAttempt = null;
      // 下一条地址刚解析出来时立即尝试预热，不用等下一个进度事件。
      _maybePreloadNext();
    }
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
      if (_tv) _attachTvCommands();
      _showControls();
      if (!_started) {
        _start();
      } else {
        _resumeFromSharedPosition();
        if (_wasPlaying &&
            !_controller.value.isPlaying &&
            _controller.value.error == null) {
          _controller.play();
        }
      }
    } else {
      if (_tv) _detachTvCommands();
      _hideControlsTimer?.cancel();
      _hideControlsTimer = null;
      if (_started) {
        _wasPlaying = _controller.value.isPlaying;
        _controller.pause();
      }
    }
    _syncKeepAwake();
  }

  /// 重新回到前台（例如从合集播放页返回）时，如果同名视频在别处
  /// 已经播到更远的进度，就接着那边的位置继续，保证两个页面一致。
  void _resumeFromSharedPosition() {
    final remembered = VideoResumePositions.of(widget.video.guid);
    if (remembered == null) return;
    if (_controller.value.duration.inMilliseconds <= 0) return;
    final diff = (remembered - _controller.value.position.inMilliseconds).abs();
    if (diff < 3000) return;
    _controller.seekTo(Duration(milliseconds: remembered));
  }

  Future<void> _start() async {
    _started = true;
    // 相邻页可能在本条视频预热之前就建好了播放器，真正切过来时再接管一次。
    if (!_adoptedWarmPlayer) {
      final warm = VideoPreloadPool.instance.take(widget.video.hlsUrl);
      if (warm != null) {
        _controller.removeListener(_onControllerChanged);
        final created = _controller;
        _controller = warm..addListener(_onControllerChanged);
        _adoptedWarmPlayer = true;
        unawaited(created.dispose());
      }
    }
    if (_adoptedWarmPlayer) {
      _adoptedWarmPlayer = false;
      await _controller.initialize(autoPlay: false);
      await _controller.waitUntilPrepared();
      if (!mounted) return;
      await _seekToRememberedPosition();
      if (widget.active && _controller.value.error == null) {
        await _controller.play();
      }
      return;
    }
    await _controller.initialize();
    await _seekToRememberedPosition();
  }

  Future<void> _restart() async {
    await _controller.dispose();
    if (!mounted) return;
    _controller = HlsVideoController(widget.video.hlsUrl)
      ..addListener(_onControllerChanged);
    _started = true;
    _wasPlaying = true;
    _completionNotified = false;
    _adoptedWarmPlayer = false;
    _lastPreloadAttempt = null;
    _syncKeepAwake();
    await _controller.initialize();
    await _seekToRememberedPosition();
  }

  /// 进入全屏横屏播放；退出时恢复系统方向与状态栏。
  Future<void> _openFullscreen() async {
    if (!_controller.value.initialized) return;
    final playlist =
        widget.fullscreenPlaylist?.call() ?? _singleFullscreenPlaylist();
    final wasPlaying = _controller.value.isPlaying;
    setState(() => _fullscreen = true);
    if (wasPlaying) _controller.pause();
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    int? exitIndex;
    if (mounted) {
      exitIndex = await Navigator.of(context).push<int>(
        MaterialPageRoute<int>(
          fullscreenDialog: true,
          builder: (_) => FullscreenVideoPage(playlist: playlist),
        ),
      );
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations(const []);
    final finalIndex = exitIndex ?? playlist.initialIndex;
    if (mounted) {
      setState(() => _fullscreen = false);
      if (finalIndex == playlist.initialIndex &&
          widget.active &&
          _controller.value.error == null) {
        _resumeFromSharedPosition();
        _controller.play();
      }
      // 全屏页的播放器退出时解除了遥控注册，回到本页要重新接管。
      if (_tv) {
        _attachTvCommands();
        _showControls();
      }
    }
    playlist.onExit(finalIndex);
  }

  /// 没有可切换的剧集时（单集视频页），全屏里只放当前这一集。
  FullscreenPlaylist _singleFullscreenPlaylist() {
    return FullscreenPlaylist(
      entries: [
        FullscreenEntry(
          title: widget.title,
          seriesTitle: widget.seriesTitle,
          episodeStatus: widget.episodeStatus,
          video: widget.video,
        ),
      ],
      initialIndex: 0,
      resolve: (_) async => null,
      onExit: (_) {},
    );
  }

  @override
  void dispose() {
    TvUi.activity.removeListener(_onTvActivity);
    _hideControlsTimer?.cancel();
    _detachTvCommands();
    WidgetsBinding.instance.removeObserver(this);
    if (_keepingAwake) {
      _keepingAwake = false;
      ScreenAwake.release(this);
    }
    _rememberPosition();
    _controller.removeListener(_onControllerChanged);
    // 页面被销毁（滑出缓存范围、切换来源/标签）时，把还活着的播放器
    // 寄存到池子里，滑回来时直接接管，不用重新 prepare。
    final value = _controller.value;
    final appVisible =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (appVisible &&
        (_started || _adoptedWarmPlayer) &&
        value.error == null &&
        (value.initialized || !_started)) {
      VideoPreloadPool.instance.park(_controller, widget.video.hlsUrl);
    } else {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final value = _controller.value;
        return LayoutBuilder(
          builder: (context, constraints) {
            // 平板/2in1 横屏与电视端用舞台布局，手机竖屏保持叠加式控制条。
            // 电视端不按窗口大小回退：小的窗口里也要保持信息区跟画面同宽，
            // 不能退回“信息对齐屏幕边缘”的手机叠加层。
            final wide = _tv ||
                (constraints.maxWidth >= _wideMinWidth &&
                    constraints.maxHeight >= _wideMinHeight);
            if (wide) return _buildWide(value);
            return _buildOverlay(value);
          },
        );
      },
    );
  }

  /// 电视端点按画面：唤出底部控制层，同时通过全局活动信号唤出悬浮顶栏。
  void _onTvTap() {
    TvUi.bump();
    _showControls();
  }

  /// 宽屏舞台：画面铺满整块区域（16:9 居中、不裁切），信息与控制叠加在
  /// 画面底部，4 秒无操作自动隐藏，让画面尽量贴近屏幕左右边沿。
  Widget _buildWide(HlsVideoValue value) {
    final tv = _tv;
    if (widget.active) _scheduleHideControls();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: tv ? _onTvTap : _togglePlaybackAndShow,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xFF0A0A0B)),
          if (value.textureId != null && !_fullscreen)
            Center(
              child: AspectRatio(
                aspectRatio: value.aspectRatio,
                child: HlsVideoView(_controller),
              ),
            ),
          if (value.error != null)
            _buildError(value.error!)
          else if (!value.initialized && widget.active)
            const Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          IgnorePointer(
            ignoring: !_controlsVisible,
            child: AnimatedOpacity(
              opacity: _controlsVisible ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  IgnorePointer(
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Colors.black87, Colors.transparent],
                          stops: [0, 0.4],
                        ),
                      ),
                    ),
                  ),
                  // 暂停时给一个明确的“继续播放”入口。
                  if (widget.active &&
                      value.initialized &&
                      value.error == null &&
                      !value.isPlaying)
                    _buildCenterPlay(),
                  // 信息区与画面同宽：套用和视频相同的宽高比盒子，
                  // 底部对齐、不加左右边距，也不再限宽 1100 居中。
                  Center(
                    child: AspectRatio(
                      aspectRatio: value.aspectRatio,
                      child: SafeArea(
                        top: false,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: EdgeInsets.only(
                              bottom: tv ? 24 : 12,
                            ),
                            child: _buildInfoAndControls(
                              value,
                              tv: tv,
                              compact: widget.fullscreenMode,
                              // 与平板一致：文字信息和时间行留 16vp 间距，
                              // 进度条保持与画面同宽。
                              inset: 16,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.fullscreenMode && widget.onExitFullscreen != null)
            Align(
              alignment: Alignment.topRight,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 4, 8, 0),
                  child: IconButton(
                    tooltip: '退出全屏',
                    onPressed: widget.onExitFullscreen,
                    icon: const Icon(
                      Icons.fullscreen_exit,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 手机竖屏/全屏叠加布局；全屏控制条 4 秒无操作自动隐藏。
  Widget _buildOverlay(HlsVideoValue value) {
    if (widget.fullscreenMode && widget.active) _scheduleHideControls();
    final controlsVisible = widget.fullscreenMode ? _controlsVisible : true;
    final stack = Stack(
      fit: StackFit.expand,
      children: [
        if (value.textureId != null && !_fullscreen)
          Center(
            child: AspectRatio(
              aspectRatio: value.aspectRatio,
              child: HlsVideoView(_controller),
            ),
          )
        else
          const ColoredBox(color: Colors.black),
        if (value.error != null)
          _buildError(value.error!)
        else if (!value.initialized && widget.active)
          // 只有当前页显示加载动画；相邻页在后台先保持黑屏，
          // 切过来时再由 didUpdateWidget 启动并显示进度。
          const Center(
            child: CircularProgressIndicator(color: Colors.white),
          ),
        IgnorePointer(
          ignoring: !controlsVisible,
          child: AnimatedOpacity(
            opacity: controlsVisible ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black54,
                          Colors.transparent,
                          Colors.black87,
                        ],
                        stops: [0, 0.35, 1],
                      ),
                    ),
                  ),
                ),
                // 暂停时给一个明确的“继续播放”入口。
                if (widget.active &&
                    value.initialized &&
                    value.error == null &&
                    !value.isPlaying)
                  _buildCenterPlay(),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 44, 18, 12),
                      child: _buildInfoAndControls(
                        value,
                        tv: false,
                        compact: widget.fullscreenMode,
                      ),
                    ),
                  ),
                ),
                if (widget.fullscreenMode && widget.onExitFullscreen != null)
                  Align(
                    alignment: Alignment.topRight,
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(0, 4, 8, 0),
                        child: IconButton(
                          tooltip: '退出全屏',
                          onPressed: widget.onExitFullscreen,
                          icon: const Icon(
                            Icons.fullscreen_exit,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
    // 点按画面暂停/继续；底部按钮和进度条等子控件优先响应，不会误触发。
    // 全屏点按同时暂停并唤出控制条。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap:
          widget.fullscreenMode ? _togglePlaybackAndShow : _togglePlayback,
      child: stack,
    );
  }

  Widget _buildError(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline,
              size: 44,
              color: Colors.white70,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: _tv ? 17 : 14),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _restart,
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCenterPlay() {
    return Center(
      child: Material(
        color: Colors.black45,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: _togglePlayback,
          child: Padding(
            padding: EdgeInsets.all(_tv ? 24 : 16),
            child: Icon(
              Icons.play_arrow_rounded,
              size: _tv ? 64 : 44,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  /// 标题区 + 进度条 + 时间/收藏/剧集/全屏按钮；电视端整体放大。
  /// [compact] 用于全屏：只留进度与播放控制，不显示标题等信息。
  /// [inset] 给文字信息与时间行留左右间距；进度条始终保持整宽。
  Widget _buildInfoAndControls(
    HlsVideoValue value, {
    required bool tv,
    bool compact = false,
    double inset = 0,
  }) {
    final durationMs = value.duration.inMilliseconds;
    final positionMs = value.position.inMilliseconds;
    final progress = durationMs > 0 ? positionMs / durationMs : 0.0;
    final labelStyle = TextStyle(
      color: Colors.white70,
      fontSize: tv ? 15 : 12,
    );
    final infoPadding = EdgeInsets.symmetric(horizontal: inset);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact)
          Padding(
            padding: infoPadding,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.seriesTitle.isNotEmpty)
                  Text(
                    widget.seriesTitle,
                    style: TextStyle(
                      color: kAccent,
                      fontWeight: FontWeight.w600,
                      fontSize: tv ? 18 : 14,
                    ),
                  ),
                SizedBox(height: tv ? 6 : 5),
                Text(
                  widget.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: tv ? 26 : 19,
                    fontWeight: FontWeight.w700,
                    height: 1.28,
                  ),
                ),
                if (widget.description?.isNotEmpty == true) ...[
                  SizedBox(height: tv ? 6 : 5),
                  Text(
                    widget.description!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.65),
                      fontSize: tv ? 15 : 12,
                    ),
                  ),
                ],
                if (widget.collection != null &&
                    widget.onOpenCollection != null) ...[
                  SizedBox(height: tv ? 14 : 10),
                  CollectionBar(
                    title: widget.collection!.title,
                    count: widget.collection!.episodes.length,
                    onTap: widget.onOpenCollection!,
                  ),
                ],
              ],
            ),
          ),
        SizedBox(height: tv ? 16 : 12),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: tv ? 4 : 2,
            thumbShape: RoundSliderThumbShape(
              enabledThumbRadius: tv ? 9 : 6,
            ),
            overlayShape: RoundSliderOverlayShape(
              overlayRadius: tv ? 20 : 14,
            ),
          ),
          child: Slider(
            value: _dragValue ?? progress.clamp(0.0, 1.0),
            onChanged: durationMs > 0
                ? (next) {
                    // 拖动期间持续重置自动隐藏计时，避免拖到一半控制层消失。
                    if (_hideControlsTimer != null) _showControls();
                    setState(() => _dragValue = next);
                  }
                : null,
            onChangeEnd: durationMs > 0
                ? (next) async {
                    await _controller.seekTo(
                      Duration(
                        milliseconds: (next * durationMs).round(),
                      ),
                    );
                    if (mounted) {
                      setState(() => _dragValue = null);
                    }
                  }
                : null,
          ),
        ),
        Padding(
          padding: infoPadding,
          child: Row(
            children: [
              Text(
                '${formatDuration(value.position)} / ${formatDuration(value.duration)}',
                style: labelStyle,
              ),
              const Spacer(),
              if (widget.favorites != null && widget.buildFavorite != null)
                _FavoriteToggle(
                  favorites: widget.favorites!,
                  buildItem: widget.buildFavorite!,
                  iconSize: tv ? 30 : 24,
                ),
              if (!compact && widget.episodeStatus != null)
                Text(
                  widget.episodeStatus!,
                  style: labelStyle.copyWith(fontWeight: FontWeight.w600),
                ),
              if (!widget.fullscreenMode)
                IconButton(
                  tooltip: '全屏播放',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: BoxConstraints(
                    minWidth: tv ? 48 : 32,
                    minHeight: tv ? 48 : 32,
                  ),
                  onPressed: value.initialized ? _openFullscreen : null,
                  icon: Icon(
                    Icons.fullscreen,
                    color: Colors.white,
                    size: tv ? 32 : 22,
                  ),
                )
              else
                IconButton(
                  tooltip: value.isPlaying ? '暂停' : '播放',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: BoxConstraints(
                    minWidth: tv ? 48 : 32,
                    minHeight: tv ? 48 : 32,
                  ),
                  onPressed: value.initialized ? _togglePlayback : null,
                  icon: Icon(
                    value.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: tv ? 36 : 24,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FavoriteToggle extends StatelessWidget {
  const _FavoriteToggle({
    required this.favorites,
    required this.buildItem,
    this.iconSize = 24,
  });

  final FavoritesStore favorites;
  final FavoriteItem Function() buildItem;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: favorites,
      builder: (context, _) {
        final saved = favorites.contains(buildItem().pageUrl);
        return IconButton(
          tooltip: saved ? '取消收藏' : '收藏',
          onPressed: () => favorites.toggle(buildItem()),
          icon: Icon(
            saved ? Icons.star : Icons.star_border,
            color: saved ? kAccent : Colors.white,
            size: iconSize,
          ),
        );
      },
    );
  }
}

/// 主列表底部的合集入口，点开进入合集剧集列表。
class CollectionBar extends StatelessWidget {
  const CollectionBar({
    super.key,
    required this.title,
    required this.count,
    required this.onTap,
  });

  final String title;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.42),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              const Icon(
                Icons.video_collection_outlined,
                size: 17,
                color: kAccent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '合集 · $title',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '$count 集',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 11,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.chevron_right,
                size: 18,
                color: Colors.white.withValues(alpha: 0.75),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
