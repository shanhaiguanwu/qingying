import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/watch_frames.dart';

void main() {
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

    // 同一影片再次保存会覆盖旧帧。
    await WatchFrames.save('s', 'a', Uint8List.fromList([9, 9]));
    expect(await (await WatchFrames.file('s', 'a'))!.readAsBytes(), [9, 9]);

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
}
