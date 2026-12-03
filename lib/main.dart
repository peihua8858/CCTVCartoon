import 'dart:math' as math;

import 'package:cctv_animation/cctv_resolver.dart';
import 'package:cctv_animation/favorites.dart';
import 'package:cctv_animation/hls_player.dart';
import 'package:cctv_animation/media.dart';
import 'package:cctv_animation/probe.dart';
import 'package:cctv_animation/source_ui.dart';
import 'package:cctv_animation/sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _accent = Color(0xFF7FD4EA);
const _panel = Color(0xFF16181C);
const _episodesPerRange = 20;

void main() {
  runApp(const CctvAnimationApp());
}

class CctvAnimationApp extends StatelessWidget {
  const CctvAnimationApp({
    super.key,
    this.resolver,
    this.favorites,
    this.sources,
    this.prober,
  });

  final CctvResolver? resolver;
  final FavoritesStore? favorites;
  final SourceStore? sources;
  final SourceProber? prober;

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
      home: HomePage(
        resolver: resolver,
        favorites: favorites,
        sources: sources,
        prober: prober,
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.resolver,
    this.favorites,
    this.sources,
    this.prober,
  });

  final CctvResolver? resolver;
  final FavoritesStore? favorites;
  final SourceStore? sources;
  final SourceProber? prober;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final CctvResolver _resolver;
  late final MediaService _media;
  late final FavoritesStore _favorites;
  late final SourceStore _sources;
  bool _ownsFavorites = false;
  bool _ownsSources = false;
  final _linkController = TextEditingController();
  final Map<String, List<CctvCatalogEntry>> _entriesByTab = {};
  final Map<String, String?> _errorsByTab = {};
  final Map<String, bool> _loadingByTab = {};
  final Map<String, int> _requestIds = {};
  final Set<String> _autoProbedTabs = {};
  String _activeTabId = 't_home';
  String _catalogQuery = '';
  bool _openingLink = false;

  @override
  void initState() {
    super.initState();
    _resolver = widget.resolver ?? CctvResolver();
    _media = MediaService(cctv: _resolver, prober: widget.prober);
    _ownsFavorites = widget.favorites == null;
    _favorites = widget.favorites ?? FavoritesStore();
    _favorites.load();
    _ownsSources = widget.sources == null;
    _sources = widget.sources ?? SourceStore();
    _sources.load().then((_) {
      if (mounted) _ensureActiveTabData();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureActiveTabData());
  }

  TabConfig? get _activeTab {
    final tabs = _sources.visibleTabs;
    if (tabs.isEmpty) return null;
    for (final tab in tabs) {
      if (tab.id == _activeTabId) return tab;
    }
    return tabs.first;
  }

  void _ensureActiveTabData() {
    if (!mounted) return;
    final tab = _activeTab;
    if (tab == null) return;
    if (tab.id != _activeTabId) {
      setState(() => _activeTabId = tab.id);
    }
    _ensureTabData(tab);
  }

  void _ensureTabData(TabConfig tab) {
    if (tab.isCustom) {
      final record = _sources.sourceById(tab.sourceId);
      if (record != null &&
          record.items.isEmpty &&
          record.probedAt == 0 &&
          !(_loadingByTab[tab.id] ?? false) &&
          _autoProbedTabs.add(tab.id)) {
        _probeCustomSource(tab, silent: true);
      }
      return;
    }
    switch (tab.builtin) {
      case BuiltinTab.home:
        if (_sources.selectedHomeSource != null) return;
        _loadBuiltinTab(tab, CctvCatalogSource.library);
      case BuiltinTab.animation:
        _loadBuiltinTab(tab, CctvCatalogSource.firstAnimationPark);
      case BuiltinTab.idiom:
        _loadBuiltinTab(tab, CctvCatalogSource.idiomStories);
      case BuiltinTab.library:
      case BuiltinTab.favorites:
      case null:
        break;
    }
  }

  Future<void> _loadBuiltinTab(TabConfig tab, CctvCatalogSource source) async {
    if (_loadingByTab[tab.id] == true) return;
    if (_entriesByTab[tab.id]?.isNotEmpty ?? false) return;
    // 失败或加载过空结果后不自动重试，等用户点“重新加载”。
    if (_errorsByTab[tab.id] != null) return;
    if ((_requestIds[tab.id] ?? 0) > 0) return;
    final requestId = (_requestIds[tab.id] ?? 0) + 1;
    _requestIds[tab.id] = requestId;
    setState(() {
      _loadingByTab[tab.id] = true;
      _errorsByTab[tab.id] = null;
    });
    try {
      final entries = await _resolver.fetchCatalog(source: source);
      if (!mounted || requestId != _requestIds[tab.id]) return;
      setState(() {
        _entriesByTab[tab.id] = entries;
        _loadingByTab[tab.id] = false;
      });
    } catch (_) {
      if (!mounted || requestId != _requestIds[tab.id]) return;
      setState(() {
        _loadingByTab[tab.id] = false;
        _errorsByTab[tab.id] = tab.isHome
            ? '央视官网目录读取失败，请检查网络后重试。'
            : '这个页签的目录读取失败，请检查网络后重试。';
      });
    }
  }

  Future<void> _probeCustomSource(TabConfig tab, {bool silent = false}) async {
    final record = _sources.sourceById(tab.sourceId);
    if (record == null || _loadingByTab[tab.id] == true) return;
    setState(() {
      _loadingByTab[tab.id] = true;
      _errorsByTab[tab.id] = null;
    });
    try {
      final result = await _media.prober.probe(record.url);
      await _sources.updateSnapshot(
        record.id,
        items: result.items,
        kind: result.kind.sourceKind,
        name: record.name,
        warnings: result.warnings,
      );
      if (!mounted) return;
      setState(() => _loadingByTab[tab.id] = false);
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已更新 ${result.items.length} 条内容')),
        );
      }
    } on ProbeException catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingByTab[tab.id] = false;
        _errorsByTab[tab.id] =
            '${error.message}${error.hint == null ? '' : '\n${error.hint}'}';
      });
      if (!silent) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingByTab[tab.id] = false;
        _errorsByTab[tab.id] = '读取数据源失败，请检查网络后重试。';
      });
    }
  }

  void _selectTab(String id) {
    if (_activeTabId == id) {
      _ensureActiveTabData();
      return;
    }
    setState(() {
      _activeTabId = id;
      _catalogQuery = '';
    });
    _ensureActiveTabData();
  }

  Future<void> _selectHomeSource(String? sourceId) async {
    await _sources.setHomeSource(sourceId);
    if (!mounted) return;
    _ensureActiveTabData();
  }

  void _retryTab(TabConfig tab) {
    if (tab.isCustom) {
      _errorsByTab.remove(tab.id);
      _probeCustomSource(tab);
      return;
    }
    setState(() {
      _entriesByTab.remove(tab.id);
      _errorsByTab.remove(tab.id);
      _requestIds.remove(tab.id);
    });
    _ensureTabData(tab);
  }

  List<CctvCatalogEntry> _entriesFor(TabConfig tab) {
    if (tab.isCustom) {
      final record = _sources.sourceById(tab.sourceId);
      return record?.items.map((item) => item.toEntry()).toList() ?? const [];
    }
    if (tab.isHome) {
      final selected = _sources.selectedHomeSource;
      if (selected != null) {
        return selected.items.map((item) => item.toEntry()).toList();
      }
    }
    return _entriesByTab[tab.id] ?? const [];
  }

  List<CctvCatalogEntry> _visibleEntries(TabConfig tab) {
    final entries = _entriesFor(tab);
    final query = _catalogQuery.trim().toLowerCase();
    if (query.isEmpty) return entries;
    return entries.where((entry) {
      return entry.title.toLowerCase().contains(query) ||
          (entry.description?.toLowerCase().contains(query) ?? false);
    }).toList();
  }

  bool _loadingFor(TabConfig tab) {
    if (tab.isCustom) return _loadingByTab[tab.id] ?? false;
    if (tab.isHome && _sources.selectedHomeSource != null) return false;
    return _loadingByTab[tab.id] ?? false;
  }

  String? _errorFor(TabConfig tab) {
    if (tab.isCustom) {
      final record = _sources.sourceById(tab.sourceId);
      if (record == null) return '数据源已被删除。';
      final error = _errorsByTab[tab.id];
      if (record.items.isNotEmpty) return null;
      if ((_loadingByTab[tab.id] ?? false)) return null;
      return error ?? '这个数据源还没有探测到内容，点重新加载再试一次。';
    }
    if (tab.isHome && _sources.selectedHomeSource != null) return null;
    return _errorsByTab[tab.id];
  }

  String get _homeSourceLabel =>
      _sources.selectedHomeSource?.name ?? CctvCatalogSource.library.label;

  Future<void> _openLink([String? value]) async {
    final link = (value ?? _linkController.text).trim();
    if (link.isEmpty || _openingLink) return;
    FocusScope.of(context).unfocus();
    setState(() => _openingLink = true);
    try {
      final page = await _media.resolvePage(link);
      if (!mounted) return;
      Navigator.of(context).pop();
      await _playResolvedPage(page);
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

  Future<void> _playResolvedPage(CctvPage page) async {
    var video = page.video;
    var episodes = page.episodes;
    if (video == null && episodes.isNotEmpty) {
      final fallback = await _media.resolvePage(episodes.first.pageUrl);
      video = fallback.video;
      if (fallback.episodes.length > 1) episodes = fallback.episodes;
    }
    if (!mounted) return;
    final selectedVideo = video;
    if (selectedVideo == null) {
      throw const CctvException('这个页面没有找到可播放的视频。');
    }
    if (episodes.length > 1) {
      final collection = _Collection(
        title: page.title,
        pageUrl: page.pageUrl,
        coverUrl: page.coverUrl ?? selectedVideo.coverUrl,
        episodes: episodes,
      );
      var initialIndex = episodes.indexWhere(
        (episode) => episode.pageUrl == selectedVideo.pageUrl,
      );
      if (initialIndex < 0) initialIndex = 0;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (routeContext) => _CollectionPlayer(
            media: _media,
            favorites: _favorites,
            collection: collection,
            initialIndex: initialIndex,
            initialVideo: initialIndex == 0 ? selectedVideo : null,
          ),
        ),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeContext) => _SingleVideoPage(
          favorites: _favorites,
          video: selectedVideo,
          title: selectedVideo.title,
          seriesTitle: page.title,
          coverUrl: page.coverUrl ?? selectedVideo.coverUrl,
        ),
      ),
    );
  }

  Future<void> _pasteLink() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || data?.text == null) return;
    _linkController.text = data!.text!.trim();
    setState(() {});
  }

  Future<void> _showHomeSourceSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: ListenableBuilder(
            listenable: _sources,
            builder: (context, _) {
              final sources = _sources.homeSources;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 18, 20, 8),
                    child: Text(
                      '首页来源',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.video_library_outlined),
                    title: Text(CctvCatalogSource.library.label),
                    subtitle: const Text('内置'),
                    trailing: _sources.selectedHomeSource == null
                        ? const Icon(Icons.check, color: _accent)
                        : null,
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      _selectHomeSource(null);
                    },
                  ),
                  for (final record in sources)
                    ListTile(
                      leading: const Icon(Icons.dynamic_feed_outlined),
                      title: Text(record.name),
                      subtitle: Text('${record.kind.label} · ${record.entryCount} 条'),
                      trailing: _sources.isHomeSelected(record.id)
                          ? const Icon(Icons.check, color: _accent)
                          : null,
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        _selectHomeSource(record.id);
                      },
                    ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: () {
                            Navigator.of(sheetContext).pop();
                            _openAddSource();
                          },
                          icon: const Icon(Icons.add),
                          label: const Text('添加数据源'),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            Navigator.of(sheetContext).pop();
                            _openSourceManager();
                          },
                          icon: const Icon(Icons.dataset_outlined),
                          label: const Text('管理数据源'),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            Navigator.of(sheetContext).pop();
                            _openTabManager();
                          },
                          icon: const Icon(Icons.tune),
                          label: const Text('管理页签'),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _openAddSource() async {
    final before = _sources.tabs.map((tab) => tab.id).toSet();
    final opened = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (routeContext) => AddSourcePage(
          store: _sources,
          prober: _media.prober,
        ),
      ),
    );
    if (!mounted) return;
    if (opened != null && _sources.tabById(opened) != null) {
      setState(() => _activeTabId = opened);
    } else {
      final created = _sources.tabs
          .where((tab) => tab.isCustom && !before.contains(tab.id))
          .toList();
      if (created.isNotEmpty) {
        setState(() => _activeTabId = created.last.id);
      }
    }
    _ensureActiveTabData();
  }

  Future<void> _openTabManager() async {
    final opened = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (routeContext) => TabManagerPage(
          store: _sources,
          prober: _media.prober,
        ),
      ),
    );
    if (!mounted) return;
    if (opened != null && _sources.tabById(opened) != null) {
      setState(() => _activeTabId = opened);
    }
    _ensureActiveTabData();
  }

  Future<void> _openSourceManager() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeContext) => SourceManagerPage(
          store: _sources,
          prober: _media.prober,
        ),
      ),
    );
    if (mounted) _ensureActiveTabData();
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
                '支持央视动画分集页、专辑页，以及 HTTPS .m3u8 / .mp4 地址。',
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
    _media.dispose();
    if (_ownsFavorites) _favorites.dispose();
    if (_ownsSources) _sources.dispose();
    _linkController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _sources,
      builder: (context, _) {
        final tabs = _sources.visibleTabs;
        if (tabs.isEmpty) {
          return const Scaffold(body: Center(child: Text('没有可用的页签')));
        }
        if (!tabs.any((tab) => tab.id == _activeTabId)) {
          _activeTabId = tabs.first.id;
        }
        final activeTab = tabs.firstWhere((tab) => tab.id == _activeTabId);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _ensureActiveTabData();
        });
        return _CatalogFeed(
          tabs: tabs,
          activeId: _activeTabId,
          onTabSelected: _selectTab,
          onTabLongPress: (_) => _openTabManager(),
          onAddTab: _openAddSource,
          onOpenHomeSource: _showHomeSourceSheet,
          homeSourceLabel: _homeSourceLabel,
          onOpenLink: _showLinkSheet,
          canSearch: _isFeedTab(activeTab),
          onSearchChanged: (value) => setState(() => _catalogQuery = value),
          buildTab: _buildTabContent,
        );
      },
    );
  }

  bool _isFeedTab(TabConfig tab) {
    if (tab.isCustom) return true;
    return tab.builtin == BuiltinTab.home ||
        tab.builtin == BuiltinTab.animation ||
        tab.builtin == BuiltinTab.idiom;
  }

  Widget _buildTabContent(BuildContext context, TabConfig tab) {
    final active = tab.id == _activeTabId;
    switch (tab.kind) {
      case TabKind.custom:
        return _CustomSourceTab(
          key: ValueKey(tab.id),
          tab: tab,
          record: _sources.sourceById(tab.sourceId),
          entries: _visibleEntries(tab),
          media: _media,
          favorites: _favorites,
          active: active,
          loading: _loadingByTab[tab.id] ?? false,
          error: _errorFor(tab),
          onRefresh: () => _retryTab(tab),
        );
      case TabKind.builtin:
        switch (tab.builtin) {
          case BuiltinTab.home:
          case BuiltinTab.animation:
          case BuiltinTab.idiom:
            return _FeedContent(
              key: ValueKey(tab.id),
              entries: _visibleEntries(tab),
              media: _media,
              favorites: _favorites,
              active: active,
              loading: _loadingFor(tab),
              error: _errorFor(tab),
              onRetry: () => _retryTab(tab),
              cacheKey: tab.id,
            );
          case BuiltinTab.library:
            return _LibraryBrowser(
              media: _media,
              favorites: _favorites,
              active: active,
            );
          case BuiltinTab.favorites:
            return _FavoritesView(media: _media, favorites: _favorites);
          case null:
            return const SizedBox.shrink();
        }
    }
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
    return video == null ? null : _EntryMedia(video: video);
  }
  final page = await service.resolvePage(entry.pageUrl);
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
  final firstPage = await service.resolvePage(page.episodes.first.pageUrl);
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
    required this.tabs,
    required this.activeId,
    required this.onTabSelected,
    required this.onTabLongPress,
    required this.onAddTab,
    required this.onOpenHomeSource,
    required this.homeSourceLabel,
    required this.onOpenLink,
    required this.canSearch,
    required this.onSearchChanged,
    required this.buildTab,
  });

  final List<TabConfig> tabs;
  final String activeId;
  final ValueChanged<String> onTabSelected;
  final ValueChanged<TabConfig> onTabLongPress;
  final VoidCallback onAddTab;
  final VoidCallback onOpenHomeSource;
  final String homeSourceLabel;
  final VoidCallback onOpenLink;
  final bool canSearch;
  final ValueChanged<String> onSearchChanged;
  final Widget Function(BuildContext context, TabConfig tab) buildTab;

  @override
  State<_CatalogFeed> createState() => _CatalogFeedState();
}

