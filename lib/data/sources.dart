import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cctv_animation/data/cctv_resolver.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 自定义数据源的探测类型。
enum SourceKind {
  web('网页'),
  api('接口'),
  media('直链');

  const SourceKind(this.label);

  final String label;

  static SourceKind fromName(Object? value) {
    final name = '${value ?? ''}'.trim();
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return SourceKind.web;
  }
}

/// 数据源快照里的一个条目。
class SourceItem {
  const SourceItem({
    required this.title,
    required this.pageUrl,
    this.coverUrl,
    this.description,
    this.episodeCount = 0,
  });

  factory SourceItem.fromJson(Map<String, dynamic> json) {
    final title = '${json['title'] ?? ''}'.trim();
    final pageUrl = '${json['pageUrl'] ?? ''}'.trim();
    return SourceItem(
      title: title.isEmpty ? pageUrl : title,
      pageUrl: pageUrl,
      coverUrl: _stringOrNull(json['coverUrl']),
      description: _stringOrNull(json['description']),
      episodeCount: (json['episodeCount'] as num?)?.toInt() ?? 0,
    );
  }

  final String title;
  final String pageUrl;
  final String? coverUrl;
  final String? description;
  final int episodeCount;

  CctvCatalogEntry toEntry() => CctvCatalogEntry(
        title: title,
        pageUrl: pageUrl,
        coverUrl: coverUrl,
        description: description,
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'pageUrl': pageUrl,
        'coverUrl': coverUrl,
        'description': description,
        'episodeCount': episodeCount,
      };
}

/// 一个已保存的自定义数据源，包含最近一次探测成功的快照。
class SourceRecord {
  const SourceRecord({
    required this.id,
    required this.name,
    required this.url,
    required this.kind,
    this.probedAt = 0,
    this.warnings = const [],
    this.items = const [],
  });

  factory SourceRecord.fromJson(Map<String, dynamic> json) {
    final url = '${json['url'] ?? ''}'.trim();
    final name = '${json['name'] ?? ''}'.trim();
    final items = <SourceItem>[];
    final rawItems = json['items'];
    if (rawItems is List) {
      for (final item in rawItems) {
        if (item is! Map) continue;
        final parsed = SourceItem.fromJson(item.cast<String, dynamic>());
        if (parsed.pageUrl.isEmpty) continue;
        items.add(parsed);
      }
    }
    final warnings = <String>[];
    final rawWarnings = json['warnings'];
    if (rawWarnings is List) {
      for (final warning in rawWarnings) {
        final text = '$warning'.trim();
        if (text.isNotEmpty) warnings.add(text);
      }
    }
    return SourceRecord(
      id: '${json['id'] ?? ''}'.trim(),
      name: name.isEmpty ? url : name,
      url: url,
      kind: SourceKind.fromName(json['type']),
      probedAt: (json['probedAt'] as num?)?.toInt() ?? 0,
      warnings: warnings,
      items: items,
    );
  }

  final String id;
  final String name;
  final String url;
  final SourceKind kind;
  final int probedAt;
  final List<String> warnings;
  final List<SourceItem> items;

  int get entryCount => items.length;

  SourceRecord copyWith({
    String? name,
    String? url,
    SourceKind? kind,
    int? probedAt,
    List<String>? warnings,
    List<SourceItem>? items,
  }) {
    return SourceRecord(
      id: id,
      name: name ?? this.name,
      url: url ?? this.url,
      kind: kind ?? this.kind,
      probedAt: probedAt ?? this.probedAt,
      warnings: warnings ?? this.warnings,
      items: items ?? this.items,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'type': kind.name,
        'entryCount': entryCount,
        'probedAt': probedAt,
        'warnings': warnings,
        'items': items.map((item) => item.toJson()).toList(),
      };
}

/// 内置页签的稳定标识。
enum BuiltinTab { home, animation, idiom, library, favorites }

/// 页签类型。
enum TabKind {
  builtin,
  custom;

