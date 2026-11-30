import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 收藏的视频或合集。
class FavoriteItem {
  const FavoriteItem({
    required this.pageUrl,
    required this.title,
    this.coverUrl,
    this.isCollection = false,
    this.episodeIndex = 0,
    this.episodePageUrl,
    this.episodeTitle,
    required this.savedAt,
  });

  factory FavoriteItem.fromJson(Map<String, dynamic> json) {
    final pageUrl = '${json['pageUrl'] ?? ''}'.trim();
    final title = '${json['title'] ?? ''}'.trim();
    return FavoriteItem(
      pageUrl: pageUrl,
      title: title.isEmpty ? pageUrl : title,
      coverUrl: _stringOrNull(json['coverUrl']),
      isCollection: json['isCollection'] == true,
      episodeIndex: (json['episodeIndex'] as num?)?.toInt() ?? 0,
      episodePageUrl: _stringOrNull(json['episodePageUrl']),
      episodeTitle: _stringOrNull(json['episodeTitle']),
      savedAt: (json['savedAt'] as num?)?.toInt() ?? 0,
    );
  }

  /// 合集收藏对应专辑页；单集收藏对应分集页。
  final String pageUrl;
  final String title;
  final String? coverUrl;
  final bool isCollection;

  /// 合集上次播放到第几集（0 基），单集收藏固定为 0。
  final int episodeIndex;
  final String? episodePageUrl;
  final String? episodeTitle;
  final int savedAt;

  FavoriteItem copyWith({
    int? episodeIndex,
    String? episodePageUrl,
    String? episodeTitle,
  }) {
    return FavoriteItem(
      pageUrl: pageUrl,
      title: title,
      coverUrl: coverUrl,
      isCollection: isCollection,
      episodeIndex: episodeIndex ?? this.episodeIndex,
      episodePageUrl: episodePageUrl ?? this.episodePageUrl,
      episodeTitle: episodeTitle ?? this.episodeTitle,
      savedAt: savedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'pageUrl': pageUrl,
        'title': title,
        'coverUrl': coverUrl,
        'isCollection': isCollection,
        'episodeIndex': episodeIndex,
        'episodePageUrl': episodePageUrl,
        'episodeTitle': episodeTitle,
        'savedAt': savedAt,
      };
}

/// 合集看到第几集，即使没有收藏也记录，方便收藏时带上进度。
class WatchProgress {
  const WatchProgress({
    required this.index,
    this.episodePageUrl,
    this.episodeTitle,
  });

  factory WatchProgress.fromJson(Map<String, dynamic> json) {
    return WatchProgress(
      index: (json['index'] as num?)?.toInt() ?? 0,
      episodePageUrl: _stringOrNull(json['episodePageUrl']),
      episodeTitle: _stringOrNull(json['episodeTitle']),
    );
  }

  final int index;
  final String? episodePageUrl;
  final String? episodeTitle;

  Map<String, dynamic> toJson() => {
        'index': index,
        'episodePageUrl': episodePageUrl,
        'episodeTitle': episodeTitle,
      };
}

abstract class FavoritesStorage {
  Future<String?> read();

  Future<void> write(String value);
}

/// 保存在应用私有目录里的 JSON 文件，重启后仍然有效。
class FileFavoritesStorage implements FavoritesStorage {
  Future<File> _file() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return File('${directory.path}${Platform.pathSeparator}favorites.json');
  }

  @override
  Future<String?> read() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      return await file.readAsString();
    } catch (_) {
      // 存储不可用时退化为内存收藏，不影响播放。
      return null;
    }
  }

  @override
  Future<void> write(String value) async {
    try {
      final file = await _file();
      await file.writeAsString(value, flush: true);
    } catch (_) {
      // 忽略写入失败，收藏仍保留在当前进程内存中。
    }
  }
}

/// 测试用存储。
class MemoryFavoritesStorage implements FavoritesStorage {
  MemoryFavoritesStorage([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async {
    this.value = value;
  }
}

class FavoritesStore extends ChangeNotifier {
  FavoritesStore({FavoritesStorage? storage})
      : _storage = storage ?? FileFavoritesStorage();

  final FavoritesStorage _storage;
  final Map<String, FavoriteItem> _items = {};
  final Map<String, WatchProgress> _progress = {};
  bool _loaded = false;
  bool _saving = false;
  bool _dirty = false;

  bool get loaded => _loaded;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final raw = await _storage.read();
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final items = decoded['items'];
          if (items is List) {
            for (final item in items) {
              if (item is! Map) continue;
              final favorite = FavoriteItem.fromJson(
                item.cast<String, dynamic>(),
              );
              if (favorite.pageUrl.isEmpty) continue;
              _items[favorite.pageUrl] = favorite;
            }
          }
          final progress = decoded['progress'];
          if (progress is Map) {
            progress.forEach((key, value) {
              if (key is String && value is Map) {
                _progress[key] = WatchProgress.fromJson(
                  value.cast<String, dynamic>(),
                );
              }
            });
          }
        }
      } on FormatException {
        // 文件损坏时从空收藏开始。
      }
    }
    notifyListeners();
  }

  List<FavoriteItem> get items {
    final list = _items.values.toList()
      ..sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return List.unmodifiable(list);
  }

  bool contains(String pageUrl) => _items.containsKey(pageUrl);

  FavoriteItem? favoriteFor(String pageUrl) => _items[pageUrl];

  WatchProgress? progressFor(String pageUrl) => _progress[pageUrl];

  Future<void> toggle(FavoriteItem item) async {
    if (_items.remove(item.pageUrl) == null) {
      _items[item.pageUrl] = item;
    }
    notifyListeners();
    await _persist();
  }

  Future<void> remove(String pageUrl) async {
    if (_items.remove(pageUrl) == null) return;
    notifyListeners();
    await _persist();
  }

  Future<void> updateProgress({
    required String collectionPageUrl,
    required int episodeIndex,
    required String episodePageUrl,
    required String episodeTitle,
  }) async {
    _progress[collectionPageUrl] = WatchProgress(
      index: episodeIndex,
      episodePageUrl: episodePageUrl,
      episodeTitle: episodeTitle,
    );
    final favorite = _items[collectionPageUrl];
    if (favorite != null) {
      _items[collectionPageUrl] = favorite.copyWith(
        episodeIndex: episodeIndex,
        episodePageUrl: episodePageUrl,
        episodeTitle: episodeTitle,
      );
    }
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() async {
    // 连续切集时避免并发写文件：写入进行中只标记有更新，结束后再写一次。
    if (_saving) {
      _dirty = true;
      return;
    }
    _saving = true;
    try {
      do {
        _dirty = false;
        final payload = jsonEncode({
          'version': 1,
          'items': _items.values.map((item) => item.toJson()).toList(),
          'progress': {
            for (final entry in _progress.entries)
              entry.key: entry.value.toJson(),
          },
        });
        await _storage.write(payload);
      } while (_dirty);
    } finally {
      _saving = false;
    }
  }
}

String? _stringOrNull(Object? value) {
  final text = '${value ?? ''}'.trim();
  return text.isEmpty ? null : text;
}
