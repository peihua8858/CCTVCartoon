import 'package:cctv_animation/data/probe.dart';
import 'package:cctv_animation/data/sources.dart';
import 'package:flutter/material.dart';

/// 新建数据源时选择归属。
enum _Attach {
  newTab('新建独立页签'),
  home('加入首页'),
  saveOnly('仅保存');

  const _Attach(this.label);

  final String label;
}

IconData _kindIcon(SourceKind kind) => switch (kind) {
      SourceKind.media => Icons.link,
      SourceKind.api => Icons.api,
      SourceKind.web => Icons.language,
    };

String _formatProbeTime(int millis) {
  if (millis <= 0) return '尚未更新';
  final time = DateTime.fromMillisecondsSinceEpoch(millis);
  String two(int value) => value.toString().padLeft(2, '0');
  return '上次更新 ${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}

Future<String?> _promptText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
  String? helper,
}) {
  final controller = TextEditingController(text: initial);
  controller.selection = TextSelection(
    baseOffset: 0,
    extentOffset: controller.text.length,
  );
  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: label, helperText: helper),
          onSubmitted: (value) {
            final text = value.trim();
            if (text.isNotEmpty) Navigator.of(dialogContext).pop(text);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final text = controller.text.trim();
              if (text.isNotEmpty) Navigator.of(dialogContext).pop(text);
            },
            child: const Text('确定'),
          ),
        ],
      );
    },
  );
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '确定',
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                    foregroundColor: Theme.of(context).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

/// 添加数据源：复用已保存来源，或探测一个新地址。
class AddSourcePage extends StatefulWidget {
  const AddSourcePage({
    super.key,
    required this.store,
    required this.prober,
  });

  final SourceStore store;
  final SourceProber prober;

  @override
  State<AddSourcePage> createState() => _AddSourcePageState();
}

class _AddSourcePageState extends State<AddSourcePage> {
  final _urlController = TextEditingController();
  final _nameController = TextEditingController();
  final _attachNotifier = ValueNotifier<_Attach>(_Attach.newTab);

  bool _probing = false;
  String _stage = '';
  String? _error;
  String? _errorHint;
  ProbeResult? _result;
  String? _probedUrl;

  @override
  void dispose() {
    _urlController.dispose();
    _nameController.dispose();
    _attachNotifier.dispose();
    super.dispose();
  }

