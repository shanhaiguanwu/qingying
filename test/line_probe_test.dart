import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/line_probe.dart';
import 'package:qingying/data/line_probe_player.dart';
import 'package:qingying/data/media_probe.dart';
import 'package:qingying/domain/models.dart';

const film = Film(id: '1', title: '影片');

PlayLine lineOf(
  String url, {
  Map<String, dynamic> metadata = const {},
  List<Episode>? episodes,
}) => PlayLine('线路', episodes ?? [Episode('正片', url)], metadata);

LineProbeCandidate candidateOf(
  String url, {
  Map<String, dynamic> metadata = const {},
  int episode = 0,
  List<Episode>? episodes,
}) => LineProbeCandidate(film, lineOf(url, metadata: metadata, episodes: episodes), episode);

LineProbeService serviceOf({
  LineProbeResolve? resolve,
  LineProbeResolve? freshResolve,
  LineProbeMediaCheck? mediaCheck,
  LineProbeConfirmPlayback? confirmPlayback,
  Duration successTtl = const Duration(seconds: 45),
  Duration failureCooldown = const Duration(seconds: 5),
  int maxMediaChecks = 2,
  int maxPlaybackConfirmations = 1,
  LineProbeClock? clock,
  LineProbeTimerScheduler? scheduleTimer,
}) => LineProbeService(
  resolve: resolve ?? (f, l, e) async => e,
  freshResolve: freshResolve,
  mediaCheck: mediaCheck ?? (e) async => e,
  confirmPlayback: confirmPlayback ?? (_, _) async => LineProbePlayback.confirmed,
  successTtl: successTtl,
  failureCooldown: failureCooldown,
  maxMediaChecks: maxMediaChecks,
  maxPlaybackConfirmations: maxPlaybackConfirmations,
  clock: clock,
  scheduleTimer: scheduleTimer,
);

class _ManualTimer {
  final Duration delay;
  final void Function() callback;
  bool cancelled = false;
  bool fired = false;
  _ManualTimer(this.delay, this.callback);
  void cancel() => cancelled = true;
  void fire() {
    if (cancelled || fired) return;
    fired = true;
    callback();
  }
}

class _ManualTimers {
  final timers = <_ManualTimer>[];
  void Function() schedule(Duration delay, void Function() callback) {
    final timer = _ManualTimer(delay, callback);
    timers.add(timer);
    return timer.cancel;
  }

  _ManualTimer? get active {
    for (final timer in timers.reversed) {
      if (!timer.cancelled && !timer.fired) return timer;
    }
    return null;
  }
}

LineProbePlaybackEvidence evidenceOf({
  bool alive = true,
  bool hasVideoFrame = true,
  double? width = 1280,
  double? height = 720,
  Duration duration = const Duration(seconds: 60),
  bool playing = true,
  Duration position = const Duration(milliseconds: 1601),
  Duration baseline = const Duration(milliseconds: 1100),
  bool hasError = false,
}) => LineProbePlaybackEvidence(
  alive: alive,
  hasVideoFrame: hasVideoFrame,
  width: width,
  height: height,
  duration: duration,
  playing: playing,
  position: position,
  baseline: baseline,
  hasError: hasError,
);

Future<LineProbeResult> probeOf(
  LineProbeService service,
  LineProbeCandidate candidate, {
  bool Function()? alive,
  bool retry = false,
  bool fresh = false,
  bool filterAds = true,
  String source = 'source',
}) => service.probe(
  candidate,
  source: source,
  filterAds: filterAds,
  alive: alive ?? () => true,
  retry: retry,
  fresh: fresh,
);

