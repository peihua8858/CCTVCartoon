import 'dart:convert';

import 'package:cctv_animation/data/cctv_resolver.dart';
import 'package:cctv_animation/main.dart';
import 'package:cctv_animation/player/preload_pool.dart';
import 'package:cctv_animation/data/probe.dart';
import 'package:cctv_animation/features/sources/source_ui.dart';
import 'package:cctv_animation/data/sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _channel = MethodChannel('cn.qorder.animation/hls_player');

Future<void> _pump(WidgetTester tester, {int times = 30}) async {
  for (var index = 0; index < times; index++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  // 完成播放器准备，避免 30 秒准备超时定时器残留导致测试失败。
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(
      const MethodCall('event', {
        'type': 'prepared',
        'duration': 60000,
        'width': 480,
        'height': 270,
      }),
    ),
    (_) {},
  );
  await tester.pump();
}

void _mockPlayer(WidgetTester tester) {
  var textureId = 30;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
    call,
  ) async {
    if (call.method == 'initialize') return {'textureId': textureId++};
    return null;
  });
  addTearDown(() {
    VideoPreloadPool.instance.release();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      null,
    );
  });
}

SourceItem _directItem(String title, String url) =>
    SourceItem(title: title, pageUrl: url);

SourceRecord _record(
  SourceStore store, {
  String name = '我的来源',
  String url = 'https://cdn.example.com/list.m3u8',
  SourceKind kind = SourceKind.media,
  int probedAt = 1712345678000,
  List<SourceItem>? items,
}) {
  return SourceRecord(
    id: store.newSourceId(),
    name: name,
    url: url,
    kind: kind,
    probedAt: probedAt,
    items: items ??
        [
          _directItem('直链甲', 'https://cdn.example.com/a.m3u8'),
          _directItem('直链乙', 'https://cdn.example.com/b.m3u8'),
        ],
  );
}

Widget _app({
  required CctvResolver resolver,
  required SourceStore store,
  required SourceProber prober,
}) {
  return CctvAnimationApp(
    resolver: resolver,
    sources: store,
    prober: prober,
  );
}

