import 'dart:math' as math;

import 'package:cctv_animation/app_theme.dart';
import 'package:cctv_animation/data/favorites.dart';
import 'package:cctv_animation/features/collection/collection_models.dart';
import 'package:cctv_animation/models/catalog.dart';
import 'package:cctv_animation/util/format.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class EpisodeRange {
  const EpisodeRange(this.start, this.end);

  /// 0 基，包含两端。
  final int start;
  final int end;

  String get label => '${start + 1}-${end + 1}';
}

Future<int?> showCollectionSheet({
  required BuildContext context,
  required Collection collection,
  required int currentIndex,
  required FavoritesStore favorites,
}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black54,
    builder: (sheetContext) {
      return CollectionSheet(
        collection: collection,
        currentIndex: currentIndex,
        favorites: favorites,
      );
    },
  );
}

class CollectionSheet extends StatefulWidget {
  const CollectionSheet({
    super.key,
    required this.collection,
    required this.currentIndex,
    required this.favorites,
  });

  final Collection collection;
  final int currentIndex;
  final FavoritesStore favorites;

  @override
  State<CollectionSheet> createState() => CollectionSheetState();
}

class CollectionSheetState extends State<CollectionSheet> {
  static const _rowExtent = 76.0;

  late final List<EpisodeRange> _ranges;
  late final ScrollController _listController;
  final _chipKeys = <int, GlobalKey>{};
  late int _rangeIndex;
  bool _shared = false;

  @override
  void initState() {
    super.initState();
    _ranges = _buildRanges(widget.collection.episodes.length);
    final initial = widget.currentIndex ~/ kEpisodesPerRange;
    _rangeIndex = math.max(0, math.min(initial, _ranges.length - 1));
    _listController = ScrollController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealChip(_rangeIndex);
      _scrollToListCurrent();
    });
  }

  List<EpisodeRange> _buildRanges(int total) {
    if (total <= 0) return const [EpisodeRange(0, 0)];
    final ranges = <EpisodeRange>[];
    for (var start = 0; start < total; start += kEpisodesPerRange) {
      ranges.add(
        EpisodeRange(start, math.min(start + kEpisodesPerRange, total) - 1),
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
            episodes.isEmpty ? null : episodeLabel(episodes[index], index),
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
        color: kPanel,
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
                    color: kAccent,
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
                          color: kAccent,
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
                    episodeLabel(episode, index),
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
                          ? kAccent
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
          ? kAccent.withValues(alpha: 0.18)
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
              Icon(icon, size: 17, color: highlighted ? kAccent : Colors.white),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: highlighted ? kAccent : Colors.white,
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
