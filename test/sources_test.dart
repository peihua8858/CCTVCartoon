import 'dart:convert';

import 'package:cctv_animation/data/sources.dart';
import 'package:flutter_test/flutter_test.dart';

SourceItem _item(String title, {String? url}) => SourceItem(
      title: title,
      pageUrl: url ?? 'https://example.com/$title',
    );

SourceRecord _record(
  SourceStore store, {
  String name = '我的来源',
  String url = 'https://example.com/list',
  List<SourceItem>? items,
  SourceKind kind = SourceKind.web,
  int probedAt = 1000,
}) {
  return SourceRecord(
    id: store.newSourceId(),
    name: name,
    url: url,
    kind: kind,
    probedAt: probedAt,
    items: items ?? [_item('甲')],
  );
}

void main() {
  group('SourceStore 默认配置', () {
    test('默认五个内置页签，首页第一、收藏最后', () {
      final store = SourceStore(storage: MemorySourceStorage());
      final tabs = store.tabs;
      expect(tabs, hasLength(5));
      expect(tabs.first.builtin, BuiltinTab.home);
      expect(tabs.last.builtin, BuiltinTab.favorites);
      expect(store.visibleTabs, hasLength(5));
      expect(store.sources, isEmpty);
      expect(store.selectedHomeSource, isNull);
    });

    test('首页不可隐藏、不可删除；收藏可隐藏不可删除', () {
      final store = SourceStore(storage: MemorySourceStorage());
      final home = store.tabs.first;
      expect(home.canHide, isFalse);
      expect(home.canDelete, isFalse);
      final favorites = store.tabs.last;
      expect(favorites.canHide, isTrue);
      expect(favorites.canDelete, isFalse);
    });
  });

  group('来源与页签', () {
    test('新增来源默认创建独立页签并可持久化还原', () async {
      final storage = MemorySourceStorage();
      final store = SourceStore(storage: storage);
      await store.load();
      final record = _record(store, items: [_item('甲'), _item('乙')]);
      final tab = await store.addSource(record);

      expect(tab, isNotNull);
      expect(store.tabForSource(record.id)?.id, tab!.id);
      expect(store.sources.single.entryCount, 2);
      expect(storage.value, isNotNull);

      final restored = SourceStore(storage: storage);
      await restored.load();
      expect(restored.sources.single.name, '我的来源');
      expect(restored.sources.single.items.map((item) => item.title), ['甲', '乙']);
      expect(restored.tabForSource(record.id), isNotNull);
    });

    test('仅保存的来源不出现在页签里，可再次挂载且不重复', () async {
      final store = SourceStore(storage: MemorySourceStorage());
      final record = _record(store);
      final tab = await store.addSource(record, createTab: false);

      expect(tab, isNull);
      expect(store.tabForSource(record.id), isNull);
      expect(store.unmountedSources.single.id, record.id);

      final first = await store.attachSourceToNewTab(record.id);
      final again = await store.attachSourceToNewTab(record.id);
      expect(first, isNotNull);
      expect(again?.id, first!.id);
      expect(store.customTabCount, 1);
      expect(store.unmountedSources, isEmpty);
    });

    test('加入/移出首页来源，选中来源随删除清空', () async {
      final store = SourceStore(storage: MemorySourceStorage());
      final record = _record(store);
      await store.addSource(record, createTab: false);

      await store.attachSourceToHome(record.id);
      expect(store.isSourceOnHome(record.id), isTrue);
      expect(store.homeSources.single.id, record.id);

      await store.setHomeSource(record.id);
      expect(store.selectedHomeSource?.id, record.id);

      await store.detachSourceFromHome(record.id);
      expect(store.isSourceOnHome(record.id), isFalse);
      expect(store.selectedHomeSource, isNull);

      await store.setHomeSource(record.id);
      await store.deleteSource(record.id);
      expect(store.selectedHomeSource, isNull);
      expect(store.sources, isEmpty);
    });

    test('重新探测会更新快照、名称与时间', () async {
      final store = SourceStore(storage: MemorySourceStorage());
      final record = _record(store);
      await store.addSource(record, createTab: false);

      await store.updateSnapshot(
        record.id,
        items: [_item('新甲'), _item('新乙'), _item('新丙')],
        kind: SourceKind.api,
        name: '新名字',
        warnings: ['提示'],
      );

      final updated = store.sourceById(record.id)!;
      expect(updated.name, '新名字');
      expect(updated.kind, SourceKind.api);
      expect(updated.entryCount, 3);
      expect(updated.warnings, ['提示']);
      expect(updated.probedAt, greaterThan(record.probedAt));
    });

    test('重命名来源与页签，页签名去重', () async {
      final store = SourceStore(storage: MemorySourceStorage());
      final a = _record(store, name: '动画');
      final b = _record(store, name: '动画');
      final tabA = await store.addSource(a);
      final tabB = await store.addSource(b);

      expect(tabA!.title, '动画');
      expect(tabB!.title, '动画·2');

      await store.renameTab(tabB.id, '新页签');
      expect(store.tabById(tabB.id)?.title, '新页签');

      await store.renameSource(a.id, '改过的来源');
      expect(store.sourceById(a.id)?.name, '改过的来源');
    });

    test('页签数量上限，超出后来源仍保存', () async {
      final store = SourceStore(storage: MemorySourceStorage());
      for (var index = 0; index < 7; index++) {
        final tab = await store.addSource(_record(store, name: '来源$index'));
        expect(tab, isNotNull, reason: '第 ${index + 1} 个自定义页签应成功');
      }
      final extra = _record(store, name: '超出的来源');
      final tab = await store.addSource(extra);
      expect(tab, isNull);
      expect(store.sourceById(extra.id), isNotNull);
      expect(store.customTabCount, 7);
      expect(store.tabs, hasLength(12));
    });
  });

  group('删除与排序', () {
    test('删除页签默认保留来源，下次可重新挂载', () async {
      final store = SourceStore(storage: MemorySourceStorage());
      final record = _record(store);
      final tab = await store.addSource(record);

      await store.deleteTab(tab!.id);
      expect(store.tabById(tab.id), isNull);
      expect(store.sourceById(record.id), isNotNull);
      expect(store.unmountedSources.single.id, record.id);
    });

    test('删除页签时可选连带删除来源', () async {
      final store = SourceStore(storage: MemorySourceStorage());
      final record = _record(store);
      final tab = await store.addSource(record, attachHome: true);

      await store.deleteTab(tab!.id, deleteSource: true);
      expect(store.sourceById(record.id), isNull);
      expect(store.isSourceOnHome(record.id), isFalse);
      expect(store.tabs.where((item) => item.sourceId == record.id), isEmpty);
    });

    test('删除来源会同时移除其页签', () async {
      final store = SourceStore(storage: MemorySourceStorage());
      final record = _record(store);
      final tab = await store.addSource(record);

      await store.deleteSource(record.id);
      expect(store.tabById(tab!.id), isNull);
      expect(store.sources, isEmpty);
    });

    test('排序保持首页第一、收藏最后，隐藏不影响顺序', () async {
      final store = SourceStore(storage: MemorySourceStorage());
      final a = await store.addSource(_record(store, name: 'A'));
      final b = await store.addSource(_record(store, name: 'B'));

      final middle = store.tabs
          .where((tab) => !tab.isHome && tab.builtin != BuiltinTab.favorites)
          .map((tab) => tab.id)
          .toList();
      final reordered = [middle.last, ...middle.take(middle.length - 1)];
      await store.reorderTabs(reordered);

      final tabs = store.tabs;
      expect(tabs.first.builtin, BuiltinTab.home);
      expect(tabs.last.builtin, BuiltinTab.favorites);
      expect(tabs[1].id, middle.last);
      expect(tabs.map((tab) => tab.order).toList(),
          List.generate(tabs.length, (index) => index));
      expect(store.tabById(a!.id), isNotNull);
      expect(store.tabById(b!.id), isNotNull);
    });

    test('隐藏自定义页签后不出现在可见页签，首页无法隐藏', () async {
      final store = SourceStore(storage: MemorySourceStorage());
      final tab = await store.addSource(_record(store));

      await store.setTabVisible(tab!.id, false);
      expect(store.visibleTabs.any((item) => item.id == tab.id), isFalse);
      expect(store.tabs.any((item) => item.id == tab.id), isTrue);

      final home = store.tabs.first;
      await store.setTabVisible(home.id, false);
      expect(store.tabById(home.id)?.visible, isTrue);
    });

    test('恢复默认页签只重置内置页签，自定义与来源保留', () async {
      final store = SourceStore(storage: MemorySourceStorage());
      final tab = await store.addSource(_record(store));
      await store.setTabVisible(
        store.tabs.firstWhere((item) => item.builtin == BuiltinTab.idiom).id,
        false,
      );
      await store.renameTab(tab!.id, '保留我');

      await store.resetTabs();
      expect(store.tabById(tab.id)?.title, '保留我');
      expect(store.sources, hasLength(1));
      expect(store.visibleTabs, hasLength(6));
    });
  });

  group('持久化容错', () {
    test('配置损坏时备份并回到默认页签', () async {
      final storage = MemorySourceStorage('{不是合法 JSON');
      final store = SourceStore(storage: storage);
      await store.load();

      expect(storage.backupValue, '{不是合法 JSON');
      expect(store.tabs, hasLength(5));
      expect(store.sources, isEmpty);
    });

    test('还原时补齐缺失的内置页签并丢弃失去来源的自定义页签', () async {
      final payload = jsonEncode({
        'version': 2,
        'tabs': [
          {
            'id': 't_home',
            'title': '首页',
            'kind': 'builtin',
            'builtin': 'home',
            'visible': true,
            'order': 0,
          },
          {
            'id': 't_ghost',
            'title': '幽灵',
            'kind': 'custom',
            'sourceId': 'src_missing',
            'visible': true,
            'order': 1,
          },
        ],
        'home': {'selectedSourceId': 'src_missing', 'sourceIds': ['src_missing']},
        'sources': [],
      });
      final store = SourceStore(storage: MemorySourceStorage(payload));
      await store.load();

      expect(store.tabs, hasLength(5));
      expect(store.tabs.any((tab) => tab.id == 't_ghost'), isFalse);
      expect(store.selectedHomeSource, isNull);
      expect(store.tabs.last.builtin, BuiltinTab.favorites);
    });

    test('JSON 往返保留全部字段', () {
      final store = SourceStore(storage: MemorySourceStorage());
      const record = SourceRecord(
        id: 'src_1',
        name: '来源',
        url: 'https://example.com/list',
        kind: SourceKind.media,
        probedAt: 123,
        warnings: ['提示'],
        items: [
          SourceItem(
            title: '甲',
            pageUrl: 'https://cdn/a.m3u8',
            coverUrl: 'https://cdn/a.jpg',
            description: '简介',
            episodeCount: 3,
          ),
        ],
      );
      final restored = SourceRecord.fromJson(
        jsonDecode(jsonEncode(record.toJson())).cast<String, dynamic>(),
      );
      expect(restored.toJson(), record.toJson());
      expect(restored.items.single.toEntry().title, '甲');

      final tab = store.tabs.first;
      final restoredTab = TabConfig.fromJson(
        jsonDecode(jsonEncode(tab.toJson())).cast<String, dynamic>(),
      );
      expect(restoredTab.toJson(), tab.toJson());
    });
  });
}
