import 'dart:math' as math;

import 'package:cctv_animation/cctv_resolver.dart';
import 'package:cctv_animation/favorites.dart';
import 'package:cctv_animation/hls_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _accent = Color(0xFF7FD4EA);
const _panel = Color(0xFF16181C);
const _episodesPerRange = 20;

void main() {
  runApp(const CctvAnimationApp());
}

class CctvAnimationApp extends StatelessWidget {
  const CctvAnimationApp({super.key, this.resolver, this.favorites});

  final CctvResolver? resolver;
  final FavoritesStore? favorites;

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
          fillColor: Colors.white.withValues(alpha: 0.12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: _panel,
          modalBackgroundColor: _panel,
        ),
      ),
      home: HomePage(resolver: resolver, favorites: favorites),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.resolver, this.favorites});

  final CctvResolver? resolver;
  final FavoritesStore? favorites;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final CctvResolver _resolver;
  late final FavoritesStore _favorites;
  bool _ownsFavorites = false;
  final _linkController = TextEditingController();
  final Map<CctvCatalogSource, List<CctvCatalogEntry>> _catalogCache = {};
  CctvCatalogSource _source = CctvCatalogSource.library;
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
    _ownsFavorites = widget.favorites == null;
    _favorites = widget.favorites ?? FavoritesStore();
    _favorites.load();
    _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    final source = _source;
    final requestId = ++_catalogRequestId;
    setState(() {
      _catalogLoading = true;
      _catalogError = null;
    });
    try {
      final entries = await _resolver.fetchCatalog(source: source);
      _catalogCache[source] = entries;
      if (!mounted || requestId != _catalogRequestId || source != _source) {
        return;
      }
      setState(() {
        _catalog = entries;
        _catalogLoading = false;
      });
    } catch (_) {
      if (!mounted || requestId != _catalogRequestId || source != _source) {
        return;
      }
      setState(() {
        _catalogLoading = false;
        _catalogError = '央视官网目录读取失败，请检查网络后重试。';
      });
    }
  }

  /// 切换目录来源：已加载过的来源直接用缓存，避免来回切换时重复请求。
  void _selectSource(CctvCatalogSource source) {
    if (_openedPage != null) {
      setState(() => _openedPage = null);
    }
    if (source == _source) return;
    final cached = _catalogCache[source];
    _catalogRequestId++;
    setState(() {
      _source = source;
      _catalog = cached ?? const [];
      _catalogError = null;
      _catalogLoading = cached == null;
    });
    if (cached == null) {
      _loadCatalog();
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('网络连接失败或请求超时，请检查网络后重试。')));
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
                style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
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
                  color: Colors.white.withValues(alpha: 0.55),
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
    if (_ownsFavorites) _favorites.dispose();
    _linkController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entries = _visibleCatalog;
    final feed = _CatalogFeed(
      entries: entries,
      resolver: _resolver,
      favorites: _favorites,
      source: _source,
      loading: _catalogLoading,
      error: _catalogError,
      onRetry: _loadCatalog,
      onOpenLink: _showLinkSheet,
      onSearchChanged: (value) => setState(() => _catalogQuery = value),
      onSelectSource: _selectSource,
      showBack: _openedPage != null,
      onBack:
          _openedPage == null ? null : () => setState(() => _openedPage = null),
    );
    return PopScope(
      canPop: _openedPage == null,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_openedPage != null) setState(() => _openedPage = null);
      },
      child: _openedPage == null
          ? feed
          : _CatalogFeed(
              entries: [
                CctvCatalogEntry(
                  title: _openedPage!.title,
                  pageUrl: _openedPage!.pageUrl,
                  coverUrl: _openedPage!.coverUrl,
                  description: _openedPage!.video?.title,
                ),
              ],
              resolver: _resolver,
              favorites: _favorites,
              source: _source,
              onOpenLink: _showLinkSheet,
              onSelectSource: _selectSource,
              showBack: true,
              onBack: () => setState(() => _openedPage = null),
            ),
    );
  }
}

