import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/app_state.dart';
import 'package:qingying/data/catalog.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/data/source_config_transfer.dart';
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

  const source = SourceConfig(
    name: '测试片源',
    endpoint: 'https://example.com/api.php/provide/vod/',
    headers: {'X-Token': 'secret'},
  );

  test('片源配置导出可完整往返', () {
    final encoded = encodeSourceConfigBundle(
      const SourceConfigBundle(
        source: source,
        disabledSites: {'xiguam3u8', 'bfzym3u8'},
        usePrimary: false,
        autoUpdateSource: false,
      ),
    );
    final decoded = decodeSourceConfigBundle(encoded);
    expect(decoded.source.name, source.name);
    expect(decoded.source.endpoint, source.endpoint);
    expect(decoded.source.kind, 'maccms');
    expect(decoded.source.headers, {'X-Token': 'secret'});
    expect(decoded.disabledSites, {'xiguam3u8', 'bfzym3u8'});
    expect(decoded.usePrimary, isFalse);
    expect(decoded.autoUpdateSource, isFalse);
    expect(jsonDecode(encoded)['format'], sourceConfigTransferFormat);
    expect(jsonDecode(encoded)['version'], sourceConfigTransferVersion);
  });

  test('片源配置拒绝空文本、坏 JSON、错误格式与不支持的版本', () {
    expect(
      () => decodeSourceConfigBundle(''),
      throwsA(predicate((e) => e.toString().contains('片源配置为空'))),
    );
    expect(
      () => decodeSourceConfigBundle('not json'),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => decodeSourceConfigBundle('{}'),
      throwsA(predicate((e) => e.toString().contains('不是清影的片源配置'))),
    );
    final map = jsonDecode(
      encodeSourceConfigBundle(const SourceConfigBundle(source: source)),
    ) as Map<String, dynamic>;
    map['version'] = 2;
    expect(
      () => decodeSourceConfigBundle(jsonEncode(map)),
      throwsA(predicate((e) => e.toString().contains('不支持的片源配置版本'))),
    );
    map['version'] = 1;
    map['source'] = {'name': '坏地址', 'endpoint': 'not a url'};
    expect(
      () => decodeSourceConfigBundle(jsonEncode(map)),
      throwsFormatException,
    );
  });

  test('AppState 导出后可在另一份状态导入并恢复片源与开关', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final app = AppState(prefs, LibraryStore(_UnusedDatabase()));
    await app.setSource(source);
    await prefs.setStringList('disabledSites', ['xiguam3u8']);
    await prefs.setBool('usePrimary', false);
    await prefs.setBool('autoUpdateSource', false);
    final exported = app.exportSourceConfig();

    SharedPreferences.setMockInitialValues({});
    final otherPrefs = await SharedPreferences.getInstance();
    final other = AppState(otherPrefs, LibraryStore(_UnusedDatabase()));
    await other.importSourceConfig(exported);

    expect(other.source!.name, source.name);
    expect(other.source!.endpoint, source.endpoint);
    expect(other.source!.headers, {'X-Token': 'secret'});
    expect(other.provider, isA<MacCmsProvider>());
    expect(otherPrefs.getStringList('disabledSites'), ['xiguam3u8']);
    expect(otherPrefs.getBool('usePrimary'), isFalse);
    expect(otherPrefs.getBool('autoUpdateSource'), isFalse);
  });

  test('导入片源配置只接受格式正确的 JSON 并提示中文错误', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final app = AppState(prefs, LibraryStore(_UnusedDatabase()));
    await expectLater(app.importSourceConfig('{}'), throwsFormatException);
    expect(app.source?.kind, isNot('maccms'));
  });

  testWidgets('设置页提供导出 / 导入入口，复制导出内容并可导入配置', (tester) async {
    String? clipboardText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboardText = (call.arguments as Map)['text'] as String?;
            return null;
          }
          if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': clipboardText};
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final app = AppState(prefs, LibraryStore(_UnusedDatabase()));
    await app.setSource(source);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsPage(app: app)),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('导出 / 导入片源配置'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('导出 / 导入片源配置'));
    await tester.pumpAndSettle();
    expect(find.text('复制导出内容'), findsOneWidget);

    await tester.tap(find.text('复制导出内容'));
    await tester.pump();
    expect(clipboardText, isNotNull);
    expect(clipboardText, contains(sourceConfigTransferFormat));
    expect(find.text('片源配置已复制到剪贴板'), findsOneWidget);

    final imported = encodeSourceConfigBundle(
      const SourceConfigBundle(
        source: SourceConfig(
          name: '导入的片源',
          endpoint: 'https://imported.example/api.php/provide/vod/',
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), imported);
    await tester.tap(find.text('导入并保存'));
    await tester.pumpAndSettle();
    expect(app.source!.name, '导入的片源');
    expect(
      app.source!.endpoint,
      'https://imported.example/api.php/provide/vod/',
    );
  });
}
