import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/app_version.dart';
import 'package:qingying/data/release_update.dart';

import 'update_test_support.dart';

String atomFeed({
  String tag = 'qingying-v1.2.0-220',
  String title = '清影 Android 1.2.0.220',
  String html = '<h2>本次更新</h2><ul><li>默认使用国内镜像</li><li>修复 &amp; 优化</li></ul>',
}) {
  final escaped = const HtmlEscape().convert(html);
  return '<?xml version="1.0" encoding="UTF-8"?>'
      '<feed xmlns="http://www.w3.org/2005/Atom" xmlns:media="https://example.test/media">'
      '<title>Release notes from qingying</title>'
      '<entry>'
      '<id>tag:github.com,2008:Repository/1/$tag</id>'
      '<updated>2026-12-20T08:30:00Z</updated>'
      '<link rel="alternate" type="text/html" '
      'href="https://github.com/shanhaiguanwu/qingying/releases/tag/$tag"/>'
      '<title>$title</title>'
      '<content type="html">$escaped</content>'
      '</entry>'
      '</feed>';
}

ResponseBody _text(String body, int status, [String type = 'text/plain']) {
  return ResponseBody.fromString(
    body,
    status,
    headers: {
      Headers.contentTypeHeader: [type],
    },
  );
}

String _repeat(String value, int times) => List.filled(times, value).join();

