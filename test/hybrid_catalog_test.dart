import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/direct_catalog.dart';
import 'package:qingying/data/hybrid_catalog.dart';
import 'package:qingying/data/original_catalog.dart';
import 'package:qingying/data/source_recovery.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/ui/playback_panels.dart';
import 'package:qingying/ui/speed_test.dart';

import 'original_catalog_test.dart' show FixtureAdapter;
import 'direct_catalog_test.dart' show row;
import 'source_recovery_test.dart' show RecoveryProvider;

class _Main extends OriginalProvider {
  bool offline = false, noLines = false;
  String? code;
  int calls = 0;
  @override
  Future<List<Category>> categories() async => [const Category('7', '剧集')];
  @override
  Future<CatalogPage> browse({
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async {
    if (offline) throw const SocketException('offline');
    return CatalogPage(
      [
        Film(
          id: '77',
          title: '剧集 第二季',
          year: query.isEmpty ? '' : '2026',
          actors: '甲',
        ),
      ],
      page,
      2,
    );
  }

  @override
  Future<Film> detail(Film f) async {
    if (offline) throw const SocketException('offline');
    return Film(
      id: f.id,
      title: f.title,
      year: '2026',
      actors: '甲',
      lines: noLines
          ? []
          : const [
              PlayLine(
                '主线',
                [Episode('第1集', 'opaque1'), Episode('第3集', 'opaque3')],
                {'code': 'tx'},
              ),
            ],
    );
  }

  @override
  Future<Episode> resolveEpisode(
    Film film,
    PlayLine line,
    Episode episode,
  ) async {
    calls++;
    if (episode.url == 'slow') {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (episode.url == 'bad') throw const FormatException('bad');
    code = line.metadata['code'];
    expect(film.id, '77');
    return episode;
  }
}

void main() {
  late _Main main;
  late HybridCatalog catalog;
  final queries = <String>[];
  Completer<void>? waiting;
  setUp(() {
    main = _Main();
    queries.clear();
    waiting = null;
    catalog = HybridCatalog(
      main,
      filterAds: () => true,
      disabled: {'bfzym3u8', 'xiguam3u8'},
      client: Dio()
        ..httpClientAdapter = FixtureAdapter((o) async {
          await waiting?.future;
          if (o.queryParameters['ac'] == 'list') {
            return {
              'class': [
                {'type_id': 17, 'type_name': '连续剧'},
              ],
            };
          }
          if (o.queryParameters['wd'] != null) {
            queries.add(o.queryParameters['wd']);
          }
          return {
            'pagecount': 5,
            'list': [
              row(
                'lzm3u8',
                episodes: r'第03集$https://sample.test/3.mp4#EP02$https://sample.test/2.mp4#第1集$https://sample.test/1.mp4',
              ),
              row('lzm3u8', title: '补充片名'),
              row('lzm3u8', year: '2023'),
            ],
          };
        }),
    );
  });
  test('慢站未返回前显示主源并在随后补齐', () async {
    waiting = Completer<void>();
    final preview = Completer<CatalogPage>();
    final result = catalog.browse(query: '剧集', onPreview: preview.complete);
    expect(
      (await preview.future.timeout(const Duration(seconds: 1))).items,
      hasLength(1),
    );
    waiting!.complete();
    expect((await result).items, hasLength(3));
  });
  test('并行同集选线、失败隔离和解析复用', () async {
    final f = Film(
      id: 'test',
      title: '剧集',
      lines: [
        for (final name in ['slow', 'fast', 'bad'])
          PlayLine(
            name,
            [Episode('第1集', name)],
            {'primaryId': '77', 'originalCode': name},
          ),
      ],
    );
    final best = await catalog.fastest(f, playbackSources(f, 0, 0));
    expect(best?.$1, 1);
    expect(main.calls, 2);
    final line = f.lines[1];
    await catalog.resolveEpisode(f, line, line.episodes.first);
    expect(main.calls, 2);
    catalog.invalidate(f, line, line.episodes.first);
    expect((await catalog.fastest(f, [(2, 0, true), (1, 0, true)]))?.$1, 1);
    expect(main.calls, 4);
    await catalog.resolveEpisode(
      f,
      f.lines.first,
      f.lines.first.episodes.first,
    );
    expect(main.calls, 4);
  });
  test('推荐先到时允许滚动接续迟到的直连第一页，并保持分页顺序', () async {
    waiting = Completer<void>();
    final home = await catalog.browse();
    expect(home.items, hasLength(1));
    expect(home.hasMore, isTrue);
    waiting!.complete();
    final next = await catalog.browse(page: 2);
    expect(next.items, hasLength(3));
    expect(next.pages, 6);
    expect((await catalog.browse(page: 6)).hasMore, isFalse);
    expect((await catalog.browse()).pages, 5);
  });
  test('两端搜索合并，保留不同年份及慢站页数，主线使用原始代码', () async {
    final result = await catalog.browse(query: '剧集');
    expect(catalog.config.identity, directSource.identity);
    expect(result.pages, 5);
    expect(result.items, hasLength(3));
    final f = await catalog.detail(result.items.first);
    expect(f.id, 'vod:剧集第二季:2026');
    expect(f.lines.first.name, contains('大师兄'));
    expect(f.lines.last.name, '量子资源');
    await catalog.resolveEpisode(
      f,
      f.lines.first,
      f.lines.first.episodes.first,
    );
    expect(main.code, 'tx');
    expect(episodeChoices(f, 0), [(0, 0, false), (1, 1, false), (0, 1, false)]);
    expect(playbackSources(f, 0, 1), [(0, 1, true), (1, 0, true)]);
  });
  test('无年份推荐先取主源详情，主源先开播，慢站自动补齐缺集', () async {
    final selected = (await catalog.browse()).items.first;
    waiting = Completer<void>();
    final (first, extra) = await catalog
        .open(selected)
        .timeout(const Duration(seconds: 1));
    expect(first.lines, hasLength(1));
    expect(first.year, '2026');
    waiting!.complete();
    final complete = supplement(first, await extra);
    expect(complete.lines, hasLength(2));
    expect(queries, contains('剧集 第二季'));
    expect(episodeChoices(complete, 0), hasLength(3));
    expect(
      supplement(first, Film.fromJson({...complete.toJson(), 'actors': '乙'})),
      same(first),
    );
  });
  test('主站空线路或失效均自动回退，主站恢复后从直连片名反查', () async {
    main.noLines = true;
    final item = (await catalog.browse(query: '剧集')).items.first;
    expect((await catalog.detail(item)).lines.single.name, '量子资源');
    main.offline = true;
    final fallback = await catalog.browse(query: '剧集');
    final direct = await catalog.detail(fallback.items.first);
    expect(direct.lines.single.name, '量子资源');
    main.offline = false;
    main.noLines = false;
    expect((await catalog.detail(direct)).lines.first.name, contains('大师兄'));
  });
  test('慢站未返回时，保留已命中的直连线路，主源失败后优先验证直连', () async {
    final stalled = Completer<void>();
    final mixed = HybridCatalog(
      main,
      filterAds: () => true,
      disabled: {'xiguam3u8'},
      client: Dio()
        ..httpClientAdapter = FixtureAdapter((o) async {
          if (o.uri.host.contains('bfzy')) await stalled.future;
          return {
            'list': [row('lzm3u8')],
          };
        }),
    );
    final first = (await main.detail(const Film(id: '77', title: '剧集 第二季')));
    final backup = await mixed.directDetail(
      first,
      waitForAll: true,
      deadline: const Duration(milliseconds: 100),
    );
    stalled.complete();
    expect(backup.lines.single.name, '量子资源');
    final primary = (await catalog.detail((await catalog.browse()).items.first))
        .lines
        .first;
    final film = first.withLines([
      primary,
      const PlayLine('备用解析', [Episode('第1集', 'opaque2')]),
      ...backup.lines,
    ]);
    final result =
        await SourceRecovery(
          RecoveryProvider([]),
          mediaCheck: (e) async => e,
        ).run(
          film: film,
          line: 0,
          episode: 0,
          active: () => true,
          progress: (_) {},
          // The current primary line fails; only the remembered direct backup
          // is playable in this fixture.
          tryPlay: (candidate) async => candidate.line.name == '量子资源',
        );
    expect(result?.line.name, '量子资源');
  });

  testWidgets('线路测速逐条执行，失败隔离，选中可用线路返回名称', (tester) async {
    String? result;
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showSpeedTest(
                  context,
                  title: '线路测速',
                  media: true,
                  tasks: {
                    '主线': () async {
                      calls.add('a');
                      throw const SocketException('offline');
                    },
                    '备线': () async {
                      calls.add('b');
                      return 9.8;
                    },
                  },
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(calls, ['a', 'b']);
    expect(find.text('未连通'), findsOneWidget);
    expect(find.text('9.80 Mbps'), findsOneWidget);
    expect(find.text('最快'), findsOneWidget);
    await tester.tap(find.text('备线'));
    await tester.pumpAndSettle();
    expect(result, '备线');
  });
}
