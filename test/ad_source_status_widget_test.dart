import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/app_state.dart';
import 'package:qingying/data/direct_catalog.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/shell.dart' show SettingsPage;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class _UnusedDatabase implements Database {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('资源站列表显示三种广告状态并支持手动标记', (tester) async {
    SharedPreferences.setMockInitialValues({
      'source': jsonEncode(directSource.toJson()),
      'adSourceManualMarks': jsonEncode({
        'lzm3u8': 'hasAds',
        'bfzym3u8': 'noAds',
      }),
    });
    final prefs = await SharedPreferences.getInstance();
    final app = AppState(prefs, LibraryStore(_UnusedDatabase()));

    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(state: app, child: Scaffold(body: SettingsPage(app: app))),
      ),
    );
    await tester.tap(find.text('管理资源站'));
    await tester.pumpAndSettle();

    expect(find.textContaining('广告有广告'), findsOneWidget);
    expect(find.textContaining('广告无广告'), findsOneWidget);
    expect(find.textContaining('广告未知'), findsNWidgets(4));

    final lzTile = find.ancestor(
      of: find.text('量子资源'),
      matching: find.byType(CheckboxListTile),
    );
    await tester.tap(
      find.descendant(of: lzTile, matching: find.byIcon(Icons.more_vert)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('标记为无广告'));
    await tester.pumpAndSettle();

    expect(app.adSourceMark('lzm3u8'), SourceAdMark.noAds);
    expect(find.textContaining('广告无广告'), findsNWidgets(2));
  });

  testWidgets('自定义片源显示状态并支持清除手动标记', (tester) async {
    const source = SourceConfig(
      name: '测试片源',
      endpoint: 'https://example.com/api.php/provide/vod/',
    );
    SharedPreferences.setMockInitialValues({
      'source': jsonEncode(source.toJson()),
      'adSourceManualMarks': jsonEncode({'maccms:https://example.com/api.php/provide/vod/': 'hasAds'}),
    });
    final prefs = await SharedPreferences.getInstance();
    final app = AppState(prefs, LibraryStore(_UnusedDatabase()));

    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(state: app, child: Scaffold(body: SettingsPage(app: app))),
      ),
    );
    expect(find.textContaining('测试片源 · 广告有广告'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除手动标记'));
    await tester.pumpAndSettle();

    expect(app.adSourceMark(source.identity), SourceAdMark.unknown);
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(state: app, child: Scaffold(body: SettingsPage(app: app))),
      ),
    );
    expect(find.textContaining('测试片源 · 广告未知'), findsOneWidget);
  });
}
