import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/watch_frames.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/common.dart';

Future<Uint8List> frameBytes() async {
  const rect = Rect.fromLTWH(0, 0, 320, 180);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(rect, Paint()..color = const Color(0xFF234567));
  final image = await recorder.endRecording().toImage(320, 180);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('qingying-watch-thumb');
    WatchFrames.root = root;
  });

  tearDown(() async {
    WatchFrames.root = null;
    try {
      if (await root.exists()) await root.delete(recursive: true);
    } on FileSystemException {
      // Image.file may still hold the decoded file on Windows; temp cleanup
      // is best effort here.
    }
  });

  Future<void> pumpThumb(WidgetTester tester, {required bool withFrame}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: WatchThumb(
              const Film(id: 'film-1', title: '测试'),
              source: 'src',
              progress: .4,
            ),
          ),
        ),
      ),
    );
    // 读文件和解码都要真实时间。
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  testWidgets('有最后一帧时显示该帧', (tester) async {
    await tester.runAsync(() async {
      await WatchFrames.save('src', 'film-1', await frameBytes());
    });
    await pumpThumb(tester, withFrame: true);
    expect(find.byType(Image), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有帧且没有海报时只显示占位', (tester) async {
    await pumpThumb(tester, withFrame: false);
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.movie_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('继续观看没有帧时只请求一次补帧，成功后会显示新帧', (tester) async {
    var calls = 0;
    final bytes = (await tester.runAsync(frameBytes))!;
    final file = File(
      '${root.path}/watch-frames/${sha1.convert(utf8.encode('src::film-1'))}.jpg',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: WatchThumb(
              const Film(id: 'film-1', title: '测试'),
              source: 'src',
              progress: .4,
              onMissingFrame: () async {
                calls++;
                file.parent.createSync(recursive: true);
                file.writeAsBytesSync(bytes);
                return true;
              },
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(calls, 1);
    final savedFile = await tester.runAsync(
      () => WatchFrames.file('src', 'film-1'),
    );
    expect(savedFile, isNotNull);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('已有帧时不再请求背景补帧', (tester) async {
    await tester.runAsync(() async {
      await WatchFrames.save('src', 'film-1', await frameBytes());
    });
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WatchThumb(
            const Film(id: 'film-1', title: '测试'),
            source: 'src',
            progress: .4,
            onMissingFrame: () async {
              calls++;
              return false;
            },
          ),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(calls, 0);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('帧文件损坏时退回海报', (tester) async {
    await tester.runAsync(() async {
      // 写一个解不开的假帧，文件名和真实帧一样。
      await WatchFrames.save(
        'src',
        'film-1',
        Uint8List.fromList(List.filled(2048, 7)),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: WatchThumb(
              const Film(
                id: 'film-1',
                title: '测试',
                poster: 'https://example.test/poster.jpg',
              ),
              source: 'src',
              progress: .4,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(
      find.byWidgetPredicate((w) => w is Image && w.image is NetworkImage),
      findsOneWidget,
      reason: '帧解码失败后应显示海报',
    );
    expect(tester.takeException(), isNull);
  });
}