class _CatalogFeedState extends State<_CatalogFeed>
    with TickerProviderStateMixin {
  late TabController _tabs;
  final _searchController = TextEditingController();
  bool _searchOpen = false;

  int get _activeIndex {
    final index = widget.tabs.indexWhere((tab) => tab.id == widget.activeId);
    return index < 0 ? 0 : index;
  }

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: widget.tabs.length,
      vsync: this,
      initialIndex: _activeIndex,
    );
  }

  void _recreateController() {
    _tabs.dispose();
    _tabs = TabController(
      length: widget.tabs.length,
      vsync: this,
      initialIndex: _activeIndex,
    );
  }

  @override
  void didUpdateWidget(covariant _CatalogFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = widget.tabs.map((tab) => tab.id).toList();
    final oldIds = oldWidget.tabs.map((tab) => tab.id).toList();
    final changed = ids.length != oldIds.length ||
        Iterable.generate(ids.length).any((index) => ids[index] != oldIds[index]);
    if (changed) {
      _recreateController();
    } else if (oldWidget.activeId != widget.activeId) {
      final index = _activeIndex;
      if (_tabs.index != index) _tabs.index = index;
    }
  }

  void _onTap(int index) {
    if (index < 0 || index >= widget.tabs.length) return;
    if (_searchOpen) setState(() => _searchOpen = false);
    widget.onTabSelected(widget.tabs[index].id);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeTab = widget.tabs[_activeIndex];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        leading: const Icon(Icons.play_circle_outline),
        title: const Text(
          '央视动画',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          if (activeTab.isHome)
            TextButton.icon(
              onPressed: widget.onOpenHomeSource,
              icon: const Icon(Icons.swap_horiz, size: 18),
              label: const Text('来源'),
            ),
          IconButton(
            tooltip: '搜索',
            onPressed: widget.canSearch
                ? () => setState(() => _searchOpen = !_searchOpen)
                : null,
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
          child: SizedBox(
            height: 46,
            child: Row(
              children: [
                Expanded(
                  child: TabBar(
                    controller: _tabs,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    onTap: _onTap,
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
                    tabs: [
                      for (final tab in widget.tabs)
                        Tab(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onLongPress: () => widget.onTabLongPress(tab),
                            child: Text(tab.title),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '添加数据源',
                  onPressed: widget.onAddTab,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          ),
        ),
      ),
      body: Stack(
        children: [
          for (final tab in widget.tabs)
            Offstage(
              offstage: tab.id != widget.activeId,
              child: widget.buildTab(context, tab),
            ),
          if (_searchOpen && widget.canSearch)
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
    );
  }
}

/// 一个页签的竖向节目列表。每个页签各有一份，互不影响播放状态。
class _FeedContent extends StatefulWidget {
  const _FeedContent({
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
  State<_FeedContent> createState() => _FeedContentState();
}

class _FeedContentState extends State<_FeedContent> {
  final _controller = PageController();
  final _media = <String, _EntryMedia>{};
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
  void didUpdateWidget(covariant _FeedContent oldWidget) {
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
    if (!mounted ||
        !widget.active ||
        widget.entries.isEmpty ||
        _resolving.isNotEmpty) {
      return;
    }
    final safeIndex = math.max(0, math.min(_index, widget.entries.length - 1));
    final entry = widget.entries[safeIndex];
    if (_media.containsKey(entry.pageUrl) ||
        _errors.containsKey(entry.pageUrl) ||
        _resolving.contains(entry.pageUrl)) {
      return;
    }
    setState(() => _resolving.add(entry.pageUrl));
    try {
      final media = await _resolveEntryMedia(widget.media, entry);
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
        WidgetsBinding.instance.addPostFrameCallback((_) => _ensureActive());
      }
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

  _FullscreenPlaylist _buildFullscreenPlaylist() {
    final entries = widget.entries;
    String? statusOf(_EntryMedia? media) {
      final collection = media?.collection;
      if (collection == null || collection.episodes.isEmpty) return null;
      final index =
          media!.episodeIndex.clamp(0, collection.episodes.length - 1);
      return '第 ${index + 1} / ${collection.episodes.length} 集';
    }

    return _FullscreenPlaylist(
      entries: [
        for (final entry in entries)
          _FullscreenEntry(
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
        final media = await _resolveEntryMedia(widget.media, entries[index]);
        return media?.video;
      },
      onExit: _jumpToIndex,
    );
  }

  Future<void> _openCollection(_EntryMedia media) async {
    final collection = media.collection;
    if (collection == null) return;
    setState(() => _overlayOpen = true);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeContext) => _CollectionPlayer(
          media: widget.media,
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
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.entries.isEmpty) {
      return _FeedStatus(
        loading: widget.loading,
        error: widget.error,
        onRetry: widget.onRetry,
      );
    }
    return PageView.builder(
      controller: _controller,
      scrollDirection: Axis.vertical,
      physics: const PageScrollPhysics(),
      itemCount: widget.entries.length,
      onPageChanged: (index) {
        setState(() => _index = index);
        _lastPageUrl = widget.entries[index].pageUrl;
        _ensureActive();
      },
      itemBuilder: (context, index) {
        final entry = widget.entries[index];
        final media = _media[entry.pageUrl];
        return _FeedPageView(
          entry: entry,
          media: media,
          favorites: widget.favorites,
          active: index == _index && !_overlayOpen && widget.active,
          loading: _resolving.contains(entry.pageUrl),
          error: media == null ? _errors[entry.pageUrl] : null,
          onRetry: () => _retry(entry),
          onOpenCollection:
              media?.collection == null ? null : () => _openCollection(media!),
          fullscreenPlaylist: _buildFullscreenPlaylist,
        );
      },
    );
  }
}

/// 自定义数据源页签：顶部显示快照时间与刷新按钮，列表来自本地快照。
class _CustomSourceTab extends StatelessWidget {
  const _CustomSourceTab({
    super.key,
    required this.tab,
    required this.record,
    required this.entries,
    required this.media,
    required this.favorites,
    required this.active,
    required this.loading,
    required this.error,
    required this.onRefresh,
  });

  final TabConfig tab;
  final SourceRecord? record;
  final List<CctvCatalogEntry> entries;
  final MediaService media;
  final FavoritesStore favorites;
  final bool active;
  final bool loading;
  final String? error;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final record = this.record;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
          color: Colors.white.withValues(alpha: 0.03),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  record == null
                      ? '数据源不可用'
                      : '${record.entryCount} 条 · ${_formatProbeTime(record.probedAt)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.62),
                  ),
                ),
              ),
              if (record != null && record.warnings.isNotEmpty)
                Tooltip(
                  message: record.warnings.join('\n'),
                  child: const Icon(
                    Icons.info_outline,
                    size: 18,
                    color: Colors.amberAccent,
                  ),
                ),
              IconButton(
                tooltip: '刷新',
                onPressed: loading ? null : onRefresh,
                icon: loading
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        if (loading && entries.isNotEmpty)
          const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _FeedContent(
            entries: entries,
            media: media,
            favorites: favorites,
            active: active,
            loading: loading && entries.isEmpty,
            error: entries.isEmpty ? error : null,
            onRetry: onRefresh,
            cacheKey: tab.id,
          ),
        ),
      ],
    );
  }
}

String _formatProbeTime(int millis) {
  if (millis <= 0) return '尚未更新';
  final time = DateTime.fromMillisecondsSinceEpoch(millis);
  String two(int value) => value.toString().padLeft(2, '0');
  return '上次更新 ${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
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
    required this.media,
    required this.favorites,
    required this.active,
  });

  final MediaService media;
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
      final result = await widget.media.cctv.fetchAnimationAlbums(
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
      final result = await widget.media.cctv.fetchAnimationAlbums(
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
      final media = await _resolveEntryMedia(widget.media, entry);
      if (!mounted) return;
      if (media == null) {
        throw const CctvException('这个剧集暂时无法播放，可能已下线。');
      }
      final collection = media.collection;
      if (collection != null) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (routeContext) => _CollectionPlayer(
              media: widget.media,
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
    this.fullscreenPlaylist,
  });

  final CctvCatalogEntry entry;
  final _EntryMedia? media;
  final FavoritesStore favorites;
  final bool active;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback? onOpenCollection;
  final _FullscreenPlaylist Function()? fullscreenPlaylist;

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
      fullscreenPlaylist: fullscreenPlaylist,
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
    this.fullscreenPlaylist,
    this.fullscreenMode = false,
    this.onExitFullscreen,
    this.onPlaybackCompleted,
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

  /// 打开全屏时可上下滑动切换的一列视频；为空则只全屏播放当前视频。
  final _FullscreenPlaylist Function()? fullscreenPlaylist;

  /// 作为全屏页里的一页播放：点按画面暂停/继续，右上角显示退出按钮。
  final bool fullscreenMode;
  final VoidCallback? onExitFullscreen;

  /// 当前视频播放完成时回调（全屏页据此自动播放下一集）。
  final VoidCallback? onPlaybackCompleted;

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
  bool _fullscreen = false;
  bool _completionNotified = false;
  double? _dragValue;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = HlsVideoController(widget.video.hlsUrl)
      ..addListener(_onControllerChanged);
    if (widget.active) _start();
  }

  void _onControllerChanged() {
    _syncResumePosition();
    if (!widget.active || widget.onPlaybackCompleted == null) return;
    final value = _controller.value;
    if (value.completed) {
      if (!_completionNotified) {
        _completionNotified = true;
        widget.onPlaybackCompleted!();
      }
    } else {
      _completionNotified = false;
    }
  }

  /// 全屏页退出前先暂停，避免退出动画期间两路声音重叠。
  void pausePlayback() {
    if (_controller.value.isPlaying) {
      _controller.pause();
    }
  }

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
      ..addListener(_onControllerChanged);
    _started = true;
    _wasPlaying = true;
    _completionNotified = false;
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
          builder: (_) => _FullscreenVideoPage(playlist: playlist),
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
    }
    playlist.onExit(finalIndex);
  }

  /// 没有可切换的剧集时（单集视频页），全屏里只放当前这一集。
  _FullscreenPlaylist _singleFullscreenPlaylist() {
    return _FullscreenPlaylist(
      entries: [
        _FullscreenEntry(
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
    WidgetsBinding.instance.removeObserver(this);
    _rememberPosition();
    _controller.removeListener(_onControllerChanged);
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
                          if (!widget.fullscreenMode)
                            IconButton(
                              tooltip: '全屏播放',
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              onPressed:
                                  value.initialized ? _openFullscreen : null,
                              icon: const Icon(
                                Icons.fullscreen,
                                color: Colors.white,
                                size: 22,
                              ),
                            )
                          else
                            IconButton(
                              tooltip: value.isPlaying ? '暂停' : '播放',
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              onPressed:
                                  value.initialized ? _togglePlayback : null,
                              icon: Icon(
                                value.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                color: Colors.white,
                                size: 24,
                              ),
                            ),
                        ],
                      ),
                    ],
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
        );
        if (!widget.fullscreenMode) return stack;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _togglePlayback,
          child: stack,
        );
      },
    );
  }
}

