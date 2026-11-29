import 'package:cctv_animation/cctv_resolver.dart';
import 'package:cctv_animation/hls_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() {
  runApp(const CctvAnimationApp());
}

class CctvAnimationApp extends StatelessWidget {
  const CctvAnimationApp({super.key, this.resolver});

  final CctvResolver? resolver;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF176B87),
      brightness: Brightness.dark,
    );
    return MaterialApp(
      title: '央视动画',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        scaffoldBackgroundColor: Colors.black,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: false,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white.withOpacity(0.12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: Color(0xFF17232B),
          modalBackgroundColor: Color(0xFF17232B),
        ),
      ),
      home: HomePage(resolver: resolver),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.resolver});

  final CctvResolver? resolver;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final CctvResolver _resolver;
  final _linkController = TextEditingController();
  List<CctvCatalogEntry> _catalog = [];
  String _catalogQuery = '';
  String? _catalogError;
  bool _catalogLoading = false;
  bool _openingLink = false;
  CctvPage? _openedPage;
  int _catalogRequestId = 0;

  @override
  void initState() {
    super.initState();
    _resolver = widget.resolver ?? CctvResolver();
    _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    final requestId = ++_catalogRequestId;
    setState(() {
      _catalogLoading = true;
      _catalogError = null;
    });
    try {
      final entries = await _resolver.fetchCatalog();
      if (!mounted || requestId != _catalogRequestId) return;
      setState(() {
        _catalog = entries;
        _catalogLoading = false;
      });
    } catch (_) {
      if (!mounted || requestId != _catalogRequestId) return;
      setState(() {
        _catalogLoading = false;
        _catalogError = '央视官网目录读取失败，请检查网络后重试。';
      });
    }
  }

  List<CctvCatalogEntry> get _visibleCatalog {
    final query = _catalogQuery.trim().toLowerCase();
    if (query.isEmpty) return _catalog;
    return _catalog.where((entry) {
      return entry.title.toLowerCase().contains(query) ||
          (entry.description?.toLowerCase().contains(query) ?? false);
    }).toList();
  }

  Future<void> _openLink([String? value]) async {
    final link = (value ?? _linkController.text).trim();
    if (link.isEmpty || _openingLink) return;
    FocusScope.of(context).unfocus();
    setState(() => _openingLink = true);
    try {
      final page = await _resolver.resolvePage(link);
      if (!mounted) return;
      Navigator.of(context).pop();
      setState(() => _openedPage = page);
    } on CctvException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('网络连接失败或请求超时，请检查网络后重试。')));
    } finally {
      if (mounted) setState(() => _openingLink = false);
    }
  }

  Future<void> _pasteLink() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || data?.text == null) return;
    _linkController.text = data!.text!.trim();
    setState(() {});
  }

  Future<void> _showLinkSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '打开央视页面或公开 HLS',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                '支持央视动画分集页、专辑页，以及 HTTPS .m3u8 地址。',
                style: TextStyle(color: Colors.white.withOpacity(0.7)),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _linkController,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                maxLines: 2,
                minLines: 1,
                onSubmitted: _openLink,
                decoration: InputDecoration(
                  hintText: '央视页面链接或 https://…/main.m3u8',
                  prefixIcon: const Icon(Icons.link),
                  suffixIcon: IconButton(
                    tooltip: '粘贴',
                    onPressed: _pasteLink,
                    icon: const Icon(Icons.content_paste_outlined),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _openingLink ? null : () => _openLink(),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 15),
                ),
                icon: _openingLink
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow),
                label: Text(_openingLink ? '正在解析…' : '解析并播放'),
              ),
              const SizedBox(height: 12),
              Text(
                '仅播放你有权访问的公开内容；应用不下载视频、不解密，也不绕过版权或会员限制。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withOpacity(0.55),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _resolver.dispose();
    _linkController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries = _visibleCatalog;
    final feed = _CatalogFeed(
      key: ValueKey('catalog:$_catalogQuery'),
      entries: entries,
      resolver: _resolver,
      loading: _catalogLoading,
      error: _catalogError,
      onRetry: _loadCatalog,
      onOpenLink: _showLinkSheet,
      onSearchChanged: (value) => setState(() => _catalogQuery = value),
      showBack: _openedPage != null,
      onBack:
          _openedPage == null ? null : () => setState(() => _openedPage = null),
    );
    return WillPopScope(
      onWillPop: () async {
        if (_openedPage == null) return true;
        setState(() => _openedPage = null);
        return false;
      },
      child: _openedPage == null
          ? feed
          : _CatalogFeed(
              key: ValueKey('opened:${_openedPage!.pageUrl}'),
              entries: [
                CctvCatalogEntry(
                  title: _openedPage!.title,
                  pageUrl: _openedPage!.pageUrl,
                  coverUrl: _openedPage!.coverUrl,
                  description: _openedPage!.video?.title,
                ),
              ],
              resolver: _resolver,
              onOpenLink: _showLinkSheet,
              showBack: true,
              onBack: () => setState(() => _openedPage = null),
            ),
    );
  }
}