/// 一个合集：标题、分享地址与全部剧集。
class _Collection {
  const _Collection({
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
class _EntryMedia {
  const _EntryMedia({
    required this.video,
    this.collection,
    this.episodeIndex = 0,
  });

  final CctvVideo video;
  final _Collection? collection;
  final int episodeIndex;
}

/// 目录条目只对应列表里的一个视频：如果条目是专辑页，则播放它的第一集，
/// 合集本身留给底部“合集”入口，不再把整季剧集平铺进主列表。
Future<_EntryMedia?> _resolveEntryMedia(
  CctvResolver resolver,
  CctvCatalogEntry entry,
) async {
  final page = await resolver.resolvePage(entry.pageUrl);
  if (page.video != null) {
    final collection = page.episodes.length > 1
        ? _Collection(
            title: _entryCollectionTitle(page.video, page, entry),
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
    return _EntryMedia(
      video: page.video!,
      collection: collection,
      episodeIndex: episodeIndex,
    );
  }

  if (page.episodes.isEmpty) return null;
  final firstPage = await resolver.resolvePage(page.episodes.first.pageUrl);
  final video = firstPage.video;
  if (video == null) return null;
  final episodes =
      firstPage.episodes.length > 1 ? firstPage.episodes : page.episodes;
  final collection = episodes.length > 1
      ? _Collection(
          title: _entryCollectionTitle(video, page, entry),
          pageUrl: page.pageUrl,
          coverUrl: firstPage.coverUrl ?? page.coverUrl ?? entry.coverUrl,
          episodes: episodes,
        )
      : null;
  return _EntryMedia(video: video, collection: collection);
}

String _entryCollectionTitle(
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

class _CatalogFeed extends StatefulWidget {
  const _CatalogFeed({
    required this.entries,
    required this.resolver,
    required this.favorites,
    this.source = CctvCatalogSource.library,
    this.loading = false,
    this.error,
    this.onRetry,
    required this.onOpenLink,
    this.onSearchChanged,
    this.onSelectSource,
    this.showBack = false,
    this.onBack,
  });

  final List<CctvCatalogEntry> entries;
  final CctvResolver resolver;
  final FavoritesStore favorites;
  final CctvCatalogSource source;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;
  final VoidCallback onOpenLink;
  final ValueChanged<String>? onSearchChanged;
  final ValueChanged<CctvCatalogSource>? onSelectSource;
  final bool showBack;
  final VoidCallback? onBack;

  @override
  State<_CatalogFeed> createState() => _CatalogFeedState();
}

class _CatalogFeedState extends State<_CatalogFeed>
    with SingleTickerProviderStateMixin {
  final _controller = PageController();
  final _searchController = TextEditingController();
  final _media = <String, _EntryMedia>{};
  final _errors = <String, String>{};
  final _resolving = <String>{};
  final _lastPageUrls = <CctvCatalogSource, String>{};
  late final TabController _tabs;
  static const _libraryTab = 3;
  static const _favoritesTab = 4;
  int _index = 0;
  int _tab = 0;
  bool _searchOpen = false;
  bool _overlayOpen = false;

  bool get _feedVisible => _tab != _favoritesTab && _tab != _libraryTab;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 5, vsync: this)..addListener(_onTabChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureActive());
  }

  void _onTabChanged() {
    if (!mounted || _tab == _tabs.index) return;
    final index = _tabs.index;
    setState(() {
      _tab = index;
      if (!_feedVisible) _searchOpen = false;
    });
    if (_feedVisible) {
      final source = switch (_tab) {
        0 => CctvCatalogSource.library,
        1 => CctvCatalogSource.firstAnimationPark,
        _ => CctvCatalogSource.idiomStories,
      };
      widget.onSelectSource?.call(source);
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureActive());
    }
  }

  @override
  void didUpdateWidget(covariant _CatalogFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entries != widget.entries) {
      _errors.clear();
      _resolving.clear();
      // 切换来源后回到同一来源时，尽量停在上次看到的那一期；
      // 看过但已被过滤掉的条目则回到第一页。
      var target = 0;
      final remembered = _lastPageUrls[widget.source];
      if (remembered != null) {
        final matched = widget.entries.indexWhere(
          (entry) => entry.pageUrl == remembered,
        );
        if (matched >= 0) target = matched;
      }
      _index = target;
      _overlayOpen = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_controller.hasClients) {
          _controller.jumpTo(
            target * _controller.position.viewportDimension,
          );
        }
        _ensureActive();
      });
    }
  }

  Future<void> _ensureActive() async {
    if (!mounted || widget.entries.isEmpty || _resolving.isNotEmpty) return;
    final safeIndex = math.max(0, math.min(_index, widget.entries.length - 1));
    final entry = widget.entries[safeIndex];
    if (_media.containsKey(entry.pageUrl) ||
        _errors.containsKey(entry.pageUrl) ||
        _resolving.contains(entry.pageUrl)) {
      return;
    }
    setState(() => _resolving.add(entry.pageUrl));
    try {
      final media = await _resolveMedia(entry);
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
    } finally {
      if (mounted) {
        // 解析期间如果已经滑到别的条目，这里补一次，避免新页面一直停在占位图。
        WidgetsBinding.instance.addPostFrameCallback((_) => _ensureActive());
      }
    }
  }

  /// 目录条目只对应列表里的一个视频：如果条目是专辑页，则播放它的第一集，
  /// 合集本身留给底部“合集”入口，不再把整季剧集平铺进主列表。
  Future<_EntryMedia?> _resolveMedia(CctvCatalogEntry entry) =>
      _resolveEntryMedia(widget.resolver, entry);

  void _retry(CctvCatalogEntry entry) {
    setState(() => _errors.remove(entry.pageUrl));
    _ensureActive();
  }

  /// 点合集直接进入合集播放页，从当前正在看的这一集开始，
  /// 页内上下滑动切换下一集。
  Future<void> _openCollection(_EntryMedia media) async {
    final collection = media.collection;
    if (collection == null) return;
    setState(() => _overlayOpen = true);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeContext) => _CollectionPlayer(
          resolver: widget.resolver,
          favorites: widget.favorites,
          collection: collection,
          initialIndex: media.episodeIndex,
          initialVideo: media.video,
        ),
      ),
    );
    if (mounted) setState(() => _overlayOpen = false);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _controller.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasContent = widget.entries.isNotEmpty;
    return PopScope(
      canPop: _tab == 0 && !_searchOpen,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_searchOpen) {
          setState(() => _searchOpen = false);
        } else if (_tab != 0) {
          _tabs.animateTo(0);
        }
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
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(46),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white54,
                labelStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
                unselectedLabelStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
                indicatorColor: _accent,
                indicatorWeight: 2.5,
                indicatorSize: TabBarIndicatorSize.label,
                dividerColor: Colors.transparent,
                overlayColor: const WidgetStatePropertyAll(Colors.white10),
                tabs: const [
                  Tab(text: '首页'),
                  Tab(text: '第一动画乐园'),
                  Tab(text: '成语故事'),
                  Tab(text: '片库'),
                  Tab(text: '收藏'),
                ],
              ),
            ),
          ),
        ),
        body: Stack(
          children: [
            Offstage(
              offstage: !_feedVisible,
              child: hasContent
                  ? PageView.builder(
                      controller: _controller,
                      scrollDirection: Axis.vertical,
                      physics: const PageScrollPhysics(),
                      itemCount: widget.entries.length,
                      onPageChanged: (index) {
                        setState(() => _index = index);
                        _lastPageUrls[widget.source] =
                            widget.entries[index].pageUrl;
                        _ensureActive();
                      },
                      itemBuilder: (context, index) {
                        final entry = widget.entries[index];
                        final media = _media[entry.pageUrl];
                        return _FeedPageView(
                          entry: entry,
                          media: media,
                          favorites: widget.favorites,
                          active:
                              index == _index && !_overlayOpen && _feedVisible,
                          loading: _resolving.contains(entry.pageUrl),
                          error: media == null ? _errors[entry.pageUrl] : null,
                          onRetry: () => _retry(entry),
                          onOpenCollection: media?.collection == null
                              ? null
                              : () => _openCollection(media!),
                        );
                      },
                    )
                  : _FeedStatus(
                      loading: widget.loading,
                      error: widget.error,
                      onRetry: widget.onRetry,
                    ),
            ),
            Offstage(
              offstage: _tab != _libraryTab,
              child: _LibraryBrowser(
                resolver: widget.resolver,
                favorites: widget.favorites,
                active: _tab == _libraryTab,
              ),
            ),
            Offstage(
              offstage: _tab != _favoritesTab,
              child: _FavoritesView(
                resolver: widget.resolver,
                favorites: widget.favorites,
              ),
            ),
            if (_feedVisible && _searchOpen && widget.onSearchChanged != null)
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

/// 片库（tv.cctv.com/yxg/dhp）的选片页：支持按类型、地区、首字母筛选，
/// 结果以海报墙展示，滚动到底自动加载下一页；点剧集直接进入合集播放页。
class _LibraryBrowser extends StatefulWidget {
  const _LibraryBrowser({
    required this.resolver,
    required this.favorites,
    required this.active,
  });

  final CctvResolver resolver;
  final FavoritesStore favorites;

  /// 页签是否在前台：首次切到片库时才请求数据，避免启动即发请求。
  final bool active;

  @override
  State<_LibraryBrowser> createState() => _LibraryBrowserState();
}

class _LibraryBrowserState extends State<_LibraryBrowser> {
  static const _types = [
    '',
    '亲子',
    '搞笑',
    '冒险',
    '动作',
    '宠物',
    '体育',
    '益智',
    '历史',
    '教育',
    '校园',
    '言情',
    '武侠',
    '经典',
    '未来',
    '古代',
    '神话',
    '真人',
    '励志',
    '热血',
    '奇幻',
    '童话',
    '剧情',
    '夺宝',
    '其他',
  ];
  static const _areas = ['', '内地（大陆）', '港澳台', '欧美'];
  static const _letters = [
    '',
    'A',
    'B',
    'C',
    'D',
    'E',
    'F',
    'G',
    'H',
    'I',
    'J',
    'K',
    'L',
    'M',
    'N',
    'O',
    'P',
    'Q',
    'R',
    'S',
    'T',
    'U',
    'V',
    'W',
    'X',
    'Y',
    'Z',
  ];

  final _scroll = ScrollController();
  final _entries = <CctvCatalogEntry>[];
  final _opening = <String>{};
  String _type = '';
  String _area = '';
  String _letter = '';
  int _page = 0;
  int _total = 0;
  int _requestId = 0;
  bool _loading = false;
  bool _loadingMore = false;
  bool _loadedOnce = false;
  String? _error;

  bool get _hasMore => _entries.length < _total;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    if (widget.active) _refresh();
  }

  @override
  void didUpdateWidget(covariant _LibraryBrowser oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active && !_loadedOnce) _refresh();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - 400) {
      _loadMore();
    }
  }

  Future<void> _refresh() async {
    final requestId = ++_requestId;
    setState(() {
      _entries.clear();
      _page = 0;
      _total = 0;
      _error = null;
      _loading = true;
      _loadingMore = false;
    });
    try {
      final result = await widget.resolver.fetchAnimationAlbums(
        type: _type,
        area: _area,
        letter: _letter,
      );
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _entries.addAll(result.entries);
        _total = result.total;
        _page = 1;
        _loading = false;
        _loadedOnce = true;
      });
    } on CctvException catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _loading = false;
        _loadedOnce = true;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _loading = false;
        _loadedOnce = true;
        _error = '片库加载失败，请检查网络后重试。';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    final requestId = _requestId;
    final nextPage = _page + 1;
    setState(() => _loadingMore = true);
    try {
      final result = await widget.resolver.fetchAnimationAlbums(
        type: _type,
        area: _area,
        letter: _letter,
        page: nextPage,
      );
      if (!mounted || requestId != _requestId) return;
      setState(() {
        for (final entry in result.entries) {
          if (_entries.every((item) => item.pageUrl != entry.pageUrl)) {
            _entries.add(entry);
          }
        }
        _total = result.total;
        _page = nextPage;
        _loadingMore = false;
        if (result.entries.isEmpty) _total = _entries.length;
      });
    } catch (_) {
      if (!mounted || requestId != _requestId) return;
      setState(() => _loadingMore = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('加载下一页失败，请稍后重试。')));
    }
  }

  void _applyFilter({String? type, String? area, String? letter}) {
    if (type != null) _type = type;
    if (area != null) _area = area;
    if (letter != null) _letter = letter;
    _refresh();
  }

  Future<void> _open(CctvCatalogEntry entry) async {
    if (_opening.contains(entry.pageUrl)) return;
    setState(() => _opening.add(entry.pageUrl));
    try {
      final media = await _resolveEntryMedia(widget.resolver, entry);
      if (!mounted) return;
      if (media == null) {
        throw const CctvException('这个剧集暂时无法播放，可能已下线。');
      }
      final collection = media.collection;
      if (collection != null) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (routeContext) => _CollectionPlayer(
              resolver: widget.resolver,
              favorites: widget.favorites,
              collection: collection,
              initialIndex: media.episodeIndex,
              initialVideo: media.video,
            ),
          ),
        );
      } else {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (routeContext) => _SingleVideoPage(
              favorites: widget.favorites,
              video: media.video,
              title: entry.title,
              seriesTitle: entry.title,
              coverUrl: entry.coverUrl,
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
      if (mounted) setState(() => _opening.remove(entry.pageUrl));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _FilterRow(
          label: '类型',
          options: _types,
          value: _type,
          onSelected: (value) => _applyFilter(type: value),
        ),
        _FilterRow(
          label: '地区',
          options: _areas,
          value: _area,
          onSelected: (value) => _applyFilter(area: value),
        ),
        _FilterRow(
          label: '首字母',
          options: _letters,
          value: _letter,
          onSelected: (value) => _applyFilter(letter: value),
        ),
        const Divider(height: 1, thickness: 1, color: Colors.white10),
        Expanded(child: _buildResults()),
      ],
    );
  }

  Widget _buildResults() {
    if (!_loadedOnce && !_loading) {
      return const SizedBox.shrink();
    }
    if (_loading) {
      return const Center(
          child: CircularProgressIndicator(color: Colors.white));
    }
    if (_error != null && _entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off, size: 46, color: Colors.white70),
              const SizedBox(height: 14),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _refresh,
                icon: const Icon(Icons.refresh),
                label: const Text('重新加载'),
              ),
            ],
          ),
        ),
      );
    }
    if (_loadedOnce && _entries.isEmpty) {
      return const Center(child: Text('没有找到匹配的剧集，换个筛选条件试试。'));
    }
    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.92,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final entry = _entries[index];
                return _AlbumCard(
                  entry: entry,
                  opening: _opening.contains(entry.pageUrl),
                  onTap: () => _open(entry),
                );
              },
              childCount: _entries.length,
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            child: Center(
              child: _loadingMore
                  ? const SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white70,
                      ),
                    )
                  : Text(
                      _hasMore ? '' : '已加载全部 ${_entries.length} 部动画',
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 12,
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 一行横向滚动的筛选选项。
class _FilterRow extends StatelessWidget {
  const _FilterRow({
    required this.label,
    required this.options,
    required this.value,
    required this.onSelected,
  });

  final String label;
  final List<String> options;
  final String value;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      child: Row(
        children: [
          SizedBox(
            width: 58,
            child: Padding(
              padding: const EdgeInsets.only(left: 14),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.5),
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(right: 8),
              children: [
                for (final option in options)
                  _FilterChip(
                    label: option.isEmpty ? '全部' : option,
                    selected: option == value,
                    onTap: () => onSelected(option),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 3),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? _accent.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? _accent : Colors.transparent,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              color: selected ? _accent : Colors.white70,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

/// 选片页里的一个剧集海报卡片。
class _AlbumCard extends StatelessWidget {
  const _AlbumCard({
    required this.entry,
    required this.opening,
    required this.onTap,
  });

  final CctvCatalogEntry entry;
  final bool opening;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final description = entry.description?.trim() ?? '';
    return Material(
      color: _panel,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: opening ? null : onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 10,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (entry.coverUrl != null)
                    Image.network(
                      entry.coverUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) =>
                          const ColoredBox(color: Color(0xFF20232A)),
                    )
                  else
                    const ColoredBox(color: Color(0xFF20232A)),
                  if (opening)
                    const ColoredBox(
                      color: Colors.black54,
                      child: Center(
                        child: SizedBox.square(
                          dimension: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(9, 7, 9, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                      ),
                    ),
                    if (description.isNotEmpty) ...[
                      const Spacer(),
                      Text(
                        description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.45),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeedPageView extends StatelessWidget {
  const _FeedPageView({
    required this.entry,
    required this.media,
    required this.favorites,
    required this.active,
    required this.loading,
    required this.error,
    required this.onRetry,
    required this.onOpenCollection,
  });

  final CctvCatalogEntry entry;
  final _EntryMedia? media;
  final FavoritesStore favorites;
  final bool active;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback? onOpenCollection;

  FavoriteItem _favoriteItem(_EntryMedia current) {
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
      episodeTitle: _episodeLabel(collection.episodes[index], index),
      savedAt: now,
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = media;
    if (current == null) {
      return _VideoPlaceholder(
        title: entry.title,
        seriesTitle: '',
        coverUrl: entry.coverUrl,
        loading: loading,
        error: error,
        onRetry: onRetry,
      );
    }
    final collection = current.collection;
    return _VideoPlayerView(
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
    );
  }
}

class _VideoPlaceholder extends StatelessWidget {
  const _VideoPlaceholder({
    required this.title,
    required this.seriesTitle,
    required this.coverUrl,
    required this.loading,
    required this.error,
    required this.onRetry,
  });

  final String title;
  final String seriesTitle;
  final String? coverUrl;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (coverUrl != null)
          Image.network(
            coverUrl!,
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
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28),
                          child: Text(
                            error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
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
                      color: _accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                if (seriesTitle.isNotEmpty) const SizedBox(height: 6),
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

/// 每个视频上次播放到的位置（毫秒），按 guid 记录。
/// 切换来源/标签会重建播放器组件，重建后据此从原位置继续而不是从头播放。
final Map<String, int> _videoResumePositions = {};

class _VideoPlayerView extends StatefulWidget {
  const _VideoPlayerView({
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
  });

  final CctvVideo video;
  final bool active;
  final String title;
  final String seriesTitle;
  final String? description;
  final String? episodeStatus;
  final _Collection? collection;
  final VoidCallback? onOpenCollection;
  final FavoritesStore? favorites;

  /// 当前画面要收藏的对象（单集视频或所在的合集）。
  final FavoriteItem Function()? buildFavorite;

  @override
  State<_VideoPlayerView> createState() => _VideoPlayerViewState();
}

class _VideoPlayerViewState extends State<_VideoPlayerView>
    with WidgetsBindingObserver {
  /// 最多记住多少个视频的续播位置。
  static const _maxResumeEntries = 100;

  late HlsVideoController _controller;
  bool _started = false;
  bool _wasPlaying = true;
  double? _dragValue;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = HlsVideoController(widget.video.hlsUrl)
      ..addListener(_syncResumePosition);
    if (widget.active) _start();
  }

  /// 播完即清空续播位置，下次从头开始；播放中则实时跟随最新进度，
  /// 这样进入合集页/返回列表时都能接着原位置继续。
  void _syncResumePosition() {
    final value = _controller.value;
    if (value.completed) {
      _videoResumePositions.remove(widget.video.guid);
      return;
    }
    if (!value.initialized || value.error != null) return;
    final ms = value.position.inMilliseconds;
    if (ms <= 0) return;
    _videoResumePositions[widget.video.guid] = ms;
    while (_videoResumePositions.length > _maxResumeEntries) {
      _videoResumePositions.remove(_videoResumePositions.keys.first);
    }
  }

  /// 组件销毁（切换来源/标签导致播放器重建）时再记一次最新进度，
  /// 重建后 [_start] 会回到这个位置继续播放。
  void _rememberPosition() => _syncResumePosition();

  /// 若之前记住过进度（例如刚从别的来源切回来），先跳回原位置再播放。
  Future<void> _seekToRememberedPosition() async {
    if (!mounted) return;
    final remembered = _videoResumePositions[widget.video.guid];
    if (remembered == null || remembered < 3000) return;
    final durationMs = _controller.value.duration.inMilliseconds;
    if (durationMs <= 0) return;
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
      return;
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if (_controller.value.isPlaying) {
        _wasPlaying = true;
        _controller.pause();
      }
    }
  }

  @override
  void didUpdateWidget(covariant _VideoPlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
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
    } else if (_started) {
      _wasPlaying = _controller.value.isPlaying;
      _controller.pause();
    }
  }

  /// 重新回到前台（例如从合集播放页返回）时，如果同名视频在别处
  /// 已经播到更远的进度，就接着那边的位置继续，保证两个页面一致。
  void _resumeFromSharedPosition() {
    final remembered = _videoResumePositions[widget.video.guid];
    if (remembered == null) return;
    if (_controller.value.duration.inMilliseconds <= 0) return;
    final diff = (remembered - _controller.value.position.inMilliseconds).abs();
    if (diff < 3000) return;
    _controller.seekTo(Duration(milliseconds: remembered));
  }

  Future<void> _start() async {
    _started = true;
    await _controller.initialize();
    await _seekToRememberedPosition();
  }

  Future<void> _restart() async {
    await _controller.dispose();
    if (!mounted) return;
    _controller = HlsVideoController(widget.video.hlsUrl)
      ..addListener(_syncResumePosition);
    _started = true;
    _wasPlaying = true;
    await _controller.initialize();
    await _seekToRememberedPosition();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _rememberPosition();
    _controller.removeListener(_syncResumePosition);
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
                            color: _accent,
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
                            color: Colors.white.withValues(alpha: 0.65),
                            fontSize: 12,
                          ),
                        ),
                      ],
                      if (widget.collection != null &&
                          widget.onOpenCollection != null) ...[
                        const SizedBox(height: 10),
                        _CollectionBar(
                          title: widget.collection!.title,
                          count: widget.collection!.episodes.length,
                          onTap: widget.onOpenCollection!,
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
                          Text(
                            '${_formatDuration(value.position)} / ${_formatDuration(value.duration)}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                          const Spacer(),
                          if (widget.favorites != null &&
                              widget.buildFavorite != null)
                            _FavoriteToggle(
                              favorites: widget.favorites!,
                              buildItem: widget.buildFavorite!,
                            ),
                          if (widget.episodeStatus != null)
                            Text(
                              widget.episodeStatus!,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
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
}

/// 播放器里的收藏星标：收藏当前视频或当前所在的合集。
class _FavoriteToggle extends StatelessWidget {
  const _FavoriteToggle({required this.favorites, required this.buildItem});

  final FavoritesStore favorites;
  final FavoriteItem Function() buildItem;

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
            color: saved ? _accent : Colors.white,
          ),
        );
      },
    );
  }
}

/// 主列表底部的合集入口，点开进入合集剧集列表。
class _CollectionBar extends StatelessWidget {
  const _CollectionBar({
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
                color: _accent,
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

class _EpisodeRange {
  const _EpisodeRange(this.start, this.end);

  /// 0 基，包含两端。
  final int start;
  final int end;

  String get label => '${start + 1}-${end + 1}';
}

Future<int?> _showCollectionSheet({
  required BuildContext context,
  required _Collection collection,
  required int currentIndex,
  required FavoritesStore favorites,
}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black54,
    builder: (sheetContext) {
      return _CollectionSheet(
        collection: collection,
        currentIndex: currentIndex,
        favorites: favorites,
      );
    },
  );
}

class _CollectionSheet extends StatefulWidget {
  const _CollectionSheet({
    required this.collection,
    required this.currentIndex,
    required this.favorites,
  });

  final _Collection collection;
  final int currentIndex;
  final FavoritesStore favorites;

  @override
  State<_CollectionSheet> createState() => _CollectionSheetState();
}

class _CollectionSheetState extends State<_CollectionSheet> {
  static const _rowExtent = 76.0;

  late final List<_EpisodeRange> _ranges;
  late final ScrollController _listController;
  final _chipKeys = <int, GlobalKey>{};
  late int _rangeIndex;
  bool _shared = false;

  @override
  void initState() {
    super.initState();
    _ranges = _buildRanges(widget.collection.episodes.length);
    final initial = widget.currentIndex ~/ _episodesPerRange;
    _rangeIndex = math.max(0, math.min(initial, _ranges.length - 1));
    _listController = ScrollController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealChip(_rangeIndex);
      _scrollToListCurrent();
    });
  }

  List<_EpisodeRange> _buildRanges(int total) {
    if (total <= 0) return const [_EpisodeRange(0, 0)];
    final ranges = <_EpisodeRange>[];
    for (var start = 0; start < total; start += _episodesPerRange) {
      ranges.add(
        _EpisodeRange(start, math.min(start + _episodesPerRange, total) - 1),
      );
    }
    return ranges;
  }

  void _revealChip(int index) {
    final chipContext = _chipKeys[index]?.currentContext;
    if (chipContext == null) return;
    Scrollable.ensureVisible(
      chipContext,
      alignment: 0.5,
      duration: const Duration(milliseconds: 200),
    );
  }

  void _scrollToListCurrent() {
    if (!_listController.hasClients) return;
    final range = _ranges[_rangeIndex];
    if (widget.currentIndex < range.start || widget.currentIndex > range.end) {
      return;
    }
    final offset = (widget.currentIndex - range.start) * _rowExtent;
    _listController.jumpTo(
      offset.clamp(0.0, _listController.position.maxScrollExtent),
    );
  }

  void _selectRange(int index) {
    setState(() => _rangeIndex = index);
    _revealChip(index);
    if (_listController.hasClients) {
      _listController.jumpTo(0);
    }
  }

  Future<void> _share() async {
    await Clipboard.setData(ClipboardData(text: widget.collection.pageUrl));
    if (!mounted) return;
    setState(() => _shared = true);
  }

  Future<void> _toggleFavorite() async {
    final episodes = widget.collection.episodes;
    final index = episodes.isEmpty
        ? 0
        : widget.currentIndex.clamp(0, episodes.length - 1);
    await widget.favorites.toggle(
      FavoriteItem(
        pageUrl: widget.collection.pageUrl,
        title: widget.collection.title,
        coverUrl: widget.collection.coverUrl,
        isCollection: true,
        episodeIndex: index,
        episodePageUrl: episodes.isEmpty ? null : episodes[index].pageUrl,
        episodeTitle:
            episodes.isEmpty ? null : _episodeLabel(episodes[index], index),
        savedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  @override
  void dispose() {
    _listController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final episodes = widget.collection.episodes;
    final range = _ranges[_rangeIndex];
    final playing = widget.currentIndex;
    final height = MediaQuery.sizeOf(context).height * 0.82;
    return Container(
      height: height,
      decoration: const BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 8),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 8, 4),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.video_collection_outlined,
                    size: 20,
                    color: _accent,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.collection.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '共 ${episodes.length} 集 · 第 ${playing + 1} 集正在播放',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.5),
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(
                    Icons.close,
                    color: Colors.white.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 42,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  for (var index = 0; index < _ranges.length; index++)
                    Padding(
                      padding: EdgeInsets.only(
                        right: index == _ranges.length - 1 ? 0 : 8,
                      ),
                      child: _RangeChip(
                        key: _chipKeys.putIfAbsent(index, GlobalKey.new),
                        label: _ranges[index].label,
                        selected: index == _rangeIndex,
                        onTap: () => _selectRange(index),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              controller: _listController,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: range.end - range.start + 1,
              itemExtent: _rowExtent,
              itemBuilder: (context, offset) {
                final index = range.start + offset;
                return _EpisodeRow(
                  episode: episodes[index],
                  index: index,
                  playing: index == playing,
                  onTap: () => Navigator.of(context).pop(index),
                );
              },
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: _SheetAction(
                      icon: _shared ? Icons.check : Icons.ios_share,
                      label: _shared ? '已复制链接' : '分享合集',
                      onTap: _share,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ListenableBuilder(
                      listenable: widget.favorites,
                      builder: (context, _) {
                        final favorite = widget.favorites.contains(
                          widget.collection.pageUrl,
                        );
                        return _SheetAction(
                          icon: favorite ? Icons.star : Icons.star_border,
                          label: favorite ? '已收藏' : '收藏合集',
                          highlighted: favorite,
                          onTap: _toggleFavorite,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RangeChip extends StatelessWidget {
  const _RangeChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? Colors.white : Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(9),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.black : Colors.white70,
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    required this.episode,
    required this.index,
    required this.playing,
    required this.onTap,
  });

  final CctvEpisode episode;
  final int index;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: SizedBox(
                width: 62,
                height: 50,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (episode.coverUrl != null)
                      Image.network(
                        episode.coverUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) =>
                            const ColoredBox(color: Colors.white10),
                      )
                    else
                      const ColoredBox(color: Colors.white10),
                    if (playing)
                      ColoredBox(color: Colors.black.withValues(alpha: 0.45)),
                    if (playing)
                      const Center(
                        child: Icon(
                          Icons.equalizer_rounded,
                          size: 22,
                          color: _accent,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    _episodeLabel(episode, index),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      height: 1.3,
                      fontWeight: playing ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    playing ? '正在播放' : '合集第 ${index + 1} 集',
                    style: TextStyle(
                      color: playing
                          ? _accent
                          : Colors.white.withValues(alpha: 0.4),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.play_circle_outline,
              size: 20,
              color: Colors.white.withValues(alpha: 0.35),
            ),
            const SizedBox(width: 2),
          ],
        ),
      ),
    );
  }
}

class _SheetAction extends StatelessWidget {
  const _SheetAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: highlighted
          ? _accent.withValues(alpha: 0.18)
          : Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(11),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: highlighted ? _accent : Colors.white),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: highlighted ? _accent : Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 收藏夹：点开收藏的视频或合集直接播放，合集从上次看到的剧集继续。
class _FavoritesView extends StatefulWidget {
  const _FavoritesView({required this.resolver, required this.favorites});

  final CctvResolver resolver;
  final FavoritesStore favorites;

  @override
  State<_FavoritesView> createState() => _FavoritesViewState();
}

class _FavoritesViewState extends State<_FavoritesView> {
  final _opening = <String>{};

  Future<void> _open(FavoriteItem item) async {
    if (_opening.contains(item.pageUrl)) return;
    setState(() => _opening.add(item.pageUrl));
    try {
      final page = await widget.resolver.resolvePage(item.pageUrl);
      if (!mounted) return;
      var video = page.video;
      var episodes = page.episodes;
      if (video == null && episodes.isNotEmpty) {
        final fallback = await widget.resolver.resolvePage(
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
        final collection = _Collection(
          title: item.title,
          pageUrl: item.pageUrl,
          coverUrl: item.coverUrl ?? page.coverUrl,
          episodes: episodes,
        );
        final initialIndex = _initialIndex(item, collection, selectedVideo);
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (routeContext) => _CollectionPlayer(
              resolver: widget.resolver,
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
            builder: (routeContext) => _SingleVideoPage(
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
    _Collection collection,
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
            return _FavoriteTile(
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

class _FavoriteTile extends StatelessWidget {
  const _FavoriteTile({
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
      color: _panel,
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
                    color: _accent,
                  ),
                )
              else
                IconButton(
                  tooltip: '取消收藏',
                  onPressed: onRemove,
                  icon: const Icon(Icons.star, color: _accent, size: 22),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 单个视频的播放页（从收藏夹打开，或没有合集可切换时使用）。
class _SingleVideoPage extends StatelessWidget {
  const _SingleVideoPage({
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
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          _VideoPlayerView(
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
          Positioned(
            top: 0,
            left: 0,
            right: 0,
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
        ],
      ),
    );
  }
}

/// 合集播放页：上下滑动只在这一季剧集之间切换。
class _CollectionPlayer extends StatefulWidget {
  const _CollectionPlayer({
    required this.resolver,
    required this.favorites,
    required this.collection,
    required this.initialIndex,
    this.initialVideo,
  });

  final CctvResolver resolver;
  final FavoritesStore favorites;
  final _Collection collection;
  final int initialIndex;
  final CctvVideo? initialVideo;

  @override
  State<_CollectionPlayer> createState() => _CollectionPlayerState();
}

class _CollectionPlayerState extends State<_CollectionPlayer> {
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
      episodeTitle: _episodeLabel(episodes[index], index),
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
      final page = await widget.resolver.resolvePage(url);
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

  Future<void> _openCollection(int index) async {
    setState(() => _sheetOpen = true);
    final selection = await _showCollectionSheet(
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
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          PageView.builder(
            controller: _controller,
            scrollDirection: Axis.vertical,
            physics: const PageScrollPhysics(),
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
                return _VideoPlaceholder(
                  title: _episodeLabel(episode, index),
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
              return _VideoPlayerView(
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
                buildFavorite: () => FavoriteItem(
                  pageUrl: widget.collection.pageUrl,
                  title: widget.collection.title,
                  coverUrl: widget.collection.coverUrl ?? episode.coverUrl,
                  isCollection: true,
                  episodeIndex: index,
                  episodePageUrl: episode.pageUrl,
                  episodeTitle: _episodeLabel(episode, index),
                  savedAt: DateTime.now().millisecondsSinceEpoch,
                ),
              );
            },
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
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
        ],
      ),
    );
  }
}

String _episodeLabel(CctvEpisode episode, int index) {
  final title = episode.title.trim();
  final numbered = RegExp(r'^第\s*[0-9一二三四五六七八九十百千零两]+\s*集').hasMatch(title);
  if (numbered) return title;
  return '第 ${index + 1} 集 | $title';
}

String _formatDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}
