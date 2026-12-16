import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/app_updater.dart';
import 'package:qingying/data/release_update.dart';
import 'package:qingying/data/update_downloader.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'update_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  AppUpdater create({
    ReleaseFeedClient? client,
    UpdateDownloader? downloader,
    Future<String?> Function(String path)? installer,
    bool supported = true,
  }) {
    final updater = AppUpdater(
      prefs,
      client: client ?? FakeReleaseFeed(),
      downloader: downloader ?? FakeUpdateDownloader(),
      installer: installer ?? (_) async => 'started',
      supported: supported,
    );
    addTearDown(updater.dispose);
    return updater;
  }

  test('启动默认走国内镜像，只自动检查一次且新版本只提示一次', () async {
    final feed = FakeReleaseFeed();
    final updater = create(client: feed);

    await updater.checkOnLaunch();
    await updater.checkOnLaunch();

    expect(feed.calls, 1);
    expect(feed.requested, [UpdateChannel.domestic]);
    expect(updater.checkedChannel, UpdateChannel.domestic);
    expect(updater.fallbackUsed, false);
    expect(updater.status, AppUpdateStatus.available);
    expect(updater.hasUpdate, true);
    expect(updater.promptSerial, 1);
    expect(updater.release!.tag, 'qingying-v1.2.0-220');

    await updater.postponeCurrent();
    await updater.check(prompt: true);
    expect(updater.status, AppUpdateStatus.available);
    expect(updater.promptSerial, 1, reason: '稍后不应让同一个构建再次自动弹窗');
  });

  test('手动检查新版本不触发自动弹窗，已是最新版本时不提供更新', () async {
    final feed = FakeReleaseFeed();
    final updater = create(client: feed);
    await updater.check();
    expect(updater.status, AppUpdateStatus.available);
    expect(updater.promptSerial, 0);

    final currentFeed = FakeReleaseFeed(release: testCurrentRelease);
    final current = create(client: currentFeed);
    await current.checkOnLaunch();
    expect(current.status, AppUpdateStatus.upToDate);
    expect(current.hasUpdate, false);
    expect(current.promptSerial, 0);
  });

  test('检查失败保存可读错误且不抛异常；不支持的平台不联网', () async {
    final failing = create(
      client: FakeReleaseFeed(error: const UpdateException('更新源不可用')),
    );
    await failing.checkOnLaunch();
    expect(failing.status, AppUpdateStatus.failed);
    expect(failing.error, '更新源不可用');
    expect(failing.hasUpdate, false);
    expect(failing.promptSerial, 0);

    final feed = FakeReleaseFeed();
    final unsupported = create(client: feed, supported: false);
    await unsupported.checkOnLaunch();
    expect(feed.calls, 0);
    expect(unsupported.status, AppUpdateStatus.idle);
  });

  test('下载先核对国内镜像校验文件，SHA-256 交给安装器前已通过', () async {
    final downloader = FakeUpdateDownloader();
    String? installedPath;
    final updater = create(
      downloader: downloader,
      installer: (path) async {
        installedPath = path;
        return 'started';
      },
    );
    await updater.check();
    final states = <AppUpdateStatus>[];
    updater.addListener(() => states.add(updater.status));

    await updater.download();

    expect(downloader.checksumChannels, [UpdateChannel.domestic]);
    expect(downloader.downloadChannels, [UpdateChannel.domestic]);
    expect(downloader.expectedHashes, [testReleaseSha]);
    expect(
      states,
      containsAllInOrder([AppUpdateStatus.downloading, AppUpdateStatus.ready]),
    );
    expect(updater.status, AppUpdateStatus.ready);
    expect(updater.downloadedPath, endsWith('qingying-1.2.0-220-release.apk'));
    expect(updater.receivedBytes, 1024);
    expect(updater.totalBytes, 1024);
    expect(updater.downloadProgress, 1);

    await updater.installUpdate();
    expect(installedPath, updater.downloadedPath);
    expect(updater.installHint, contains('已打开系统安装界面'));
  });

  test('国内镜像下载失败会回退 GitHub 官方，并继续使用同一份校验值', () async {
    final downloader = FakeUpdateDownloader(
      onDownload: (release, channel, expected, progress, token) async {
        if (channel == UpdateChannel.domestic) {
          throw const UpdateException('国内镜像下载超时');
        }
        progress(1024, 1024);
        return DownloadedUpdate(
          path: 'fake/official.apk',
          bytes: 1024,
          sha256: expected,
        );
      },
    );
    final updater = create(downloader: downloader);
    await updater.check();
    await updater.download();

    expect(downloader.downloadChannels, [
      UpdateChannel.domestic,
      UpdateChannel.official,
    ]);
    expect(downloader.expectedHashes, [testReleaseSha, testReleaseSha]);
    expect(updater.status, AppUpdateStatus.ready);
    expect(updater.downloadChannel, UpdateChannel.official);
    expect(updater.downloadedPath, 'fake/official.apk');
  });

  test('元数据由官方回退获取后，下载直接使用官方直连', () async {
    final feed = FakeReleaseFeed(
      channel: UpdateChannel.official,
      fallback: true,
    );
    final downloader = FakeUpdateDownloader();
    final updater = create(client: feed, downloader: downloader);
    await updater.check();
    expect(updater.fallbackUsed, true);
    expect(updater.checkedChannel, UpdateChannel.official);
    await updater.download();
    expect(downloader.checksumChannels, [UpdateChannel.official]);
    expect(downloader.downloadChannels, [UpdateChannel.official]);
  });

  test('SHA-256 校验失败不会进入可安装状态，也不会调用安装器', () async {
    var installCalls = 0;
    final downloader = FakeUpdateDownloader(
      onDownload: (release, channel, expected, progress, token) async {
        throw const UpdateException('安装包 SHA-256 校验失败，已删除下载文件。');
      },
    );
    final updater = create(
      downloader: downloader,
      installer: (_) async {
        installCalls++;
        return 'started';
      },
    );
    await updater.check();
    await updater.download();
    expect(updater.status, AppUpdateStatus.failed);
    expect(updater.error, contains('SHA-256 校验失败'));
    expect(updater.downloadedPath, isNull);
    expect(updater.hasUpdate, true);
    await updater.installUpdate();
    expect(installCalls, 0);
  });

  test('用户取消下载后回到可重试状态，不保留错误或路径', () async {
    final downloader = FakeUpdateDownloader(
      onDownload: (release, channel, expected, progress, token) {
        final result = Completer<DownloadedUpdate>();
        token!.whenCancel.then((error) {
          if (!result.isCompleted) result.completeError(error);
        });
        return result.future;
      },
    );
    final updater = create(downloader: downloader);
    await updater.check();
    final running = updater.download();
    await Future<void>.delayed(Duration.zero);
    expect(updater.isDownloading, true);

    updater.cancelDownload();
    await running;

    expect(updater.status, AppUpdateStatus.available);
    expect(updater.hasUpdate, true);
    expect(updater.error, isNull);
    expect(updater.downloadedPath, isNull);
    expect(updater.downloadProgress, isNull);
  });

  test('安装权限未允许时保留已下载状态，允许后可再次启动安装', () async {
    var outcome = 'permission';
    var calls = 0;
    final updater = create(
      installer: (_) async {
        calls++;
        return outcome;
      },
    );
    await updater.check();
    await updater.download();
    await updater.installUpdate();
    expect(updater.isReady, true);
    expect(updater.installHint, contains('请先允许'));

    outcome = 'started';
    await updater.installUpdate();
    expect(calls, 2);
    expect(updater.installHint, contains('已打开系统安装界面'));
  });

  test('更新通道默认国内镜像，选择会跨实例保留', () async {
    final updater = create();
    expect(updater.channel, UpdateChannel.domestic);
    await updater.setChannel(UpdateChannel.official);
    expect(updater.channel, UpdateChannel.official);
    expect(prefs.getString('appUpdateChannel'), 'official');
    expect(create().channel, UpdateChannel.official);

    await updater.setChannel(UpdateChannel.custom('https://mirror.example/gh'));
    expect(updater.channel.id, 'custom');
    expect(updater.channel.prefix, 'https://mirror.example/gh/');
    final restored = create();
    expect(restored.channel.id, 'custom');
    expect(restored.channel.prefix, 'https://mirror.example/gh/');
  });
}
