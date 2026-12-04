import 'package:cctv_animation/data/favorites.dart';
import 'package:cctv_animation/data/media_service.dart';
import 'package:cctv_animation/data/sources.dart';
import 'package:cctv_animation/features/home/feed_content.dart';
import 'package:cctv_animation/models/catalog.dart';
import 'package:flutter/material.dart';

/// 自定义数据源页签：顶部显示快照时间与刷新按钮，列表来自本地快照。
class CustomSourceTab extends StatelessWidget {
  const CustomSourceTab({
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
          child: FeedContent(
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