void main() {
  testWidgets('自定义页签直接展示快照，切换页签不会重新探测', (tester) async {
    _mockPlayer(tester);
    final storage = MemorySourceStorage();
    final store = SourceStore(storage: storage);
    await store.load();
    final record = _record(store);
    await store.addSource(record);

    var resolverRequests = 0;
    var probeRequests = 0;
    final resolver = CctvResolver(
      client: MockClient((request) async {
        resolverRequests++;
        return http.Response('', 503);
      }),
    );
    final prober = SourceProber(
      client: MockClient((request) async {
        probeRequests++;
        return http.Response('', 503);
      }),
    );

    await tester.pumpWidget(
      _app(resolver: resolver, store: store, prober: prober),
    );
    await _pump(tester);
    final baseline = resolverRequests;

    await tester.tap(find.text('我的来源'));
    await _pump(tester);
    expect(find.textContaining('直链甲'), findsWidgets);
    expect(probeRequests, 0);
    expect(resolverRequests, baseline);

    await tester.tap(find.text('首页'));
    await _pump(tester);
    await tester.tap(find.text('我的来源'));
    await _pump(tester);
    expect(find.textContaining('直链甲'), findsWidgets);
    expect(probeRequests, 0);
    expect(resolverRequests, baseline);
  });

  testWidgets('从未探测的页签自动探测一次，之后读快照', (tester) async {
    _mockPlayer(tester);
    final store = SourceStore(storage: MemorySourceStorage());
    await store.load();
    final record = SourceRecord(
      id: store.newSourceId(),
      name: '新来源',
      url: 'https://api.example.com/list',
      kind: SourceKind.api,
      probedAt: 0,
      items: const [],
    );
    await store.addSource(record);

    var probeRequests = 0;
    final prober = SourceProber(
      client: MockClient((request) async {
        probeRequests++;
        return http.Response(
          jsonEncode({
            'data': {
              'list': [
                {'title': '接口甲', 'url': 'https://cdn.example.com/a.m3u8'},
                {'title': '接口乙', 'url': 'https://cdn.example.com/b.m3u8'},
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final resolver = CctvResolver(
      client: MockClient((request) async => http.Response('', 503)),
    );

    await tester.pumpWidget(
      _app(resolver: resolver, store: store, prober: prober),
    );
    await _pump(tester);
    await tester.tap(find.text('新来源'));
    await _pump(tester);

    expect(find.textContaining('接口甲'), findsWidgets);
    expect(probeRequests, 1);
    expect(store.sourceById(record.id)?.entryCount, 2);

    await tester.tap(find.text('首页'));
    await _pump(tester);
    await tester.tap(find.text('新来源'));
    await _pump(tester);
    expect(probeRequests, 1);
  });

  testWidgets('添加页签时可复用已保存来源且不发起探测', (tester) async {
    _mockPlayer(tester);
    final store = SourceStore(storage: MemorySourceStorage());
    await store.load();
    final record = _record(store, name: '收藏片源');
    await store.addSource(record, createTab: false);

    var probeRequests = 0;
    final prober = SourceProber(
      client: MockClient((request) async {
        probeRequests++;
        return http.Response('', 503);
      }),
    );
    final resolver = CctvResolver(
      client: MockClient((request) async => http.Response('', 503)),
    );

    await tester.pumpWidget(
      _app(resolver: resolver, store: store, prober: prober),
    );
    await _pump(tester);

    await tester.tap(find.byTooltip('添加数据源'));
    await tester.pumpAndSettle();
    expect(find.text('已保存的数据源'), findsOneWidget);

    await tester.tap(find.text('收藏片源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('挂载为新页签'));
    await tester.pump();
    await _pump(tester);

    expect(find.text('收藏片源'), findsWidgets);
    expect(find.textContaining('直链甲'), findsWidgets);
    expect(probeRequests, 0);
    expect(store.tabForSource(record.id), isNotNull);
  });

  testWidgets('删除页签默认保留来源，勾选后连带删除', (tester) async {
    _mockPlayer(tester);
    final store = SourceStore(storage: MemorySourceStorage());
    await store.load();
    final record = _record(store);
    final tab = await store.addSource(record);
    final prober = SourceProber(
      client: MockClient((request) async => http.Response('', 503)),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: TabManagerPage(store: store, prober: prober),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('删除「我的来源」'));
    await tester.pumpAndSettle();
    expect(find.text('删除页签'), findsOneWidget);
    expect(find.text('同时删除该数据源及其保存的列表'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(store.tabById(tab!.id), isNull);
    expect(store.sourceById(record.id), isNotNull);
    expect(store.unmountedSources.single.id, record.id);

    final reattached = await store.attachSourceToNewTab(record.id);
    expect(reattached, isNotNull);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('删除「我的来源」'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同时删除该数据源及其保存的列表'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(store.sourceById(record.id), isNull);
    expect(store.tabs.any((item) => item.sourceId == record.id), isFalse);
  });

  testWidgets('首页切换来源后直接使用快照，不再请求内置目录', (tester) async {
    _mockPlayer(tester);
    final store = SourceStore(storage: MemorySourceStorage());
    await store.load();
    final record = _record(store, name: '首页片源');
    await store.addSource(record, createTab: false, attachHome: true);

    var resolverRequests = 0;
    final resolver = CctvResolver(
      client: MockClient((request) async {
        resolverRequests++;
        return http.Response('', 503);
      }),
    );
    final prober = SourceProber(
      client: MockClient((request) async => http.Response('', 503)),
    );

    await tester.pumpWidget(
      _app(resolver: resolver, store: store, prober: prober),
    );
    await _pump(tester);
    final baseline = resolverRequests;

    await tester.tap(find.text('来源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('首页片源'));
    await _pump(tester);

    expect(find.textContaining('直链甲'), findsWidgets);
    expect(store.isHomeSelected(record.id), isTrue);
    expect(resolverRequests, baseline);
  });

  testWidgets('隐藏的自定义页签不出现在顶部', (tester) async {
    _mockPlayer(tester);
    final store = SourceStore(storage: MemorySourceStorage());
    await store.load();
    final record = _record(store, name: '隐藏来源');
    final tab = await store.addSource(record);
    await store.setTabVisible(tab!.id, false);

    final resolver = CctvResolver(
      client: MockClient((request) async => http.Response('', 503)),
    );
    final prober = SourceProber(
      client: MockClient((request) async => http.Response('', 503)),
    );

    await tester.pumpWidget(
      _app(resolver: resolver, store: store, prober: prober),
    );
    await _pump(tester);

    expect(find.text('隐藏来源'), findsNothing);
    expect(find.text('首页'), findsOneWidget);
  });
}