void main() {
  test('媒体检查与播放确认都通过才可选', () async {
    var resolves = 0, checks = 0, confirms = 0;
    final service = serviceOf(
      resolve: (f, l, e) async {
        resolves++;
        return e;
      },
      mediaCheck: (e) async {
        checks++;
        return e;
      },
      confirmPlayback: (media, alive) async {
        confirms++;
        return LineProbePlayback.confirmed;
      },
    );
    final result = await probeOf(service, candidateOf('https://a.test/v.mp4'));
    expect(result.passed, isTrue);
    expect(result.media?.url, 'https://a.test/v.mp4');
    expect([resolves, checks, confirms], [1, 1, 1]);
  });

  test('媒体检查失败时隐藏线路，并区分地区限制与普通 403', () async {
    final region = await probeOf(
      serviceOf(
        mediaCheck: (e) async =>
            throw MediaAccessException(403, regionRestricted: true),
      ),
      candidateOf('https://a.test/v.m3u8'),
    );
    expect(region.status, LineProbeStatus.failed);
    expect(region.failure?.stage, LineProbeStage.checkingMedia);
    expect(region.failure?.regionRestricted, isTrue);

    final plain = await probeOf(
      serviceOf(mediaCheck: (e) async => throw MediaAccessException(403)),
      candidateOf('https://b.test/v.m3u8'),
    );
    expect(plain.status, LineProbeStatus.failed);
    expect(plain.failure?.regionRestricted, isFalse);
  });

  test('解析报错按媒体阶段失败，不发起播放确认', () async {
    var confirms = 0;
    final result = await probeOf(
      serviceOf(
        resolve: (f, l, e) async => throw const FormatException('解析失败'),
        confirmPlayback: (_, _) async {
          confirms++;
          return LineProbePlayback.confirmed;
        },
      ),
      candidateOf('https://a.test/v.mp4'),
    );
    expect(result.status, LineProbeStatus.failed);
    expect(result.failure?.stage, LineProbeStage.checkingMedia);
    expect(confirms, 0);
  });

  test('播放确认未通过时隐藏线路；设备无法验证时回到待检查', () async {
    final rejected = await probeOf(
      serviceOf(confirmPlayback: (_, _) async => LineProbePlayback.rejected),
      candidateOf('https://a.test/v.mp4'),
    );
    expect(rejected.status, LineProbeStatus.failed);
    expect(rejected.failure?.stage, LineProbeStage.confirmingPlayback);

    final unavailable = await probeOf(
      serviceOf(confirmPlayback: (_, _) async => LineProbePlayback.unavailable),
      candidateOf('https://b.test/v.mp4'),
    );
    expect(unavailable.status, LineProbeStatus.pending);
    expect(unavailable.failure, isNull);
  });

  test('通过结果在有效期内复用，失败进入冷却，手动重试重新检查', () async {
    var resolves = 0;
    final service = serviceOf(
      resolve: (f, l, e) async {
        resolves++;
        return e;
      },
    );
    final candidate = candidateOf('https://a.test/v.mp4');
    await probeOf(service, candidate);
    await probeOf(service, candidate);
    expect(resolves, 1);
    await probeOf(service, candidate, retry: true);
    expect(resolves, 2);

    var failing = 0;
    final broken = serviceOf(
      resolve: (f, l, e) async {
        failing++;
        return e;
      },
      mediaCheck: (e) async => throw const FormatException('HTTP 403'),
    );
    final failingCandidate = candidateOf('https://b.test/v.mp4');
    await probeOf(broken, failingCandidate);
    await probeOf(broken, failingCandidate);
    expect(failing, 1);
    await probeOf(broken, failingCandidate, retry: true);
    expect(failing, 2);
  });

  test('结果过期后重新检查', () async {
    var resolves = 0;
    final service = serviceOf(
      resolve: (f, l, e) async {
        resolves++;
        return e;
      },
      successTtl: const Duration(milliseconds: 20),
      failureCooldown: const Duration(milliseconds: 20),
    );
    final candidate = candidateOf('https://a.test/v.mp4');
    await probeOf(service, candidate);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    await probeOf(service, candidate);
    expect(resolves, 2);
  });

  test('同一候选的并发检查共享进行中的结果', () async {
    final gate = Completer<void>();
    var resolves = 0;
    final service = serviceOf(
      resolve: (f, l, e) async {
        resolves++;
        await gate.future;
        return e;
      },
    );
    final candidate = candidateOf('https://a.test/v.mp4');
    final first = probeOf(service, candidate);
    final second = probeOf(service, candidate);
    gate.complete();
    final results = await Future.wait([first, second]);
    expect(resolves, 1);
    expect(results.every((r) => r.passed), isTrue);
  });

  test('新一轮不复用旧一轮的进行中任务', () async {
    final gates = <Completer<Episode>>[];
    final service = serviceOf(
      resolve: (f, l, e) {
        final gate = Completer<Episode>();
        gates.add(gate);
        return gate.future;
      },
    );
    final candidate = candidateOf('https://a.test/v.mp4');
    final old = probeOf(service, candidate);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(gates, hasLength(1));

    // A new round starts its own work instead of joining the stale request.
    service.cancelInFlight();
    final fresh = probeOf(service, candidate);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(gates, hasLength(2));

    // The stale request resolves last and must not clear the new entry.
    gates[1].complete(const Episode('正片', 'https://a.test/v.mp4'));
    final freshResult = await fresh;
    expect(freshResult.passed, isTrue);
    gates[0].complete(const Episode('正片', 'https://a.test/v.mp4'));
    expect((await old).status, LineProbeStatus.pending);
    expect(service.cached(lineProbeKey(candidate, source: 'source', filterAds: true))?.passed, isTrue);
  });

  test('新一轮检查使上一轮的迟到结果失效，且不写入缓存', () async {
    final gate = Completer<void>();
    final service = serviceOf(
      resolve: (f, l, e) async {
        await gate.future;
        return e;
      },
    );
    final candidate = candidateOf('https://a.test/v.mp4');
    final pending = probeOf(service, candidate);
    service.invalidate();
    gate.complete();
    final result = await pending;
    expect(result.status, LineProbeStatus.pending);
    expect(
      service.cached(
        lineProbeKey(candidate, source: 'source', filterAds: true),
      ),
      isNull,
    );
  });

  test('页面失效后迟到结果回到待检查', () async {
    var alive = true;
    final service = serviceOf(
      resolve: (f, l, e) async {
        alive = false;
        return e;
      },
    );
    final result = await probeOf(
      service,
      candidateOf('https://a.test/v.mp4'),
      alive: () => alive,
    );
    expect(result.status, LineProbeStatus.pending);
  });

  test('同时最多两条媒体检查、一个播放确认', () async {
    var media = 0, mediaPeak = 0, playback = 0, playbackPeak = 0;
    final service = serviceOf(
      mediaCheck: (e) async {
        media++;
        mediaPeak = media > mediaPeak ? media : mediaPeak;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        media--;
        return e;
      },
      confirmPlayback: (_, _) async {
        playback++;
        playbackPeak = playback > playbackPeak ? playback : playbackPeak;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        playback--;
        return LineProbePlayback.confirmed;
      },
    );
    await Future.wait([
      for (var i = 0; i < 4; i++)
        probeOf(service, candidateOf('https://a.test/v$i.mp4')),
    ]);
    expect(mediaPeak, 2);
    expect(playbackPeak, 1);
  });


  test('播放确认纯判定要求本次画面、正宽高、正时长、播放中、无错且自然推进严格超过 500ms', () {
    expect(lineProbePlaybackConfirmed(evidenceOf()), isTrue);
    // Exactly 499/500 ms must not pass; 501 ms passes.
    expect(
      lineProbePlaybackConfirmed(
        evidenceOf(
          baseline: const Duration(milliseconds: 1000),
          position: const Duration(milliseconds: 1499),
        ),
      ),
      isFalse,
    );
    expect(
      lineProbePlaybackConfirmed(
        evidenceOf(
          baseline: const Duration(milliseconds: 1000),
          position: const Duration(milliseconds: 1500),
        ),
      ),
      isFalse,
    );
    expect(
      lineProbePlaybackConfirmed(
        evidenceOf(
          baseline: const Duration(milliseconds: 1000),
          position: const Duration(milliseconds: 1501),
        ),
      ),
      isTrue,
    );
    expect(lineProbePlaybackConfirmed(evidenceOf(alive: false)), isFalse);
    expect(lineProbePlaybackConfirmed(evidenceOf(hasVideoFrame: false)), isFalse);
    expect(lineProbePlaybackConfirmed(evidenceOf(width: 0)), isFalse);
    expect(lineProbePlaybackConfirmed(evidenceOf(height: 0)), isFalse);
    expect(lineProbePlaybackConfirmed(evidenceOf(width: null)), isFalse);
    expect(lineProbePlaybackConfirmed(evidenceOf(height: null)), isFalse);
    expect(
      lineProbePlaybackConfirmed(evidenceOf(duration: Duration.zero)),
      isFalse,
    );
    expect(lineProbePlaybackConfirmed(evidenceOf(playing: false)), isFalse);
    // An error is sticky: continuing to advance after the error still fails.
    expect(
      lineProbePlaybackConfirmed(
        evidenceOf(
          hasError: true,
          baseline: const Duration(milliseconds: 1000),
          position: const Duration(milliseconds: 3000),
        ),
      ),
      isFalse,
    );
  });

  test('有效全黑编码帧本身不构成失败，空帧或无效字节不是帧证据', () {
    final blackJpeg = Uint8List(2048);
    blackJpeg.setAll(0, [0xFF, 0xD8, 0xFF, 0xE0]);
    expect(lineProbeFrameLooksValid(blackJpeg), isTrue);
    final png = Uint8List(2048);
    png.setAll(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    expect(lineProbeFrameLooksValid(png), isTrue);
    expect(lineProbeFrameLooksValid(null), isFalse);
    expect(lineProbeFrameLooksValid(Uint8List(0)), isFalse);
    expect(lineProbeFrameLooksValid(Uint8List(1024)), isFalse);
    expect(lineProbeFrameLooksValid(Uint8List(512)..setAll(0, [0xFF, 0xD8, 0xFF])), isFalse);
  });

  test('定位后自然推进基线重置，定位前的推进不能计入', () {
    final progress = LineProbePlaybackProgress();
    progress.begin(const Duration(milliseconds: 100));
    progress.observe(const Duration(milliseconds: 400));
    expect(progress.progressed, isFalse);
    progress.observe(const Duration(milliseconds: 601));
    expect(progress.progressed, isTrue);
    // A backward seek (e.g. Android surface listener seeking current position)
    // resets the baseline to the new position.
    progress.observe(const Duration(milliseconds: 100));
    expect(progress.baseline, const Duration(milliseconds: 100));
    progress.observe(const Duration(milliseconds: 600));
    expect(progress.progressed, isFalse, reason: '500ms is not strictly greater');
    progress.observe(const Duration(milliseconds: 601));
    expect(progress.progressed, isTrue);
    // An explicit relocation also resets the baseline.
    progress.relocate(const Duration(seconds: 5));
    expect(progress.progressed, isFalse);
    progress.observe(const Duration(milliseconds: 5400));
    expect(progress.progressed, isFalse);
    progress.observe(const Duration(milliseconds: 5501));
    expect(progress.progressed, isTrue);
  });

  test('缓存期限由写入时钟生成，45 秒与 5 秒边界命中时立即失效并主动清理通知', () async {
    var now = Duration.zero;
    final timers = _ManualTimers();
    final expired = <(String, LineProbeResult)>[];
    var outcome = LineProbePlayback.confirmed;
    final ok = serviceOf(
      clock: () => now,
      scheduleTimer: timers.schedule,
      confirmPlayback: (_, _) async => outcome,
    );
    ok.addExpiryListener((key, result) => expired.add((key, result)));
    final candidate = candidateOf('https://a.test/v.mp4');
    final key = lineProbeKey(candidate, source: 'source', filterAds: true);
    final passed = await probeOf(ok, candidate);
    expect(passed.passed, isTrue);
    expect(ok.remainingTtl(key), const Duration(seconds: 45));
    expect(timers.active?.delay, const Duration(seconds: 45));
    now = const Duration(seconds: 44) + const Duration(milliseconds: 999);
    expect(ok.cached(key)?.passed, isTrue);
    expect(ok.remainingTtl(key), const Duration(milliseconds: 1));
    now = const Duration(seconds: 45);
    // Boundary: elapsed >= 45s loses eligibility on read even before firing.
    expect(ok.cached(key), isNull);
    expect(expired, hasLength(1));
    expect(identical(expired.single.$2, passed), isTrue);
    expect(ok.remainingTtl(key), isNull);

    // Proactive timer cleanup: listener fires when the scheduled timer runs.
    now = const Duration(seconds: 100);
    expired.clear();
    final freshPassed = await probeOf(ok, candidate);
    expect(freshPassed.passed, isTrue);
    expect(timers.active?.delay, const Duration(seconds: 45));
    now = const Duration(seconds: 145);
    timers.active!.fire();
    expect(expired, hasLength(1));
    expect(identical(expired.single.$2, freshPassed), isTrue);
    expect(ok.cached(key), isNull);

    // Failure cooldown is 5 seconds and returns to pending on expiry.
    expired.clear();
    now = Duration.zero;
    outcome = LineProbePlayback.rejected;
    final rejected = await probeOf(ok, candidate);
    expect(rejected.status, LineProbeStatus.failed);
    expect(ok.remainingTtl(key), const Duration(seconds: 5));
    now = const Duration(seconds: 4) + const Duration(milliseconds: 999);
    expect(ok.cached(key)?.status, LineProbeStatus.failed);
    now = const Duration(seconds: 5);
    expect(ok.cached(key), isNull);
    expect(expired, hasLength(1));
    expect(identical(expired.single.$2, rejected), isTrue);

    // invalidation cancels the single pending timer.
    now = const Duration(seconds: 200);
    outcome = LineProbePlayback.confirmed;
    await probeOf(ok, candidate);
    expect(timers.active, isNotNull);
    ok.invalidate();
    expect(timers.active, isNull);
  });

  test('手动重试与过期复验走 fresh 解析器，普通检查复用缓存', () async {
    var resolves = 0, fresh = 0;
    final service = serviceOf(
      resolve: (f, l, e) async {
        resolves++;
        return Episode(e.name, 'https://a.test/normal-$resolves.mp4', e.headers);
      },
      freshResolve: (f, l, e) async {
        fresh++;
        return Episode(e.name, 'https://a.test/fresh-$fresh.mp4', e.headers);
      },
    );
    final candidate = candidateOf('https://a.test/v.mp4');
    final first = await probeOf(service, candidate);
    expect(first.media?.url, 'https://a.test/normal-1.mp4');
    final cached = await probeOf(service, candidate);
    expect(cached.media?.url, 'https://a.test/normal-1.mp4');
    expect([resolves, fresh], [1, 0]);
    final retried = await probeOf(service, candidate, retry: true);
    expect(retried.media?.url, 'https://a.test/fresh-1.mp4');
    expect([resolves, fresh], [1, 1]);
    final revalidated = await probeOf(service, candidate, fresh: true);
    expect(revalidated.media?.url, 'https://a.test/fresh-2.mp4');
    expect([resolves, fresh], [1, 2]);
  });

  test('取消移除排队项并让其结束为 pending，仍在运行的任务继续计入峰值', () async {
    final mediaGates = <String, Completer<Episode>>{};
    final resolved = <String>[];
    var media = 0, mediaPeak = 0;
    final service = serviceOf(
      maxMediaChecks: 1,
      resolve: (f, l, e) async {
        resolved.add(e.url);
        return e;
      },
      mediaCheck: (e) {
        if (e.url == 'https://a.test/gated-media.mp4') {
          media++;
          mediaPeak = media > mediaPeak ? media : mediaPeak;
          final gate = mediaGates[e.url] ??= Completer<Episode>();
          return gate.future.whenComplete(() => media--);
        }
        return Future.value(e);
      },
    );
    final a = probeOf(service, candidateOf('https://a.test/gated-media.mp4'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final b = probeOf(service, candidateOf('https://b.test/b.mp4'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(resolved, ['https://a.test/gated-media.mp4']);
    // A new round drops the queued waiter immediately as pending.
    service.cancelInFlight();
    final bResult = await b.timeout(const Duration(seconds: 1));
    expect(bResult.status, LineProbeStatus.pending);
    expect(resolved, isNot(contains('https://b.test/b.mp4')));
    // The still-running old media check keeps occupying the slot.
    final c = probeOf(service, candidateOf('https://c.test/c.mp4'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(resolved, isNot(contains('https://c.test/c.mp4')));
    mediaGates['https://a.test/gated-media.mp4']!.complete(
      const Episode('正片', 'https://a.test/gated-media.mp4'),
    );
    expect((await a).status, LineProbeStatus.pending);
    final cResult = await c;
    expect(cResult.passed, isTrue);
    expect(mediaPeak, 1);
  });

  test('取消时播放确认排队项结束为 pending，运行中的确认仍计入峰值', () async {
    final gates = <Completer<LineProbePlayback>>[];
    var active = 0, peak = 0;
    final service = serviceOf(
      maxPlaybackConfirmations: 1,
      confirmPlayback: (media, alive) {
        active++;
        if (active > peak) peak = active;
        final gate = Completer<LineProbePlayback>();
        gates.add(gate);
        return gate.future.whenComplete(() {
          active--;
        });
      },
    );
    final a = probeOf(service, candidateOf('https://a.test/a.mp4'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(gates, hasLength(1));
    final b = probeOf(service, candidateOf('https://b.test/b.mp4'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(gates, hasLength(1));
    service.cancelInFlight();
    expect((await b.timeout(const Duration(seconds: 1))).status,
        LineProbeStatus.pending);
    final c = probeOf(service, candidateOf('https://c.test/c.mp4'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // The old confirmation has not finished cleanup, so c must not start a
    // second verification player yet.
    expect(gates, hasLength(1));
    gates[0].complete(LineProbePlayback.unavailable);
    expect((await a).status, LineProbeStatus.pending);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(gates, hasLength(2));
    gates[1].complete(LineProbePlayback.confirmed);
    expect((await c).passed, isTrue);
    expect(peak, 1);
  });

  test('同键新任务拥有独立生命周期，旧任务迟到成功或失败都不污染新结果', () async {
    final gates = <Completer<Episode>>[];
    final service = serviceOf(
      resolve: (f, l, e) {
        final gate = Completer<Episode>();
        gates.add(gate);
        return gate.future;
      },
    );
    final candidate = candidateOf('https://a.test/v.mp4');
    final key = lineProbeKey(candidate, source: 'source', filterAds: true);
    final old = probeOf(service, candidate);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    service.invalidate();
    final fresh = probeOf(service, candidate);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(gates, hasLength(2));
    gates[1].complete(const Episode('正片', 'https://a.test/new.mp4'));
    final freshResult = await fresh;
    expect(freshResult.passed, isTrue);
    final cachedFresh = service.cached(key);
    expect(identical(cachedFresh, freshResult), isTrue);
    gates[0].complete(const Episode('正片', 'https://a.test/old.mp4'));
    final oldResult = await old;
    expect(oldResult.status, LineProbeStatus.pending);
    expect(identical(service.cached(key), freshResult), isTrue);

    // Late failure from an older task must not create a failure cooldown.
    final gates2 = <Completer<Episode>>[];
    final service2 = serviceOf(
      resolve: (f, l, e) {
        final gate = Completer<Episode>();
        gates2.add(gate);
        return gate.future;
      },
    );
    final oldFail = probeOf(service2, candidate);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    service2.invalidate();
    final newPass = probeOf(service2, candidate);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    gates2[1].complete(const Episode('正片', 'https://a.test/new.mp4'));
    final passedResult = await newPass;
    gates2[0].completeError(const FormatException('late old failure'));
    expect((await oldFail).status, LineProbeStatus.pending);
    expect(identical(service2.cached(key), passedResult), isTrue);
    expect(
      service2.remainingTtl(key),
      allOf(
        greaterThanOrEqualTo(const Duration(seconds: 44)),
        lessThanOrEqualTo(const Duration(seconds: 45)),
      ),
    );
  });

  test('同回合手动重试使同键旧任务失效，旧结果不覆盖新缓存', () async {
    final gates = <Completer<Episode>>[];
    final service = serviceOf(
      resolve: (f, l, e) {
        final gate = Completer<Episode>();
        gates.add(gate);
        return gate.future;
      },
    );
    final candidate = candidateOf('https://a.test/v.mp4');
    final key = lineProbeKey(candidate, source: 'source', filterAds: true);
    final old = probeOf(service, candidate);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final fresh = probeOf(service, candidate, retry: true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(gates, hasLength(2));
    gates[1].complete(const Episode('正片', 'https://a.test/new.mp4'));
    final freshResult = await fresh;
    expect(freshResult.passed, isTrue);
    gates[0].complete(const Episode('正片', 'https://a.test/old.mp4'));
    expect((await old).status, LineProbeStatus.pending);
    expect(identical(service.cached(key), freshResult), isTrue);
  });

  test('结果标识区分来源、解析器、集数、请求头与广告过滤', () {
    final base = lineProbeKey(
      candidateOf('https://a.test/v.mp4'),
      source: 'source',
      filterAds: true,
    );
    expect(
      lineProbeKey(
        candidateOf('https://a.test/v.mp4'),
        source: 'other',
        filterAds: true,
      ),
      isNot(base),
    );
    expect(
      lineProbeKey(
        candidateOf('https://a.test/v.mp4'),
        source: 'source',
        filterAds: false,
      ),
      isNot(base),
    );
    expect(
      lineProbeKey(
        candidateOf('https://a.test/v.mp4', metadata: {'parse_api': 'b'}),
        source: 'source',
        filterAds: true,
      ),
      isNot(base),
    );
    expect(
      lineProbeKey(
        LineProbeCandidate(
          film,
          lineOf(
            'https://a.test/v.mp4',
            episodes: const [
              Episode('第1集', 'https://a.test/1.mp4'),
              Episode('第2集', 'https://a.test/2.mp4'),
            ],
          ),
          1,
        ),
        source: 'source',
        filterAds: true,
      ),
      isNot(base),
    );
    expect(
      lineProbeKey(
        LineProbeCandidate(
          film,
          const PlayLine('线路', [
            Episode('正片', 'https://a.test/v.mp4', {'Referer': 'x'}),
          ]),
          0,
        ),
        source: 'source',
        filterAds: true,
      ),
      isNot(base),
    );
  });

  test('Android 帧计数兜底：静态帧、零值与无效样本不递增，真实递增才确认', () {
    final gate = LineProbeFrameCounterGate();
    // Null / negative / repeated zero never establish an increment.
    expect(gate.observe(null), isFalse);
    expect(gate.observe(-1), isFalse);
    expect(gate.hasBaseline, isFalse);
    expect(gate.observe(0), isFalse);
    expect(gate.hasBaseline, isTrue);
    expect(gate.baseline, 0);
    expect(gate.observe(0), isFalse);
    expect(gate.observe(0), isFalse);
    expect(gate.observe(null), isFalse);
    expect(gate.incremented, isFalse);
    // A real strict increase after the baseline confirms.
    expect(gate.observe(1), isTrue);
    expect(gate.incremented, isTrue);
    expect(gate.observe(1), isFalse, reason: 'static frame must not keep passing');
    expect(gate.observe(0), isFalse);
    // Static single frame at a non-zero value also never passes.
    gate.reset();
    expect(gate.hasBaseline, isFalse);
    expect(gate.observe(30), isFalse);
    expect(gate.observe(30), isFalse);
    expect(gate.observe(30), isFalse);
    expect(gate.incremented, isFalse);
    expect(gate.observe(31), isTrue);
  });

  test('临时资源租约在超时、迟到完成、关闭异常与重复关闭下只释放一次', () async {
    final gate = Completer<int>();
    var closes = 0;
    final lease = LineProbeServerLease<int>(
      open: () => gate.future,
      close: (value) async {
        closes++;
        throw StateError('close failed');
      },
    );
    await lease.wait(const Duration(milliseconds: 10));
    expect(lease.value, isNull);
    gate.complete(7);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(closes, 1, reason: 'late completion after timeout is closed once');
    expect(lease.value, isNull);
    await lease.close();
    await lease.close();
    expect(closes, 1);

    // Normal completion: close errors are swallowed and repeated close is a no-op.
    var normalCloses = 0;
    final normal = LineProbeServerLease<int>(
      open: () async => 3,
      close: (value) async {
        normalCloses++;
        throw StateError('dispose error');
      },
    );
    await normal.wait(const Duration(seconds: 1));
    expect(normal.value, 3);
    await normal.close();
    await normal.close();
    expect(normalCloses, 1);
    expect(normal.isClosed, isTrue);

    // Open failure behaves like an unavailable temporary server.
    final failing = LineProbeServerLease<int>(
      open: () => Future<int>.error(const SocketException('offline')),
      close: (value) async {},
    );
    await failing.wait(const Duration(milliseconds: 50));
    expect(failing.value, isNull);
    await failing.close();
  });

  test('探测配置快照在解析前后变化时丢弃结果且服务不写失败缓存', () async {
    final provider = Object();
    var ads = true;
    var source = 'source';
    var identity = 'account-a';
    LineProbeContextSnapshot read() => LineProbeContextSnapshot(
      provider: provider,
      filterAds: ads,
      source: source,
      identity: identity,
    );
    final snapshot = read();
    final gate = Completer<Episode>();
    final resolving = runGuardedLineProbeResolve<Episode>(
      snapshot: snapshot,
      read: read,
      action: () => gate.future,
    );
    // Context changes while the resolver is in flight.
    ads = false;
    gate.complete(const Episode('正片', 'https://a.test/fresh.mp4'));
    await expectLater(resolving, throwsA(isA<LineProbeContextChanged>()));
    // Before-action mismatch does not even call the resolver.
    var calls = 0;
    await expectLater(
      runGuardedLineProbeResolve<Episode>(
        snapshot: snapshot,
        read: read,
        action: () async {
          calls++;
          return const Episode('正片', 'https://a.test/never.mp4');
        },
      ),
      throwsA(isA<LineProbeContextChanged>()),
    );
    expect(calls, 0);
    // Provider / identity / source changes are all mismatches.
    for (final changed in [
      LineProbeContextSnapshot(
        provider: provider,
        filterAds: false,
        source: source,
        identity: identity,
      ),
      LineProbeContextSnapshot(
        provider: Object(),
        filterAds: true,
        source: source,
        identity: identity,
      ),
      LineProbeContextSnapshot(
        provider: provider,
        filterAds: true,
        source: 'other',
        identity: identity,
      ),
      LineProbeContextSnapshot(
        provider: provider,
        filterAds: true,
        source: source,
        identity: 'account-b',
      ),
    ]) {
      expect(snapshot.matches(changed), isFalse);
    }

    // The service maps a context-changed resolver error to pending and writes
    // neither a passed nor a failed verdict.
    final service = serviceOf(
      resolve: (f, l, e) async => throw const LineProbeContextChanged(),
    );
    final candidate = candidateOf('https://a.test/v.mp4');
    final result = await probeOf(service, candidate);
    expect(result.status, LineProbeStatus.pending);
    final key = lineProbeKey(candidate, source: 'source', filterAds: true);
    expect(service.cached(key), isNull);
    expect(service.remainingTtl(key), isNull);
  });

  test('播放确认异常与取消后的边界：有效时失败、取消后 pending 并释放名额', () async {
    var active = 0;
    var peak = 0;
    final service = serviceOf(
      confirmPlayback: (media, alive) async {
        active++;
        if (active > peak) peak = active;
        try {
          if (media.url.contains('boom')) {
            throw TimeoutException('decoder timeout');
          }
          if (media.url.contains('late-error')) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            throw StateError('cancelled late error');
          }
          return LineProbePlayback.confirmed;
        } finally {
          active--;
        }
      },
    );
    final boom = candidateOf('https://a.test/boom.mp4');
    final boomResult = await probeOf(service, boom);
    expect(boomResult.status, LineProbeStatus.failed);
    expect(boomResult.failure?.stage, LineProbeStage.confirmingPlayback);
    final boomKey = lineProbeKey(boom, source: 'source', filterAds: true);
    expect(service.cached(boomKey)?.status, LineProbeStatus.failed);

    // A late error after cancellation must stay pending and not write cache.
    final cancelledCandidate = candidateOf('https://a.test/late-error.mp4');
    final cancelled = probeOf(service, cancelledCandidate);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    service.cancelInFlight();
    final cancelledResult = await cancelled;
    expect(cancelledResult.status, LineProbeStatus.pending);
    final cancelledKey = lineProbeKey(
      cancelledCandidate,
      source: 'source',
      filterAds: true,
    );
    expect(service.cached(cancelledKey), isNull);
    expect(service.remainingTtl(cancelledKey), isNull);

    final ok = await probeOf(service, candidateOf('https://a.test/ok.mp4'));
    expect(ok.passed, isTrue);
    expect(peak, 1);
  });

  test('后台探测启动守卫：恢复中禁止，切线失败回退健康播放可启动，无健康播放保持停止', () {
    bool allowed({
      bool recoveryActive = false,
      bool healthyOpened = true,
      bool hasFailure = false,
      bool playing = true,
      bool providerMatches = true,
      bool epochMatches = true,
      bool contextMatches = true,
      bool filmPlayable = true,
      bool candidateMatches = true,
      bool findingSource = false,
      bool mounted = true,
    }) => lineProbeShouldStartRound(
      mounted: mounted,
      localPlayback: false,
      findingSource: findingSource,
      recoveryActive: recoveryActive,
      healthyOpened: healthyOpened,
      hasFailure: hasFailure,
      playing: playing,
      providerMatches: providerMatches,
      epochMatches: epochMatches,
      contextMatches: contextMatches,
      filmPlayable: filmPlayable,
      candidateMatches: candidateMatches,
    );
    // Recovery active: a side path must never start a new round.
    expect(
      allowed(recoveryActive: true, healthyOpened: true, playing: true),
      isFalse,
    );
    expect(allowed(findingSource: true), isFalse);
    // Switch failed and the original healthy player is still playing.
    expect(
      allowed(
        recoveryActive: false,
        healthyOpened: true,
        hasFailure: false,
        playing: true,
      ),
      isTrue,
    );
    // No healthy playback: failed switch without a playing original.
    expect(allowed(healthyOpened: false), isFalse);
    expect(allowed(hasFailure: true), isFalse);
    expect(allowed(playing: false), isFalse);
    expect(allowed(filmPlayable: false), isFalse);
    expect(allowed(mounted: false), isFalse);
    // Identity/context must still match the snapshot.
    expect(allowed(providerMatches: false), isFalse);
    expect(allowed(epochMatches: false), isFalse);
    expect(allowed(contextMatches: false), isFalse);
    expect(allowed(candidateMatches: false), isFalse);
  });

}
