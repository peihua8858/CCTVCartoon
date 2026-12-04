import 'package:cctv_animation/app_theme.dart';
import 'package:cctv_animation/data/cctv_resolver.dart';
import 'package:cctv_animation/data/favorites.dart';
import 'package:cctv_animation/data/media_service.dart';
import 'package:cctv_animation/data/probe.dart';
import 'package:cctv_animation/data/sources.dart';
import 'package:cctv_animation/features/collection/collection_models.dart';
import 'package:cctv_animation/features/collection/collection_player.dart';
import 'package:cctv_animation/features/favorites/favorites_view.dart';
import 'package:cctv_animation/features/home/catalog_feed.dart';
import 'package:cctv_animation/features/home/custom_source_tab.dart';
import 'package:cctv_animation/features/home/feed_content.dart';
import 'package:cctv_animation/features/library/library_browser.dart';
import 'package:cctv_animation/features/sources/source_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
      final collection = Collection(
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
          builder: (routeContext) => CollectionPlayer(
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
        builder: (routeContext) => SingleVideoPage(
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
                        ? const Icon(Icons.check, color: kAccent)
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
                          ? const Icon(Icons.check, color: kAccent)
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
        return CatalogFeed(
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
        return CustomSourceTab(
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
            return FeedContent(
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
            return LibraryBrowser(
              media: _media,
              favorites: _favorites,
              active: active,
            );
          case BuiltinTab.favorites:
            return FavoritesView(media: _media, favorites: _favorites);
          case null:
            return const SizedBox.shrink();
        }
    }
  }
}