  static TabKind fromName(Object? value) =>
      '${value ?? ''}'.trim() == 'custom' ? custom : builtin;
}

/// 顶部页签配置。
class TabConfig {
  const TabConfig({
    required this.id,
    required this.title,
    required this.kind,
    this.builtin,
    this.sourceId,
    this.visible = true,
    this.order = 0,
  });

  factory TabConfig.fromJson(Map<String, dynamic> json) {
    final kind = TabKind.fromName(json['kind']);
    BuiltinTab? builtin;
    final builtinName = '${json['builtin'] ?? ''}'.trim();
    for (final item in BuiltinTab.values) {
      if (item.name == builtinName) {
        builtin = item;
        break;
      }
    }
    final title = '${json['title'] ?? ''}'.trim();
    return TabConfig(
      id: '${json['id'] ?? ''}'.trim(),
      title: title.isEmpty ? '未命名' : title,
      kind: kind,
      builtin: kind == TabKind.builtin ? (builtin ?? BuiltinTab.home) : null,
      sourceId: kind == TabKind.custom
          ? _stringOrNull(json['sourceId'])
          : null,
      visible: json['visible'] != false,
      order: (json['order'] as num?)?.toInt() ?? 0,
    );
  }

  final String id;
  final String title;
  final TabKind kind;
  final BuiltinTab? builtin;
  final String? sourceId;
  final bool visible;
  final int order;

  bool get isHome => builtin == BuiltinTab.home;
  bool get isCustom => kind == TabKind.custom;

  /// 首页永远可见、收藏固定殿后。
  bool get canHide => builtin != BuiltinTab.home;
  bool get canDelete => kind == TabKind.custom;
  bool get canRename => kind == TabKind.custom;

  TabConfig copyWith({
    String? title,
    bool? visible,
    int? order,
    String? sourceId,
  }) {
    return TabConfig(
      id: id,
      title: title ?? this.title,
      kind: kind,
      builtin: builtin,
      sourceId: sourceId ?? this.sourceId,
      visible: visible ?? this.visible,
      order: order ?? this.order,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'kind': kind.name,
        'builtin': builtin?.name,
        'sourceId': sourceId,
        'visible': visible,
        'order': order,
      };
}

class _HomeConfig {
  const _HomeConfig({this.selectedSourceId, this.sourceIds = const []});

  final String? selectedSourceId;
  final List<String> sourceIds;

  _HomeConfig copyWith({
    Object? selectedSourceId = _sentinel,
    List<String>? sourceIds,
  }) {
    return _HomeConfig(
      selectedSourceId: selectedSourceId == _sentinel
          ? this.selectedSourceId
          : selectedSourceId as String?,
      sourceIds: sourceIds ?? this.sourceIds,
    );
  }

  Map<String, dynamic> toJson() => {
        'selectedSourceId': selectedSourceId,
        'sourceIds': sourceIds,
      };
}

const _sentinel = Object();

/// 数据源配置的持久化介质。
abstract class SourceStorage {
  Future<String?> read();

  Future<void> write(String value);

  /// 配置损坏时尽力留一份原始内容，便于排查。
  Future<void> backup(String value) async {}
}

class FileSourceStorage implements SourceStorage {
  Future<File> _file([String name = 'sources.json']) async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return File('${directory.path}${Platform.pathSeparator}$name');
  }

  @override
  Future<String?> read() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      return await file.readAsString();
    } catch (_) {
      // 存储不可用时退化为内存配置，不影响内置页签与播放。
      return null;
    }
  }

  @override
  Future<void> write(String value) async {
    try {
      final file = await _file();
      await file.writeAsString(value, flush: true);
    } catch (_) {
      // 忽略写入失败，配置仍保留在当前进程内存中。
    }
  }

  @override
  Future<void> backup(String value) async {
    try {
      final file = await _file('sources.json.bak');
      await file.writeAsString(value, flush: true);
    } catch (_) {
      // 备份失败不影响主流程。
    }
  }
}

class MemorySourceStorage implements SourceStorage {
  MemorySourceStorage([this.value]);

  String? value;
  String? backupValue;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async {
    this.value = value;
  }

  @override
  Future<void> backup(String value) async {
    backupValue = value;
  }
}

