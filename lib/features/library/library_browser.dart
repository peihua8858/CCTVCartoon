import 'package:cctv_animation/app_theme.dart';
import 'package:cctv_animation/data/favorites.dart';
import 'package:cctv_animation/data/media_service.dart';
import 'package:cctv_animation/features/collection/collection_models.dart';
import 'package:cctv_animation/features/collection/collection_player.dart';
import 'package:cctv_animation/models/catalog.dart';
import 'package:flutter/material.dart';

class LibraryBrowser extends StatefulWidget {
  const LibraryBrowser({
    super.key,
    required this.media,
    required this.favorites,
    required this.active,
  });

  final MediaService media;
  final FavoritesStore favorites;

  /// 页签是否在前台：首次切到片库时才请求数据，避免启动即发请求。
  final bool active;

  @override
  State<LibraryBrowser> createState() => LibraryBrowserState();
}

class LibraryBrowserState extends State<LibraryBrowser> {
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
  void didUpdateWidget(covariant LibraryBrowser oldWidget) {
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
      final media = await resolveEntryMedia(widget.media, entry);
      if (!mounted) return;
      if (media == null) {
        throw const CctvException('这个剧集暂时无法播放，可能已下线。');
      }
      final collection = media.collection;
      if (collection != null) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (routeContext) => CollectionPlayer(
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
            builder: (routeContext) => SingleVideoPage(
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
        FilterRow(
          label: '类型',
          options: _types,
          value: _type,
          onSelected: (value) => _applyFilter(type: value),
        ),
        FilterRow(
          label: '地区',
          options: _areas,
          value: _area,
          onSelected: (value) => _applyFilter(area: value),
        ),
        FilterRow(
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
                return AlbumCard(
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

class FilterRow extends StatelessWidget {
  const FilterRow({
    super.key,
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
                  FilterChip(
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

class FilterChip extends StatelessWidget {
  const FilterChip({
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
                ? kAccent.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? kAccent : Colors.transparent,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              color: selected ? kAccent : Colors.white70,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

/// 选片页里的一个剧集海报卡片。
class AlbumCard extends StatelessWidget {
  const AlbumCard({
    super.key,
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
      color: kPanel,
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