/// 全屏里可上下滑动切换的一列视频（合集剧集或信息流节目）。
class _FullscreenPlaylist {
  const _FullscreenPlaylist({
    required this.entries,
    required this.initialIndex,
    required this.resolve,
    required this.onExit,
  });

  final List<_FullscreenEntry> entries;
  final int initialIndex;

  /// 解析某一项对应的视频；失败时抛异常或返回 null。
  final Future<CctvVideo?> Function(int index) resolve;

  /// 退出全屏时通知外层把列表定位到最后观看的一集。
  final ValueChanged<int> onExit;
}

class _FullscreenEntry {
  const _FullscreenEntry({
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

  /// 打开全屏时已经解析过的视频；未解析的项由 _FullscreenPlaylist.resolve 补齐。
  final CctvVideo? video;
}

/// 全屏横屏播放页：上下滑动切换剧集，播完自动播放下一集。
class _FullscreenVideoPage extends StatefulWidget {
  const _FullscreenVideoPage({required this.playlist});

  final _FullscreenPlaylist playlist;

  @override
  State<_FullscreenVideoPage> createState() => _FullscreenVideoPageState();
}

class _FullscreenVideoPageState extends State<_FullscreenVideoPage> {
  late final PageController _controller;
  final _resolved = <int, CctvVideo>{};
  final _errors = <int, String>{};
  final _resolving = <int>{};
  final _playerKeys = <int, GlobalKey<_VideoPlayerViewState>>{};
  late int _index;

  List<_FullscreenEntry> get _entries => widget.playlist.entries;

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

  GlobalKey<_VideoPlayerViewState> _keyFor(int index) => _playerKeys.putIfAbsent(
        index,
        () => GlobalKey<_VideoPlayerViewState>(debugLabel: 'fullscreen:$index'),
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
        body: PageView.builder(
          controller: _controller,
          scrollDirection: Axis.vertical,
          physics: const PageScrollPhysics(),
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
              return _VideoPlaceholder(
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
            return _VideoPlayerView(
              key: _keyFor(index),
              video: video,
              active: index == _index,
              title: video.title,
              seriesTitle: entry.seriesTitle ?? video.seriesTitle,
              episodeStatus: entry.episodeStatus,
              fullscreenMode: true,
              onExitFullscreen: _exit,
              onPlaybackCompleted: _advance,
            );
          },
        ),
      ),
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
  const _FavoritesView({required this.media, required this.favorites});

  final MediaService media;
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
    required this.media,
    required this.favorites,
    required this.collection,
    required this.initialIndex,
    this.initialVideo,
  });

  final MediaService media;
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

  _FullscreenPlaylist _buildFullscreenPlaylist() {
    final episodes = widget.collection.episodes;
    return _FullscreenPlaylist(
      entries: [
        for (var i = 0; i < episodes.length; i++)
          _FullscreenEntry(
            title: _episodeLabel(episodes[i], i),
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
                fullscreenPlaylist: _buildFullscreenPlaylist,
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
