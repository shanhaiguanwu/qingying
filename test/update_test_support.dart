import 'package:dio/dio.dart';
import 'package:qingying/data/release_update.dart';
import 'package:qingying/data/update_downloader.dart';

const testReleaseSha =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

final testNewerRelease = ReleaseInfo(
  version: const ReleaseVersion(1, 2, 0, 220),
  tag: 'qingying-v1.2.0-220',
  title: '清影 Android 1.2.0（第 220 版）',
  notes: '本次更新\n- 应用内可以直接检查并安装新版本\n- 默认使用国内镜像连接 GitHub',
  publishedAt: DateTime.utc(2026, 12, 20),
);

final testCurrentRelease = ReleaseInfo(
  version: ReleaseVersion.current,
  tag:
      'qingying-v${ReleaseVersion.current.name}-${ReleaseVersion.current.build}',
  title: '当前版本',
  notes: '',
  publishedAt: DateTime.utc(2026, 12, 16),
);

class FakeReleaseFeed implements ReleaseFeedClient {
  FakeReleaseFeed({
    ReleaseInfo? release,
    this.channel,
    this.fallback = false,
    this.error,
  }) : release = release ?? testNewerRelease;

  final ReleaseInfo release;
  final UpdateChannel? channel;
  final bool fallback;
  final Object? error;
  final requested = <UpdateChannel>[];
  int calls = 0;

  @override
  Future<ReleaseCheck> latest(UpdateChannel channel) async {
    requested.add(channel);
    calls++;
    if (error != null) throw error!;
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
}
