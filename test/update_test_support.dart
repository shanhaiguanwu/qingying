import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:qingying/app_updater.dart';
import 'package:qingying/data/release_update.dart';
import 'package:qingying/data/update_downloader.dart';
import 'package:qingying/platform/native_bridge.dart';

const testReleaseSha =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

final testNewerRelease = ReleaseInfo(
  version: const ReleaseVersion(1, 2, 0, 220),
  tag: 'qingying-v1.2.0-220',
  title: '清影 Android 1.2.0.220',
  notes: '本次更新\n- 应用内可以直接检查并安装新版本\n- 默认使用国内镜像连接 GitHub',
  publishedAt: DateTime.utc(2026, 12, 20),
);

final testWindowsRelease = ReleaseInfo(
  version: const ReleaseVersion(1, 2, 0, 220),
  tag: 'qingying-windows-v1.2.0-220',
  title: '清影 Windows 1.2.0.220',
  notes: 'Windows 更新\n- 应用内检查并运行安装程序',
  publishedAt: DateTime.utc(2026, 12, 20),
  platform: ReleasePlatform.windows,
);

final testCurrentRelease = ReleaseInfo(
  version: ReleaseVersion.current,
  tag:
      'qingying-v${ReleaseVersion.current.name}-${ReleaseVersion.current.build}',
  title: '当前版本',
  notes: '',
  publishedAt: DateTime.utc(2026, 12, 16),
);

const testAndroidPackageName = 'app.qingying.qingying';

final testWrongAndroidSignerSha256 = List.filled(64, 'a').join();

AndroidPackageSigningInfo testInstalledAndroidSigning({
  String packageName = testAndroidPackageName,
  int? versionCode,
  Set<String>? signerSha256,
}) => AndroidPackageSigningInfo(
  packageName: packageName,
  versionCode: versionCode ?? ReleaseVersion.current.build,
  signerSha256: signerSha256 ?? {officialAndroidSignerSha256},
);

AndroidPackageSigningInfo testDownloadedAndroidSigning({
  String packageName = testAndroidPackageName,
  int versionCode = 220,
  Set<String>? signerSha256,
}) => AndroidPackageSigningInfo(
  packageName: packageName,
  versionCode: versionCode,
  signerSha256: signerSha256 ?? {officialAndroidSignerSha256},
);

Future<AndroidPackageSigningInfo> testAndroidSigningReader({
  String? apkPath,
}) async => AndroidPackageSigningInfo(
  packageName: testAndroidPackageName,
  versionCode: apkPath == null
      ? ReleaseVersion.current.build
      : testNewerRelease.version.build,
  signerSha256: {officialAndroidSignerSha256},
);

class FakeReleaseFeed implements ReleaseFeedClient {
  FakeReleaseFeed({
    ReleaseInfo? release,
    this.channel,
    this.fallback = false,
    this.error,
    this.onLatest,
  }) : release = release ?? testNewerRelease;

  final ReleaseInfo release;
  final UpdateChannel? channel;
  final bool fallback;
  final Object? error;
  final Future<ReleaseCheck> Function(UpdateChannel channel)? onLatest;
  final requested = <UpdateChannel>[];
  int calls = 0;

  @override
  Future<ReleaseCheck> latest(UpdateChannel channel) async {
    requested.add(channel);
    calls++;
    if (error != null) throw error!;
    if (onLatest != null) return onLatest!(channel);
    return ReleaseCheck(
      release,
      channel: this.channel ?? channel,
      fallback: fallback,
    );
  }
}

class FakeUpdateDownloader implements UpdateDownloader {
  FakeUpdateDownloader({this.onChecksum, this.onDownload});

  Future<String> Function(
    ReleaseInfo release,
    UpdateChannel channel,
    CancelToken? cancelToken,
  )?
  onChecksum;
  Future<DownloadedUpdate> Function(
    ReleaseInfo release,
    UpdateChannel channel,
    String expectedSha256,
    void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  )?
  onDownload;
  final checksumChannels = <UpdateChannel>[];
  final downloadChannels = <UpdateChannel>[];
  final expectedHashes = <String>[];
  final pruneCalls = <String?>[];
  final pruneWithPartials = <bool>[];

  @override
  Future<String> checksum(
    ReleaseInfo release,
    UpdateChannel channel, {
    CancelToken? cancelToken,
  }) async {
    checksumChannels.add(channel);
    final handler = onChecksum;
    if (handler != null) return handler(release, channel, cancelToken);
    return testReleaseSha;
  }

  @override
  Future<DownloadedUpdate> download(
    ReleaseInfo release,
    UpdateChannel channel, {
    required String expectedSha256,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    downloadChannels.add(channel);
    expectedHashes.add(expectedSha256);
    final handler = onDownload;
    if (handler != null) {
      return handler(release, channel, expectedSha256, onProgress, cancelToken);
    }
    onProgress(512, 1024);
    return DownloadedUpdate(
      path: 'fake/${release.assetName}',
      bytes: 1024,
      sha256: expectedSha256,
    );
  }

  @override
  Future<void> pruneCache({
    String? keepPath,
    bool includePartials = false,
  }) async {
    pruneCalls.add(keepPath);
    pruneWithPartials.add(includePartials);
  }
}

/// Shared HTTP adapter fake for feed and downloader tests.
class TestHttpAdapter implements HttpClientAdapter {
  TestHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final requested = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requested.add(options.uri.toString());
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}
