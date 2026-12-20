import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/data/watch_frames.dart';
import 'package:qingying/domain/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show inMemoryDatabasePath;

Future<Uint8List> solid(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    const Rect.fromLTWH(0, 0, 320, 180),
    Paint()..color = color,
  );
  final image = await recorder.endRecording().toImage(320, 180);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  // 黑帧判定要真的解码图片，需要测试 binding。
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('qingying-watch-frames');
    WatchFrames.root = root;
  });

  tearDown(() async {
    WatchFrames.root = null;
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('按片源和影片保存、覆盖、移除与清空', () async {
    expect(await WatchFrames.file('s', 'a'), isNull);

    await WatchFrames.save('s', 'a', Uint8List.fromList([1, 2, 3]));
    final saved = await WatchFrames.file('s', 'a');
    expect(saved, isNotNull);
    expect(await saved!.readAsBytes(), [1, 2, 3]);

    // 不同片源或不同影片互不覆盖。
    await WatchFrames.save('s', 'b', Uint8List.fromList([4]));
    await WatchFrames.save('t', 'a', Uint8List.fromList([5]));
    expect((await WatchFrames.file('s', 'a'))!.lengthSync(), 3);
    expect((await WatchFrames.file('s', 'b'))!.lengthSync(), 1);
    expect((await WatchFrames.file('t', 'a'))!.lengthSync(), 1);

    // 同一影片再次保存会覆盖旧帧，不能留下临时文件或旧内容。
    await WatchFrames.save('s', 'a', Uint8List.fromList([9, 9]));
    final overwritten = await WatchFrames.file('s', 'a');
    expect(await overwritten!.readAsBytes(), [9, 9]);
    expect(await File('${overwritten.path}.tmp').exists(), isFalse);
    expect(await File('${overwritten.path}.bak').exists(), isFalse);

    await WatchFrames.remove('s', 'a');
    expect(await WatchFrames.file('s', 'a'), isNull);
    expect(await WatchFrames.file('s', 'b'), isNotNull);

    await WatchFrames.clear();
    expect(await WatchFrames.file('s', 'b'), isNull);
    expect(await WatchFrames.file('t', 'a'), isNull);
  });

  test('超出保留数量时删掉最旧的帧', () async {
    for (var i = 0; i < WatchFrames.keep + 5; i++) {
      await WatchFrames.save('s', 'film-$i', Uint8List.fromList([i]));
      // 让修改时间有先后，裁剪才有确定顺序。
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final left = await Directory('${root.path}/watch-frames')
        .list()
        .where((e) => e is File)
        .length;
    expect(left, WatchFrames.keep);
    expect(await WatchFrames.file('s', 'film-0'), isNull);
    expect(
      await WatchFrames.file('s', 'film-${WatchFrames.keep + 4}'),
      isNotNull,
    );
  });

  test('黑帧判定：纯黑算黑帧，正常画面和无法解码的字节不算', () async {
    expect(await WatchFrames.isMostlyBlack(await solid(const Color(0xFF000000))), isTrue);
    // 阈值是平均亮度 8/255：更暗的算黑帧；夜景这类偏暗但有内容的画面要保留。
    expect(await WatchFrames.isMostlyBlack(await solid(const Color(0xFF050505))), isTrue);
    expect(await WatchFrames.isMostlyBlack(await solid(const Color(0xFF101010))), isFalse);
    expect(await WatchFrames.isMostlyBlack(await solid(const Color(0xFF3D5AFE))), isFalse);
    expect(await WatchFrames.isMostlyBlack(await solid(const Color(0xFFFFFFFF))), isFalse);
    // 解码不了就不拦，交给显示层回退。
    expect(await WatchFrames.isMostlyBlack(Uint8List.fromList([1, 2, 3])), isFalse);
  });

  test('删除观看记录和清空观看历史都同步删除帧内容', () async {
    final library = await LibraryStore.open(databasePath: inMemoryDatabasePath);
    addTearDown(library.db.close);
    const film = Film(id: 'film-1', title: '测试');
    await library.remember('s', film, 0, 0, 1000, 2000);
    await WatchFrames.save('s', film.id, Uint8List.fromList([1, 2, 3]));
    expect(await WatchFrames.file('s', film.id), isNotNull);

    await library.deleteHistory('s', film);
    expect(await WatchFrames.file('s', film.id), isNull);

    await library.remember('s', film, 0, 0, 1000, 2000);
    await WatchFrames.save('s', film.id, Uint8List.fromList([4, 5, 6]));
    expect(await WatchFrames.file('s', film.id), isNotNull);
    await library.clearHistory();
    expect(await WatchFrames.file('s', film.id), isNull);
  });
}
