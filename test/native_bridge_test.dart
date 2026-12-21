import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/app_updater.dart';
import 'package:qingying/platform/native_bridge.dart';
import 'package:qingying/platform/video_output.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('真机保留默认视频输出，不套用模拟器兼容参数', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeBridge.channel, (_) async => false);
    final config = await VideoOutput.configuration();
    expect(config.vo, isNull);
    expect(config.hwdec, isNull);
  });
  test('模拟器绕过无法创建的 EGL 上下文', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeBridge.channel, (_) async => true);
    final config = await VideoOutput.configuration();
    expect(config.vo, 'mediacodec_embed');
    expect(config.hwdec, 'mediacodec');
  });
  tearDown(() {
    NativeBridge.pictureInPicture.value = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeBridge.channel, null);
  });
  testWidgets('系统拒绝画中画时恢复普通布局，错误交由页面显示', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeBridge.channel, (call) async {
          throw PlatformException(code: 'unavailable', message: '系统未允许进入画中画');
        });
    final result = expectLater(
      NativeBridge.pip(),
      throwsA(isA<PlatformException>()),
    );
    expect(NativeBridge.pictureInPicture.value, true);
    await tester.pump();
    await result;
    expect(NativeBridge.pictureInPicture.value, false);
  });
  testWidgets('系统画中画进入与退出事件同步布局状态', (tester) async {
    NativeBridge.listenToPictureInPicture();
    for (final active in [true, false]) {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            NativeBridge.channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('pipChanged', active),
            ),
            (_) {},
          );
      expect(NativeBridge.pictureInPicture.value, active);
    }
  });
  testWidgets('更新安装请求把已校验 APK 路径交给系统通道', (tester) async {
    MethodCall? seen;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeBridge.channel, (call) async {
          seen = call;
          return 'started';
        });
    final outcome = await NativeBridge.installUpdate(
      '/data/user/0/app.qingying.qingying/cache/updates/qingying-1.2.0-220-release.apk',
    );
    expect(outcome, InstallUpdateOutcome.started);
    expect(seen?.method, 'installUpdate');
    expect(
      (seen?.arguments as Map)['path'],
      '/data/user/0/app.qingying.qingying/cache/updates/qingying-1.2.0-220-release.apk',
    );
  });
  testWidgets('从系统包信息读取实际安装的版本号', (tester) async {
    MethodCall? seen;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeBridge.channel, (call) async {
          seen = call;
          return <Object?, Object?>{'versionName': '1.2.0', 'versionCode': 220};
        });
    final info = await NativeBridge.appVersion();
    expect(seen?.method, 'appVersion');
    expect(info?['versionName'], '1.2.0');
    expect(info?['versionCode'], 220);
  });
  testWidgets('安装结果只接受 started 或 permission，未知状态和空值明确报错', (tester) async {
    Object? reply = 'permission';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeBridge.channel, (call) async => reply);
    expect(
      await NativeBridge.installUpdate('/cache/updates/qingying.apk'),
      InstallUpdateOutcome.permissionRequired,
    );
    for (final invalid in <Object?>['unexpected', null]) {
      reply = invalid;
      await expectLater(
        NativeBridge.installUpdate('/cache/updates/qingying.apk'),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'invalid_install_result',
          ),
        ),
      );
    }
  });
  test('读取应用或 APK 的签名证书、包名与构建号', () async {
    final calls = <MethodCall>[];
    const digest =
        '9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeBridge.channel, (call) async {
          calls.add(call);
          return <Object?, Object?>{
            'packageName': 'app.qingying.qingying',
            'versionCode': 34,
            'signerSha256': [digest.toUpperCase()],
          };
        });
    final installed = await NativeBridge.androidPackageSigning();
    final archive = await NativeBridge.androidPackageSigning(
      apkPath: '/cache/updates/new.apk',
    );
    expect(calls.map((call) => call.method), [
      'packageSigningInfo',
      'packageSigningInfo',
    ]);
    expect((calls[0].arguments as Map).containsKey('apkPath'), false);
    expect((calls[1].arguments as Map)['apkPath'], '/cache/updates/new.apk');
    for (final result in [installed, archive]) {
      expect(result.packageName, 'app.qingying.qingying');
      expect(result.versionCode, 34);
      expect(result.signerSha256, {digest});
    }
  });
  test('缺失、空白或畸形签名证书结果明确失败', () async {
    Object? reply;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(NativeBridge.channel, (call) async => reply);
    final invalidReplies = <Object?>[
      null,
      <Object?, Object?>{},
      <Object?, Object?>{
        'packageName': 'app.qingying.qingying',
        'versionCode': 34,
        'signerSha256': <Object?>[],
      },
      <Object?, Object?>{
        'packageName': 'app.qingying.qingying',
        'versionCode': 34,
        'signerSha256': ['not-a-sha256'],
      },
      <Object?, Object?>{
        'packageName': 'app.qingying.qingying',
        'versionCode': 34,
        'signerSha256': [officialAndroidSignerSha256, 'not-a-sha256'],
      },
    ];
    for (final invalid in invalidReplies) {
      reply = invalid;
      await expectLater(
        NativeBridge.androidPackageSigning(),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'invalid_signing_info',
          ),
        ),
      );
    }
  });
}