/// 页签、数据源与探测快照的统一存储。
class SourceStore extends ChangeNotifier {
  SourceStore({SourceStorage? storage})
      : _storage = storage ?? FileSourceStorage() {
    _resetToDefaults();
  }

  static const maxTabs = 12;
  static const maxItemsPerSource = 200;

  final SourceStorage _storage;
  final List<TabConfig> _tabs = [];
  final List<SourceRecord> _sources = [];
  _HomeConfig _home = const _HomeConfig();

  bool _loaded = false;
  bool _saving = false;
  bool _dirty = false;

  bool get loaded => _loaded;

  /// 按显示顺序返回全部页签。
  List<TabConfig> get tabs {
    final list = _tabs.toList()..sort((a, b) => a.order.compareTo(b.order));
    return List.unmodifiable(list);
  }

  List<TabConfig> get visibleTabs =>
      List.unmodifiable(tabs.where((tab) => tab.visible).toList());

  List<SourceRecord> get sources => List.unmodifiable(_sources);

  String? get homeSelectedSourceId => _home.selectedSourceId;

  List<SourceRecord> get homeSources {
    final result = <SourceRecord>[];
    for (final id in _home.sourceIds) {
      final record = sourceById(id);
      if (record != null) result.add(record);
    }
    return List.unmodifiable(result);
  }

  /// 既没有绑定页签、也不在首页列表里的来源。
  List<SourceRecord> get unmountedSources => List.unmodifiable(
        _sources.where((record) {
          return tabForSource(record.id) == null &&
              !_home.sourceIds.contains(record.id);
        }).toList(),
      );

  SourceRecord? sourceById(String? id) {
    if (id == null) return null;
    for (final record in _sources) {
      if (record.id == id) return record;
    }
    return null;
  }

  TabConfig? tabById(String id) {
    for (final tab in _tabs) {
      if (tab.id == id) return tab;
    }
    return null;
  }

  TabConfig? tabForSource(String sourceId) {
    for (final tab in _tabs) {
      if (tab.kind == TabKind.custom && tab.sourceId == sourceId) return tab;
    }
    return null;
  }

  bool isSourceOnHome(String sourceId) => _home.sourceIds.contains(sourceId);

  bool isHomeSelected(String? sourceId) =>
      sourceId != null && _home.selectedSourceId == sourceId;

  SourceRecord? get selectedHomeSource =>
      sourceById(_home.selectedSourceId);

