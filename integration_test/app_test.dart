import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:qingying/main.dart' as app;
import 'package:qingying/ui/common.dart';
import 'package:qingying/ui/movie_page.dart';
import 'package:qingying/platform/native_bridge.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/data/hls_manifest.dart';
import 'package:qingying/app_state.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  Future<void> until(
    WidgetTester tester,
    bool Function() condition, {
    int seconds = 40,
  }) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (!condition()) {
      if (DateTime.now().isAfter(end)) throw TestFailure('等待条件超时');
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  Future<String> hlsPlan(String kind) async {
    final uri = Uri.parse('http://10.0.2.2:18766/$kind/index.m3u8');
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(uri)).close();
      final text = await utf8.decodeStream(response);
      final parsed = HlsManifestParser.parse(uri, text);
      final media = parsed.media;
      if (media == null) throw TestFailure('测试清单没有媒体分片');
      return jsonEncode(
        HlsDownloadPlan(
          sourceUri: uri,
          selectedVariant: null,
          playlist: media,
        ).toJson(),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> resetApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('真实目录、在线播放、收藏、历史和原生离线缓存', (tester) async {
    final clean = await LibraryStore.open();
    await clean.db.delete(
      'favorites',
      where: 'source=?',
      whereArgs: ['maccms:http://10.0.2.2:18765/api'],
    );
    await clean.db.delete(
      'history',
      where: 'source=?',
      whereArgs: ['maccms:http://10.0.2.2:18765/api'],
    );
    await clean.db.close();
    SharedPreferences.setMockInitialValues({
      'source': jsonEncode({
        'name': '验证片源',
        'endpoint': 'http://10.0.2.2:18765/api',
      }),
    });
    await resetApp(tester);
    app.main();
    await until(tester, () => find.byType(FilmTile).evaluate().isNotEmpty);
    await tester.tap(find.byType(FilmTile).first);
    await tester.pump();
    await until(tester, () => find.byType(Video).evaluate().isNotEmpty);
    final video = tester.widget<Video>(find.byType(Video).first);
    await until(
      tester,
      () => video.controller.player.state.position.inMilliseconds > 1000,
      seconds: 60,
    );
    expect(video.controller.player.state.duration.inSeconds, greaterThan(1));
    await resetApp(tester);
    await NativeBridge.download('集成验证缓存', 'http://10.0.2.2:18765/bee.mp4', {});
    Map<String, dynamic>? task;
    final end = DateTime.now().add(const Duration(seconds: 40));
    while (DateTime.now().isBefore(end)) {
      final tasks = await NativeBridge.tasks();
      task = tasks.where((t) => t['title'] == '集成验证缓存').firstOrNull;
      if (task?['state'] == 'complete') break;
      if (task?['state'] == 'failed') {
        throw TestFailure(task?['error'].toString() ?? '原生下载失败');
      }
      await tester.pump(const Duration(seconds: 1));
    }
    expect(task?['state'], 'complete');
    expect((task?['bytes'] as num), greaterThan(100000));
    app.main();
    await until(tester, () => find.byType(FilmTile).evaluate().isNotEmpty);
    final currentApp = AppScope.of(tester.element(find.byType(FilmTile).first));
    final local = Film(
      id: 'local:${task!['id']}',
      title: '验证离线播放',
      lines: [
        PlayLine('离线', [Episode('正片', task['path'])]),
      ],
    );
    final ctx = tester.element(find.byType(FilmTile).first);
    Navigator.of(ctx).push(
      MaterialPageRoute<void>(
          builder: (_) => MoviePage(app: currentApp, initial: local, local: true),
      ),
    );
    await tester.pump();
    await until(tester, () => find.byType(Video).evaluate().isNotEmpty);
    final offline = tester.widget<Video>(find.byType(Video).first);
    await until(
      tester,
      () => offline.controller.player.state.position.inMilliseconds > 1000,
      seconds: 40,
    );
    expect(offline.controller.player.state.duration.inSeconds, greaterThan(1));
    await resetApp(tester);
    await NativeBridge.taskAction('remove', task['id']);
  }, timeout: const Timeout(Duration(minutes: 4)));

  testWidgets('HLS与AES点播缓存完成', (tester) async {
    SharedPreferences.setMockInitialValues({
      'source': jsonEncode({
        'name': '验证片源',
        'endpoint': 'http://10.0.2.2:18765/api',
      }),
    });
    await resetApp(tester);
    app.main();
    await until(tester, () => find.byType(FilmTile).evaluate().isNotEmpty);
    await tester.tap(find.byType(FilmTile).first);
    await tester.pump();
    await until(tester, () => find.byType(Video).evaluate().isNotEmpty);
    await tester.tap(find.byType(BackButton).first);
    await tester.pump(const Duration(seconds: 1));
    for (final kind in ['plain', 'aes']) {
      final title = 'HLS集成验证-$kind';
      await NativeBridge.download(
        title,
        'http://10.0.2.2:18766/$kind/index.m3u8',
        {},
        hlsPlan: await hlsPlan(kind),
      );
      Map<String, dynamic>? task;
      final end = DateTime.now().add(const Duration(seconds: 40));
      while (DateTime.now().isBefore(end)) {
        final tasks = await NativeBridge.tasks();
        task = tasks.where((t) => t['title'] == title).firstOrNull;
        if (task?['state'] == 'complete') break;
        if (task?['state'] == 'failed') {
          throw TestFailure(task?['error'].toString() ?? 'HLS缓存失败');
        }
        await tester.pump(const Duration(seconds: 1));
      }
      expect(task?['state'], 'complete');
      expect(task?['segments'], 2);
      await NativeBridge.taskAction('remove', task!['id']);
    }
  }, timeout: const Timeout(Duration(minutes: 4)));

  testWidgets('Android HLS 计划能恢复并重新下载损坏分片', (tester) async {
    await resetApp(tester);
    app.main();
    await tester.pump(const Duration(seconds: 1));
    const title = 'Android HLS 计划恢复';
    await NativeBridge.download(
      title,
      'http://10.0.2.2:18766/aes/index.m3u8',
      {},
      hlsPlan: await hlsPlan('aes'),
    );
    Map<String, dynamic>? task;
    final end = DateTime.now().add(const Duration(seconds: 40));
    while (DateTime.now().isBefore(end)) {
      task = (await NativeBridge.tasks())
          .where((item) => item['title'] == title)
          .firstOrNull;
      if (task?['state'] == 'complete') break;
      if (task?['state'] == 'failed') {
        throw TestFailure(task?['error'].toString() ?? 'Android HLS计划失败');
      }
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(task?['state'], 'complete');
    final first = File('${File(task!['path'] as String).parent.path}/0.ts');
    await first.writeAsBytes(const [1, 2, 3], flush: true);
    await NativeBridge.taskAction('pause', task['id'] as String);
    await NativeBridge.taskAction('resume', task['id'] as String);
    Map<String, dynamic>? restored;
    final recoveryEnd = DateTime.now().add(const Duration(seconds: 40));
    while (DateTime.now().isBefore(recoveryEnd)) {
      restored = (await NativeBridge.tasks())
          .where((item) => item['id'] == task!['id'])
          .firstOrNull;
      if (restored?['state'] == 'complete') break;
      if (restored?['state'] == 'failed') {
        throw TestFailure(restored?['error'].toString() ?? 'Android HLS恢复失败');
      }
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(restored?['state'], 'complete');
    expect(await first.length(), greaterThan(3));
    await NativeBridge.taskAction('remove', task['id'] as String);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
