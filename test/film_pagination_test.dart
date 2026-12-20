import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qingying/app_state.dart';
import 'package:qingying/data/catalog.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/shell.dart';

class _Library extends ChangeNotifier implements LibraryStore {
  @override
  Future<List<WatchEntry>> history(String source) async => [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Catalog extends EmptyProvider {
  final calls = <(String, String, int)>[];
  late final second = Completer<CatalogPage>();
  int count = 36;

  @override
  Future<List<Category>> categories() async => [const Category('2', '剧集')];

  CatalogPage result(int page) => CatalogPage(
    [for (var i = 0; i < count; i++) Film(id: '$page-$i', title: '影片$page-$i')],
    page,
    2,
  );

  @override
  Future<CatalogPage> browse({
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async {
    calls.add((category, query, page));
    if (page == 2 && !second.isCompleted) return second.future;
    return result(page);
  }
}

void main() {
  late _Catalog provider;
  late AppState app;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    provider = _Catalog();
    app = AppState(await SharedPreferences.getInstance(), _Library())
      ..provider = provider;
  });

  Future<void> bottom(WidgetTester tester) async {
    final scroll = tester.state<ScrollableState>(
      find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
  }

  testWidgets('首页和分类滚动自动翻页，重复滚动不重复发请求，末页停止', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: BrowsePage(app: app)),
      ),
    );
    await tester.pumpAndSettle();
    expect(provider.calls, [('', '', 1)]);
    await bottom(tester);
    await bottom(tester);
    expect(provider.calls, [('', '', 1), ('', '', 2)]);
    provider.second.complete(provider.result(2));
    await tester.pumpAndSettle();
    await bottom(tester);
    expect(find.text('影片2-35'), findsNWidgets(2));
    expect(provider.calls, hasLength(2));
    final state = tester.state<ScrollableState>(find.byType(Scrollable).first);
    state.position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('剧集'));
    await tester.pumpAndSettle();
    await bottom(tester);
    await tester.pumpAndSettle();
    expect(provider.calls.last, ('2', '', 2));
  });

  testWidgets('搜索翻页失败保留网格和位置，重试同一页', (tester) async {
    await tester.pumpWidget(MaterialApp(home: SearchPage(app: app)));
    await tester.enterText(find.byType(TextField), '星星');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await bottom(tester);
    expect(provider.calls.last, ('', '星星', 2));
    expect(find.text('影片1-35'), findsNWidgets(2));
    provider.second.completeError(const FormatException('断网'));
    await tester.pumpAndSettle();
    expect(find.text('影片1-35'), findsNWidgets(2));
    expect(provider.calls, hasLength(2));
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    await bottom(tester);
    expect(provider.calls, [('', '星星', 1), ('', '星星', 2), ('', '星星', 2)]);
    expect(find.text('影片2-35'), findsNWidgets(2));
  });

  testWidgets('首屏未填满也能继续加载', (tester) async {
    provider.count = 1;
    provider.second.complete(provider.result(2));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: BrowsePage(app: app)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('影片2-0'), findsNWidgets(2));
    expect(provider.calls, hasLength(2));
  });
}
