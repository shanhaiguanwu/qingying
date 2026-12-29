import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/line_probe.dart';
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
  LineProbeMediaCheck? mediaCheck,
  LineProbeConfirmPlayback? confirmPlayback,
  Duration successTtl = const Duration(seconds: 45),
  Duration failureCooldown = const Duration(seconds: 5),
  int maxMediaChecks = 2,
  int maxPlaybackConfirmations = 1,
}) => LineProbeService(
  resolve: resolve ?? (f, l, e) async => e,
  mediaCheck: mediaCheck ?? (e) async => e,
  confirmPlayback: confirmPlayback ?? (_, _) async => LineProbePlayback.confirmed,
  successTtl: successTtl,
  failureCooldown: failureCooldown,
  maxMediaChecks: maxMediaChecks,
  maxPlaybackConfirmations: maxPlaybackConfirmations,
);

Future<LineProbeResult> probeOf(
  LineProbeService service,
  LineProbeCandidate candidate, {
  bool Function()? alive,
  bool retry = false,
  bool filterAds = true,
  String source = 'source',
}) => service.probe(
  candidate,
  source: source,
  filterAds: filterAds,
  alive: alive ?? () => true,
  retry: retry,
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
}
