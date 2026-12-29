import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/line_probe.dart';
import 'package:qingying/data/line_probe_player.dart';
import 'package:qingying/data/media_probe.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/line_probe_session.dart';
import 'package:qingying/ui/playback_panels.dart';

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
  LineProbeResolve? freshResolve,
  LineProbeMediaCheck? mediaCheck,
  bool enabled = true,
  Duration successTtl = const Duration(seconds: 45),
  Duration failureCooldown = const Duration(seconds: 5),
  LineProbeClock? clock,
  LineProbeTimerScheduler? scheduleTimer,
  bool Function()? canStartBackground,
}) => LineProbeSession(
  resolve: resolve ?? (f, l, e) async => e,
  freshResolve: freshResolve,
  mediaCheck: mediaCheck ?? (e) async => e,
  confirmPlayback: confirmPlayback,
  sourceId: () => 'source',
  filterAds: () => true,
  enabled: enabled,
  successTtl: successTtl,
  failureCooldown: failureCooldown,
  clock: clock,
  scheduleTimer: scheduleTimer,
  canStartBackground: canStartBackground,
);

class _SessionTimer {
  final Duration delay;
  final void Function() callback;
  bool cancelled = false;
  bool fired = false;
  _SessionTimer(this.delay, this.callback);
  void cancel() => cancelled = true;
  void fire() {
    if (cancelled || fired) return;
    fired = true;
    callback();
  }
}

class _SessionTimers {
  final timers = <_SessionTimer>[];
  void Function() schedule(Duration delay, void Function() callback) {
    final timer = _SessionTimer(delay, callback);
    timers.add(timer);
    return timer.cancel;
  }

  _SessionTimer? get active {
    for (final timer in timers.reversed) {
      if (!timer.cancelled && !timer.fired) return timer;
    }
    return null;
  }
}

