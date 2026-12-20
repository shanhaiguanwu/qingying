import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/app_state.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/data/watch_frame_backfill.dart';
import 'package:qingying/domain/models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show inMemoryDatabasePath;

const _film = Film(
  id: 'film-1',
  title: '测试',
  lines: [
    PlayLine('线路', [Episode('第1集', 'https://example.test/1.m3u8')]),
  ],
);

Future<AppState> _state() async {
  SharedPreferences.setMockInitialValues({});
  final app = AppState(
    await SharedPreferences.getInstance(),
    await LibraryStore.open(databasePath: inMemoryDatabasePath),
  );
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(WatchFrameBackfill.resetForTest);
  tearDown(WatchFrameBackfill.resetForTest);

  test('只为有进度的观看记录补帧，并按同一进度去重', () async {
    final app = await _state();
    addTearDown(app.library.db.close);
    var calls = 0;
    WatchFrameBackfill.captureOverride = (app, entry) async {
      calls++;
      return true;
    };
    const entry = WatchEntry(_film, 0, 0, 1000, 2000, 1);
    expect(await WatchFrameBackfill.request(app, entry), isTrue);
    expect(calls, 1);
    expect(await WatchFrameBackfill.request(app, entry), isFalse);
    expect(calls, 1);

    const noProgress = WatchEntry(_film, 0, 0, 0, 2000, 1);
    expect(await WatchFrameBackfill.request(app, noProgress), isFalse);
    expect(calls, 1);

    const moved = WatchEntry(_film, 0, 0, 5000, 2000, 1);
    expect(await WatchFrameBackfill.request(app, moved), isTrue);
    expect(calls, 2);
  });

  test('并发请求共享一次抓帧，只执行一次抓帧', () async {
    final app = await _state();
    addTearDown(app.library.db.close);
    var calls = 0;
    final gate = Completer<bool>();
    WatchFrameBackfill.captureOverride = (app, entry) {
      calls++;
      return gate.future;
    };
    const entry = WatchEntry(_film, 0, 0, 1000, 2000, 1);
    final first = WatchFrameBackfill.request(app, entry);
    final second = WatchFrameBackfill.request(app, entry);
    expect(calls, 1);
    gate.complete(true);
    expect(await first, isTrue);
    expect(await second, isTrue);
  });
}