  int get customTabCount => _tabs.where((tab) => tab.isCustom).length;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final raw = await _storage.read();
    if (raw == null || raw.trim().isEmpty) {
      notifyListeners();
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) throw const FormatException('配置不是对象');
      _restore(decoded.cast<String, dynamic>());
      notifyListeners();
    } catch (_) {
      await _storage.backup(raw);
      _resetToDefaults();
      notifyListeners();
    }
  }

  String newSourceId() {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final salt = math.Random().nextInt(0xFFFF).toRadixString(16);
    return 'src_${stamp.toRadixString(36)}_$salt';
  }

  /// 新增来源。默认同时创建独立页签；`attachHome` 会加入首页来源列表。
  Future<TabConfig?> addSource(
    SourceRecord source, {
    bool createTab = true,
    String? tabTitle,
    bool attachHome = false,
  }) async {
    final sanitized = _limitItems(source);
    if (_sources.any((record) => record.id == sanitized.id)) return null;
    _sources.add(sanitized);
    TabConfig? created;
    if (createTab && customTabCount < maxTabs - 5) {
      created = TabConfig(
        id: 't_${sanitized.id}',
        title: _uniqueTabTitle(tabTitle ?? sanitized.name),
        kind: TabKind.custom,
        sourceId: sanitized.id,
        order: _nextOrder(),
      );
      _tabs.add(created);
    }
    if (attachHome) {
      _home = _home.copyWith(sourceIds: [..._home.sourceIds, sanitized.id]);
    }
    _normalizeOrders();
    notifyListeners();
    await _persist();
    return created;
  }

  Future<void> updateSnapshot(
    String sourceId, {
    required List<SourceItem> items,
    required SourceKind kind,
    String? name,
    List<String> warnings = const [],
  }) async {
    final index = _sources.indexWhere((record) => record.id == sourceId);
    if (index < 0) return;
    final current = _sources[index];
    _sources[index] = SourceRecord(
      id: current.id,
      name: (name ?? current.name).trim().isEmpty
          ? current.name
          : (name ?? current.name).trim(),
      url: current.url,
      kind: kind,
      probedAt: DateTime.now().millisecondsSinceEpoch,
      warnings: warnings,
      items: List.unmodifiable(
        items.take(maxItemsPerSource).toList(growable: false),
      ),
    );
    notifyListeners();
    await _persist();
  }

  Future<void> renameSource(String sourceId, String name) async {
    final index = _sources.indexWhere((record) => record.id == sourceId);
    final trimmed = name.trim();
    if (index < 0 || trimmed.isEmpty) return;
    final current = _sources[index];
    _sources[index] = current.copyWith(name: trimmed);
    notifyListeners();
    await _persist();
  }

  Future<void> updateSourceUrl(String sourceId, String url) async {
    final index = _sources.indexWhere((record) => record.id == sourceId);
    if (index < 0) return;
    _sources[index] = _sources[index].copyWith(url: url.trim());
    notifyListeners();
    await _persist();
  }

  /// 把来源挂成一个新的独立页签；已有页签时返回原页签。
  Future<TabConfig?> attachSourceToNewTab(
    String sourceId, {
    String? title,
  }) async {
    final source = sourceById(sourceId);
    if (source == null) return null;
    final existing = tabForSource(sourceId);
    if (existing != null) return existing;
    if (customTabCount >= maxTabs - 5) return null;
    final tab = TabConfig(
      id: 't_$sourceId',
      title: _uniqueTabTitle(title ?? source.name),
      kind: TabKind.custom,
      sourceId: sourceId,
      order: _nextOrder(),
    );
    _tabs.add(tab);
    notifyListeners();
    await _persist();
    return tab;
  }

  Future<void> attachSourceToHome(String sourceId) async {
    if (sourceById(sourceId) == null) return;
    if (_home.sourceIds.contains(sourceId)) return;
    _home = _home.copyWith(sourceIds: [..._home.sourceIds, sourceId]);
    notifyListeners();
    await _persist();
  }

  Future<void> detachSourceFromHome(String sourceId) async {
    if (!_home.sourceIds.contains(sourceId)) return;
    _home = _home.copyWith(
      sourceIds: _home.sourceIds.where((id) => id != sourceId).toList(),
      selectedSourceId:
          _home.selectedSourceId == sourceId ? null : _home.selectedSourceId,
    );
    notifyListeners();
    await _persist();
  }

  Future<void> setHomeSource(String? sourceId) async {
    if (sourceId != null && sourceById(sourceId) == null) return;
    _home = _home.copyWith(selectedSourceId: sourceId);
    notifyListeners();
    await _persist();
  }

  Future<void> renameTab(String tabId, String title) async {
    final index = _tabs.indexWhere((tab) => tab.id == tabId);
    final trimmed = title.trim();
    if (index < 0 || trimmed.isEmpty) return;
    if (!_tabs[index].canRename) return;
    _tabs[index] = _tabs[index].copyWith(title: _uniqueTabTitle(trimmed));
    notifyListeners();
    await _persist();
  }

  Future<void> setTabVisible(String tabId, bool visible) async {
    final index = _tabs.indexWhere((tab) => tab.id == tabId);
    if (index < 0) return;
    if (!_tabs[index].canHide) return;
    _tabs[index] = _tabs[index].copyWith(visible: visible);
    notifyListeners();
    await _persist();
  }

  /// 按传入顺序重排中间区段；首页固定第一、收藏固定最后。
  Future<void> reorderTabs(List<String> orderedIds) async {
    final middle = <TabConfig>[];
    for (final id in orderedIds) {
      final tab = tabById(id);
      if (tab == null || tab.builtin == BuiltinTab.home) continue;
      if (tab.builtin == BuiltinTab.favorites) continue;
      if (middle.any((item) => item.id == tab.id)) continue;
      middle.add(tab);
    }
    // 未出现在列表里的页签保持原有相对顺序接在后面。
    for (final tab in tabs) {
      if (tab.builtin == BuiltinTab.home) continue;
      if (tab.builtin == BuiltinTab.favorites) continue;
      if (!middle.any((item) => item.id == tab.id)) middle.add(tab);
    }
    var order = 0;
    for (final tab in _tabs) {
      if (tab.builtin == BuiltinTab.home) {
        _setOrder(tab.id, order++);
      }
    }
    for (final tab in middle) {
      _setOrder(tab.id, order++);
    }
    for (final tab in _tabs) {
      if (tab.builtin == BuiltinTab.favorites) {
        _setOrder(tab.id, order++);
      }
    }
    notifyListeners();
    await _persist();
  }

  /// 删除页签；`deleteSource` 为 true 时连带删除来源与快照。
  Future<void> deleteTab(String tabId, {bool deleteSource = false}) async {
    final index = _tabs.indexWhere((tab) => tab.id == tabId);
    if (index < 0) return;
    final tab = _tabs[index];
    if (!tab.canDelete) return;
    _tabs.removeAt(index);
    final sourceId = tab.sourceId;
    if (deleteSource && sourceId != null) {
      _sources.removeWhere((record) => record.id == sourceId);
      _home = _home.copyWith(
        sourceIds:
            _home.sourceIds.where((id) => id != sourceId).toList(),
        selectedSourceId:
            _home.selectedSourceId == sourceId ? null : _home.selectedSourceId,
      );
    }
    notifyListeners();
    await _persist();
  }

  Future<void> deleteSource(String sourceId) async {
    _sources.removeWhere((record) => record.id == sourceId);
    _tabs.removeWhere((tab) => tab.sourceId == sourceId);
    _home = _home.copyWith(
      sourceIds: _home.sourceIds.where((id) => id != sourceId).toList(),
      selectedSourceId:
          _home.selectedSourceId == sourceId ? null : _home.selectedSourceId,
    );
    notifyListeners();
    await _persist();
  }

  Future<void> resetTabs() async {
    // 只恢复内置页签，自定义页签与已保存的来源保持不变。
    _tabs.removeWhere((tab) => tab.kind == TabKind.builtin);
    _resetBuiltinTabs(const {});
    _normalizeOrders();
    notifyListeners();
    await _persist();
  }

  void _setOrder(String tabId, int order) {
    final index = _tabs.indexWhere((tab) => tab.id == tabId);
    if (index >= 0) _tabs[index] = _tabs[index].copyWith(order: order);
  }

  int _nextOrder() {
    var max = 0;
    for (final tab in _tabs) {
      if (tab.builtin == BuiltinTab.favorites) continue;
      max = math.max(max, tab.order);
    }
    return max + 1;
  }

  String _uniqueTabTitle(String title) {
    final base = title.trim().isEmpty ? '我的来源' : title.trim();
    if (base.length > 12) return base.substring(0, 12);
    final names = _tabs.map((tab) => tab.title).toSet();
    if (!names.contains(base)) return base;
    for (var suffix = 2; suffix < 100; suffix++) {
      final prefix = base.length > 10 ? base.substring(0, 10) : base;
      final candidate = '$prefix·$suffix';
      if (!names.contains(candidate)) return candidate;
    }
    return base;
  }

  SourceRecord _limitItems(SourceRecord source) {
    if (source.items.length <= maxItemsPerSource) return source;
    return source.copyWith(
      items: List.unmodifiable(source.items.take(maxItemsPerSource).toList()),
    );
  }

  void _restore(Map<String, dynamic> json) {
    _tabs.clear();
    _sources.clear();
    _home = const _HomeConfig();

    final rawSources = json['sources'];
    if (rawSources is List) {
      for (final raw in rawSources) {
        if (raw is! Map) continue;
        final record = SourceRecord.fromJson(raw.cast<String, dynamic>());
        if (record.id.isEmpty || record.url.isEmpty) continue;
        _sources.add(_limitItems(record));
      }
    }

    final rawTabs = json['tabs'];
    final parsed = <TabConfig>[];
    if (rawTabs is List) {
      for (final raw in rawTabs) {
        if (raw is! Map) continue;
        final tab = TabConfig.fromJson(raw.cast<String, dynamic>());
        if (tab.id.isEmpty) continue;
        if (tab.kind == TabKind.custom) {
          if (tab.sourceId == null || sourceById(tab.sourceId) == null) {
            continue;
          }
        }
        if (parsed.any((item) => item.id == tab.id)) continue;
        parsed.add(tab);
      }
    }
    _tabs.addAll(parsed);

    // 缺失的内置页签补回来，保证首页永远存在。
    final present = {
      for (final tab in _tabs)
        if (tab.builtin != null) tab.builtin!,
    };
    final missing = BuiltinTab.values
        .where((item) => !present.contains(item))
        .toList();
    final byBuiltin = {
      for (final tab in _tabs)
        if (tab.builtin != null) tab.builtin!: tab,
    };
    if (missing.isNotEmpty) {
      _resetBuiltinTabs(byBuiltin, missingOnly: missing.toSet());
    }

    final rawHome = json['home'];
    if (rawHome is Map) {
      final map = rawHome.cast<String, dynamic>();
      final selected = _stringOrNull(map['selectedSourceId']);
      final sourceIds = <String>[];
      final rawIds = map['sourceIds'];
      if (rawIds is List) {
        for (final value in rawIds) {
          final id = _stringOrNull(value);
          if (id == null || sourceById(id) == null) continue;
          if (!sourceIds.contains(id)) sourceIds.add(id);
        }
      }
      _home = _HomeConfig(
        selectedSourceId: sourceById(selected) == null ? null : selected,
        sourceIds: sourceIds,
      );
    }

    _normalizeOrders();
  }

  void _resetToDefaults() {
    _tabs.clear();
    _sources.clear();
    _home = const _HomeConfig();
    _resetBuiltinTabs({});
    _normalizeOrders();
  }

  void _resetBuiltinTabs(
    Map<BuiltinTab, TabConfig> existing, {
    Set<BuiltinTab>? missingOnly,
  }) {
    const defaults = {
      BuiltinTab.home: ('t_home', '首页'),
      BuiltinTab.animation: ('t_animation', '第一动画乐园'),
      BuiltinTab.idiom: ('t_idiom', '成语故事'),
      BuiltinTab.library: ('t_library', '片库'),
      BuiltinTab.favorites: ('t_favorites', '收藏'),
    };
    var order = 0;
    for (final entry in defaults.entries) {
      if (missingOnly != null && !missingOnly.contains(entry.key)) {
        order++;
        continue;
      }
      final current = existing[entry.key];
      _tabs.add(
        current ??
            TabConfig(
              id: entry.value.$1,
              title: entry.value.$2,
              kind: TabKind.builtin,
              builtin: entry.key,
              order: entry.key == BuiltinTab.home ? 0 : order,
            ),
      );
      order++;
    }
  }

  void _normalizeOrders() {
    final home = _tabs.where((tab) => tab.builtin == BuiltinTab.home).toList();
    final favorites =
        _tabs.where((tab) => tab.builtin == BuiltinTab.favorites).toList();
    final middle = _tabs.where(
      (tab) =>
          tab.builtin != BuiltinTab.home &&
          tab.builtin != BuiltinTab.favorites,
    );
    var order = 0;
    for (final tab in home) {
      _replace(tab.copyWith(order: order++));
    }
    for (final tab in middle) {
      _replace(tab.copyWith(order: order++));
    }
    for (final tab in favorites) {
      _replace(tab.copyWith(order: order++));
    }
  }

  void _replace(TabConfig tab) {
    final index = _tabs.indexWhere((item) => item.id == tab.id);
    if (index >= 0) _tabs[index] = tab;
  }

  Future<void> _persist() async {
    if (_saving) {
      _dirty = true;
      return;
    }
    _saving = true;
    try {
      do {
        _dirty = false;
        final payload = jsonEncode({
          'version': 2,
          'tabs': tabs.map((tab) => tab.toJson()).toList(),
          'home': _home.toJson(),
          'sources': _sources.map((record) => record.toJson()).toList(),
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