void main() {
  test('发布版本按构建号比较并能解析清影标签', () {
    final older = ReleaseVersion.fromTag('qingying-v1.0.0-9')!;
    final newer = ReleaseVersion.fromTag('qingying-v1.10.0-20')!;
    expect(older.name, '1.0.0');
    expect(newer.name, '1.10.0');
    expect(newer.isNewerThan(older), true);
    expect(older.isNewerThan(older), false);
    // Android installs by versionCode, so a higher name with a lower build
    // must not be offered as an upgrade.
    expect(
      const ReleaseVersion(
        2,
        0,
        0,
        20,
      ).isNewerThan(const ReleaseVersion(1, 0, 0, 21)),
      false,
    );
    expect(ReleaseVersion.fromTag('v1.2.0-220'), isNull);
    expect(ReleaseVersion.fromTag('qingying-v1.2-220'), isNull);
  });

  test('安卓系统包版本能覆盖内置版本，非法包版本不会被采用', () {
    final original = ReleaseVersion.current;
    addTearDown(() => ReleaseVersion.current = original);
    final installed = ReleaseVersion.fromNameAndBuild('1.2.0', 220);
    expect(installed, const ReleaseVersion(1, 2, 0, 220));
    expect(installed!.isNewerThan(const ReleaseVersion(1, 1, 0, 21)), true);
    expect(ReleaseVersion.fromNameAndBuild('1.2', 220), isNull);
    expect(ReleaseVersion.fromNameAndBuild('1.2.0-rc1', 220), isNull);
    expect(ReleaseVersion.fromNameAndBuild('1.2.0', -1), isNull);
    ReleaseVersion.current = installed;
    expect(ReleaseVersion.current.label, '1.2.0.220');
  });

  test('Atom 更新源能解析说明、版本及固定的发布资产地址', () {
    final release = parseLatestRelease(atomFeed());
    expect(release.version, const ReleaseVersion(1, 2, 0, 220));
    expect(release.tag, 'qingying-v1.2.0-220');
    expect(release.title, '清影 Android 1.2.0.220');
    expect(release.notes, '本次更新\n默认使用国内镜像\n修复 & 优化');
    expect(release.publishedAt, DateTime.utc(2026, 12, 20, 8, 30));
    expect(release.assetName, 'qingying-1.2.0-220-release.apk');
    expect(
      release.assetUri(UpdateChannel.domestic).toString(),
      'https://gh-proxy.com/https://github.com/shanhaiguanwu/qingying/'
      'releases/download/qingying-v1.2.0-220/'
      'qingying-1.2.0-220-release.apk',
    );
    expect(
      release.checksumUri(UpdateChannel.official).toString(),
      'https://github.com/shanhaiguanwu/qingying/'
      'releases/download/qingying-v1.2.0-220/'
      'qingying-1.2.0-220-release.apk.sha256',
    );
    expect(
      releaseFeedUrl(UpdateChannel.domestic, cacheBuster: 123),
      'https://gh-proxy.com/https://github.com/shanhaiguanwu/qingying/'
      'releases.atom?qingying=123',
    );
  });

  test('无效或非清影的发布源给出可读错误', () {
    expect(() => parseLatestRelease('not xml'), throwsFormatException);
    expect(
      () => parseLatestRelease(atomFeed(tag: 'qingying-v1.2.0-win-220')),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('还没有可用的 Android 发布版本'),
        ),
      ),
    );
  });

  test('GitHub Releases JSON 过滤草稿和预发布并选择最高稳定版本', () {
    final release = parseLatestReleaseJson(
      jsonEncode([
        {
          'tag_name': 'qingying-v1.3.0-300',
          'name': '清影 Android 1.3.0.300',
          'draft': true,
          'prerelease': false,
          'body': '草稿',
          'published_at': '2026-12-21T08:30:00Z',
          'assets': [],
        },
        {
          'tag_name': 'qingying-v1.2.1-221',
          'name': '清影 Android 1.2.1.221',
          'draft': false,
          'prerelease': true,
          'body': '预发布',
          'published_at': '2026-12-21T08:30:00Z',
          'assets': [],
        },
        {
          'tag_name': 'qingying-v9.9.9-100',
          'name': '清影 Android 9.9.9.100',
          'draft': false,
          'prerelease': false,
          'body': '构建号更旧',
          'published_at': '2026-12-01T08:30:00Z',
          'assets': [
            {
              'name': 'qingying-9.9.9-100-release.apk',
              'size': 10,
              'digest': 'sha256:${'b' * 64}',
            },
            {'name': 'qingying-9.9.9-100-release.apk.sha256', 'size': 1},
          ],
        },
        {
          'tag_name': 'qingying-v1.2.0-220',
          'name': '清影 Android 1.2.0.220',
          'draft': false,
          'prerelease': false,
          'body': '<p>修复问题</p>',
          'published_at': '2026-12-20T08:30:00Z',
          'assets': [
            {
              'name': 'qingying-1.2.0-220-release.apk',
              'size': 123,
              'digest': 'sha256:${'a' * 64}',
            },
            {'name': 'qingying-1.2.0-220-release.apk.sha256', 'size': 95},
          ],
        },
      ]),
    );
    expect(release.version, const ReleaseVersion(1, 2, 0, 220));
    expect(release.title, '清影 Android 1.2.0.220');
    expect(release.notes, '修复问题');
    expect(release.assetSha256, 'a' * 64);
    expect(release.assetSize, 123);
    expect(release.assetName, 'qingying-1.2.0-220-release.apk');
  });

  test('GitHub Releases JSON 缺少当前平台完整资产时不采用', () {
    expect(
      () => parseLatestReleaseJson(
        jsonEncode([
          {
            'tag_name': 'qingying-v1.2.0-220',
            'name': '',
            'draft': false,
            'prerelease': false,
            'body': '',
            'assets': [
              {'name': 'qingying-1.2.0-220-release.apk', 'size': 123},
            ],
          },
        ]),
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('还没有可用的 Android 发布版本'),
        ),
      ),
    );
    expect(() => parseLatestReleaseJson('not json'), throwsFormatException);
  });

  test('校验文件接受 GitHub 的两空格格式并拒绝错名', () {
    expect(
      parseReleaseChecksum(
        '${_repeat('AB', 32)}  qingying-1.0.0-20-release.apk\r\n',
        assetName: 'qingying-1.0.0-20-release.apk',
      ),
      _repeat('ab', 32),
    );
    expect(
      parseReleaseChecksum(
        '${_repeat('a', 64)} *qingying-1.0.0-20-release.apk',
        assetName: 'qingying-1.0.0-20-release.apk',
      ),
      _repeat('a', 64),
    );
    expect(
      () => parseReleaseChecksum(
        '${_repeat('a', 64)}  another.apk',
        assetName: 'qingying-1.0.0-20-release.apk',
      ),
      throwsA(isA<UpdateException>()),
    );
    expect(
      () => parseReleaseChecksum('not a checksum', assetName: 'a.apk'),
      throwsA(isA<UpdateException>()),
    );
  });

  test('国内镜像为默认通道，自定义前缀会校验并规范化', () {
    expect(
      releaseFeedUrl(UpdateChannel.domestic),
      'https://gh-proxy.com/https://github.com/shanhaiguanwu/qingying/releases.atom',
    );
    expect(
      UpdateChannel.normalizeCustomPrefix(' https://mirror.example/gh '),
      'https://mirror.example/gh/',
    );
    expect(
      UpdateChannel.normalizeCustomPrefix('http://10.0.2.2:18767'),
      isNotNull,
    );
    expect(
      UpdateChannel.normalizeCustomPrefix('ftp://mirror.example/'),
      isNull,
    );
    expect(UpdateChannel.normalizeCustomPrefix('mirror.example/gh'), isNull);
    expect(
      UpdateChannel.normalizeCustomPrefix('https://user:pass@mirror.example/'),
      isNull,
    );
    expect(
      UpdateChannel.normalizeCustomPrefix('https://mirror.example/?a=1'),
      isNull,
    );
    final custom = UpdateChannel.custom('https://mirror.example/gh');
    expect(
      custom.resolve('https://github.com/a/b'),
      'https://mirror.example/gh/https://github.com/a/b',
    );
    expect(
      UpdateChannel.official.resolve('https://github.com/a/b'),
      'https://github.com/a/b',
    );
    expect(
      releaseApiUrl(UpdateChannel.domestic, cacheBuster: 123),
      'https://gh-proxy.com/https://api.github.com/repos/shanhaiguanwu/'
      'qingying/releases?per_page=100&qingying=123',
    );
  });

  test('默认先请求国内 Releases API 镜像，成功时不访问 GitHub 官方', () async {
    final adapter = TestHttpAdapter(
      (options) async =>
          _text(atomFeed(), 200, 'application/atom+xml; charset=utf-8'),
    );
    final dio = Dio()..httpClientAdapter = adapter;
    final client = DioReleaseFeedClient(
      dio: dio,
      platform: ReleasePlatform.android,
    );
    final result = await client.latest(UpdateChannel.domestic);
    expect(adapter.requested, hasLength(1));
    expect(
      adapter.requested.single,
      startsWith(
        'https://gh-proxy.com/https://api.github.com/repos/shanhaiguanwu/qingying/releases?per_page=100&qingying=',
      ),
    );
    expect(result.fallback, false);
    expect(result.channel, UpdateChannel.domestic);
    expect(result.release.version.build, 220);
  });

  test('镜像失败时自动回退 GitHub 官方并标明来源', () async {
    final adapter = TestHttpAdapter((options) async {
      if (options.uri.host == 'gh-proxy.com') {
        return _text('upstream unavailable', 502);
      }
      return _text(atomFeed(), 200, 'application/atom+xml');
    });
    final dio = Dio()..httpClientAdapter = adapter;
    final result = await DioReleaseFeedClient(
      dio: dio,
      platform: ReleasePlatform.android,
    ).latest(UpdateChannel.domestic);
    expect(result.fallback, true);
    expect(result.channel, UpdateChannel.official);
    expect(adapter.requested, hasLength(2));
    expect(
      adapter.requested.last,
      startsWith(
        'https://api.github.com/repos/shanhaiguanwu/qingying/releases?per_page=100&qingying=',
      ),
    );
  });

  test('镜像和官方均失败时错误包含两条通道的可读原因', () async {
    final adapter = TestHttpAdapter(
      (options) async =>
          _text('unavailable', options.uri.host == 'gh-proxy.com' ? 502 : 503),
    );
    final dio = Dio()..httpClientAdapter = adapter;
    await expectLater(
      DioReleaseFeedClient(
        dio: dio,
        platform: ReleasePlatform.android,
      ).latest(UpdateChannel.domestic),
      throwsA(
        isA<UpdateException>().having(
          (error) => error.message,
          'message',
          allOf(
            contains('国内镜像（默认）连接失败'),
            contains('HTTP 502'),
            contains('HTTP 503'),
          ),
        ),
      ),
    );
  });

  test('Windows 只选择 Windows Release，资产和校验文件采用安装包命名', () {
    final feed =
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<feed xmlns="http://www.w3.org/2005/Atom">'
        '<entry><updated>2026-12-20T08:30:00Z</updated>'
        '<link rel="alternate" type="text/html" '
        'href="https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.2.0-220"/>'
        '<title>清影 Android 1.2.0.220</title>'
        '<content type="html">&lt;p&gt;Android 更新&lt;/p&gt;</content></entry>'
        '<entry><updated>2026-12-21T08:30:00Z</updated>'
        '<link rel="alternate" type="text/html" '
        'href="https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.2.0-220"/>'
        '<title>清影 Windows 1.2.0.220</title>'
        '<content type="html">&lt;p&gt;Windows 更新&lt;/p&gt;</content></entry>'
        '</feed>';
    final release = parseLatestRelease(feed, platform: ReleasePlatform.windows);
    expect(release.platform, ReleasePlatform.windows);
    expect(release.version, const ReleaseVersion(1, 2, 0, 220));
    expect(release.tag, 'qingying-windows-v1.2.0-220');
    expect(release.assetName, 'Qingying-1.2.0-windows-x64-setup.exe');
    expect(release.checksumName, 'SHA256SUMS.txt');
    expect(
      release.assetUri(UpdateChannel.official).toString(),
      'https://github.com/shanhaiguanwu/qingying/releases/download/'
      'qingying-windows-v1.2.0-220/Qingying-1.2.0-windows-x64-setup.exe',
    );
    expect(
      release.checksumUri(UpdateChannel.official).toString(),
      'https://github.com/shanhaiguanwu/qingying/releases/download/'
      'qingying-windows-v1.2.0-220/SHA256SUMS.txt',
    );
    expect(
      ReleaseVersion.fromTag(
        'qingying-v1.2.0-220',
        platform: ReleasePlatform.windows,
      ),
      isNull,
    );
    expect(ReleaseVersion.fromTag('qingying-windows-v1.2.0-220'), isNull);
  });

  test('Windows 只有 Android Release 时明确报告没有可用版本', () {
    expect(
      () => parseLatestRelease(atomFeed(), platform: ReleasePlatform.windows),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('还没有可用的 Windows 发布版本'),
        ),
      ),
    );
  });

  test('Windows Release 排在 Atom 首位时 Android 更新仍选择自己的版本', () {
    final feed =
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<feed xmlns="http://www.w3.org/2005/Atom">'
        '<entry><updated>2026-12-21T08:30:00Z</updated>'
        '<link rel="alternate" type="text/html" '
        'href="https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.2.0-220"/>'
        '<title>清影 Windows 1.2.0.220</title>'
        '<content type="html">&lt;p&gt;Windows 更新&lt;/p&gt;</content></entry>'
        '<entry><updated>2026-12-20T08:30:00Z</updated>'
        '<link rel="alternate" type="text/html" '
        'href="https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.2.0-220"/>'
        '<title>清影 Android 1.2.0.220</title>'
        '<content type="html">&lt;p&gt;Android 更新&lt;/p&gt;</content></entry>'
        '</feed>';
    final release = parseLatestRelease(feed);
    expect(release.platform, ReleasePlatform.android);
    expect(release.tag, 'qingying-v1.2.0-220');
    expect(release.assetName, 'qingying-1.2.0-220-release.apk');
    expect(release.checksumName, 'qingying-1.2.0-220-release.apk.sha256');
  });

  test('SHA256SUMS 多行校验清单按 Windows 安装包资产名选取', () {
    final checksum = _repeat('a', 64);
    expect(
      parseReleaseChecksum(
        '${_repeat('b', 64)}  Qingying-1.1.0-windows-x64-setup.exe\n'
        '$checksum  Qingying-1.2.0-windows-x64-setup.exe\n'
        '${_repeat('c', 64)}  SHA256SUMS.txt\n',
        assetName: 'Qingying-1.2.0-windows-x64-setup.exe',
      ),
      checksum,
    );
    expect(
      () => parseReleaseChecksum(
        '${_repeat('b', 64)}  Qingying-1.1.0-windows-x64-setup.exe\n',
        assetName: 'Qingying-1.2.0-windows-x64-setup.exe',
      ),
      throwsA(isA<UpdateException>()),
    );
  });

  test('Windows 版本与 pubspec 对齐，Android 版本与 Gradle 属性文件对齐', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$',
      multiLine: true,
    ).firstMatch(pubspec);
    expect(match, isNotNull, reason: 'pubspec 需要 name+build 版本');
    expect(match!.group(1), appVersionName);
    expect(int.parse(match.group(2)!), appVersionCode);
    expect(ReleaseVersion.current.name, appVersionName);
    expect(ReleaseVersion.current.build, appVersionCode);

    final androidVersion = File('android/version.properties')
        .readAsStringSync();
    final androidName = RegExp(
      r'^VERSION_NAME=(\d+\.\d+\.\d+)\s*$',
      multiLine: true,
    ).firstMatch(androidVersion);
    final androidCode = RegExp(
      r'^VERSION_CODE=(\d+)\s*$',
      multiLine: true,
    ).firstMatch(androidVersion);
    expect(androidName?.group(1), androidAppVersionName);
    expect(int.parse(androidCode!.group(1)!), androidAppVersionCode);
    // Builds 22–25 were installed before the public build counter caught up.
    expect(
      androidAppVersionCode,
      greaterThan(25),
      reason: 'Android 构建号必须高于已安装的第 25 版，才能作为应用内更新提供',
    );
  });
}
