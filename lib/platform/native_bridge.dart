import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'dart:io';

import 'desktop_downloads.dart';

enum InstallUpdateOutcome { started, permissionRequired }

/// Signing information reported by Android's PackageManager.
///
/// `signerSha256` contains the SHA-256 digests of the APK's current signers,
/// not certificate history from an older key rotation.
class AndroidPackageSigningInfo {
  const AndroidPackageSigningInfo({
    required this.packageName,
    required this.versionCode,
    required this.signerSha256,
  });

  final String packageName;
  final int versionCode;
  final Set<String> signerSha256;
}

typedef AndroidPackageSigningReader =
    Future<AndroidPackageSigningInfo> Function({String? apkPath});

class NativeBridge {
  static bool get isWindows => Platform.isWindows;
  static const channel = MethodChannel('app.qingying/platform');
  static final pictureInPicture = ValueNotifier<bool>(false);
  static bool _listening = false;
  static void listenToPictureInPicture() {
    if (_listening) return;
    _listening = true;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'pipChanged') {
        pictureInPicture.value = call.arguments == true;
      }
    });
  }

  static Future<T?> invoke<T>(
    String method, [
    Map<String, dynamic>? args,
  ]) async {
    if (Platform.isWindows && method.startsWith('download')) {
      return await DesktopDownloads.instance.invoke(method, args ?? {}) as T?;
    }
    return channel.invokeMethod<T>(method, args);
  }

  static Future<String?> readSession() => invoke<String>('sessionRead');
  static Future<void> saveSession(String value) =>
      invoke<void>('sessionSave', {'value': value});
  static Future<void> clearSession() => invoke<void>('sessionClear');
  static Future<void> pip() async {
    listenToPictureInPicture();
    pictureInPicture.value = true;
    try {
      await SchedulerBinding.instance.endOfFrame;
      await invoke<void>('pip');
    } catch (_) {
      pictureInPicture.value = false;
      rethrow;
    }
  }

  static Future<String?> pickVideo() => invoke<String>('pickVideo');
  static Future<List<Map<String, dynamic>>> tasks() async =>
      (await invoke<List>('downloadList') ?? [])
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
  static Future<void> download(
    String title,
    String url,
    Map<String, String> headers, {
    String? playlist,
    String? hlsPlan,
  }) => invoke<void>('downloadEnqueue', {
    'title': title,
    'url': url,
    'headers': headers,
    'playlist': ?playlist,
    'hlsPlan': ?hlsPlan,
  });
  static Future<void> taskAction(String action, String id) =>
      invoke<void>('downloadAction', {'action': action, 'id': id});

  /// Opens Android's package installer or its unknown-sources permission page.
  static Future<InstallUpdateOutcome> installUpdate(String path) async {
    final result = await invoke<String>('installUpdate', {'path': path});
    return switch (result) {
      'started' => InstallUpdateOutcome.started,
      'permission' => InstallUpdateOutcome.permissionRequired,
      _ => throw PlatformException(
        code: 'invalid_install_result',
        message: '系统安装器返回了未知状态：${result ?? 'null'}',
      ),
    };
  }

  /// The installed package's versionName and numeric versionCode. Used so an
  /// update check follows the APK actually installed, including custom build
  /// numbers supplied at build time.
  static Future<Map<String, Object?>?> appVersion() =>
      channel.invokeMapMethod<String, Object?>('appVersion');

  /// Reads the installed package's signer, or an APK archive's signer when
  /// [apkPath] is supplied. A missing, malformed or unsigned result throws so
  /// the updater can fail closed instead of treating verification as passed.
  static Future<AndroidPackageSigningInfo> androidPackageSigning({
    String? apkPath,
  }) async {
    final raw = await channel.invokeMapMethod<String, Object?>(
      'packageSigningInfo',
      {'apkPath': ?apkPath},
    );
    final packageName = raw?['packageName'];
    final versionCode = raw?['versionCode'];
    final signers = raw?['signerSha256'];
    if (packageName is! String ||
        packageName.isEmpty ||
        versionCode is! int ||
        signers is! List) {
      throw PlatformException(
        code: 'invalid_signing_info',
        message: '系统返回的安装包签名信息不完整。',
      );
    }
    final digests = signers
        .whereType<String>()
        .map((value) => value.toLowerCase())
        .where((value) => RegExp(r'^[0-9a-f]{64}$').hasMatch(value))
        .toSet();
    if (digests.isEmpty || digests.length != signers.length) {
      throw PlatformException(
        code: 'invalid_signing_info',
        message: '系统返回的签名证书指纹无效。',
      );
    }
    return AndroidPackageSigningInfo(
      packageName: packageName,
      versionCode: versionCode,
      signerSha256: digests,
    );
  }
}
