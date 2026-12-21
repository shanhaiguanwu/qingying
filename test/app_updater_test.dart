import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/app_updater.dart';
import 'package:qingying/data/release_update.dart';
import 'package:qingying/data/update_downloader.dart';
import 'package:qingying/platform/native_bridge.dart';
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
    AndroidPackageSigningReader? signingReader,
    Future<InstallUpdateOutcome> Function(String path)? installer,
    Future<Directory> Function()? cacheDirectory,
    ReleasePlatform platform = ReleasePlatform.android,
    bool supported = true,
  }) {
    final updater = AppUpdater(
      prefs,
      client: client ?? FakeReleaseFeed(),
      downloader: downloader ?? FakeUpdateDownloader(),
      signingReader: signingReader ?? testAndroidSigningReader,
      installer: installer ?? (_) async => InstallUpdateOutcome.started,
      cacheDirectory: cacheDirectory,
      platform: platform,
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
        return InstallUpdateOutcome.started;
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

  test('国内镜像下载失败会回退官方，并为官方重新取得校验值', () async {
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
    expect(downloader.checksumChannels, [
      UpdateChannel.domestic,
      UpdateChannel.official,
    ]);
    expect(downloader.expectedHashes, [testReleaseSha, testReleaseSha]);
    expect(updater.status, AppUpdateStatus.ready);
    expect(updater.downloadChannel, UpdateChannel.official);
    expect(updater.downloadFallbackUsed, true);
    expect(updater.sourceChannel, UpdateChannel.official);
    expect(updater.sourceFallbackUsed, true);
    final pending = jsonDecode(
      prefs.getString('appUpdatePending')!,
    ) as Map<String, Object?>;
    expect(pending['downloadFallback'], true);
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
    expect(updater.downloadFallbackUsed, true);
    expect(updater.sourceFallbackUsed, true);
  });

  test('切换通道会作废在途检查，旧通道结果不能覆盖新通道', () async {
    final oldCheck = Completer<ReleaseCheck>();
    final feed = FakeReleaseFeed(
      onLatest: (channel) => channel == UpdateChannel.domestic
          ? oldCheck.future
          : Future.value(ReleaseCheck(testNewerRelease, channel: channel)),
    );
    final updater = create(client: feed);
    final autoCheck = updater.checkOnLaunch();
    for (var i = 0; i < 20 && feed.calls == 0; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(feed.requested, [UpdateChannel.domestic]);
    expect(updater.isChecking, true);

    await updater.setChannel(UpdateChannel.official);
    expect(updater.status, AppUpdateStatus.idle);
    expect(updater.release, isNull);
    expect(updater.checkedChannel, isNull);

    await updater.check();
    expect(updater.status, AppUpdateStatus.available);
    expect(updater.checkedChannel, UpdateChannel.official);
    expect(updater.promptSerial, 0);

    oldCheck.complete(
      ReleaseCheck(testNewerRelease, channel: UpdateChannel.domestic),
    );
    await autoCheck;
    expect(feed.requested, [UpdateChannel.domestic, UpdateChannel.official]);
    expect(updater.status, AppUpdateStatus.available);
    expect(updater.checkedChannel, UpdateChannel.official);
    expect(updater.promptSerial, 0);
  });

  test('镜像校验成功但 APK 哈希不符时，官方回退会重新取得官方校验值', () async {
    final officialSha = List.filled(64, 'b').join();
    final downloader = FakeUpdateDownloader(
      onChecksum: (release, channel, token) async =>
          channel == UpdateChannel.official ? officialSha : testReleaseSha,
      onDownload: (release, channel, expected, progress, token) async {
        if (channel == UpdateChannel.domestic) {
          throw const UpdateException('安装包 SHA-256 校验失败，已删除下载的文件。');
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

    expect(updater.status, AppUpdateStatus.ready);
    expect(downloader.checksumChannels, [
      UpdateChannel.domestic,
      UpdateChannel.official,
    ]);
    expect(downloader.expectedHashes, [testReleaseSha, officialSha]);
    expect(updater.downloadChannel, UpdateChannel.official);
  });

  test('镜像和官方都失败时，错误文案保留两侧具体原因', () async {
    final downloader = FakeUpdateDownloader(
      onChecksum: (release, channel, token) async {
        if (channel == UpdateChannel.domestic) {
          throw const UpdateException('国内校验超时');
        }
        throw const UpdateException('官方校验 HTTP 503');
      },
    );
    final updater = create(downloader: downloader);
    await updater.check();
    await updater.download();

    expect(updater.status, AppUpdateStatus.failed);
    expect(
      updater.error,
      allOf(contains('国内镜像（默认）：国内校验超时'), contains('GitHub 官方直连：官方校验 HTTP 503')),
    );
    expect(downloader.downloadChannels, isEmpty);
  });

  test('已校验 APK 和 ready 状态跨实例恢复，重启后直接可安装且不重新联网', () async {
    final temp = await Directory.systemTemp.createTemp('qingying_ready_test_');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final updates = Directory('${temp.path}${Platform.pathSeparator}updates');
    await updates.create(recursive: true);
    final apk = File(
      '${updates.path}${Platform.pathSeparator}${testNewerRelease.assetName}',
    );
    final bytes = List<int>.filled(1024, 0x50);
    await apk.writeAsBytes(bytes);
    final downloader = FakeUpdateDownloader(
      onDownload: (release, channel, expected, progress, token) async {
        progress(bytes.length, bytes.length);
        return DownloadedUpdate(
          path: apk.path,
          bytes: bytes.length,
          sha256: expected,
        );
      },
    );
    final first = create(downloader: downloader);
    await first.check();
    await first.download();
    expect(first.status, AppUpdateStatus.ready);
    expect(downloader.pruneCalls, [apk.path]);

    final feed = FakeReleaseFeed();
    final secondDownloader = FakeUpdateDownloader();
    String? installed;
    final second = create(
      client: feed,
      downloader: secondDownloader,
      cacheDirectory: () async => temp,
      installer: (path) async {
        installed = path;
        return InstallUpdateOutcome.started;
      },
    );
    await second.initialize();
    expect(second.status, AppUpdateStatus.ready);
    expect(second.downloadedPath, apk.path);
    expect(second.downloadedSha256, testReleaseSha);
    expect(second.release!.tag, testNewerRelease.tag);
    expect(second.downloadChannel, UpdateChannel.domestic);
    expect(second.promptSerial, 1);
    expect(secondDownloader.pruneCalls, [apk.path]);
    expect(secondDownloader.pruneWithPartials, [true]);

    await second.checkOnLaunch();
    expect(feed.calls, 0, reason: '重启恢复 ready 后不应重新检查或下载');
    await second.installUpdate();
    expect(installed, apk.path);

    await second.postponeCurrent();
    final third = create(cacheDirectory: () async => temp);
    await third.initialize();
    expect(third.status, AppUpdateStatus.ready);
    expect(third.promptSerial, 0, reason: 'ready 的稍后记录应在重启后继续生效');
  });

  test('实际回退来源随已校验下载持久化，就绪后切换通道不会改写它', () async {
    final temp = await Directory.systemTemp.createTemp('qingying_source_test_');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final updates = Directory('${temp.path}/updates');
    await updates.create(recursive: true);
    final apk = File('${updates.path}/${testNewerRelease.assetName}');
    final bytes = List<int>.filled(1024, 0x50);
    await apk.writeAsBytes(bytes);
    final downloader = FakeUpdateDownloader(
      onDownload: (release, channel, expected, progress, token) async {
        if (channel == UpdateChannel.domestic) {
          throw const UpdateException('国内镜像下载失败');
        }
        return DownloadedUpdate(
          path: apk.path,
          bytes: bytes.length,
          sha256: expected,
        );
      },
    );
    final first = create(
      downloader: downloader,
      cacheDirectory: () async => temp,
    );
    await first.check();
    await first.download();
    expect(first.status, AppUpdateStatus.ready);
    expect(first.downloadChannel, UpdateChannel.official);
    expect(first.downloadFallbackUsed, true);
    final pending = jsonDecode(
      prefs.getString('appUpdatePending')!,
    ) as Map<String, Object?>;
    expect(pending['downloadFallback'], true);

    final second = create(
      downloader: FakeUpdateDownloader(),
      cacheDirectory: () async => temp,
    );
    await second.initialize();
    expect(second.status, AppUpdateStatus.ready);
    expect(second.sourceChannel, UpdateChannel.official);
    expect(second.sourceFallbackUsed, true);
    expect(second.downloadFallbackUsed, true);

    await second.setChannel(UpdateChannel.official);
    expect(second.sourceChannel, UpdateChannel.official);
    expect(second.sourceFallbackUsed, true);
    await second.setChannel(UpdateChannel.domestic);
    expect(second.sourceChannel, UpdateChannel.official);
    expect(second.sourceFallbackUsed, true);
  });

  test('待安装缓存文件缺失或记录损坏时清除记录并清理残余 APK', () async {
    final first = create();
    await first.check();
    await first.download();
    expect(prefs.getString('appUpdatePending'), isNotNull);
    final secondDownloader = FakeUpdateDownloader();
    final second = create(downloader: secondDownloader);
    await second.initialize();
    expect(second.status, AppUpdateStatus.idle);
    expect(second.downloadedPath, isNull);
    expect(prefs.getString('appUpdatePending'), isNull);
    expect(secondDownloader.pruneCalls, [null]);
    expect(secondDownloader.pruneWithPartials, [true]);

    await prefs.setString('appUpdatePending', '{broken');
    final thirdDownloader = FakeUpdateDownloader();
    final third = create(downloader: thirdDownloader);
    await third.initialize();
    expect(third.status, AppUpdateStatus.idle);
    expect(prefs.getString('appUpdatePending'), isNull);
    expect(thirdDownloader.pruneCalls, [null]);
    expect(thirdDownloader.pruneWithPartials, [true]);
  });

  test('待安装记录指向缓存 updates 外的同名同长文件时不会恢复为 ready', () async {
    final temp = await Directory.systemTemp.createTemp('qingying_path_test_');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final appUpdates = Directory('${temp.path}/updates');
    await appUpdates.create(recursive: true);
    final apk = File('${appUpdates.path}/${testNewerRelease.assetName}');
    final bytes = List<int>.filled(1024, 0x50);
    await apk.writeAsBytes(bytes);
    final firstDownloader = FakeUpdateDownloader(
      onDownload: (release, channel, expected, progress, token) async =>
          DownloadedUpdate(
            path: apk.path,
            bytes: bytes.length,
            sha256: expected,
          ),
    );
    final first = create(
      downloader: firstDownloader,
      cacheDirectory: () async => temp,
    );
    await first.check();
    await first.download();
    expect(first.status, AppUpdateStatus.ready);

    final outsideUpdates = Directory('${temp.path}/outside/updates');
    await outsideUpdates.create(recursive: true);
    final outsideApk = File(
      '${outsideUpdates.path}/${testNewerRelease.assetName}',
    );
    await outsideApk.writeAsBytes(bytes);
    final pending = jsonDecode(
      prefs.getString('appUpdatePending')!,
    ) as Map<String, Object?>;
    pending['path'] = outsideApk.path;
    await prefs.setString('appUpdatePending', jsonEncode(pending));

    final secondDownloader = FakeUpdateDownloader();
    final second = create(
      downloader: secondDownloader,
      cacheDirectory: () async => temp,
    );
    await second.initialize();
    expect(second.status, AppUpdateStatus.idle);
    expect(second.downloadedPath, isNull);
    expect(prefs.getString('appUpdatePending'), isNull);
    expect(secondDownloader.pruneWithPartials, [true]);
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
        return InstallUpdateOutcome.started;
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
    expect(downloader.pruneWithPartials, contains(true));
  });

  test('取消校验请求也会丢弃未完成缓存并回到可重试状态', () async {
    final downloader = FakeUpdateDownloader(
      onChecksum: (release, channel, token) {
        final result = Completer<String>();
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
    expect(downloader.downloadChannels, isEmpty);
    expect(downloader.pruneCalls, [null]);
    expect(downloader.pruneWithPartials, [true]);
  });

  test('下载中切换通道后，失败重试遵循新通道而不是旧元数据回退来源', () async {
    final firstDownload = Completer<DownloadedUpdate>();
    var downloadCalls = 0;
    final downloader = FakeUpdateDownloader(
      onDownload: (release, channel, expected, progress, token) {
        downloadCalls++;
        if (downloadCalls == 1) return firstDownload.future;
        return Future.value(
          DownloadedUpdate(
            path: 'fake/${release.assetName}',
            bytes: 1024,
            sha256: expected,
          ),
        );
      },
    );
    final updater = create(
      client: FakeReleaseFeed(channel: UpdateChannel.official, fallback: true),
      downloader: downloader,
    );
    await updater.check();
    expect(updater.fallbackUsed, true);
    final running = updater.download();
    for (var i = 0; i < 20 && downloader.downloadChannels.isEmpty; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(updater.isDownloading, true);
    expect(downloader.downloadChannels, [UpdateChannel.official]);

    final custom = UpdateChannel.custom('https://mirror.example/gh');
    await updater.setChannel(custom);
    expect(updater.isDownloading, true);
    expect(updater.fallbackUsed, false);
    expect(updater.checkedChannel, isNull);
    firstDownload.completeError(const UpdateException('官方下载失败'));
    await running;
    expect(updater.status, AppUpdateStatus.failed);
    expect(updater.downloadFallbackUsed, true);
    expect(updater.sourceFallbackUsed, true);

    await updater.download();
    expect(downloader.checksumChannels.last, custom);
    expect(downloader.downloadChannels.last, custom);
    expect(updater.status, AppUpdateStatus.ready);
    expect(updater.downloadChannel, custom);
    expect(updater.downloadFallbackUsed, false);
    expect(updater.sourceChannel, custom);
    expect(updater.sourceFallbackUsed, false);
  });

  test('下载中切换通道不会把原本直选的官方来源误标为自动回退', () async {
    final firstDownload = Completer<DownloadedUpdate>();
    final downloader = FakeUpdateDownloader(
      onDownload: (release, channel, expected, progress, token) =>
          firstDownload.future,
    );
    final updater = create(downloader: downloader);
    await updater.setChannel(UpdateChannel.official);
    await updater.check();
    expect(updater.fallbackUsed, false);
    final running = updater.download();
    for (var i = 0; i < 20 && downloader.downloadChannels.isEmpty; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(updater.isDownloading, true);
    expect(downloader.downloadChannels, [UpdateChannel.official]);

    await updater.setChannel(UpdateChannel.custom('https://mirror.example/gh'));
    expect(updater.downloadChannel, UpdateChannel.official);
    expect(updater.downloadFallbackUsed, false);
    expect(updater.sourceChannel, UpdateChannel.official);
    expect(updater.sourceFallbackUsed, false);

    firstDownload.completeError(const UpdateException('官方下载失败'));
    await running;
    expect(updater.status, AppUpdateStatus.failed);
    expect(updater.sourceChannel, UpdateChannel.official);
    expect(updater.sourceFallbackUsed, false);
  });

  test('安装权限未允许时保留已下载状态，允许后可再次启动安装', () async {
    var outcome = InstallUpdateOutcome.permissionRequired;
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

    outcome = InstallUpdateOutcome.started;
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

  test('Windows 无法取得官方清单时不回退镜像校验', () async {
    final downloader = FakeUpdateDownloader(
      onChecksum: (_, _, _) async => throw const UpdateException('offline'),
    );
    final updater = create(
      client: FakeReleaseFeed(release: testWindowsRelease),
      downloader: downloader,
      platform: ReleasePlatform.windows,
    );
    await updater.setChannel(UpdateChannel.custom('https://mirror.example/'));
    await updater.check();
    await updater.download();
    expect(downloader.checksumChannels, [UpdateChannel.official]);
    expect(downloader.downloadChannels, isEmpty);
    expect(updater.status, AppUpdateStatus.failed);
    expect(updater.error, contains('GitHub 官方校验清单'));
  });

  test('Windows 从官方获取清单并在恢复和安装前校验文件', () async {
    final temp = await Directory.systemTemp.createTemp('qingying_win_ready_');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final updates = Directory('${temp.path}/updates');
    await updates.create(recursive: true);
    final installer = File('${updates.path}/${testWindowsRelease.assetName}');
    const original = [0x4D, 0x5A, 1, 2, 3];
    await installer.writeAsBytes(original);
    final downloader = FakeUpdateDownloader(
      onChecksum: (_, _, _) async => sha256.convert(original).toString(),
      onDownload: (release, channel, expected, progress, token) async {
        progress(installer.lengthSync(), installer.lengthSync());
        return DownloadedUpdate(
          path: installer.path,
          bytes: installer.lengthSync(),
          sha256: expected,
        );
      },
    );
    final first = create(
      client: FakeReleaseFeed(release: testWindowsRelease),
      downloader: downloader,
      platform: ReleasePlatform.windows,
      cacheDirectory: () async => temp,
    );
    await first.check();
    expect(first.status, AppUpdateStatus.available);
    expect(first.release!.platform, ReleasePlatform.windows);
    await first.download();
    expect(first.status, AppUpdateStatus.ready);
    expect(first.downloadedPath, installer.path);
    final pending = jsonDecode(
      prefs.getString('appUpdatePending')!,
    ) as Map<String, Object?>;
    expect(downloader.checksumChannels, [UpdateChannel.official]);
    expect(downloader.downloadChannels, [UpdateChannel.domestic]);
    expect(pending['platform'], 'windows');
    expect(pending['release'], isA<Map>());

    final installed = <String>[];
    final secondFeed = FakeReleaseFeed(release: testWindowsRelease);
    final second = create(
      client: secondFeed,
      downloader: FakeUpdateDownloader(),
      installer: (path) async {
        installed.add(path);
        return InstallUpdateOutcome.started;
      },
      platform: ReleasePlatform.windows,
      cacheDirectory: () async => temp,
    );
    await second.initialize();
    expect(second.status, AppUpdateStatus.ready);
    expect(second.release!.platform, ReleasePlatform.windows);
    expect(second.downloadedPath, installer.path);
    await second.checkOnLaunch();
    expect(secondFeed.calls, 0);
    await second.installUpdate();
    expect(installed, [installer.path]);

    await installer.writeAsBytes([0x4D, 0x5A, 1, 2, 4]);
    await second.installUpdate();
    expect(installed, hasLength(1));
    expect(second.status, AppUpdateStatus.failed);
    expect(second.downloadedPath, isNull);
    expect(prefs.getString('appUpdatePending'), isNull);

    Future<void> expectRejectedRestore() async {
      await prefs.setString('appUpdatePending', jsonEncode(pending));
      final restored = create(
        client: secondFeed,
        platform: ReleasePlatform.windows,
        cacheDirectory: () async => temp,
      );
      await restored.initialize();
      expect(restored.status, AppUpdateStatus.idle);
      expect(prefs.getString('appUpdatePending'), isNull);
    }

    await expectRejectedRestore();
    await installer.writeAsBytes(original);
    pending.remove('checksumSource');
    await expectRejectedRestore();
  });

  test('Windows 与 Android 的待安装记录不跨平台恢复，缺失平台字段的旧记录按标签识别', () async {
    final temp = await Directory.systemTemp.createTemp('qingying_win_cross_');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final updates = Directory('${temp.path}/updates');
    await updates.create(recursive: true);
    final apk = File('${updates.path}/${testNewerRelease.assetName}');
    await apk.writeAsBytes([1, 2, 3]);
    final android = create(
      client: FakeReleaseFeed(),
      downloader: FakeUpdateDownloader(
        onDownload: (release, channel, expected, progress, token) async =>
            DownloadedUpdate(path: apk.path, bytes: 3, sha256: expected),
      ),
      cacheDirectory: () async => temp,
    );
    await android.check();
    await android.download();
    final raw = jsonDecode(prefs.getString('appUpdatePending')!) as Map;
    raw.remove('platform');
    await prefs.setString('appUpdatePending', jsonEncode(raw));
    final windows = create(
      client: FakeReleaseFeed(release: testWindowsRelease),
      platform: ReleasePlatform.windows,
      cacheDirectory: () async => temp,
    );
    await windows.initialize();
    expect(windows.status, AppUpdateStatus.idle);
    expect(prefs.getString('appUpdatePending'), isNull);

    final oldAndroid = create(cacheDirectory: () async => temp);
    final oldRaw = Map<String, Object?>.from(raw);
    oldRaw['platform'] = null;
    final updated = Map<String, Object?>.from(oldRaw)..remove('platform');
    await prefs.setString('appUpdatePending', jsonEncode(updated));
    await oldAndroid.initialize();
    expect(oldAndroid.status, AppUpdateStatus.ready);
    expect(oldAndroid.release!.platform, ReleasePlatform.android);
  });

  test('Android 当前证书非正式或无法读取时，在联网前停止检查更新', () async {
    final wrong = create(
      signingReader: ({String? apkPath}) async => testInstalledAndroidSigning(
        signerSha256: {testWrongAndroidSignerSha256},
      ),
    );
    await wrong.check();
    expect(wrong.status, AppUpdateStatus.failed);
    expect(wrong.error, contains('签名不是正式签名'));
    expect(wrong.release, isNull);

    final multiple = create(
      signingReader: ({String? apkPath}) async => testInstalledAndroidSigning(
        signerSha256: {
          officialAndroidSignerSha256,
          testWrongAndroidSignerSha256,
        },
      ),
    );
    await multiple.check();
    expect(multiple.status, AppUpdateStatus.failed);
    expect(multiple.error, contains('签名不是正式签名'));

    final unreadable = create(
      signingReader: ({String? apkPath}) async =>
          throw const UpdateException('模拟平台错误'),
    );
    final feed = FakeReleaseFeed();
    final unavailable = create(
      client: feed,
      signingReader: ({String? apkPath}) async => throw StateError('模拟平台错误'),
    );
    await unreadable.check();
    await unavailable.check();
    expect(unreadable.status, AppUpdateStatus.failed);
    expect(unreadable.error, contains('无法读取当前安装包的签名信息'));
    expect(unavailable.status, AppUpdateStatus.failed);
    expect(unavailable.error, contains('无法读取当前安装包的签名信息'));
    expect(feed.calls, 0, reason: '验证不通过时不能查询更新源');
  });

  test('Android 下载后验签失败时不会进入可安装状态，也不会调用安装器', () async {
    final downloader = FakeUpdateDownloader();
    var installCalls = 0;
    final updater = create(
      downloader: downloader,
      signingReader: ({String? apkPath}) async => apkPath == null
          ? testInstalledAndroidSigning()
          : testDownloadedAndroidSigning(
              signerSha256: {testWrongAndroidSignerSha256},
            ),
      installer: (_) async {
        installCalls++;
        return InstallUpdateOutcome.started;
      },
    );
    await updater.check();
    await updater.download();

    expect(updater.status, AppUpdateStatus.failed);
    expect(updater.error, contains('更新安装包的签名与正式证书不一致'));
    expect(updater.downloadedPath, isNull);
    expect(updater.hasUpdate, true);
    expect(prefs.getString('appUpdatePending'), isNull);
    expect(downloader.pruneWithPartials, contains(true));
    expect(installCalls, 0);
  });

  test('Android 更新包的包名或构建号不符时拒绝进入可安装状态', () async {
    for (final (label, archive) in [
      ('包名', testDownloadedAndroidSigning(packageName: 'app.example.other')),
      ('构建号', testDownloadedAndroidSigning(versionCode: 221)),
    ]) {
      final updater = create(
        signingReader: ({String? apkPath}) async =>
            apkPath == null ? testInstalledAndroidSigning() : archive,
        installer: (_) async => throw StateError('验签失败时不应调用安装器'),
      );
      await updater.check();
      await updater.download();
      expect(updater.status, AppUpdateStatus.failed);
      expect(updater.error, contains('更新安装包的$label与'));
      expect(updater.downloadedPath, isNull);
    }
  });

  test('Android 安装前再次验签，文件证书改变后清除 ready 且不调起安装器', () async {
    var archiveSigner = officialAndroidSignerSha256;
    var installCalls = 0;
    final updater = create(
      signingReader: ({String? apkPath}) async => apkPath == null
          ? testInstalledAndroidSigning()
          : testDownloadedAndroidSigning(signerSha256: {archiveSigner}),
      installer: (_) async {
        installCalls++;
        return InstallUpdateOutcome.started;
      },
    );
    await updater.check();
    await updater.download();
    expect(updater.status, AppUpdateStatus.ready);

    archiveSigner = testWrongAndroidSignerSha256;
    await updater.installUpdate();

    expect(installCalls, 0);
    expect(updater.status, AppUpdateStatus.failed);
    expect(updater.error, contains('更新安装包的签名与正式证书不一致'));
    expect(updater.downloadedPath, isNull);
    expect(prefs.getString('appUpdatePending'), isNull);
  });

  test('Android 恢复已下载更新时重新验签，旧证书缓存不会显示为可安装', () async {
    final temp = await Directory.systemTemp.createTemp('qingying_signer_test_');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final updates = Directory('${temp.path}/updates');
    await updates.create(recursive: true);
    final apk = File('${updates.path}/${testNewerRelease.assetName}');
    await apk.writeAsBytes(List<int>.filled(1024, 0x50));

    final first = create(cacheDirectory: () async => temp);
    await first.check();
    await first.download();
    expect(first.status, AppUpdateStatus.ready);

    final secondDownloader = FakeUpdateDownloader();
    final second = create(
      downloader: secondDownloader,
      cacheDirectory: () async => temp,
      signingReader: ({String? apkPath}) async => apkPath == null
          ? testInstalledAndroidSigning()
          : testDownloadedAndroidSigning(
              signerSha256: {testWrongAndroidSignerSha256},
            ),
    );
    await second.initialize();
    expect(second.status, AppUpdateStatus.idle);
    expect(second.release, isNull);
    expect(second.downloadedPath, isNull);
    expect(prefs.getString('appUpdatePending'), isNull);
    expect(secondDownloader.pruneWithPartials, contains(true));

    await second.check();
    expect(second.status, AppUpdateStatus.available);
    expect(second.release!.version.build, 220);
  });

  test('Windows 更新不调用 Android 签名通道', () async {
    var signingCalls = 0;
    final temp = await Directory.systemTemp.createTemp('qingying_win_signer_');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final updates = Directory('${temp.path}/updates');
    await updates.create(recursive: true);
    final installerFile = File(
      '${updates.path}/${testWindowsRelease.assetName}',
    );
    await installerFile.writeAsBytes(List<int>.filled(1024, 0x50));
    final downloader = FakeUpdateDownloader(
      onDownload: (release, channel, expected, progress, token) async =>
          DownloadedUpdate(
            path: installerFile.path,
            bytes: 1024,
            sha256: expected,
          ),
    );
    final updater = create(
      client: FakeReleaseFeed(release: testWindowsRelease),
      downloader: downloader,
      platform: ReleasePlatform.windows,
      cacheDirectory: () async => temp,
      signingReader: ({String? apkPath}) async {
        signingCalls++;
        throw StateError('Windows 不应读取 Android 签名');
      },
    );
    await updater.check();
    await updater.download();
    expect(updater.status, AppUpdateStatus.ready);
    expect(signingCalls, 0);
  });
}
