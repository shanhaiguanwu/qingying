import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/catalog.dart';
import 'package:qingying/data/source_recovery.dart';
import 'package:qingying/domain/models.dart';

const original = Film(
  id: '1',
  title: '同片 第二季',
  year: '2025',
  actors: '甲,乙',
  director: '丙',
  lines: [
    PlayLine('失效', [Episode('第01集', 'old1'), Episode('第02集', 'old2')]),
  ],
);
const good = Film(
  id: '2',
  title: '同片 第二季',
  year: '2025',
  actors: '乙、甲',
  director: '丙',
  lines: [
    PlayLine('可用', [
      Episode('特辑', 'extra'),
      Episode('第2集', 'good2'),
      Episode('第1集', 'good1'),
    ]),
  ],
);

class RecoveryProvider extends EmptyProvider {
  final List<Film> items;
  int searches = 0, details = 0, resolutions = 0;
  final List<String> resolvedCodes = <String>[];
  RecoveryProvider(this.items);
  @override
  Future<Film> detail(Film film) async {
    details++;
    return film;
  }

  @override
  Future<CatalogPage> browse({
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async {
    searches++;
    expect(query, original.title);
    return CatalogPage(items, page, 99);
  }

  @override
  Future<Episode> resolveEpisode(
    Film film,
    PlayLine line,
    Episode episode,
  ) async {
    resolutions++;
    resolvedCodes.add((line.metadata['code'] ?? line.name).toString());
    return episode;
  }
}

class SlowRecoveryProvider extends RecoveryProvider {
  SlowRecoveryProvider() : super([]);
  @override
  Future<Episode> resolveEpisode(
    Film film,
    PlayLine line,
    Episode episode,
  ) async {
    throw const FormatException('unavailable');
  }

  @override
  Future<CatalogPage> browse({
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async {
    searches++;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return CatalogPage([good], 1, 1);
  }
}

class StageRecoveryProvider extends RecoveryProvider {
  StageRecoveryProvider() : super([]);

  @override
  Future<Episode> resolveEpisode(
    Film film,
    PlayLine line,
    Episode episode,
  ) async {
    if (episode.url == 'bad-resolve') {
      throw const FormatException('解析失败');
    }
    return episode;
  }
}

class _OrderProvider extends EmptyProvider {
  final List<String> calls;
  _OrderProvider(this.calls);

  @override
  Future<Film> refreshForRecovery(Film film) async {
    calls.add('refresh');
    return film;
  }

  @override
  Future<Episode> resolveEpisode(
    Film film,
    PlayLine line,
    Episode episode,
  ) async {
    calls.add('resolve:${line.name}');
    return episode;
  }

  @override
  Future<CatalogPage> browse({
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async => const CatalogPage([], 1, 1);
}

void main() {
  test('候选失败按解析、媒体检查、播放确认分类上报', () async {
    const stageFilm = Film(
      id: 'stage',
      title: '阶段测试',
      year: '2026',
      actors: '甲',
      director: '丙',
      lines: [
        PlayLine('原线路', [Episode('第01集', 'bad-resolve')]),
        PlayLine('媒体坏', [Episode('第01集', 'bad-media')]),
        PlayLine('播放不前进', [Episode('第01集', 'bad-playback')]),
        PlayLine('可用', [Episode('第01集', 'good-media')]),
      ],
    );
    final events = <RecoveryCheckEvent>[];
    final result = await SourceRecovery(
      StageRecoveryProvider(),
      mediaCheck: (episode) async {
        if (episode.url == 'bad-media') {
          throw const FormatException('HTTP 403');
        }
        return episode;
      },
    ).run(
      film: stageFilm,
      line: 0,
      episode: 0,
      active: () => true,
      progress: (_) {},
      onCheck: events.add,
      tryPlay: (candidate) async => candidate.media.url == 'good-media',
    );
    expect(result?.line.name, '可用');
    expect(
      events.map((event) => (event.line.name, event.stage, event.succeeded)),
      [
        ('原线路', RecoveryCheckStage.resolve, false),
        ('媒体坏', RecoveryCheckStage.mediaCheck, false),
        ('播放不前进', RecoveryCheckStage.playback, false),
        ('可用', RecoveryCheckStage.playback, true),
      ],
    );
  });

  test('当前线路在备用线路前尝试，相同候选刷新后不重复请求', () async {
    final calls = <String>[];
    final provider = _OrderProvider(calls);
    await SourceRecovery(
      provider,
      mediaCheck: (episode) async => episode,
    ).run(
      film: original.withLines([
        const PlayLine('当前线路', [Episode('第02集', 'current')]),
        const PlayLine('备用线路', [Episode('第02集', 'backup')]),
      ]),
      line: 0,
      episode: 0,
      active: () => true,
      progress: (_) {},
      tryPlay: (_) async => false,
    );
    // Current line first, then the backup once. Detail refresh returning the
    // same line identities must not repeat the restricted request.
    expect(calls.take(5).toList(), [
      'resolve:当前线路',
      'resolve:备用线路',
      'refresh',
    ]);
    expect(calls.where((call) => call.startsWith('resolve:')).toList(), [
      'resolve:当前线路',
      'resolve:备用线路',
    ]);
  });

  test('健康冷却可跳过备选线路，但不会跳过当前线路', () async {
    final calls = <String>[];
    final provider = _OrderProvider(calls);
    await SourceRecovery(
      provider,
      mediaCheck: (episode) async => episode,
    ).run(
      film: original.withLines([
        const PlayLine('当前线路', [Episode('第02集', 'current')]),
        const PlayLine('冷却线路', [Episode('第02集', 'cooldown')]),
      ]),
      line: 0,
      episode: 0,
      active: () => true,
      progress: (_) {},
      lineAllowed: (_, line) => line.name != '冷却线路',
      tryPlay: (_) async => false,
    );
    expect(calls.where((call) => call.startsWith('resolve:')), [
      'resolve:当前线路',
    ]);
  });

  test('单次搜索超时后不因迟到结果启动播放', () async {
    final p = SlowRecoveryProvider();
    var opens = 0;
    final result =
        await SourceRecovery(
          p,
          requestTimeout: const Duration(milliseconds: 5),
          budget: const Duration(milliseconds: 40),
          mediaCheck: (e) async => e,
        ).run(
          film: original,
          line: 0,
          episode: 1,
          active: () => true,
          progress: (_) {},
          tryPlay: (_) async {
            opens++;
            return true;
          },
        );
    expect(result, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(opens, 0);
    expect(p.searches, 1);
  });

  test('候选线路最多验证十二条，不无限重试', () async {
    final p = RecoveryProvider([]);
    final film = original.withLines([
      for (var i = 0; i < 20; i++)
        PlayLine('line$i', [Episode('第1集', 'url$i')]),
    ]);
    var opens = 0;
    final result = await SourceRecovery(p, mediaCheck: (e) async => e).run(
      film: film,
      line: 0,
      episode: 0,
      active: () => true,
      progress: (_) {},
      tryPlay: (_) async {
        opens++;
        return false;
      },
    );
    expect(result, isNull);
    expect(opens, 12);
    expect(p.searches, 0);
  });

  test('同片匹配拒绝续季、不同年份、同名重拍与元数据不足', () {
    Film variant(Map<String, dynamic> values) =>
        Film.fromJson({...good.toJson(), ...values});
    expect(sameRecoveryFilm(original, good), isTrue);
    for (final change in [
      {'title': '同片 第三季'},
      {'year': '2024'},
      {'actors': '别人'},
      {'director': '别人'},
      {'year': '', 'actors': '', 'director': ''},
    ]) {
      expect(sameRecoveryFilm(original, variant(change)), isFalse);
    }
    expect(recoveryEpisode(original.lines.first, 1, good.lines.first), 1);
    expect(
      recoveryEpisode(
        original.lines.first,
        0,
        const PlayLine('缺集', [Episode('第2集', 'x')]),
      ),
      -1,
    );
  });

  test('原线路失败后搜索同片，匹配集数并要求实际播放确认', () async {
    final p = RecoveryProvider([good]);
    final attempts = <String>[];
    final result = await SourceRecovery(p, mediaCheck: (e) async => e).run(
      film: original,
      line: 0,
      episode: 1,
      active: () => true,
      progress: (_) {},
      tryPlay: (candidate) async {
        attempts.add(candidate.media.url);
        return candidate.media.url == 'good2';
      },
    );
    expect(result?.film.id, '2');
    expect(result?.episode, 1);
    // The current line is tried before alternatives and is not requested
    // again when refreshing the same identities.
    expect(attempts, ['old2', 'good2']);
    expect(p.searches, 1);
  });

  test('坏媒体、不匹配影片和缺集不会替换；搜索分页有界', () async {
    final p = RecoveryProvider([good]);
    var opens = 0;
    final result =
        await SourceRecovery(
          p,
          mediaCheck: (e) async {
            throw const FormatException('HTTP 403');
          },
        ).run(
          film: original,
          line: 0,
          episode: 1,
          active: () => true,
          progress: (_) {},
          tryPlay: (_) async {
            opens++;
            return true;
          },
        );
    expect(result, isNull);
    expect(opens, 0);
    expect(p.searches, 2);
    expect(p.details, 2); // refresh + one deduplicated search result
  });

  test('离开页面或超时不再回调播放器；直播不尝试，covip 参与同集验证', () async {
    final p = RecoveryProvider([good]);
    var opens = 0;
    final result = await SourceRecovery(p, mediaCheck: (e) async => e).run(
      film: original,
      line: 0,
      episode: 1,
      active: () => false,
      progress: (_) {},
      tryPlay: (_) async {
        opens++;
        return true;
      },
    );
    expect(result, isNull);
    expect(p.searches, 0);
    expect(opens, 0);
    final disabled = original.withLines([
      original.lines.first,
      const PlayLine('独家5', [Episode('第2集', 'disabled')], {'code': 'covip'}),
      const PlayLine('直播', [Episode('第2集', 'live')], {'code': 'dsxzb'}),
    ]);
    await SourceRecovery(
      p,
      budget: const Duration(milliseconds: 25),
      requestTimeout: const Duration(milliseconds: 5),
      mediaCheck: (e) async => e,
    ).run(
      film: disabled,
      line: 0,
      episode: 1,
      active: () => true,
      progress: (_) {},
      tryPlay: (_) async => false,
    );
    // 独家5 参与同集验证，直播不尝试。
    expect(p.resolvedCodes, contains('covip'));
    expect(p.resolvedCodes, isNot(contains('dsxzb')));
    expect(p.resolutions, 3); // current line + covip + one search candidate
  });

  test('混合目录的 dsx: 前缀线路按原始代码判断：covip 参与、直播排除', () async {
    final p = RecoveryProvider([good]);
    final hybrid = original.withLines([
      original.lines.first,
      const PlayLine('大师兄 · 独家5', [Episode('第2集', 'dsx5')], {
        'code': 'dsx:covip',
        'originalCode': 'covip',
      }),
      const PlayLine('大师兄 · 直播', [Episode('第2集', 'dsxlive')], {
        'code': 'dsx:dsxzb',
        'originalCode': 'dsxzb',
      }),
    ]);
    await SourceRecovery(p, mediaCheck: (e) async => e).run(
      film: hybrid,
      line: 0,
      episode: 1,
      active: () => true,
      progress: (_) {},
      tryPlay: (_) async => false,
    );
    expect(p.resolvedCodes, contains('dsx:covip'));
    expect(p.resolvedCodes, isNot(contains('dsx:dsxzb')));
  });
}
