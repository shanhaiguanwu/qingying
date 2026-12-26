import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/original_catalog.dart';
import 'package:qingying/data/social_api.dart';
import 'package:qingying/domain/models.dart';

import 'original_catalog_test.dart' show FixtureAdapter, plainRequest;

void main() {
  test('账号密码按原客户端规则摘要，登录失败不生成凭证', () async {
    final dio = Dio()
      ..httpClientAdapter = FixtureAdapter((o) async {
        final p = plainRequest(o);
        expect(p['method'], 'login');
        expect(p['data']['account'], 'fixture-user');
        expect(p['data']['password'], 'e10adc3949ba59abbe56e057f20f883e');
        expect(p['data']['password'], isNot('123456'));
        return {'code': 0, 'msg': '密码错误'};
      });
    expect(
      () =>
          SocialApi(OriginalProvider(originalSource, dio))
              .login('fixture-user', '123456'),
      throwsFormatException,
    );
  });
  test('注册成功未返回会话时再登录，收到有效凭证后才成功', () async {
    final methods = <String>[];
    final dio = Dio()
      ..httpClientAdapter = FixtureAdapter((o) async {
        final p = plainRequest(o);
        methods.add(p['method']);
        return p['method'] == 'reg_username'
            ? {
                'code': 1,
                'data': {'user_id': 7},
              }
            : {
                'code': 1,
                'data': {'token': 'fixture-token', 'user_id': 7},
              };
      });
    final result = await SocialApi(OriginalProvider(originalSource, dio))
        .login('fixture-user', '123456', register: true);
    expect(methods, ['reg_username', 'login']);
    expect(result['token'], 'fixture-token');
  });
  test('会话令牌每次发送时读取，退出后停止发送', () async {
    var token = 'fixture-session';
    final tokens = <String>[];
    final dio = Dio()
      ..httpClientAdapter = FixtureAdapter((o) async {
        tokens.add(plainRequest(o)['data']['token']);
        return {'code': 1, 'data': []};
      });
    final api = SocialApi(OriginalProvider(originalSource, dio, () => token));
    await api.cloudFavorites();
    token = '';
    await api.cloudFavorites();
    expect(tokens, ['fixture-session', '']);
  });
  test('云历史保留毫秒单位和原线路标识，排除本地文件', () {
    const film = Film(
      id: '7',
      title: '影片',
      typeId: '2',
      lines: [
        PlayLine('高清', [Episode('第1集', 'token')], {'code': 'lineA'}),
      ],
    );
    final rows = SocialApi.historyPayload([
      const WatchEntry(film, 0, 0, 12345, 60000, 1790000000000),
      const WatchEntry(Film(id: 'local:video', title: '私有文件'), 0, 0, 1, 2, 3),
    ]);
    expect(rows.length, 1);
    expect(rows.single['watch_time'], 12345);
    expect(rows.single['total_time'], 60000);
    expect(rows.single['last_play_time'], 1790000000000);
    expect(rows.single['player_code'], 'lineA');
  });
  test('云历史续播按线路代码映射，旧线路或越界集数可回退', () {
    const film = Film(
      id: '7',
      title: '影片',
      lines: [
        PlayLine('线路B', [Episode('第1集', 'b')], {'code': 'B'}),
        PlayLine('线路A', [Episode('第1集', 'a')], {'code': 'A'}),
      ],
    );
    final watch = SocialApi.cloudWatch(film, {
      'player_code': 'A',
      'video_section_index': 9,
      'watch_time': 12000,
      'total_time': 30000,
      'last_play_time': 1790000000000,
    });
    expect(watch!.line, 1);
    expect(watch.episode, 0);
    expect(watch.positionMs, 12000);
  });
}
