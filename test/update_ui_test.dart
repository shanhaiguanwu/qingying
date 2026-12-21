import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/app_state.dart';
import 'package:qingying/app_updater.dart';
import 'package:qingying/app_version.dart';
import 'package:qingying/data/catalog.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/data/release_update.dart';
import 'package:qingying/data/update_downloader.dart';
import 'package:qingying/domain/models.dart';
import 'package:qingying/platform/native_bridge.dart';
import 'package:qingying/ui/shell.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show inMemoryDatabasePath;

import 'update_test_support.dart';

class _Provider extends CatalogProvider {
  @override
  final SourceConfig config = const SourceConfig(
    name: '测试片源',
    endpoint: 'https://example.test/api',
  );

  @override
  Future<List<Category>> categories() async => const [];

  @override
  Future<CatalogPage> browse({
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async => const CatalogPage([], 1, 1);

  @override
  Future<Film> detail(Film film) async => film;
}

typedef _TestState = ({
  AppState app,
  AppUpdater updater,
  SharedPreferences prefs,
});

Future<_TestState> _createState(
  WidgetTester tester, {
  FakeReleaseFeed? feed,
  FakeUpdateDownloader? downloader,
  AndroidPackageSigningReader? signingReader,
  Future<InstallUpdateOutcome> Function(String path)? installer,
  ReleasePlatform platform = ReleasePlatform.android,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final updater = AppUpdater(
    prefs,
    client: feed ?? FakeReleaseFeed(),
    downloader: downloader ?? FakeUpdateDownloader(),
    signingReader: signingReader ?? testAndroidSigningReader,
    installer: installer ?? (_) async => InstallUpdateOutcome.started,
    platform: platform,
    supported: true,
  );
  final app = (await tester.runAsync(() async {
    final state = AppState(
      prefs,
      await LibraryStore.open(databasePath: inMemoryDatabasePath),
      updateService: updater,
    );
    state.provider = _Provider();
    return state;
  }))!;
  addTearDown(app.library.db.close);
  addTearDown(app.dispose);
  return (app: app, updater: updater, prefs: prefs);
}

Future<void> _pumpSettings(WidgetTester tester, AppState app) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SettingsPage(app: app)),
    ),
  );
  await tester.pump();
}

Future<void> _reveal(WidgetTester tester, String label) async {
  final finder = find.text(label);
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      300,
      scrollable: find.byType(Scrollable).first,
    );
  } else {
    await tester.ensureVisible(finder);
  }
  await tester.pumpAndSettle();
}