Future<void> _tick([int times = 12]) async {
  for (var i = 0; i < times; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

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

  test('编译期开关 enableLineProbe 的实际默认/开启路径与 LINE_PROBE 一致', () async {
    const enabled = bool.fromEnvironment('LINE_PROBE');
    expect(enableLineProbe, enabled);
    var confirms = 0;
    final session = LineProbeSession(
      resolve: (f, l, e) async => e,
      mediaCheck: (e) async => e,
      confirmPlayback: (_, _) async {
        confirms++;
        return LineProbePlayback.rejected;
      },
      sourceId: () => 'source',
      filterAds: () => true,
    );
    session.start(film, 0, 0);
    await _tick();
    if (enabled) {
      expect(confirms, 2);
      expect(session.totalCount, 2);
      expect(session.allowLine(1), isFalse);
      expect(session.allowLine(2), isFalse);
      expect(session.statusText, '当前集暂无可播放备用线路');
    } else {
      expect(confirms, 0);
      expect(session.totalCount, 0);
      expect(session.allowLine(1), isTrue);
      expect(session.allowLine(2), isTrue);
      expect(session.statusText, isNull);
    }
    session.dispose();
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


  test('缓存沿用原到期点，当前项常驻，到期立即失去资格并触发 fresh 复验', () async {
    var now = Duration.zero;
    final timers = _SessionTimers();
    var confirms = 0, resolves = 0, fresh = 0;
    final session = sessionOf(
      clock: () => now,
      scheduleTimer: timers.schedule,
      resolve: (f, l, e) async {
        resolves++;
        return e;
      },
      freshResolve: (f, l, e) async {
        fresh++;
        return Episode(e.name, 'fresh-${e.url}', e.headers);
      },
      confirmPlayback: (media, _) async {
        confirms++;
        return media.url.startsWith('fresh-') || media.url == 'a'
            ? LineProbePlayback.confirmed
            : LineProbePlayback.rejected;
      },
    );
    session.start(film, 0, 0);
    await _tick();
    expect(confirms, 2);
    expect(session.allowLine(0), isTrue);
    expect(session.allowLine(1), isTrue);
    expect(session.allowLine(2), isFalse);
    expect(session.verifiedAlternative(0), (1, 0, true));
    final keyA = lineProbeKey(
      LineProbeCandidate(film, film.lines[1], 0),
      source: 'source',
      filterAds: true,
    );
    expect(session.service.remainingTtl(keyA), const Duration(seconds: 45));
    // At 40s a new round for the same episode reuses the cached verdict and
    // keeps its original remaining lifetime instead of restarting 45s.
    now = const Duration(seconds: 40);
    final confirmsBefore = confirms;
    final resolvesBefore = resolves;
    session.start(film, 0, 0);
    await _tick();
    expect(session.allowLine(1), isTrue);
    expect(confirms, confirmsBefore + 1,
        reason: 'A is cached and does not rerun; only expired failure B rechecks');
    expect(session.service.remainingTtl(keyA), const Duration(seconds: 5));
    expect(resolves, resolvesBefore + 1, reason: 'only expired failure B rechecks');
    // Boundary: elapsed >= 45s immediately removes eligibility on read.
    now = const Duration(seconds: 45);
    expect(session.allowLine(0), isTrue, reason: 'playing line is independent of TTL');
    expect(session.allowLine(1), isFalse);
    expect(session.verifiedAlternative(0), isNull);
    expect(session.statusText, '备用线路待重新检查');
    // Firing the single expiry timer purges the verdict and notifies the
    // session, which re-verifies the expired passed backup with fresh resolve.
    timers.active!.fire();
    await _tick();
    expect(fresh, 1);
    expect(session.allowLine(1), isTrue);
    expect(session.resultFor(1)?.media?.url, 'fresh-a');
    expect(session.verifiedAlternative(0), (1, 0, true));
    expect(session.service.remainingTtl(keyA), const Duration(seconds: 45));
    session.dispose();
  });

  test('失败 5 秒冷却后回到待检查，不可验证保留 pending 且不循环重试', () async {
    var now = Duration.zero;
    final timers = _SessionTimers();
    var resolves = 0, confirms = 0;
    var outcome = LineProbePlayback.rejected;
    final session = sessionOf(
      clock: () => now,
      scheduleTimer: timers.schedule,
      resolve: (f, l, e) async {
        resolves++;
        return e;
      },
      confirmPlayback: (media, _) async {
        confirms++;
        return media.url == 'b' ? LineProbePlayback.unavailable : outcome;
      },
    );
    session.start(film, 0, 0);
    await _tick();
    expect(session.allowLine(1), isFalse);
    expect(session.allowLine(2), isFalse);
    expect(session.resultFor(1)?.status, LineProbeStatus.failed);
    expect(session.resultFor(2)?.status, LineProbeStatus.pending);
    expect(session.statusText, '部分备用线路暂不可验证，可稍后重新检测');
    now = const Duration(seconds: 4) + const Duration(milliseconds: 999);
    expect(session.resultFor(1)?.status, LineProbeStatus.failed);
    now = const Duration(seconds: 5);
    expect(session.resultFor(1), isNull, reason: 'failed cooldown expired');
    expect(session.resultFor(2)?.status, LineProbeStatus.pending);
    expect(session.statusText, '备用线路待重新检查');
    final confirmsBefore = confirms;
    timers.active!.fire();
    await _tick();
    expect(session.resultFor(1), isNull);
    expect(session.resultFor(2)?.status, LineProbeStatus.pending);
    expect(confirms, confirmsBefore, reason: 'no busy loop for cooldown or unavailable');
    expect(resolves, 2);
    // Manual retry bypasses cooldown and re-checks immediately with fresh.
    outcome = LineProbePlayback.confirmed;
    session.retry();
    await _tick();
    expect(session.allowLine(1), isTrue);
    expect(session.allowLine(2), isFalse);
    expect(confirms, confirmsBefore + 2);
    expect(session.resultFor(2)?.status, LineProbeStatus.pending);
    expect(session.statusText, isNull, reason: 'a passed alternative exists');
    session.dispose();
  });

  test('重测与到期复验在恢复门控关闭时不启动后台工作', () async {
    var now = Duration.zero;
    final timers = _SessionTimers();
    var allowed = true;
    var confirms = 0, fresh = 0;
    final session = sessionOf(
      clock: () => now,
      scheduleTimer: timers.schedule,
      canStartBackground: () => allowed,
      freshResolve: (f, l, e) async {
        fresh++;
        return e;
      },
      confirmPlayback: (media, _) async {
        confirms++;
        return media.url == 'a'
            ? LineProbePlayback.confirmed
            : LineProbePlayback.rejected;
      },
    );
    session.start(film, 0, 0);
    await _tick();
    expect(confirms, 2);
    allowed = false;
    session.retry();
    await _tick();
    expect(confirms, 2, reason: 'manual retry blocked during recovery');
    now = const Duration(seconds: 45);
    timers.active!.fire();
    await _tick();
    expect(session.resultFor(1), isNull);
    expect(fresh, 0, reason: 'expired backup is not revalidated during recovery');
    expect(session.allowLine(0), isTrue);
    session.dispose();
  });

  test('补源追加只提交新增唯一候选，保留进行中与已通过结果和计数', () async {
    final timers = _SessionTimers();
    final gates = <String, Completer<LineProbePlayback>>{};
    var resolves = 0;
    final session = sessionOf(
      clock: () => Duration.zero,
      scheduleTimer: timers.schedule,
      resolve: (f, l, e) async {
        resolves++;
        return e;
      },
      confirmPlayback: (media, _) {
        return (gates[media.url] ??= Completer<LineProbePlayback>()).future;
      },
    );
    final base = Film(
      id: film.id,
      title: film.title,
      lines: [film.lines[0]],
    );
    final originalFilm = Film(
      id: film.id,
      title: film.title,
      lines: film.lines,
    );
    session.start(base, 0, 0);
    await _tick();
    expect(session.totalCount, 0, reason: 'no alternatives before supplement');
    // Append-only supplement adds A and B while session round exists.
    session.appendFilm(originalFilm);
    await _tick();
    expect(session.totalCount, 2);
    expect(session.checkedCount, 0);
    expect(session.checking, isTrue);
    expect(gates.keys, contains('a'));
    expect(gates.keys, isNot(contains('b')), reason: 'one playback confirmation at a time');
    gates['a']!.complete(LineProbePlayback.confirmed);
    await _tick();
    expect(session.allowLine(1), isTrue);
    expect(session.checkedCount, 1);
    expect(session.verifiedAlternative(0), (1, 0, true));
    // Second append replaces Film object but adds only a new unique C.
    final withC = Film(
      id: film.id,
      title: film.title,
      lines: [
        ...originalFilm.lines,
        PlayLine('备用C', [Episode('第1集', 'c')]),
      ],
    );
    final beforeResolves = resolves;
    session.appendFilm(withC);
    await _tick();
    expect(session.totalCount, 3);
    expect(session.checkedCount, 1);
    expect(session.allowLine(1), isTrue, reason: 'passed result preserved');
    expect(session.verifiedAlternative(0), (1, 0, true));
    gates['b']!.complete(LineProbePlayback.rejected);
    await _tick();
    expect(gates.keys, contains('c'));
    gates['c']!.complete(LineProbePlayback.confirmed);
    await _tick();
    expect(session.checkedCount, 3);
    expect(session.checking, isFalse);
    expect(session.allowLine(1), isTrue);
    expect(session.allowLine(2), isFalse);
    expect(session.allowLine(3), isTrue);
    expect(resolves, beforeResolves + 1, reason: 'only the new candidate C was resolved');
    // Appending an old/duplicate candidate adds nothing.
    session.appendFilm(withC);
    await _tick();
    expect(session.totalCount, 3);
    expect(session.checkedCount, 3);
    session.dispose();
  });

  test('禁用时补源仍通知列表路由，不影响静态可选', () async {
    var notified = 0;
    final session = sessionOf(
      enabled: false,
      confirmPlayback: (_, _) async => LineProbePlayback.confirmed,
    )..addListener(() => notified++);
    session.start(film, 0, 0);
    session.appendFilm(
      Film(
        id: film.id,
        title: film.title,
        lines: [
          ...film.lines,
          PlayLine('备用C', [Episode('第1集', 'c')]),
        ],
      ),
    );
    expect(notified, 1);
    expect(session.totalCount, 0);
    expect(session.allowLine(3), isTrue);
    expect(session.statusText, isNull);
    session.dispose();
  });


  group('C05/C06 独家5 covip 实际媒体与验证证据组合', () {
    late HttpServer server;
    late String base;
    var mode = 'ok';
    final statuses = <String, int>{};
    final requests = <String>[];

    setUp(() async {
      mode = 'ok';
      statuses.clear();
      requests.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((request) async {
        final path = request.uri.path;
        requests.add(path);
        final response = request.response;
        try {
          if (path == '/covip/index.m3u8') {
            statuses[path] = 200;
            response.statusCode = 200;
            response.write(
              '#EXTM3U\n#EXTINF:10,\nfirst.ts\n#EXTINF:10,\nmiddle.ts\n#EXT-X-ENDLIST\n',
            );
          } else if (path == '/covip/first.ts') {
            final range = request.headers.value('range');
            statuses[path] = range == null ? 200 : 206;
            response.statusCode = statuses[path]!;
            if (range != null) {
              response.headers.set('Content-Range', 'bytes 0-2047/4096');
            }
            response.add(List.filled(2048, 0x47));
          } else if (path == '/covip/middle.ts') {
            if (mode == 'ok') {
              final range = request.headers.value('range');
              statuses[path] = range == null ? 200 : 206;
              response.statusCode = statuses[path]!;
              if (range != null) {
                response.headers.set('Content-Range', 'bytes 0-2047/4096');
              }
              response.add(List.filled(2048, 0x47));
            } else if (mode == 'plain403') {
              statuses[path] = 403;
              response.statusCode = 403;
              response.write('forbidden');
            } else {
              statuses[path] = 403;
              response.statusCode = 403;
              response.write(
                '<html><body>The region has been denied.</body></html>',
              );
            }
          } else {
            statuses[path] = 404;
            response.statusCode = 404;
          }
        } finally {
          await response.close();
        }
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    Film covipFilm() => Film(
      id: 'covip-film-identity',
      title: '独家5正反对照',
      lines: [
        PlayLine('当前线路', [Episode('正片', '$base/main.mp4')], {'code': 'NBY'}),
        PlayLine(
          '独家5',
          [Episode('正片', '$base/covip/index.m3u8')],
          {'code': 'covip', 'parse_api': 'parser-identity'},
        ),
      ],
    );

    Future<void> waitRound(LineProbeSession session) async {
      final deadline = DateTime.now().add(const Duration(seconds: 8));
      while (DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        if (session.totalCount > 0 &&
            session.checkedCount >= session.totalCount &&
            !session.checking) {
          return;
        }
      }
      fail('covip 检查未在时限内完成（${session.checkedCount}/${session.totalCount}）');
    }

    LineProbePlaybackEvidence evidenceOf({
      bool hasVideoFrame = true,
      num? width = 1280,
      num? height = 720,
      Duration position = const Duration(milliseconds: 1700),
      Duration baseline = const Duration(milliseconds: 1000),
      bool hasError = false,
    }) => LineProbePlaybackEvidence(
      alive: true,
      hasVideoFrame: hasVideoFrame,
      width: width,
      height: height,
      duration: const Duration(seconds: 60),
      playing: true,
      position: position,
      baseline: baseline,
      hasError: hasError,
    );

    test('清单 200、首段 206、中段普通 403 与地区正文 403 在检查媒体阶段失败并隐藏，验证器零调用', () async {
      for (final scenario in ['plain403', 'region403']) {
        mode = scenario;
        statuses.clear();
        requests.clear();
        var confirms = 0;
        final session = sessionOf(
          mediaCheck: (e) => MediaProbe.check(e, filterAds: true),
          confirmPlayback: (_, _) async {
            confirms++;
            return LineProbePlayback.confirmed;
          },
        );
        final film = covipFilm();
        session.start(film, 0, 0);
        await waitRound(session);
        expect(confirms, 0, reason: 'media failure must not create a player');
        final result = session.resultFor(1)!;
        expect(result.status, LineProbeStatus.failed);
        expect(result.failure?.stage, LineProbeStage.checkingMedia);
        expect(
          result.failure?.regionRestricted,
          scenario == 'region403',
        );
        expect(session.allowLine(1), isFalse, reason: '独家5 must be hidden');
        expect(session.allowLine(0), isTrue, reason: 'main line stays usable');
        expect(session.statusText, '当前集暂无可播放备用线路');
        expect(statuses['/covip/index.m3u8'], 200);
        expect(statuses['/covip/first.ts'], 206);
        expect(statuses['/covip/middle.ts'], 403);
        expect(
          requests,
          containsAll(['/covip/index.m3u8', '/covip/first.ts', '/covip/middle.ts']),
        );
        session.dispose();
      }
    });

    test('首段与中段均 206 后注入纯音频、解码失败、停滞证据都在确认播放阶段失败且主线可用', () async {
      final evidences = [
        // Pure audio: no video frame and zero dimensions.
        evidenceOf(hasVideoFrame: false, width: 0, height: 0),
        // Decoder error: progress continues after the error, still fails.
        evidenceOf(
          hasError: true,
          baseline: const Duration(milliseconds: 1000),
          position: const Duration(milliseconds: 2200),
        ),
        // Stall: no natural progress past baseline.
        evidenceOf(
          baseline: const Duration(milliseconds: 1000),
          position: const Duration(milliseconds: 1000),
        ),
      ];
      for (final evidence in evidences) {
        mode = 'ok';
        statuses.clear();
        requests.clear();
        var confirms = 0;
        final session = sessionOf(
          mediaCheck: (e) => MediaProbe.check(e, filterAds: true),
          confirmPlayback: (media, _) async {
            confirms++;
            expect(media, isA<CheckedEpisode>());
            expect((media as CheckedEpisode).adVerdict, isNotNull);
            return lineProbePlaybackConfirmed(evidence)
                ? LineProbePlayback.confirmed
                : LineProbePlayback.rejected;
          },
        );
        final film = covipFilm();
        session.start(film, 0, 0);
        await waitRound(session);
        expect(confirms, 1);
        final result = session.resultFor(1)!;
        expect(result.status, LineProbeStatus.failed);
        expect(result.failure?.stage, LineProbeStage.confirmingPlayback);
        expect(session.allowLine(1), isFalse);
        expect(session.allowLine(0), isTrue, reason: 'main line stays usable');
        expect(statuses['/covip/index.m3u8'], 200);
        expect(statuses['/covip/first.ts'], 206);
        expect(statuses['/covip/middle.ts'], 206);
        session.dispose();
      }
    });

    test('验证器不可用时保持 pending，恢复正常媒体后手动 fresh 重测放行同一 covip', () async {
      mode = 'ok';
      var confirms = 0;
      var freshCalls = 0;
      var outcome = LineProbePlayback.unavailable;
      LineProbeSession makeSession() => LineProbeSession(
        resolve: (f, l, e) async => e,
        freshResolve: (f, l, e) async {
          freshCalls++;
          return Episode(e.name, '$base/covip/index.m3u8?fresh=$freshCalls', e.headers);
        },
        mediaCheck: (e) => MediaProbe.check(e, filterAds: true),
        confirmPlayback: (media, _) async {
          confirms++;
          return outcome;
        },
        sourceId: () => 'source',
        filterAds: () => true,
        enabled: true,
      );
      final session = makeSession();
      final film = covipFilm();
      session.start(film, 0, 0);
      await waitRound(session);
      expect(confirms, 1);
      final pending = session.resultFor(1)!;
      expect(pending.status, LineProbeStatus.pending);
      expect(pending.failure, isNull);
      expect(session.allowLine(1), isFalse);
      expect(session.allowLine(0), isTrue);
      expect(session.statusText, '部分备用线路暂不可验证，可稍后重新检测');
      expect(freshCalls, 0);

      // Restore normal media and manually retry the same covip candidate with
      // fresh resolution; the failed/pending verdict is replaced and allowed.
      outcome = LineProbePlayback.confirmed;
      session.retry();
      await waitRound(session);
      expect(freshCalls, 1);
      expect(confirms, 2);
      final passed = session.resultFor(1)!;
      expect(passed.passed, isTrue);
      expect(passed.failure, isNull);
      expect(session.allowLine(1), isTrue);
      expect(session.allowLine(0), isTrue);
      expect(session.statusText, isNull);
      expect(session.verifiedAlternative(0), (1, 0, true));
      session.dispose();
    });
  });

  test('会话到期后常开面板与测速晚回按稳定身份拒绝失效候选并保留当前项', () async {
    var now = Duration.zero;
    final timers = _SessionTimers();
    var confirms = 0, fresh = 0;
    final session = sessionOf(
      clock: () => now,
      scheduleTimer: timers.schedule,
      freshResolve: (f, l, e) async {
        fresh++;
        return Episode(e.name, e.url, e.headers);
      },
      confirmPlayback: (media, _) async {
        confirms++;
        return media.url == 'a'
            ? LineProbePlayback.confirmed
            : LineProbePlayback.rejected;
      },
    );
    session.start(film, 0, 0);
    await _tick();
    expect(session.allowLine(1), isTrue);
    PlaybackPickerSnapshot snapshot() =>
        const PlaybackPickerSnapshot(film: film, line: 0, episode: 0);
    const backupSelection = (1, 0, true);
    const currentSelection = (0, 0, true);
    // Within TTL the backup candidate resolves to its canonical selection.
    expect(
      resolvePlaybackSelection(
        latest: snapshot(),
        fromFilm: film,
        selection: backupSelection,
        allowLine: session.allowLine,
      ),
      backupSelection,
    );
    // At exactly 45s the backup loses TTL eligibility immediately; a stale
    // gesture or speed-test late return must be rejected, while the playing
    // line stays selectable.
    now = const Duration(seconds: 45);
    expect(
      resolvePlaybackSelection(
        latest: snapshot(),
        fromFilm: film,
        selection: backupSelection,
        allowLine: session.allowLine,
      ),
      isNull,
    );
    expect(
      resolvePlaybackSelection(
        latest: snapshot(),
        fromFilm: film,
        selection: currentSelection,
        allowLine: session.allowLine,
      ),
      currentSelection,
    );
    // Expiry revalidation removes the old verdict before publishing the new
    // one; while in flight the stale gesture remains rejected.
    timers.active!.fire();
    expect(
      resolvePlaybackSelection(
        latest: snapshot(),
        fromFilm: film,
        selection: backupSelection,
        allowLine: session.allowLine,
      ),
      isNull,
    );
    await _tick();
    expect(fresh, 1);
    expect(confirms, 3);
    expect(session.allowLine(1), isTrue);
    expect(
      resolvePlaybackSelection(
        latest: snapshot(),
        fromFilm: film,
        selection: backupSelection,
        allowLine: session.allowLine,
      ),
      backupSelection,
    );
    session.dispose();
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
