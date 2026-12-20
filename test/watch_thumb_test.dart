import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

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
    if (await root.exists()) await root.delete(recursive: true);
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