class _FeedPage {
  const _FeedPage({
    required this.key,
    required this.entry,
    this.album,
    this.episode,
    this.episodeIndex,
    this.initialPage,
  });

  final String key;
  final CctvCatalogEntry entry;
  final CctvPage? album;
  final CctvEpisode? episode;
  final int? episodeIndex;
  final CctvPage? initialPage;
}

class _CatalogFeed extends StatefulWidget {
  const _CatalogFeed({
    super.key,
    required this.entries,
    required this.resolver,
    this.loading = false,
    this.error,
    this.onRetry,
    required this.onOpenLink,
    this.onSearchChanged,
    this.showBack = false,
    this.onBack,
  });

  final List<CctvCatalogEntry> entries;
  final CctvResolver resolver;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;
  final VoidCallback onOpenLink;
  final ValueChanged<String>? onSearchChanged;
  final bool showBack;
  final VoidCallback? onBack;

  @override
  State<_CatalogFeed> createState() => _CatalogFeedState();
}

class _CatalogFeedState extends State<_CatalogFeed> {
  final _controller = PageController();
  final _searchController = TextEditingController();
  final _resolved = <String, CctvPage>{};
  final _errors = <String, String>{};
  final _resolving = <String>{};
  List<_FeedPage> _pages = [];
  int _index = 0;
  bool _searchOpen = false;

