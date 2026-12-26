import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'package:media_kit/media_kit.dart';
import 'package:qingying/app_state.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/platform/native_bridge.dart';
import 'package:qingying/ui/account_page.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  Future<void> until(
    WidgetTester tester,
    bool Function() condition, {
    int seconds = 30,
  }) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (!condition()) {
      if (DateTime.now().isAfter(end)) throw TestFailure('本地互动测试等待超时');
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> click(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<Map<String, dynamic>> remoteState() async {
    final client = HttpClient();
    try {
      final r = await (await client.getUrl(
        Uri.parse('http://10.0.2.2:18767/state'),
      )).close();
      return jsonDecode(await utf8.decoder.bind(r).join());
    } finally {
      client.close();
    }
  }

  testWidgets('本地登录会话加密、云片库同步', (tester) async {
    MediaKit.ensureInitialized();
    final client = HttpClient();
    await (await client.getUrl(Uri.parse('http://10.0.2.2:18767/reset')))
        .close();
    client.close();
    await NativeBridge.clearSession();
    SharedPreferences.setMockInitialValues({});
    final state = AppState(
      await SharedPreferences.getInstance(),
      await LibraryStore.open(),
    );
    await state.setSource(
      const SourceConfig(
        name: '本地互动验证',
        endpoint: 'http://10.0.2.2:18767/original',
        kind: 'original',
      ),
    );
    await state.library.db.delete(
      'favorites',
      where: 'source=?',
      whereArgs: [state.sourceId],
    );
    await state.library.db.delete(
      'history',
      where: 'source=?',
      whereArgs: [state.sourceId],
    );
    const film = Film(
      id: '55',
      title: '本机测试收藏',
      typeId: '1',
      lines: [
        PlayLine(
          '测试线路',
          [Episode('正片', 'http://10.0.2.2:18767/long.mp4')],
          {'code': 'fixture-line'},
        ),
      ],
    );
    await state.library.toggleFavorite(state.sourceId, film);
    await state.library.remember(state.sourceId, film, 0, 0, 1500, 12000);
    await tester.pumpWidget(MaterialApp(home: AccountPage(app: state)));
    await tester.enterText(find.byType(TextField).at(0), 'fixture-user');
    await tester.enterText(find.byType(TextField).at(1), 'wrong-password');
    await click(tester, find.widgetWithText(FilledButton, '登录'));
    await until(tester, () => find.text('账号或密码不正确').evaluate().isNotEmpty);
    expect(await NativeBridge.readSession(), isNull);
    await tester.enterText(find.byType(TextField).at(1), 'fixture-password');
    await click(tester, find.widgetWithText(FilledButton, '登录'));
    await until(tester, () => state.hasAccount);
    final saved = await NativeBridge.readSession();
    expect(saved, contains('fixture-session-only'));
    final support = await getApplicationSupportDirectory();
    final xml = await File(
      '${support.parent.path}/shared_prefs/qingying_account.xml',
    ).readAsString();
    expect(xml, contains('cipher'));
    expect(xml, isNot(contains('fixture-session-only')));
    expect(xml, isNot(contains('fixture-password')));
    final restored = AppState(state.prefs, state.library);
    await restored.restoreSession();
    expect(restored.hasAccount, true);
    await click(tester, find.text('云端收藏'));
    await until(tester, () => find.text('云端测试收藏').evaluate().isNotEmpty);
    await click(tester, find.byTooltip('同步本机收藏'));
    await click(tester, find.widgetWithText(FilledButton, '开始同步'));
    await until(tester, () => find.text('本机测试收藏').evaluate().isNotEmpty);
    await click(tester, find.byType(BackButton).first);
    await click(tester, find.text('云端观看历史'));
    await click(tester, find.byTooltip('同步本机历史'));
    await click(tester, find.widgetWithText(FilledButton, '开始同步'));
    await until(tester, () => find.text('本机测试收藏').evaluate().isNotEmpty);
    final snapshot = await remoteState();
    expect(snapshot['history'][0]['watch_time'], 1500);
    expect(snapshot['history'][0]['player_code'], 'fixture-line');
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(milliseconds: 500));
    await state.signOut();
    expect(await NativeBridge.readSession(), isNull);
    expect(state.hasAccount, false);
  });
}
