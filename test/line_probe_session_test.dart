import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/line_probe.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/line_probe_session.dart';

const film = Film(
  id: '1',
  title: '影片',
  lines: [
    PlayLine('当前', [Episode('第1集', 'cur')]),
    PlayLine('备用A', [Episode('第1集', 'a')]),
    PlayLine('备用B', [Episode('第1集', 'b')]),
  ],
);

const liveFilm = Film(
  id: '2',
  title: '影片',
  lines: [
    PlayLine('当前', [Episode('第1集', 'cur')]),
    PlayLine('直播', [Episode('第1集', 'live')], {'code': 'dsxzb'}),
    PlayLine('大师兄 · 直播', [Episode('第1集', 'dsxlive')], {
      'code': 'dsx:dsxzb',
      'originalCode': 'dsxzb',
    }),
    PlayLine('备用A', [Episode('第1集', 'a')]),
  ],
);

LineProbeSession sessionOf({
  required LineProbeConfirmPlayback confirmPlayback,
  LineProbeResolve? resolve,
  LineProbeMediaCheck? mediaCheck,
  bool enabled = true,
}) => LineProbeSession(
  resolve: resolve ?? (f, l, e) async => e,
  mediaCheck: mediaCheck ?? (e) async => e,
  confirmPlayback: confirmPlayback,
  sourceId: () => 'source',
  filterAds: () => true,
  enabled: enabled,
);