  @override
  void initState() {
    super.initState();
    _pages = _buildPages();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureActive());
  }

  @override
  void didUpdateWidget(covariant _CatalogFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entries != widget.entries) {
      _resolved.clear();
      _errors.clear();
      _resolving.clear();
      _pages = _buildPages();
      _index = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_controller.hasClients) _controller.jumpTo(0);
        _ensureActive();
      });
    }
  }

  List<_FeedPage> _buildPages() {
    final pages = <_FeedPage>[];
    for (final entry in widget.entries) {
      final resolved = _resolved[entry.pageUrl];
      final episodes = resolved?.episodes ?? const <CctvEpisode>[];
      if (episodes.isEmpty) {
        pages.add(
          _FeedPage(key: entry.pageUrl, entry: entry, initialPage: resolved),
        );
        continue;
      }
      final selectedIndex = resolved?.video == null
          ? 0
          : episodes.indexWhere(
              (episode) => episode.pageUrl == resolved!.video!.pageUrl,
            );
      for (var index = 0; index < episodes.length; index++) {
        final episode = episodes[index];
        pages.add(
          _FeedPage(
            key: '${entry.pageUrl}#$index',
            entry: entry,
            album: resolved,
            episode: episode,
            episodeIndex: index,
            initialPage: index == selectedIndex
                ? _resolved[episode.pageUrl] ?? resolved
                : null,
          ),
        );
      }
    }
    return pages;
  }

  Future<void> _ensureActive() async {
    if (!mounted || _pages.isEmpty || _resolving.isNotEmpty) return;
    final safeIndex = _index.clamp(0, _pages.length - 1);
    final page = _pages[safeIndex];
    final targetUrl = page.episode?.pageUrl ?? page.entry.pageUrl;
    if (_resolved.containsKey(targetUrl) ||
        _errors.containsKey(targetUrl) ||
        _resolving.contains(targetUrl)) {
      return;
    }
    setState(() => _resolving.add(targetUrl));
    try {
      final resolved = await widget.resolver.resolvePage(targetUrl);
      if (!mounted) return;
      String? preserveKey;
      setState(() {
        _resolved[targetUrl] = resolved;
        _resolving.remove(targetUrl);
        if (page.episode == null && resolved.episodes.isNotEmpty) {
          final selectedIndex = resolved.video == null
              ? 0
              : resolved.episodes.indexWhere(
                  (episode) => episode.pageUrl == resolved.video!.pageUrl,
                );
          preserveKey =
              '${page.entry.pageUrl}#${selectedIndex < 0 ? 0 : selectedIndex}';
        }
        _pages = _buildPages();
      });
      if (preserveKey != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _jumpToKey(preserveKey!);
          _ensureActive();
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _resolving.remove(targetUrl);
        _errors[targetUrl] = '暂时无法播放，请检查网络后重试。';
      });
    }
  }

  void _jumpToKey(String key) {
    final index = _pages.indexWhere((page) => page.key == key);
    if (index < 0 || !_controller.hasClients) return;
    _controller.jumpTo(index * _controller.position.viewportDimension);
  }

  Future<void> _goToIndex(int index) async {
    if (index < 0 || index >= _pages.length || !_controller.hasClients) return;
    await _controller.animateTo(
      index * _controller.position.viewportDimension,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOut,
    );
  }

  void _selectEpisode(_FeedPage page, int episodeIndex) {
    _goToIndex(
      _pages.indexWhere(
        (candidate) => candidate.key == '${page.entry.pageUrl}#$episodeIndex',
      ),
    );
  }

  void _retry(_FeedPage page) {
    final targetUrl = page.episode?.pageUrl ?? page.entry.pageUrl;
    setState(() => _errors.remove(targetUrl));
    _ensureActive();
  }

  @override
  void dispose() {
    _controller.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasContent = widget.entries.isNotEmpty;
    return WillPopScope(
      onWillPop: () async {
        if (!_searchOpen) return true;
        setState(() => _searchOpen = false);
        return false;
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          leading: widget.showBack
              ? IconButton(
                  tooltip: '返回',
                  onPressed: widget.onBack,
                  icon: const Icon(Icons.arrow_back),
                )
              : const Icon(Icons.play_circle_outline),
          title: const Text(
            '央视动画',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          actions: [
            IconButton(
              tooltip: '搜索',
              onPressed: widget.onSearchChanged == null
                  ? null
                  : () => setState(() => _searchOpen = !_searchOpen),
              icon: Icon(_searchOpen ? Icons.close : Icons.search),
            ),
            TextButton(
              onPressed: widget.onOpenLink,
              child: const Text('公开 HLS'),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: Stack(
          children: [
            if (!hasContent)
              _FeedStatus(
                loading: widget.loading,
                error: widget.error,
                onRetry: widget.onRetry,
              )
            else
              PageView.builder(
                controller: _controller,
                scrollDirection: Axis.vertical,
                physics: const PageScrollPhysics(),
                itemCount: _pages.length,
                onPageChanged: (index) {
                  setState(() => _index = index);
                  _ensureActive();
                },
                itemBuilder: (context, index) {
                  final page = _pages[index];
                  final targetUrl = page.episode?.pageUrl ?? page.entry.pageUrl;
                  final resolved = page.initialPage ?? _resolved[targetUrl];
                  final video =
                      page.episode == null ? resolved?.video : resolved?.video;
                  return _FeedPageView(
                    page: page,
                    active: index == _index,
                    loading: _resolving.contains(targetUrl),
                    error: _errors[targetUrl],
                    video: video,
                    onRetry: () => _retry(page),
                    onEpisodeSelected: (episodeIndex) =>
                        _selectEpisode(page, episodeIndex),
                    onNext: index < _pages.length - 1
                        ? () => _goToIndex(index + 1)
                        : null,
                  );
                },
              ),
            if (_searchOpen && widget.onSearchChanged != null)
              Positioned(
                top: 8,
                left: 12,
                right: 12,
                child: TextField(
                  controller: _searchController,
                  autofocus: true,
                  onChanged: widget.onSearchChanged,
                  decoration: const InputDecoration(
                    hintText: '搜索动画名称或简介',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FeedStatus extends StatelessWidget {
  const _FeedStatus({required this.loading, this.error, this.onRetry});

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

class _FeedPageView extends StatelessWidget {
  const _FeedPageView({
    required this.page,
    required this.active,
    required this.loading,
    required this.error,
    required this.video,
    required this.onRetry,
    required this.onEpisodeSelected,
    required this.onNext,
  });

  final _FeedPage page;
  final bool active;
  final bool loading;
  final String? error;
  final CctvVideo? video;
  final VoidCallback onRetry;
  final ValueChanged<int> onEpisodeSelected;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final title = video?.title ?? page.episode?.title ?? page.entry.title;
    final seriesTitle = video?.seriesTitle ?? page.album?.title ?? '';
    final description = page.entry.description;
    final currentVideo = video;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (currentVideo != null)
          _VideoPlayerView(
            key: ValueKey(currentVideo.guid),
            video: currentVideo,
            active: active,
            title: title,
            seriesTitle: seriesTitle,
            description: description,
            episodes: page.album?.episodes ?? const [],
            currentIndex: page.episodeIndex,
            onEpisodeSelected: onEpisodeSelected,
            onNext: onNext,
          )
        else
          _FeedPlaceholder(
            page: page,
            title: title,
            seriesTitle: seriesTitle,
            loading: loading,
            error: error,
            onRetry: onRetry,
          ),
        if (video == null)
          IgnorePointer(
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black54, Colors.transparent, Colors.black87],
                  stops: [0, 0.35, 1],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _FeedPlaceholder extends StatelessWidget {
  const _FeedPlaceholder({
    required this.page,
    required this.title,
    required this.seriesTitle,
    required this.loading,
    required this.error,
    required this.onRetry,
  });

  final _FeedPage page;
  final String title;
  final String seriesTitle;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final cover = page.episode?.coverUrl ?? page.entry.coverUrl;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (cover != null)
          Image.network(
            cover,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) =>
                const ColoredBox(color: Colors.black),
          )
        else
          const ColoredBox(color: Color(0xFF101820)),
        Center(
          child: loading
              ? const CircularProgressIndicator(color: Colors.white)
              : error != null
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.error_outline,
                          size: 42,
                          color: Colors.white70,
                        ),
                        const SizedBox(height: 12),
                        Text(error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: onRetry,
                          icon: const Icon(Icons.refresh),
                          label: const Text('重试'),
                        ),
                      ],
                    )
                  : const Icon(
                      Icons.play_circle_outline,
                      size: 76,
                      color: Colors.white70,
                    ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(20, 56, 20, 30),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Colors.black87],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (seriesTitle.isNotEmpty)
                  Text(
                    seriesTitle,
                    style: const TextStyle(
                      color: Color(0xFF7FD4EA),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                const SizedBox(height: 6),
                Text(
                  title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _VideoPlayerView extends StatefulWidget {
  const _VideoPlayerView({
    super.key,
    required this.video,
    required this.active,
    required this.title,
    required this.seriesTitle,
    required this.description,
    required this.episodes,
    required this.currentIndex,
    required this.onEpisodeSelected,
    required this.onNext,
  });

  final CctvVideo video;
  final bool active;
  final String title;
  final String seriesTitle;
  final String? description;
  final List<CctvEpisode> episodes;
  final int? currentIndex;
  final ValueChanged<int> onEpisodeSelected;
  final VoidCallback? onNext;

  @override
  State<_VideoPlayerView> createState() => _VideoPlayerViewState();
}

class _VideoPlayerViewState extends State<_VideoPlayerView> {
  late HlsVideoController _controller;
  bool _started = false;
  double? _dragValue;

  @override
  void initState() {
    super.initState();
    _controller = HlsVideoController(widget.video.hlsUrl);
    if (widget.active) _start();
  }

  @override
  void didUpdateWidget(covariant _VideoPlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_started) {
      _start();
    } else if (!widget.active && _started) {
      _controller.pause();
    }
  }

  Future<void> _start() async {
    _started = true;
    await _controller.initialize();
  }

  Future<void> _restart() async {
    await _controller.dispose();
    if (!mounted) return;
    _controller = HlsVideoController(widget.video.hlsUrl);
    _started = true;
    await _controller.initialize();
  }

  Future<void> _togglePlayback() async {
    if (_controller.value.isPlaying) {
      await _controller.pause();
    } else {
      await _controller.play();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final value = _controller.value;
        final durationMs = value.duration.inMilliseconds;
        final positionMs = value.position.inMilliseconds;
        final progress = durationMs > 0 ? positionMs / durationMs : 0.0;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (value.textureId != null)
              Center(
                child: AspectRatio(
                  aspectRatio: value.aspectRatio,
                  child: HlsVideoView(_controller),
                ),
              )
            else
              const ColoredBox(color: Colors.black),
            if (value.error != null)
              Center(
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
                        value.error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white),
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
              )
            else if (!value.initialized)
              const Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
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
            Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 44, 18, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.seriesTitle.isNotEmpty)
                        Text(
                          widget.seriesTitle,
                          style: const TextStyle(
                            color: Color(0xFF7FD4EA),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      const SizedBox(height: 5),
                      Text(
                        widget.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          height: 1.28,
                        ),
                      ),
                      if (widget.description?.isNotEmpty == true) ...[
                        const SizedBox(height: 5),
                        Text(
                          widget.description!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withOpacity(0.65),
                            fontSize: 12,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 2,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 14,
                          ),
                        ),
                        child: Slider(
                          value: _dragValue ?? progress.clamp(0.0, 1.0),
                          onChanged: durationMs > 0
                              ? (next) => setState(() => _dragValue = next)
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
                      Row(
                        children: [
                          IconButton.filledTonal(
                            onPressed:
                                value.error == null ? _togglePlayback : null,
                            icon: Icon(
                              value.isPlaying ? Icons.pause : Icons.play_arrow,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '${_formatDuration(value.position)} / ${_formatDuration(value.duration)}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                          const Spacer(),
                          if (widget.onNext != null)
                            IconButton(
                              tooltip: '下一个视频',
                              onPressed: widget.onNext,
                              icon: const Icon(
                                Icons.skip_next,
                                color: Colors.white,
                              ),
                            ),
                        ],
                      ),
                      if (widget.episodes.isNotEmpty &&
                          widget.currentIndex != null) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Text(
                              '剧集 · ${widget.currentIndex! + 1} / ${widget.episodes.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Spacer(),
                            const Text(
                              '左右滑动选集',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 62,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: widget.episodes.length,
                            separatorBuilder: (context, index) =>
                                const SizedBox(width: 8),
                            itemBuilder: (context, index) {
                              final episode = widget.episodes[index];
                              final selected = index == widget.currentIndex;
                              return SizedBox(
                                width: 156,
                                child: Material(
                                  color: selected
                                      ? const Color(0xFF176B87)
                                      : Colors.white.withOpacity(0.12),
                                  borderRadius: BorderRadius.circular(10),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () =>
                                        widget.onEpisodeSelected(index),
                                    child: Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Row(
                                        children: [
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                            child: episode.coverUrl == null
                                                ? const SizedBox(
                                                    width: 42,
                                                    height: 42,
                                                    child: ColoredBox(
                                                      color: Colors.black26,
                                                      child: Icon(
                                                        Icons.movie_outlined,
                                                        size: 20,
                                                      ),
                                                    ),
                                                  )
                                                : Image.network(
                                                    episode.coverUrl!,
                                                    width: 42,
                                                    height: 42,
                                                    fit: BoxFit.cover,
                                                    errorBuilder: (context,
                                                            error,
                                                            stackTrace) =>
                                                        const SizedBox(
                                                      width: 42,
                                                      height: 42,
                                                      child: Icon(
                                                        Icons.movie_outlined,
                                                        size: 20,
                                                      ),
                                                    ),
                                                  ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              episode.title,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: selected
                                                    ? Colors.white
                                                    : Colors.white70,
                                                fontWeight: selected
                                                    ? FontWeight.w700
                                                    : FontWeight.normal,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  static String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }
}