Future<void> _settleSqlite(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Finder _inDialog(Finder matching) {
  return find.descendant(of: find.byType(AlertDialog), matching: matching);
}

Finder _checkUpdateButton() => find.byKey(const Key('app-update-check'));

Future<void> _tapCheckForUpdates(WidgetTester tester) async {
  final button = _checkUpdateButton();
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
}

void main() {
  testWidgets('设置默认用国内镜像检查更新，显示版本说明并可稍后提醒', (tester) async {
    final feed = FakeReleaseFeed();
    final s = await _createState(tester, feed: feed);
    await _pumpSettings(tester, s.app);

    expect(find.text('应用更新'), findsOneWidget);
    expect(_checkUpdateButton(), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('应用更新')).dy,
      lessThan(tester.getTopLeft(find.text('片源')).dy),
      reason: '检查更新入口应位于“我的”页顶部，不用滚动到设置底部',
    );
    expect(find.textContaining(ReleaseVersion.current.label), findsOneWidget);
    expect(find.text('国内镜像（默认）'), findsOneWidget);

    await _tapCheckForUpdates(tester);
    await tester.pumpAndSettle();

    expect(feed.requested, [UpdateChannel.domestic]);
    expect(find.text('发现新版本 1.2.0.220'), findsOneWidget);
    expect(find.textContaining('应用内可以直接检查并安装新版本'), findsOneWidget);
    expect(find.textContaining('来源：国内镜像（gh-proxy.com）'), findsOneWidget);
    expect(find.text('下载并安装'), findsOneWidget);
    expect(find.textContaining('SHA-256'), findsWidgets);
    expect(find.textContaining('检查更新前会核对官方正式签名证书'), findsOneWidget);
    expect(find.textContaining('最终签名校验仍由 Android 系统安装器完成'), findsOneWidget);
    expect(find.textContaining('使用 HTTP 或不可信镜像可能被篡改'), findsOneWidget);

    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();

    expect(find.text('下载并安装'), findsNothing);
    expect(s.prefs.getInt('appUpdateSkippedBuild'), 220);
    expect(find.textContaining('发现新版本 1.2.0.220'), findsOneWidget);
  });

  testWidgets('下载更新后显示校验成功，安装按钮把已下载文件交给系统', (tester) async {
    final feed = FakeReleaseFeed();
    final downloader = FakeUpdateDownloader();
    final installed = <String>[];
    final s = await _createState(
      tester,
      feed: feed,
      downloader: downloader,
      installer: (path) async {
        installed.add(path);
        return InstallUpdateOutcome.started;
      },
    );
    await _pumpSettings(tester, s.app);
    await _reveal(tester, '应用更新');
    await _tapCheckForUpdates(tester);
    await tester.pumpAndSettle();

    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();

    expect(downloader.checksumChannels, [UpdateChannel.domestic]);
    expect(downloader.downloadChannels, [UpdateChannel.domestic]);
    expect(downloader.expectedHashes, [testReleaseSha]);
    expect(s.updater.status, AppUpdateStatus.ready);
    expect(find.text('更新已下载'), findsOneWidget);
    expect(find.textContaining('SHA-256 与签名证书校验通过'), findsOneWidget);
    expect(find.textContaining('签名证书校验通过'), findsOneWidget);
    expect(find.text('安装更新'), findsOneWidget);

    await tester.tap(find.text('安装更新'));
    await tester.pumpAndSettle();

    expect(installed, [s.updater.downloadedPath]);
    expect(find.textContaining('已打开系统安装界面'), findsOneWidget);
  });

  testWidgets('就绪对话框按实际下载来源显示，切换通道后不误标自动回退', (tester) async {
    final s = await _createState(tester);
    await s.updater.setChannel(UpdateChannel.official);
    await _pumpSettings(tester, s.app);
    await _reveal(tester, '应用更新');
    await _tapCheckForUpdates(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('来源：GitHub 官方直连'), findsOneWidget);
    expect(find.textContaining('自动回退'), findsNothing);

    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();
    expect(find.text('更新已下载'), findsOneWidget);
    expect(find.textContaining('来源：GitHub 官方直连'), findsOneWidget);
    expect(find.textContaining('自动回退'), findsNothing);

    await s.updater.setChannel(UpdateChannel.domestic);
    await tester.pumpAndSettle();
    expect(find.text('更新已下载'), findsOneWidget);
    expect(find.textContaining('来源：GitHub 官方直连'), findsOneWidget);
    expect(find.textContaining('自动回退'), findsNothing);

    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    await _tapCheckForUpdates(tester);
    await tester.pumpAndSettle();
    expect(find.text('更新已下载'), findsOneWidget);
    expect(find.textContaining('来源：GitHub 官方直连'), findsOneWidget);
    expect(find.textContaining('自动回退'), findsNothing);
  });

  testWidgets('更新通道默认国内镜像，可切换官方或校验自定义前缀', (tester) async {
    final s = await _createState(tester);
    await _pumpSettings(tester, s.app);
    await _reveal(tester, '更新通道');
    expect(s.updater.channel, UpdateChannel.domestic);
    expect(find.text('国内镜像（默认）'), findsOneWidget);

    await tester.tap(find.text('更新通道'));
    await tester.pumpAndSettle();
    expect(_inDialog(find.text('更新通道')), findsOneWidget, reason: '弹出设置对话框');
    await tester.tap(_inDialog(find.text('GitHub 官方直连')));
    await tester.pump();
    await tester.tap(_inDialog(find.text('保存')));
    await tester.pumpAndSettle();
    expect(s.updater.channel, UpdateChannel.official);
    expect(s.prefs.getString('appUpdateChannel'), 'official');

    await _reveal(tester, '更新通道');
    await tester.tap(find.text('更新通道'));
    await tester.pumpAndSettle();
    await tester.tap(_inDialog(find.text('自定义镜像')));
    await tester.pumpAndSettle();
    final field = _inDialog(find.byType(TextField));
    expect(field, findsOneWidget);
    await tester.enterText(field, 'ftp://bad');
    await tester.tap(_inDialog(find.text('保存')));
    await tester.pumpAndSettle();
    expect(find.text('请填写有效的 http(s) 镜像前缀地址'), findsOneWidget);
    expect(s.updater.channel, UpdateChannel.official);

    await tester.enterText(field, 'https://mirror.example/gh');
    await tester.tap(_inDialog(find.text('保存')));
    await tester.pumpAndSettle();
    expect(s.updater.channel.id, 'custom');
    expect(s.updater.channel.prefix, 'https://mirror.example/gh/');
    expect(
      s.prefs.getString('appUpdateCustomMirror'),
      'https://mirror.example/gh/',
    );
  });

  testWidgets('首页启动检查发现新版本会弹出提示，稍后不会在同版本再次弹出', (tester) async {
    final feed = FakeReleaseFeed();
    final s = await _createState(tester, feed: feed);
    await tester.pumpWidget(
      AppScope(
        state: s.app,
        child: MaterialApp(
          navigatorObservers: [routeObserver],
          home: const HomeShell(),
        ),
      ),
    );
    await _settleSqlite(tester);
    expect(find.text('发现新版本 1.2.0.220'), findsNothing);

    await s.updater.checkOnLaunch();
    await tester.pumpAndSettle();

    expect(feed.calls, 1);
    expect(find.text('发现新版本 1.2.0.220'), findsOneWidget);
    expect(find.text('下载并安装'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect(find.text('下载并安装'), findsNothing);
    expect(s.prefs.getInt('appUpdateSkippedBuild'), 220);

    await s.updater.check(prompt: true);
    await tester.pumpAndSettle();
    expect(find.text('下载并安装'), findsNothing, reason: '同一构建已选择稍后');
  });

  testWidgets('已有可用更新时再次手动检查会刷新并显示更高的版本', (tester) async {
    final secondRelease = ReleaseInfo(
      version: const ReleaseVersion(1, 2, 1, 221),
      tag: 'qingying-v1.2.1-221',
      title: '清影 Android 1.2.1.221',
      notes: '后续发布的更新说明',
      publishedAt: DateTime.utc(2026, 12, 21),
    );
    var calls = 0;
    final feed = FakeReleaseFeed(
      onLatest: (channel) async {
        calls++;
        return ReleaseCheck(
          calls == 1 ? testNewerRelease : secondRelease,
          channel: channel,
        );
      },
    );
    final s = await _createState(tester, feed: feed);
    await _pumpSettings(tester, s.app);
    await _reveal(tester, '应用更新');
    await _tapCheckForUpdates(tester);
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 1.2.0.220'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();

    await _tapCheckForUpdates(tester);
    await tester.pumpAndSettle();
    expect(feed.calls, 2);
    expect(find.text('发现新版本 1.2.1.221'), findsOneWidget);
    expect(find.textContaining('后续发布的更新说明'), findsOneWidget);
  });

  testWidgets('检查进行中连续点击手动检查只等待同一次请求并只显示一个对话框', (tester) async {
    final gate = Completer<ReleaseCheck>();
    final feed = FakeReleaseFeed(onLatest: (channel) => gate.future);
    final s = await _createState(tester, feed: feed);
    await _pumpSettings(tester, s.app);
    await _reveal(tester, '应用更新');

    await _tapCheckForUpdates(tester);
    await tester.pump();
    expect(s.updater.isChecking, true);
    await _tapCheckForUpdates(tester);
    await tester.pump();
    gate.complete(
      ReleaseCheck(testNewerRelease, channel: UpdateChannel.domestic),
    );
    await tester.pumpAndSettle();

    expect(feed.calls, 1);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('发现新版本 1.2.0.220'), findsOneWidget);
  });

  testWidgets('手动检查在途时切换通道，旧结果不会显示对话框或误报已是最新', (tester) async {
    final gate = Completer<ReleaseCheck>();
    final feed = FakeReleaseFeed(onLatest: (channel) => gate.future);
    final s = await _createState(tester, feed: feed);
    await _pumpSettings(tester, s.app);
    await _reveal(tester, '应用更新');

    await _tapCheckForUpdates(tester);
    await tester.pump();
    expect(s.updater.isChecking, true);
    await s.updater.setChannel(UpdateChannel.official);
    gate.complete(
      ReleaseCheck(testNewerRelease, channel: UpdateChannel.domestic),
    );
    await tester.pumpAndSettle();

    expect(feed.calls, 1);
    expect(s.updater.channel, UpdateChannel.official);
    expect(s.updater.status, AppUpdateStatus.idle);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('ready 对话框的稍后写入跳过记录，并关闭对话框', (tester) async {
    final s = await _createState(tester);
    await _pumpSettings(tester, s.app);
    await _reveal(tester, '应用更新');
    await _tapCheckForUpdates(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();
    expect(find.text('更新已下载'), findsOneWidget);

    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(s.prefs.getInt('appUpdateSkippedBuild'), 220);
  });

  testWidgets('ready 与 failed 对话框在发布标题不含版本时仍显示新旧版本', (tester) async {
    final plainTitleRelease = ReleaseInfo(
      version: const ReleaseVersion(1, 2, 0, 220),
      tag: 'qingying-v1.2.0-220',
      title: '修复若干问题',
      notes: '',
      publishedAt: DateTime.utc(2026, 12, 20),
    );
    final readyState = await _createState(
      tester,
      feed: FakeReleaseFeed(release: plainTitleRelease),
    );
    await _pumpSettings(tester, readyState.app);
    await _reveal(tester, '应用更新');
    await _tapCheckForUpdates(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();
    expect(find.text('更新已下载'), findsOneWidget);
    expect(find.text('当前版本 $appVersionName.$appVersionCode'), findsOneWidget);
    expect(find.text('新版本 1.2.0.220'), findsOneWidget);
    expect(find.text('修复若干问题'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();

    final failedState = await _createState(
      tester,
      feed: FakeReleaseFeed(release: plainTitleRelease),
      downloader: FakeUpdateDownloader(
        onDownload: (release, channel, expected, progress, token) async =>
            throw const UpdateException('测试下载失败'),
      ),
    );
    await _pumpSettings(tester, failedState.app);
    await _reveal(tester, '应用更新');
    await _tapCheckForUpdates(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();
    expect(find.text('更新未完成'), findsOneWidget);
    expect(find.text('当前版本 $appVersionName.$appVersionCode'), findsOneWidget);
    expect(find.text('新版本 1.2.0.220'), findsOneWidget);
    expect(find.text('修复若干问题'), findsOneWidget);
  });

  testWidgets('下载中只承诺应用内继续，说明退出应用会中断并可在重试时续传', (tester) async {
    final gate = Completer<DownloadedUpdate>();
    final downloader = FakeUpdateDownloader(
      onDownload: (release, channel, expected, progress, token) {
        progress(2 * 1024 * 1024, -1);
        token?.whenCancel.then((error) {
          if (!gate.isCompleted) gate.completeError(error);
        });
        return gate.future;
      },
    );
    final s = await _createState(tester, downloader: downloader);
    await _pumpSettings(tester, s.app);
    await _reveal(tester, '应用更新');
    await _tapCheckForUpdates(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载并安装'));
    await tester.pump();

    expect(find.text('关闭弹窗'), findsOneWidget);
    expect(find.text('后台下载'), findsNothing);
    expect(find.textContaining('退出或系统回收应用会中断下载'), findsOneWidget);
    expect(find.textContaining('更新源支持时从断点续传'), findsOneWidget);
    expect(find.text('已下载 2.0 MB'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);

    s.updater.cancelDownload();
    await tester.pumpAndSettle();
    expect(find.text('下载并安装'), findsOneWidget);
  });

  testWidgets('隐私与关于显示系统实际安装的版本名，而不是编译期回退常量', (tester) async {
    final original = ReleaseVersion.current;
    addTearDown(() => ReleaseVersion.current = original);
    ReleaseVersion.current = ReleaseVersion.fromNameAndBuild('1.2.0', 220)!;
    final s = await _createState(tester);
    await _pumpSettings(tester, s.app);
    await _reveal(tester, '隐私与关于');
    await tester.tap(find.text('隐私与关于'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AboutDialog),
        matching: find.textContaining('1.2.0'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AboutDialog),
        matching: find.textContaining('1.1.0'),
      ),
      findsNothing,
    );
  });

  testWidgets('Windows 更新对话框说明安装程序流程与未签名风险，不显示 Android 安装文案', (tester) async {
    final installed = <String>[];
    late final Completer<void> started;
    final temp = Directory.systemTemp.createTempSync('qingying_ui_');
    addTearDown(() => temp.deleteSync(recursive: true));
    final file = File('${temp.path}/${testWindowsRelease.assetName}')
      ..writeAsBytesSync([1, 2, 3]);
    final s = await _createState(
      tester,
      downloader: FakeUpdateDownloader(
        onDownload: (_, _, _, _, _) async => DownloadedUpdate(
          path: file.path,
          bytes: 3,
          sha256: sha256.convert([1, 2, 3]).toString(),
        ),
      ),
      feed: FakeReleaseFeed(release: testWindowsRelease),
      platform: ReleasePlatform.windows,
      installer: (path) async {
        started.complete();
        installed.add(path);
        return InstallUpdateOutcome.started;
      },
    );
    await _pumpSettings(tester, s.app);
    await _reveal(tester, '应用更新');
    expect(find.textContaining('点击检查 GitHub Release 更新'), findsOneWidget);
    await _tapCheckForUpdates(tester);
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 1.2.0.220'), findsOneWidget);
    expect(find.text('下载更新'), findsOneWidget);
    expect(find.text('下载并安装'), findsNothing);
    expect(find.textContaining('安装前 Android 还会验证应用签名'), findsNothing);
    expect(find.textContaining('本安装包未进行代码签名'), findsOneWidget);

    await tester.tap(find.text('下载更新'));
    await tester.pumpAndSettle();
    expect(find.text('更新已下载'), findsOneWidget);
    expect(find.text('运行安装程序'), findsOneWidget);
    expect(find.textContaining('可以运行安装程序'), findsOneWidget);
    expect(find.textContaining('关闭并重新打开应用'), findsOneWidget);
    expect(find.textContaining('SHA-256 校验通过'), findsOneWidget);

    expect(find.textContaining('直连 GitHub 官方仓库'), findsOneWidget);
    await tester.runAsync(() async {
      started = Completer<void>();
      await tester.tap(find.text('运行安装程序'));
      await started.future.timeout(const Duration(seconds: 5));
    });
    await tester.pumpAndSettle();
    expect(installed, [s.updater.downloadedPath]);
    expect(find.textContaining('已启动 Windows 安装程序'), findsOneWidget);

    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新通道'));
    await tester.pumpAndSettle();
    expect(find.textContaining('本 Windows 安装包未进行代码签名'), findsOneWidget);
    expect(find.textContaining('安装前 Android 还会验证应用签名'), findsNothing);
  });
}
