import 'dart:convert';

import 'package:cctv_animation/data/favorites.dart';
import 'package:flutter_test/flutter_test.dart';

FavoriteItem _item(String url, {bool collection = true, int index = 0}) {
  return FavoriteItem(
    pageUrl: url,
    title: '小猫汤米',
    coverUrl: 'https://example.com/cover.jpg',
    isCollection: collection,
    episodeIndex: index,
    episodePageUrl: 'https://example.com/ep$index.shtml',
    episodeTitle: '第${index + 1}集',
    savedAt: 1000 + index,
  );
}

void main() {
  test('toggle saves and removes without touching other favorites', () async {
    final storage = MemoryFavoritesStorage();
    final store = FavoritesStore(storage: storage);
    await store.load();

    await store.toggle(_item('https://example.com/a.shtml'));
    await store.toggle(_item('https://example.com/b.shtml', collection: false));

    expect(store.items.map((item) => item.pageUrl).toSet(), {
      'https://example.com/a.shtml',
      'https://example.com/b.shtml',
    });
    expect(store.contains('https://example.com/a.shtml'), isTrue);

    await store.remove('https://example.com/a.shtml');
    expect(store.contains('https://example.com/a.shtml'), isFalse);
    expect(store.items, hasLength(1));

    final payload = jsonDecode(storage.value!) as Map<String, dynamic>;
    expect(payload['items'], hasLength(1));
  });

  test('reload restores favorites and watch progress from storage', () async {
    final storage = MemoryFavoritesStorage();
    final first = FavoritesStore(storage: storage);
    await first.load();
    await first.toggle(_item('https://example.com/album.shtml'));
    await first.updateProgress(
      collectionPageUrl: 'https://example.com/album.shtml',
      episodeIndex: 3,
      episodePageUrl: 'https://example.com/ep3.shtml',
      episodeTitle: '第4集',
    );

    final second = FavoritesStore(storage: storage);
    await second.load();

    expect(second.items, hasLength(1));
    final favorite = second.favoriteFor('https://example.com/album.shtml');
    expect(favorite, isNotNull);
    expect(favorite!.isCollection, isTrue);
    // 收藏夹里的进度跟随播放更新。
    expect(favorite.episodeIndex, 3);
    expect(favorite.episodeTitle, '第4集');

    final progress = second.progressFor('https://example.com/album.shtml');
    expect(progress, isNotNull);
    expect(progress!.index, 3);
    expect(progress.episodePageUrl, 'https://example.com/ep3.shtml');
  });

  test('progress is recorded even without a favorite', () async {
    final storage = MemoryFavoritesStorage();
    final store = FavoritesStore(storage: storage);
    await store.load();

    await store.updateProgress(
      collectionPageUrl: 'https://example.com/album.shtml',
      episodeIndex: 2,
      episodePageUrl: 'https://example.com/ep2.shtml',
      episodeTitle: '第3集',
    );

    expect(store.items, isEmpty);
    expect(store.progressFor('https://example.com/album.shtml')!.index, 2);
  });

  test('corrupted storage starts from an empty list', () async {
    final store = FavoritesStore(storage: MemoryFavoritesStorage('not-json'));

    await store.load();

    expect(store.items, isEmpty);
    expect(store.loaded, isTrue);
  });
}
