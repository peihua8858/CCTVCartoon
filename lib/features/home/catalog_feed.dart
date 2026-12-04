import 'package:cctv_animation/app_theme.dart';
import 'package:cctv_animation/data/sources.dart';
import 'package:flutter/material.dart';

class CatalogFeed extends StatefulWidget {
  const CatalogFeed({
    super.key,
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
  State<CatalogFeed> createState() => CatalogFeedState();
}

class CatalogFeedState extends State<CatalogFeed>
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
  void didUpdateWidget(covariant CatalogFeed oldWidget) {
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
                    indicatorColor: kAccent,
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