  Future<void> _probe() async {
    final input = _urlController.text.trim();
    if (input.isEmpty) {
      setState(() {
        _error = '请先输入数据源地址。';
        _errorHint = null;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _probing = true;
      _stage = '正在准备…';
      _error = null;
      _errorHint = null;
      _result = null;
      _probedUrl = null;
    });
    try {
      final result = await widget.prober.probe(
        input,
        onStage: (stage) {
          if (mounted) setState(() => _stage = stage);
        },
      );
      if (!mounted) return;
      final uri = normalizeSourceUrl(input);
      final existing = widget.store.sources
          .where((record) => record.url == uri.toString())
          .toList();
      if (existing.isNotEmpty) {
        final reuse = await _confirm(
          context,
          title: '这个地址已经保存过',
          message: '已存在数据源「${existing.first.name}」，直接复用它的快照即可，'
              '无需重新探测。',
          confirmLabel: '使用已保存的',
        );
        if (!mounted) return;
        if (reuse) {
          setState(() {
            _probing = false;
            _result = null;
          });
          await _openSaved(existing.first, useSource: true);
          return;
        }
      }
      if (!mounted) return;
      final defaultName = result.siteTitle?.trim();
      final fallback = result.items.length == 1
          ? result.items.first.title
          : Uri.parse(uri.toString()).host;
      setState(() {
        _probing = false;
        _result = result;
        _probedUrl = uri.toString();
        _nameController.text = (defaultName == null || defaultName.isEmpty)
            ? fallback
            : defaultName;
        _attachNotifier.value =
            widget.store.customTabCount < SourceStore.maxTabs - 5
                ? _Attach.newTab
                : _Attach.home;
        _stage = '';
      });
    } on ProbeException catch (error) {
      if (!mounted) return;
      setState(() {
        _probing = false;
        _stage = '';
        _error = error.message;
        _errorHint = error.hint;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _probing = false;
        _stage = '';
        _error = '探测失败，请检查网络或换一个地址。';
        _errorHint = null;
      });
    }
  }

  Future<void> _saveProbed() async {
    final result = _result;
    final url = _probedUrl;
    if (result == null || url == null) return;
    final name = _nameController.text.trim().isEmpty
        ? result.siteTitle ?? Uri.parse(url).host
        : _nameController.text.trim();
    final attach = _attachNotifier.value;
    final id = widget.store.newSourceId();
    final record = SourceRecord(
      id: id,
      name: name,
      url: url,
      kind: result.kind.sourceKind,
      probedAt: DateTime.now().millisecondsSinceEpoch,
      warnings: result.warnings,
      items: List.unmodifiable(result.items),
    );
    final tab = await widget.store.addSource(
      record,
      createTab: attach == _Attach.newTab,
      tabTitle: name,
      attachHome: attach == _Attach.home,
    );
    if (!mounted) return;
    if (attach == _Attach.home) {
      await widget.store.setHomeSource(id);
    }
    if (!mounted) return;
    if (attach == _Attach.newTab && tab == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('页签数量已达上限，数据源已保存，可从数据源管理挂载。')),
      );
      Navigator.of(context).pop<String?>(null);
      return;
    }
    Navigator.of(context).pop<String?>(tab?.id);
  }

  Future<void> _openSaved(SourceRecord record, {bool useSource = false}) async {
    final store = widget.store;
    final mountedTab = store.tabForSource(record.id);
    final onHome = store.isSourceOnHome(record.id);
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
                child: Text(
                  record.name,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  '${record.kind.label} · ${record.entryCount} 条 · '
                  '${_formatProbeTime(record.probedAt)}',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 13,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.tab_unselected),
                title: Text(mountedTab == null ? '挂载为新页签' : '打开已有页签'),
                onTap: () => Navigator.of(sheetContext).pop('tab'),
              ),
              ListTile(
                leading: const Icon(Icons.home_outlined),
                title: Text(onHome ? '已在首页来源列表' : '加入首页'),
                enabled: !onHome,
                onTap: () => Navigator.of(sheetContext).pop('home'),
              ),
              ListTile(
                leading: const Icon(Icons.inventory_2_outlined),
                title: const Text('仅保存'),
                subtitle: const Text('不挂载，下次添加时仍可选用'),
                onTap: () => Navigator.of(sheetContext).pop('save'),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'tab':
        final tab = await store.attachSourceToNewTab(
          record.id,
          title: record.name,
        );
        if (!mounted) return;
        if (tab == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('页签数量已达上限。')),
          );
          return;
        }
        Navigator.of(context).pop<String?>(tab.id);
      case 'home':
        await store.attachSourceToHome(record.id);
        await store.setHomeSource(record.id);
        if (!mounted) return;
        Navigator.of(context).pop<String?>(null);
      default:
        if (!useSource) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已保留该数据源，可在添加时再次选择。')),
          );
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('添加数据源')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(
            '粘贴网页、JSON 接口或 .m3u8/.mp4 直链，自动识别其中的视频列表。',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.65)),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _urlController,
            enabled: !_probing,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _probe(),
            decoration: const InputDecoration(
              labelText: '数据源地址',
              hintText: 'https://example.com/videos',
              prefixIcon: Icon(Icons.link),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _probing ? null : _probe,
            icon: _probing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.travel_explore),
            label: Text(_probing ? (_stage.isEmpty ? '探测中…' : _stage) : '探测'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            _NoticeCard(
              icon: Icons.error_outline,
              title: _error!,
              message: _errorHint,
              tone: Theme.of(context).colorScheme.error,
            ),
          ],
          if (result != null) ...[
            const SizedBox(height: 20),
            _ProbePreview(
              result: result,
              url: _probedUrl ?? '',
              nameController: _nameController,
              attach: _attachNotifier,
              maxTabsReached:
                  widget.store.customTabCount >= SourceStore.maxTabs - 5,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _saveProbed,
              icon: const Icon(Icons.save_outlined),
              label: const Text('保存数据源'),
            ),
          ],
          const SizedBox(height: 28),
          const Divider(),
          const SizedBox(height: 12),
          Text(
            '已保存的数据源',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            '使用快照直接挂载，不会重新请求网络。',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
          ),
          const SizedBox(height: 8),
          ListenableBuilder(
            listenable: widget.store,
            builder: (context, _) {
              final records = widget.store.sources;
              if (records.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    '还没有保存的数据源。',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.45)),
                  ),
                );
              }
              return Column(
                children: [
                  for (final record in records)
                    _SavedSourceTile(
                      record: record,
                      tab: widget.store.tabForSource(record.id),
                      onHome: widget.store.isSourceOnHome(record.id),
                      onTap: () => _openSaved(record),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _SavedSourceTile extends StatelessWidget {
  const _SavedSourceTile({
    required this.record,
    required this.tab,
    required this.onHome,
    required this.onTap,
  });

  final SourceRecord record;
  final TabConfig? tab;
  final bool onHome;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mounted = tab != null || onHome;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: Colors.white.withValues(alpha: 0.08),
        child: Icon(_kindIcon(record.kind), size: 20),
      ),
      title: Text(record.name),
      subtitle: Text(
        '${record.kind.label} · ${record.entryCount} 条 · '
        '${mounted ? '已挂载' : '未挂载'}',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

class _ProbePreview extends StatelessWidget {
  const _ProbePreview({
    required this.result,
    required this.url,
    required this.nameController,
    required this.attach,
    required this.maxTabsReached,
  });

  final ProbeResult result;
  final String url;
  final TextEditingController nameController;
  final ValueNotifier<_Attach> attach;
  final bool maxTabsReached;

  @override
  Widget build(BuildContext context) {
    final items = result.items;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.check_circle, color: Colors.greenAccent.shade400, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '识别为${result.kind.label}，共 ${items.length} 条',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (final warning in result.warnings)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _NoticeCard(
              icon: Icons.info_outline,
              title: warning,
              tone: Colors.amber.shade300,
            ),
          ),
        TextField(
          controller: nameController,
          decoration: const InputDecoration(
            labelText: '名称',
            helperText: '会在页签与数据源列表里显示',
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 150,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length > 6 ? 6 : items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final item = items[index];
              return SizedBox(
                width: 104,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        height: 104,
                        width: 104,
                        child: _Cover(url: item.coverUrl),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Text(
          url,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.4),
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 12),
        ValueListenableBuilder<_Attach>(
          valueListenable: attach,
          builder: (context, value, _) {
            return SegmentedButton<_Attach>(
              segments: [
                ButtonSegment(
                  value: _Attach.newTab,
                  icon: const Icon(Icons.tab_unselected, size: 18),
                  label: const Text('页签'),
                  enabled: !maxTabsReached,
                ),
                const ButtonSegment(
                  value: _Attach.home,
                  icon: Icon(Icons.home_outlined, size: 18),
                  label: Text('首页'),
                ),
                const ButtonSegment(
                  value: _Attach.saveOnly,
                  icon: Icon(Icons.inventory_2_outlined, size: 18),
                  label: Text('仅保存'),
                ),
              ],
              selected: {value},
              onSelectionChanged: (selection) {
                if (selection.isNotEmpty) attach.value = selection.first;
              },
            );
          },
        ),
        if (maxTabsReached)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '页签数量已达上限，可加入首页或仅保存。',
              style: TextStyle(
                color: Colors.amber.shade300,
                fontSize: 12,
              ),
            ),
          ),
      ],
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.url});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final source = url;
    if (source == null || source.isEmpty) {
      return Container(
        color: Colors.white.withValues(alpha: 0.06),
        child: const Icon(Icons.movie_outlined, color: Colors.white38),
      );
    }
    return Image.network(
      source,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => Container(
        color: Colors.white.withValues(alpha: 0.06),
        child: const Icon(Icons.movie_outlined, color: Colors.white38),
      ),
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return Container(
          color: Colors.white.withValues(alpha: 0.06),
          child: const Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      },
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.icon,
    required this.title,
    this.message,
    this.tone,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final color = tone ?? Colors.white70;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(color: color)),
                if (message != null && message!.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    message!,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 页签管理：排序、显隐、重命名、删除。
class TabManagerPage extends StatefulWidget {
  const TabManagerPage({
    super.key,
    required this.store,
    required this.prober,
  });

  final SourceStore store;
  final SourceProber prober;

  @override
  State<TabManagerPage> createState() => _TabManagerPageState();
}

class _TabManagerPageState extends State<TabManagerPage> {
  Future<void> _deleteTab(TabConfig tab) async {
    final source = tab.sourceId == null
        ? null
        : widget.store.sourceById(tab.sourceId);
    var deleteSource = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('删除页签'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('确定删除页签「${tab.title}」吗？'),
                  if (source != null) ...[
                    const SizedBox(height: 12),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: deleteSource,
                      onChanged: (value) => setDialogState(
                        () => deleteSource = value ?? false,
                      ),
                      title: const Text('同时删除该数据源及其保存的列表'),
                      subtitle: Text(
                        '不勾选时保留「${source.name}」，下次添加可直接选用',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                    foregroundColor: Theme.of(context).colorScheme.onError,
                  ),
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('删除'),
                ),
              ],
            );
          },
        );
      },
    );
    if (confirmed != true) return;
    await widget.store.deleteTab(tab.id, deleteSource: deleteSource);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          deleteSource ? '页签与数据源已删除。' : '页签已删除，数据源仍保留。',
        ),
      ),
    );
  }

  Future<void> _rename(TabConfig tab) async {
    final name = await _promptText(
      context,
      title: '重命名页签',
      label: '页签名称',
      initial: tab.title,
    );
    if (name == null) return;
    await widget.store.renameTab(tab.id, name);
  }

  Future<void> _addTab() async {
    final tabId = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => AddSourcePage(
          store: widget.store,
          prober: widget.prober,
        ),
      ),
    );
    if (!mounted || tabId == null) return;
    if (widget.store.tabById(tabId) != null) {
      Navigator.of(context).pop(tabId);
    }
  }

  Future<void> _reset() async {
    final ok = await _confirm(
      context,
      title: '恢复默认页签',
      message: '只会恢复内置页签的名称、顺序与显隐；自定义页签与已保存的数据源不受影响。',
      confirmLabel: '恢复',
    );
    if (!ok) return;
    await widget.store.resetTabs();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final tabs = widget.store.tabs;
        final home = tabs.where((tab) => tab.isHome).toList();
        final favorites = tabs
            .where((tab) => tab.builtin == BuiltinTab.favorites)
            .toList();
        final middle = tabs
            .where(
              (tab) =>
                  !tab.isHome && tab.builtin != BuiltinTab.favorites,
            )
            .toList();
        return Scaffold(
          appBar: AppBar(
            title: const Text('管理页签'),
            actions: [
              IconButton(
                tooltip: '恢复默认',
                onPressed: _reset,
                icon: const Icon(Icons.settings_backup_restore),
              ),
            ],
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Text(
                  '长按拖动排序。首页固定第一、收藏固定最后；'
                  '隐藏的页签不会出现在顶部。',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 12,
                  ),
                ),
              ),
              Expanded(
                child: ReorderableListView.builder(
                  padding: const EdgeInsets.only(bottom: 12),
                  buildDefaultDragHandles: false,
                  itemCount: middle.length,
                  onReorder: (oldIndex, newIndex) {
                    if (oldIndex < newIndex) {
                      newIndex -= 1;
                    }
                    final order = middle.map((tab) => tab.id).toList();
                    final moved = order.removeAt(oldIndex);
                    order.insert(newIndex, moved);
                    widget.store.reorderTabs(order);
                  },
                  header: Column(
                    children: [
                      for (final tab in home)
                        _TabRow(
                          tab: tab,
                          visibilityEnabled: false,
                          onVisibilityChanged: null,
                          onRename: null,
                          onDelete: null,
                          dragIndex: null,
                        ),
                    ],
                  ),
                  footer: Column(
                    children: [
                      for (final tab in favorites)
                        _TabRow(
                          tab: tab,
                          visibilityEnabled: true,
                          onVisibilityChanged: (value) =>
                              widget.store.setTabVisible(tab.id, value),
                          onRename: null,
                          onDelete: null,
                          dragIndex: null,
                        ),
                    ],
                  ),
                  itemBuilder: (context, index) {
                    final tab = middle[index];
                    return _TabRow(
                      key: ValueKey(tab.id),
                      tab: tab,
                      visibilityEnabled: tab.canHide,
                      onVisibilityChanged: (value) =>
                          widget.store.setTabVisible(tab.id, value),
                      onRename: tab.canRename ? () => _rename(tab) : null,
                      onDelete: tab.canDelete ? () => _deleteTab(tab) : null,
                      dragIndex: index,
                    );
                  },
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _addTab,
                          icon: const Icon(Icons.add),
                          label: const Text('添加页签'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => SourceManagerPage(
                                  store: widget.store,
                                  prober: widget.prober,
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.dataset_outlined),
                          label: const Text('数据源管理'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TabRow extends StatelessWidget {
  const _TabRow({
    super.key,
    required this.tab,
    required this.visibilityEnabled,
    required this.onVisibilityChanged,
    required this.onRename,
    required this.onDelete,
    required this.dragIndex,
  });

  final TabConfig tab;
  final bool visibilityEnabled;
  final ValueChanged<bool>? onVisibilityChanged;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;
  final int? dragIndex;

  @override
  Widget build(BuildContext context) {
    final dimmed = !tab.visible;
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tab.title,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: dimmed ? Colors.white38 : Colors.white,
          ),
        ),
        Text(
          tab.isCustom ? '自定义 · ${tab.visible ? '显示' : '已隐藏'}' : '内置',
          style: TextStyle(
            fontSize: 12,
            color: Colors.white.withValues(alpha: dimmed ? 0.3 : 0.5),
          ),
        ),
      ],
    );
    return Material(
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Row(
          children: [
            if (dragIndex != null)
              ReorderableDragStartListener(
                index: dragIndex!,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                  child: Icon(Icons.drag_handle, color: Colors.white54),
                ),
              )
            else
              const SizedBox(width: 8),
            Icon(
              tab.isCustom ? Icons.dynamic_feed_outlined : Icons.tab,
              size: 20,
              color: dimmed ? Colors.white38 : Colors.white70,
            ),
            const SizedBox(width: 12),
            Expanded(child: title),
            if (onRename != null)
              IconButton(
                tooltip: '重命名「${tab.title}」',
                onPressed: onRename,
                icon: const Icon(Icons.edit_outlined, size: 20),
              ),
            if (onDelete != null)
              IconButton(
                tooltip: '删除「${tab.title}」',
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline, size: 20),
              ),
            Switch(
              value: tab.visible,
              onChanged: visibilityEnabled ? onVisibilityChanged : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// 数据源管理：查看、重命名、重新探测、挂载与删除。
class SourceManagerPage extends StatefulWidget {
  const SourceManagerPage({
    super.key,
    required this.store,
    required this.prober,
  });

  final SourceStore store;
  final SourceProber prober;

  @override
  State<SourceManagerPage> createState() => _SourceManagerPageState();
}

class _SourceManagerPageState extends State<SourceManagerPage> {
  bool _onlyUnmounted = false;
  String? _busyId;
  String _stage = '';

  Future<void> _reprobe(SourceRecord record) async {
    if (_busyId != null) return;
    setState(() {
      _busyId = record.id;
      _stage = '正在探测…';
    });
    try {
      final result = await widget.prober.probe(
        record.url,
        onStage: (stage) {
          if (mounted) setState(() => _stage = stage);
        },
      );
      await widget.store.updateSnapshot(
        record.id,
        items: result.items,
        kind: result.kind.sourceKind,
        warnings: result.warnings,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已更新，共 ${result.items.length} 条。')),
      );
    } on ProbeException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error.hint == null
                ? error.message
                : '${error.message} ${error.hint}',
          ),
          duration: const Duration(seconds: 6),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('重新探测失败，请检查网络后重试。')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyId = null;
          _stage = '';
        });
      }
    }
  }

  Future<void> _rename(SourceRecord record) async {
    final name = await _promptText(
      context,
      title: '重命名数据源',
      label: '名称',
      initial: record.name,
    );
    if (name == null) return;
    await widget.store.renameSource(record.id, name);
  }

  Future<void> _changeUrl(SourceRecord record) async {
    final input = await _promptText(
      context,
      title: '修改地址',
      label: '数据源地址',
      initial: record.url,
      helper: '保存前会先探测新地址，失败则不修改',
    );
    if (input == null || !mounted) return;
    setState(() {
      _busyId = record.id;
      _stage = '正在验证新地址…';
    });
    try {
      final result = await widget.prober.probe(
        input,
        onStage: (stage) {
          if (mounted) setState(() => _stage = stage);
        },
      );
      final uri = normalizeSourceUrl(input);
      await widget.store.updateSourceUrl(record.id, uri.toString());
      await widget.store.updateSnapshot(
        record.id,
        items: result.items,
        kind: result.kind.sourceKind,
        warnings: result.warnings,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('地址已更新，共 ${result.items.length} 条。')),
      );
    } on ProbeException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error.hint == null
                ? error.message
                : '${error.message} ${error.hint}',
          ),
          duration: const Duration(seconds: 6),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('新地址验证失败，已保留原地址。')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyId = null;
          _stage = '';
        });
      }
    }
  }

  Future<void> _mountTab(SourceRecord record) async {
    final tab = await widget.store.attachSourceToNewTab(
      record.id,
      title: record.name,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tab == null ? '页签数量已达上限。' : '已挂载为新页签。'),
      ),
    );
  }

  Future<void> _delete(SourceRecord record) async {
    final hasTab = widget.store.tabForSource(record.id) != null;
    final onHome = widget.store.isSourceOnHome(record.id);
    final ok = await _confirm(
      context,
      title: '删除数据源',
      message: hasTab || onHome
          ? '「${record.name}」仍被${hasTab ? '页签' : '首页来源'}使用，删除后会一并移除挂载。'
          : '确定删除「${record.name}」及其保存的列表吗？',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!ok) return;
    await widget.store.deleteSource(record.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('数据源已删除。')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final all = widget.store.sources;
        final records = _onlyUnmounted
            ? widget.store.unmountedSources
            : all;
        return Scaffold(
          appBar: AppBar(
            title: const Text('数据源管理'),
            actions: [
              IconButton(
                tooltip: '添加数据源',
                onPressed: () {
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => AddSourcePage(
                        store: widget.store,
                        prober: widget.prober,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Row(
                  children: [
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('全部')),
                        ButtonSegment(value: true, label: Text('未挂载')),
                      ],
                      selected: {_onlyUnmounted},
                      onSelectionChanged: (selection) {
                        setState(() => _onlyUnmounted = selection.first);
                      },
                    ),
                    const Spacer(),
                    Text(
                      '共 ${all.length} 个',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.5),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (_busyId != null)
                Column(
                  children: [
                    const LinearProgressIndicator(minHeight: 2),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        _stage,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  ],
                ),
              Expanded(
                child: records.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.dataset_outlined,
                              size: 44,
                              color: Colors.white.withValues(alpha: 0.3),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _onlyUnmounted ? '没有未挂载的数据源。' : '还没有数据源。',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.5),
                              ),
                            ),
                            const SizedBox(height: 12),
                            FilledButton.tonalIcon(
                              onPressed: () {
                                Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) => AddSourcePage(
                                      store: widget.store,
                                      prober: widget.prober,
                                    ),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.add),
                              label: const Text('添加数据源'),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 24),
                        itemCount: records.length,
                        itemBuilder: (context, index) {
                          final record = records[index];
                          return _SourceRow(
                            record: record,
                            tab: widget.store.tabForSource(record.id),
                            onHome: widget.store.isSourceOnHome(record.id),
                            isHomeSelected:
                                widget.store.isHomeSelected(record.id),
                            busy: _busyId == record.id,
                            enabled: _busyId == null,
                            onReprobe: () => _reprobe(record),
                            onRename: () => _rename(record),
                            onChangeUrl: () => _changeUrl(record),
                            onMountTab: () => _mountTab(record),
                            onAttachHome: () async {
                              await widget.store.attachSourceToHome(record.id);
                            },
                            onDetachHome: () async {
                              await widget.store.detachSourceFromHome(record.id);
                            },
                            onDelete: () => _delete(record),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.record,
    required this.tab,
    required this.onHome,
    required this.isHomeSelected,
    required this.busy,
    required this.enabled,
    required this.onReprobe,
    required this.onRename,
    required this.onChangeUrl,
    required this.onMountTab,
    required this.onAttachHome,
    required this.onDetachHome,
    required this.onDelete,
  });

  final SourceRecord record;
  final TabConfig? tab;
  final bool onHome;
  final bool isHomeSelected;
  final bool busy;
  final bool enabled;
  final VoidCallback onReprobe;
  final VoidCallback onRename;
  final VoidCallback onChangeUrl;
  final VoidCallback onMountTab;
  final VoidCallback onAttachHome;
  final VoidCallback onDetachHome;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final chips = <String>[
      record.kind.label,
      '${record.entryCount} 条',
      if (tab != null) '页签「${tab!.title}」',
      if (isHomeSelected) '首页当前来源' else if (onHome) '首页来源',
      if (tab == null && !onHome) '未挂载',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(14),
        ),
        padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_kindIcon(record.kind), color: Colors.white70, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    record.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    record.url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.white.withValues(alpha: 0.45),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final chip in chips)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.07),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            chip,
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.white.withValues(alpha: 0.65),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _formatProbeTime(record.probedAt),
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.white.withValues(alpha: 0.4),
                    ),
                  ),
                  if (busy)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: LinearProgressIndicator(minHeight: 2),
                    ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              enabled: enabled,
              onSelected: (value) {
                switch (value) {
                  case 'reprobe':
                    onReprobe();
                  case 'rename':
                    onRename();
                  case 'url':
                    onChangeUrl();
                  case 'tab':
                    onMountTab();
                  case 'home':
                    onAttachHome();
                  case 'detach':
                    onDetachHome();
                  case 'delete':
                    onDelete();
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'reprobe',
                  child: Text('重新探测'),
                ),
                const PopupMenuItem(
                  value: 'rename',
                  child: Text('重命名'),
                ),
                const PopupMenuItem(
                  value: 'url',
                  child: Text('修改地址'),
                ),
                if (tab == null)
                  const PopupMenuItem(
                    value: 'tab',
                    child: Text('挂载为新页签'),
                  ),
                if (!onHome)
                  const PopupMenuItem(
                    value: 'home',
                    child: Text('加入首页来源'),
                  ),
                if (onHome)
                  const PopupMenuItem(
                    value: 'detach',
                    child: Text('从首页移除'),
                  ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'delete',
                  child: Text(
                    '删除数据源',
                    style: TextStyle(color: Colors.redAccent.shade100),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