Future<void> settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  test('未启用时不检查，所有线路保持可选', () async {
    var confirms = 0;
    final session = sessionOf(
      enabled: false,
      confirmPlayback: (_, _) async {
        confirms++;
        return LineProbePlayback.confirmed;
      },
    );
    session.start(film, 0, 0);
    await settle();
    expect(confirms, 0);
    expect(session.totalCount, 0);
    expect(session.allowLine(0), isTrue);
    expect(session.allowLine(1), isTrue);
    expect(session.allowLine(2), isTrue);
    expect(session.statusText, isNull);
  });

  test('只提供已通过线路，当前线路始终可选', () async {
    final session = sessionOf(
      confirmPlayback: (media, _) async => media.url == 'a'
          ? LineProbePlayback.confirmed
          : LineProbePlayback.rejected,
    );
    session.start(film, 0, 0);
    expect(session.totalCount, 2, reason: '当前线路由主播放器确认，不参与后台检查');
    expect(session.checking, isTrue);
    expect(session.allowLine(1), isFalse);
    await settle();
    expect(session.allowLine(0), isTrue);
    expect(session.allowLine(1), isTrue);
    expect(session.allowLine(2), isFalse);
    expect(session.checkedCount, 2);
    expect(session.checking, isFalse);
    expect(session.statusText, isNull);
  });

  test('全部备用线路失败时给出空状态文字', () async {
    final session = sessionOf(
      confirmPlayback: (_, _) async => LineProbePlayback.rejected,
    );
    session.start(film, 0, 0);
    await settle();
    expect(session.allowLine(1), isFalse);
    expect(session.allowLine(2), isFalse);
    expect(session.statusText, '当前集暂无可播放备用线路');
  });

  test('检查中显示进度', () async {
    final gate = Completer<LineProbePlayback>();
    final session = sessionOf(confirmPlayback: (_, _) => gate.future);
    session.start(film, 0, 0);
    await settle();
    expect(session.statusText, contains('正在检查播放线路'));
    gate.complete(LineProbePlayback.confirmed);
    await settle();
  });

  test('取消后迟到的结果被丢弃', () async {
    final gates = <String, Completer<LineProbePlayback>>{};
    final session = sessionOf(
      confirmPlayback: (media, _) =>
          (gates[media.url] ??= Completer<LineProbePlayback>()).future,
    );
    session.start(film, 0, 0);
    await settle();
    // Only one playback confirmation runs at a time, so the first candidate
    // holds the verification player while the second one waits.
    expect(gates.keys, contains('a'));
    expect(gates.keys, isNot(contains('b')));
    session.cancel();
    gates['a']!.complete(LineProbePlayback.confirmed);
    await settle();
    expect(session.allowLine(1), isFalse);
    expect(session.totalCount, 0);
    expect(session.statusText, isNull);
    // The queued candidate never starts a verification player after the
    // round was cancelled.
    expect(gates.keys, isNot(contains('b')));
    expect(session.allowLine(2), isFalse);
  });

  test('新一轮在有效期内复用结果，不重复确认；手动重试才重新检查', () async {
    var confirms = 0;
    final session = sessionOf(
      confirmPlayback: (_, _) async {
        confirms++;
        return LineProbePlayback.confirmed;
      },
    );
    session.start(film, 0, 0);
    await settle();
    expect(confirms, 2);
    expect(session.allowLine(1), isTrue);

    // A new round for the same episode reuses verdicts inside their window.
    session.start(film, 0, 0);
    await settle();
    expect(confirms, 2);
    expect(session.allowLine(1), isTrue);
    expect(session.allowLine(2), isTrue);

    session.retry();
    await settle();
    expect(confirms, 4);
    expect(session.allowLine(1), isTrue);
  });

  test('旧一轮的迟到结果不写入新一轮', () async {
    final gates = <Completer<LineProbePlayback>>[];
    final session = sessionOf(
      confirmPlayback: (_, _) {
        final gate = Completer<LineProbePlayback>();
        gates.add(gate);
        return gate.future;
      },
    );
    session.start(film, 0, 0);
    await settle();
    expect(gates, hasLength(1));
    final oldRound = gates.single;

    // A new round starts while the old one still waits for its player.
    session.start(film, 0, 0);
    await settle();
    oldRound.complete(LineProbePlayback.confirmed);
    await settle();
    // The stale result must not appear; the new round is still pending.
    expect(session.allowLine(1), isFalse);
    expect(gates.length, greaterThanOrEqualTo(2));
    for (final gate in gates.skip(1)) {
      if (!gate.isCompleted) gate.complete(LineProbePlayback.confirmed);
    }
    await settle();
    expect(session.allowLine(1), isTrue);
  });

  test('手动重试丢弃失败缓存并重新检查', () async {
    var attempts = 0;
    final session = sessionOf(
      confirmPlayback: (_, _) async {
        attempts++;
        return attempts <= 2
            ? LineProbePlayback.rejected
            : LineProbePlayback.confirmed;
      },
    );
    session.start(film, 0, 0);
    await settle();
    expect(session.allowLine(1), isFalse);
    expect(session.allowLine(2), isFalse);

    session.retry();
    await settle();
    expect(attempts, 4);
    expect(session.allowLine(1), isTrue);
    expect(session.allowLine(2), isTrue);
  });

  test('媒体检查失败的线路不进入播放确认', () async {
    var confirms = 0;
    final session = sessionOf(
      mediaCheck: (e) async => throw const FormatException('HTTP 403'),
      confirmPlayback: (_, _) async {
        confirms++;
        return LineProbePlayback.confirmed;
      },
    );
    session.start(film, 0, 0);
    await settle();
    expect(confirms, 0);
    expect(session.allowLine(1), isFalse);
    expect(session.allowLine(2), isFalse);
  });

  test('直播线路在检查前排除，不探测也不提供', () async {
    var confirms = 0;
    final session = sessionOf(
      confirmPlayback: (_, _) async {
        confirms++;
        return LineProbePlayback.confirmed;
      },
    );
    session.start(liveFilm, 0, 0);
    await settle();
    expect(session.totalCount, 1, reason: '两条直播线路都不参与检查');
    expect(confirms, 1);
    expect(session.allowLine(1), isFalse);
    expect(session.allowLine(2), isFalse);
    expect(session.allowLine(3), isTrue);
  });

  test('直播影片不建立检查', () async {
    final session = sessionOf(
      confirmPlayback: (_, _) async => LineProbePlayback.confirmed,
    );
    session.start(const Film(id: '3', title: '直播', typeId: '58'), 0, 0);
    await settle();
    expect(session.totalCount, 0);
    expect(session.statusText, isNull);
  });

  test('已通过的备用线路可被恢复优先使用', () async {
    final session = sessionOf(
      confirmPlayback: (media, _) async => media.url == 'a'
          ? LineProbePlayback.confirmed
          : LineProbePlayback.rejected,
    );
    session.start(film, 0, 0);
    await settle();
    expect(session.verifiedAlternative(0), (1, 0, true));
    // Results belong to the checked episode only.
    expect(session.verifiedAlternative(1), isNull);
  });
}
