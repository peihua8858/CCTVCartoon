import 'dart:async';

import 'package:cctv_animation/app_theme.dart';
import 'package:cctv_animation/data/sources.dart';
import 'package:cctv_animation/util/app_form.dart';
import 'package:cctv_animation/util/tv_remote.dart';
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
  late final VoidCallback _tvMenuHandler = _showChannelPicker;
  bool _tv = false;
  bool _chromeVisible = true;
  Timer? _chromeTimer;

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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tv = AppForm.of(context).isTv;
    if (tv) TvUi.onMenu = _tvMenuHandler;
    if (tv == _tv) return;
    _tv = tv;
    TvUi.activity.removeListener(_onTvActivity);
    if (tv) {
      TvUi.activity.addListener(_onTvActivity);
      _showChrome();
    } else {
      _chromeTimer?.cancel();
      _chromeTimer = null;
      _chromeVisible = true;
    }
  }

  /// 电视端顶栏悬浮在播放画面上：遥控有操作时浮现，4 秒后淡出，
  /// 让 16:9 画面铺满整块屏幕、贴住左右边沿。
  void _onTvActivity() => _showChrome();

  void _showChrome() {
    _chromeTimer?.cancel();
    _chromeTimer = null;
    if (!_chromeVisible) setState(() => _chromeVisible = true);
    _scheduleHideChrome();
  }

  void _scheduleHideChrome() {
    if (!_chromeVisible || _chromeTimer != null) return;
    _chromeTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      _chromeTimer = null;
      if (_chromeVisible) setState(() => _chromeVisible = false);
    });
  }

  /// 电视遥控器没有触屏页签栏，用菜单键弹出可焦点导航的频道列表。
  Future<void> _showChannelPicker() async {
    final activeIndex = _activeIndex;
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return SimpleDialog(
          title: const Text('切换频道'),
          children: [
            for (var i = 0; i < widget.tabs.length; i++)
              ListTile(
                autofocus: i == activeIndex,
                title: Text(
                  widget.tabs[i].title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                trailing: i == activeIndex
                    ? const Icon(Icons.check, color: kAccent)
                    : null,
                onTap: () => Navigator.of(dialogContext).pop(widget.tabs[i].id),
              ),
          ],
        );
      },
    );
    if (selected != null) widget.onTabSelected(selected);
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
        Iterable.generate(ids.length)
            .any((index) => ids[index] != oldIds[index]);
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
    TvUi.activity.removeListener(_onTvActivity);
    _chromeTimer?.cancel();
    if (identical(TvUi.onMenu, _tvMenuHandler)) TvUi.onMenu = null;
    _tabs.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeTab = widget.tabs[_activeIndex];
    final tv = AppForm.of(context).isTv;
    final tabBarHeight = tv ? 58.0 : 46.0;
    final appBar = AppBar(
        toolbarHeight: tv ? 64 : null,
        leading: const Icon(Icons.play_circle_outline),
        title: const Text(
          '动画剧场',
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
          preferredSize: Size.fromHeight(tabBarHeight),
          child: SizedBox(
            height: tabBarHeight,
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
                    labelStyle: TextStyle(
                      fontSize: tv ? 17 : 15,
                      fontWeight: FontWeight.w700,
                    ),
                    unselectedLabelStyle: TextStyle(
                      fontSize: tv ? 17 : 15,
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
    );
    return Scaffold(
      backgroundColor: Colors.black,
      // 电视端画面贴住屏幕四边：顶栏改为悬浮层，播放器占满整窗。
      extendBodyBehindAppBar: tv,
      appBar: tv
          ? TvAutoHideAppBar(visible: _chromeVisible, child: appBar)
          : appBar,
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

/// 电视端顶栏：遥控操作时浮现，4 秒无操作后淡出，让画面铺满整屏。
class TvAutoHideAppBar extends StatelessWidget implements PreferredSizeWidget {
  const TvAutoHideAppBar({
    super.key,
    required this.visible,
    required this.child,
  });

  final bool visible;
  final PreferredSizeWidget child;

  @override
  Size get preferredSize => child.preferredSize;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: child,
      ),
    );
  }
}
