import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/original_catalog.dart';
import 'package:qingying/data/catalog.dart';
import 'package:qingying/domain/models.dart';

void main() {
  test('原片源和兼容目录保留 covip 候选与解析参数，仅排除直播', () {
    final f = OriginalProvider.parseDetail({
      'vod_id': 1,
      'vod_url_with_player': [
        {
          'code': 'covip',
          'name': '独家5',
          'url': r'正片$blocked',
          'parse_api': 'https://parser.test/?url=',
          'parse_secret': true,
        },
        {'code': 'NBY', 'name': '独家3', 'url': r'正片$available'},
        {'code': 'dsxzb', 'name': '直播', 'url': r'正片$live'},
      ],
    });
    expect(f.lines.map((l) => l.metadata['code']), ['covip', 'NBY']);
    expect(f.lines.first.name, '独家5');
    expect(f.lines.first.metadata['parse_api'], 'https://parser.test/?url=');
    expect(f.lines.first.metadata['parse_secret'], true);
    expect(
      OriginalProvider.parseDetail({
        'vod_id': 2,
        'vod_url_with_player': [
          {'code': 'COVIP', 'url': r'正片$blocked'},
        ],
      }).playable,
      isTrue,
    );
    expect(
      OriginalProvider.parseDetail({
        'vod_id': 3,
        'vod_url_with_player': [
          {'code': 'dsxzb', 'name': '直播', 'url': r'正片$live'},
        ],
      }).playable,
      isFalse,
    );
    expect(
      MacCmsProvider.parseFilm({
        'vod_play_from': r'covip$$$NBY',
        'vod_play_url': r'正片$blocked$$$正片$available',
      }, {}).lines.map((l) => l.name),
      ['covip', 'NBY'],
    );
  });

  test('旧记录中的 covip 参与媒体检查，直播仍然拒绝解析', () async {
    var checks = 0;
    final p = OriginalProvider(originalSource, Dio(), null, (e) async {
      checks++;
      return e;
    });
    const line = PlayLine(
      '独家5',
      [Episode('正片', 'https://example.test/blocked.mp4')],
      {'code': 'covip'},
    );
    final media = await p.resolveEpisode(
      const Film(id: '1', title: '影片'),
      line,
      line.episodes.first,
    );
    expect(checks, 1);
    expect(media.url, 'https://example.test/blocked.mp4');

    const live = PlayLine(
      '直播',
      [Episode('正片', 'https://example.test/live.m3u8')],
      {'code': 'dsxzb'},
    );
    await expectLater(
      p.resolveEpisode(
        const Film(id: '1', title: '影片'),
        live,
        live.episodes.first,
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('直播'),
        ),
      ),
    );
    expect(checks, 1);
  });
  test('移除或重排线路后，按代码恢复健康线路；已移除的线路回退到首条可用线路', () {
    const old = Film(
      id: '1',
      title: '影片',
      lines: [
        PlayLine('独家5', [Episode('正片', 'blocked')], {'code': 'covip'}),
        PlayLine('独家3', [Episode('正片', 'a')], {'code': 'NBY'}),
        PlayLine('其他', [Episode('正片', 'b')], {'code': 'Dong'}),
      ],
    );
    final current = old.withLines(old.lines.skip(1).toList());
    expect(
      resumeLineIndex(current, const WatchEntry(old, 1, 0, 12000, 60000, 1)),
      0,
    );
    expect(
      resumeLineIndex(current, const WatchEntry(old, 2, 0, 12000, 60000, 1)),
      1,
    );
    expect(
      resumeLineIndex(current, const WatchEntry(old, 0, 0, 12000, 60000, 1)),
      0,
    );
    // 独家5 仍在候选中时，旧记录按代码恢复回独家5，重排后同样命中。
    expect(
      resumeLineIndex(old, const WatchEntry(old, 0, 0, 12000, 60000, 1)),
      0,
    );
    final reordered = old.withLines([
      old.lines[1],
      old.lines[0],
      old.lines[2],
    ]);
    expect(
      resumeLineIndex(reordered, const WatchEntry(old, 0, 0, 12000, 60000, 1)),
      1,
    );
  });
}
