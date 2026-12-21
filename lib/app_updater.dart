import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'data/release_update.dart';
import 'data/update_downloader.dart';
import 'platform/native_bridge.dart';

/// SHA-256 of the fixed official Android signing certificate (2026-10-23).
/// This is a public certificate fingerprint, never a private-key secret.
const officialAndroidSignerSha256 =
    '9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd';

enum AppUpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  ready,
  failed,
}

/// Application-level GitHub Release updater.
///
/// Metadata is checked first so the UI can offer an update; downloading is
/// explicit (closing the dialog does not cancel it while this process lives)
/// and always verifies the published SHA-256 before handing the file to
/// the platform installer (Android's package installer or the Windows setup).
class AppUpdater extends ChangeNotifier {
  AppUpdater(
    this._prefs, {
    ReleaseFeedClient? client,
    UpdateDownloader? downloader,
    AndroidPackageSigningReader? signingReader,
    Future<InstallUpdateOutcome> Function(String path)? installer,
    Future<Directory> Function()? cacheDirectory,
    ReleasePlatform? platform,
    bool? supported,
  }) : platform = platform ?? defaultReleasePlatform,
       _client =
           client ??
           DioReleaseFeedClient(platform: platform ?? defaultReleasePlatform),
       _downloader =
           downloader ??
           DioUpdateDownloader(platform: platform ?? defaultReleasePlatform),
       _signingReader = signingReader ?? NativeBridge.androidPackageSigning,
       _installer = installer ?? NativeBridge.installUpdate,
       _cacheDirectory =
           cacheDirectory ??
           (() => updateCacheDirectory(platform ?? defaultReleasePlatform)),
       supported =
           supported ?? (!kIsWeb && (Platform.isAndroid || Platform.isWindows));

  static const _channelKey = 'appUpdateChannel';
  static const _customMirrorKey = 'appUpdateCustomMirror';
  static const _skippedBuildKey = 'appUpdateSkippedBuild';
  static const _pendingUpdateKey = 'appUpdatePending';

  final SharedPreferences _prefs;
  final ReleasePlatform platform;
  final ReleaseFeedClient _client;
  final UpdateDownloader _downloader;
  final AndroidPackageSigningReader _signingReader;
  final Future<InstallUpdateOutcome> Function(String path) _installer;
  final Future<Directory> Function() _cacheDirectory;

  /// Supports installing a platform package on Android and Windows.
  final bool supported;

  AppUpdateStatus _status = AppUpdateStatus.idle;
  ReleaseInfo? _release;
  UpdateChannel? _checkedChannel;
  bool _fallback = false;
  String? _error;
  UpdateChannel? _downloadChannel;
  bool _downloadFallback = false;
  int _received = 0;
  int _total = 0;
  String? _downloadedPath;
  int _downloadedBytes = 0;
  String? _downloadedSha256;
  String? _installHint;
  DateTime? _lastCheckedAt;
  int _promptSerial = 0;
  bool _autoStarted = false;
  bool _disposed = false;
  int _checkGeneration = 0;
  Future<void>? _initializeFuture;
  Future<void>? _checkFuture;
  Future<void>? _downloadFuture;
  Future<void>? _installFuture;
  CancelToken? _cancelToken;
  DateTime _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);

  AppUpdateStatus get status => _status;
  ReleaseInfo? get release => _release;
  UpdateChannel? get checkedChannel => _checkedChannel;
  bool get fallbackUsed => _fallback;
  String? get error => _error;
  UpdateChannel? get downloadChannel => _downloadChannel;
  bool get downloadFallbackUsed => _downloadFallback;
  int get receivedBytes => _received;
  int get totalBytes => _total;
  String? get downloadedPath => _downloadedPath;
  int get downloadedBytes => _downloadedBytes;
  String? get downloadedSha256 => _downloadedSha256;
  String? get installHint => _installHint;
  DateTime? get lastCheckedAt => _lastCheckedAt;

  /// Incremented only for automatic checks that found an un-skipped update.
  int get promptSerial => _promptSerial;

  bool get hasUpdate =>
      _release != null && _release!.version.isNewerThan(ReleaseVersion.current);
  bool get isChecking => _status == AppUpdateStatus.checking;
  bool get isDownloading => _status == AppUpdateStatus.downloading;
  bool get isReady => _status == AppUpdateStatus.ready;

  /// The source the current dialog should present: the download attempt when
  /// present, otherwise the completed check, otherwise the current preference.
  UpdateChannel get sourceChannel =>
      _downloadChannel ?? _checkedChannel ?? channel;

  /// Whether [sourceChannel] was reached by automatic fallback. This is kept
  /// separately from the preference because changing channels must not rewrite
  /// how an existing download/result was actually obtained.
  bool get sourceFallbackUsed => _downloadChannel != null
      ? _downloadFallback
      : _checkedChannel != null && _fallback;

  double? get downloadProgress =>
      _total > 0 ? (_received / _total).clamp(0, 1).toDouble() : null;

  int get skippedBuild => _prefs.getInt(_skippedBuildKey) ?? 0;
  String get customMirror => _prefs.getString(_customMirrorKey) ?? '';

  UpdateChannel get channel {
    final saved = _prefs.getString(_channelKey) ?? UpdateChannel.domestic.id;
    if (saved == UpdateChannel.official.id) return UpdateChannel.official;
    if (saved == 'custom') {
      return UpdateChannel.tryCustom(customMirror) ?? UpdateChannel.domestic;
    }
    return UpdateChannel.domestic;
  }

  /// Restores a verified pending installer and removes stale files in the cache.
  ///
  /// Bootstrap awaits this before returning the app so a previous download is
  /// immediately installable, even when the process was killed after the
  /// "ready" state was shown.
  Future<void> initialize() {
    if (!supported || _disposed) return Future<void>.value();
    return _initializeFuture ??= _restorePendingUpdate();
  }

  Future<void> _restorePendingUpdate() async {
    final raw = _prefs.getString(_pendingUpdateKey);
    if (raw == null) {
      await _pruneCache();
      return;
    }
    _PendingUpdate? pending;
    try {
      pending = _PendingUpdate.fromJson(jsonDecode(raw), platform: platform);
    } on FormatException {
      pending = null;
    }
    if (pending != null &&
        pending.release.version.isNewerThan(ReleaseVersion.current) &&
        await _isPendingFileValid(pending)) {
      if (_disposed) return;
      final restored = pending;
      _release = restored.release;
      _checkedChannel = null;
      _downloadChannel = restored.channel;
      _downloadFallback = restored.downloadFallback;
      _fallback = false;
      _error = null;
      _installHint = null;
      _downloadedPath = restored.path;
      _downloadedBytes = restored.bytes;
      _downloadedSha256 = restored.sha256;
      _received = restored.bytes;
      _total = restored.bytes;
      _status = AppUpdateStatus.ready;
      _lastCheckedAt = null;
      if (restored.release.version.build > skippedBuild) _promptSerial++;
      _changed();
      await _pruneCache(keepPath: restored.path, includePartials: true);
      return;
    }
    await _prefs.remove(_pendingUpdateKey);
    await _pruneCache(includePartials: true);
  }

  Future<bool> _isPendingFileValid(_PendingUpdate pending) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(pending.sha256) ||
        pending.bytes <= 0 ||
        !p.isAbsolute(pending.path) ||
        p.basename(pending.path) != pending.release.assetName ||
        p.basename(p.dirname(pending.path)) != 'updates') {
      return false;
    }
    try {
      final root = await _cacheDirectory();
      final expectedDirectory = p.normalize(p.join(root.path, 'updates'));
      final normalizedPath = p.normalize(pending.path);
      if (!p.equals(p.dirname(normalizedPath), expectedDirectory)) return false;
      final file = File(normalizedPath);
      if (!await file.exists() || await file.length() != pending.bytes) {
        return false;
      }
      if (platform == ReleasePlatform.android) {
        try {
          await _verifyAndroidUpdateArchive(pending.release, normalizedPath);
        } on Object {
          return false;
        }
        return true;
      }
      return await _matchesWindowsChecksum(file, pending.sha256);
    } on Exception {
      return false;
    }
  }

  Future<bool> _matchesWindowsChecksum(File file, String? expected) async {
    try {
      final digest = await sha256.bind(file.openRead()).first;
      return digest.toString() == expected;
    } on FileSystemException {
      return false;
    }
  }

  AndroidPackageSigningInfo _requireOfficialAndroidSigning(
    AndroidPackageSigningInfo info,
  ) {
    final signers = info.signerSha256;
    if (signers.length != 1 || !signers.contains(officialAndroidSignerSha256)) {
      throw const UpdateException(
        '当前安装包的签名不是正式签名，无法使用应用内更新。请先备份需要保留的数据，再卸载并从 GitHub Releases 手动安装正式版。',
      );
    }
    return info;
  }

  Future<AndroidPackageSigningInfo> _readInstalledAndroidSigning() async {
    final AndroidPackageSigningInfo info;
    try {
      info = await _signingReader();
    } on Object {
      throw const UpdateException('无法读取当前安装包的签名信息，已停止检查更新。');
    }
    return _requireOfficialAndroidSigning(info);
  }

  Future<void> _verifyAndroidUpdateArchive(
    ReleaseInfo release,
    String path,
  ) async {
    final installed = await _readInstalledAndroidSigning();
    final AndroidPackageSigningInfo archive;
    try {
      archive = await _signingReader(apkPath: path);
    } on Object {
      throw const UpdateException('无法读取更新安装包的签名信息，已拒绝该安装包。');
    }
    if (archive.packageName != installed.packageName) {
      throw const UpdateException('更新安装包的包名与当前应用不一致，已拒绝该安装包。');
    }
    if (archive.versionCode != release.version.build) {
      throw const UpdateException('更新安装包的构建号与发布信息不一致，已拒绝该安装包。');
    }
    final signers = archive.signerSha256;
    if (signers.length != 1 || !signers.contains(officialAndroidSignerSha256)) {
      throw const UpdateException('更新安装包的签名与正式证书不一致，已拒绝该安装包。');
    }
  }

  Future<void> _pruneCache({
    String? keepPath,
    bool includePartials = false,
  }) async {
    try {
      await _downloader.pruneCache(
        keepPath: keepPath,
        includePartials: includePartials,
      );
    } on Object {
      // Cache cleanup is best-effort and must not block an installed update.
    }
  }

  Future<void> _discardPendingUpdate() async {
    try {
      await _prefs.remove(_pendingUpdateKey);
    } on Object {
      // A missing record is also cleared on the next failed restore.
    }
    await _pruneCache(includePartials: true);
  }

  Future<void> setChannel(UpdateChannel value) async {
    if (value == channel) return;
    final invalidateCheck =
        _downloadFuture == null && _status != AppUpdateStatus.ready;
    if (invalidateCheck) {
      _checkGeneration++;
      // The old future may still be waiting on the network. Detach it so a
      // new check can start immediately; its result will be ignored.
      if (_status == AppUpdateStatus.checking) _checkFuture = null;
    }
    await _prefs.setString(_channelKey, value.id);
    if (value.id == 'custom') {
      await _prefs.setString(_customMirrorKey, value.prefix);
    }
    // Do not discard a file that is already downloading or ready to install.
    if (invalidateCheck) {
      _status = AppUpdateStatus.idle;
      _release = null;
      _checkedChannel = null;
      _fallback = false;
      _error = null;
      _lastCheckedAt = null;
      _downloadFallback = false;
      _downloadedPath = null;
      _downloadedBytes = 0;
      _downloadedSha256 = null;
      _installHint = null;
    } else if (_downloadFuture != null) {
      // Keep the active download and its partial, but a later retry must follow
      // the newly selected channel instead of the old metadata fallback.
      _fallback = false;
      _checkedChannel = null;
    }
    _changed();
  }

  /// Starts one silent check per app process. Called after app bootstrap.
  Future<void> checkOnLaunch() async {
    if (!supported || _autoStarted) return;
    _autoStarted = true;
    await initialize();
    if (_disposed || _status == AppUpdateStatus.ready) return;
    await check(prompt: true);
  }

  /// Fetches the latest release. A mirror failure falls back to the official
  /// host inside the feed client, and the UI displays which host answered.
  Future<void> check({bool prompt = false}) async {
    if (!supported || _disposed) return;
    final running = _checkFuture;
    if (running != null) {
      await running;
      return;
    }
    if (_downloadFuture != null || _status == AppUpdateStatus.ready) return;
    final future = _runCheck(prompt: prompt);
    _checkFuture = future;
    try {
      await future;
    } finally {
      if (identical(_checkFuture, future)) _checkFuture = null;
    }
  }

  Future<void> _runCheck({required bool prompt}) async {
    final generation = ++_checkGeneration;
    _status = AppUpdateStatus.checking;
    _release = null;
    _checkedChannel = null;
    _fallback = false;
    _error = null;
    _downloadChannel = null;
    _downloadFallback = false;
    _received = 0;
    _total = 0;
    _downloadedPath = null;
    _downloadedBytes = 0;
    _downloadedSha256 = null;
    _installHint = null;
    _changed();
    // Read PackageManager again before every check. It is cheap and keeps
    // "当前版本" live even if the process survived a package replacement.
    // Do not await it here: a platform channel that is slow or absent must
    // never delay the update request.
    unawaited(_refreshInstalledVersion());
    try {
      if (platform == ReleasePlatform.android) {
        await _readInstalledAndroidSigning();
        if (_disposed || generation != _checkGeneration) return;
      }
      final active = channel;
      final result = await _client.latest(active);
      if (_disposed || generation != _checkGeneration) return;
      final newer = result.release.version.isNewerThan(ReleaseVersion.current);
      _release = result.release;
      _checkedChannel = result.channel;
      _fallback = result.fallback;
      _lastCheckedAt = DateTime.now();
      _status = newer ? AppUpdateStatus.available : AppUpdateStatus.upToDate;
      if (prompt && newer && result.release.version.build > skippedBuild) {
        _promptSerial++;
      }
      _changed();
    } catch (error) {
      if (_disposed || generation != _checkGeneration) return;
      _status = AppUpdateStatus.failed;
      _error = _errorText(error);
      _changed();
    }
  }

  Future<void> _refreshInstalledVersion() async {
    if (platform != ReleasePlatform.android) return;
    try {
      final info = await NativeBridge.appVersion();
      final name = info?['versionName'];
      final rawCode = info?['versionCode'];
      final code = rawCode is int ? rawCode : int.tryParse('$rawCode');
      if (name is String && code != null) {
        final installed = ReleaseVersion.fromNameAndBuild(name, code);
        if (installed != null && installed != ReleaseVersion.current) {
          ReleaseVersion.current = installed;
          _changed();
        }
      }
    } on Object {
      // Non-Android hosts and tests may not provide the platform channel.
    }
  }

  /// Remember the user dismissed this build; manual checks still show it.
  Future<void> postponeCurrent() async {
    final release = _release;
    if (release == null) return;
    await _prefs.setInt(_skippedBuildKey, release.version.build);
  }

  /// Downloads and verifies the current release. A working mirror is always
  /// preferred; a failed mirror download is retried once via github.com.
  Future<void> download() async {
    if (!supported || _disposed) return;
    final running = _downloadFuture;
    if (running != null) {
      await running;
      return;
    }
    final release = _release;
    if (release == null || !hasUpdate || _status == AppUpdateStatus.ready) {
      return;
    }
    final future = _runDownload(release);
    _downloadFuture = future;
    try {
      await future;
    } finally {
      if (identical(_downloadFuture, future)) _downloadFuture = null;
    }
  }

  Future<void> _runDownload(ReleaseInfo release) async {
    final token = CancelToken();
    _cancelToken = token;
    _status = AppUpdateStatus.downloading;
    _error = null;
    _installHint = null;
    _received = 0;
    _total = 0;
    _downloadedPath = null;
    _downloadedBytes = 0;
    _downloadedSha256 = null;
    _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);

    final active = channel;
    // If the mirror failed during the check, go straight to the host that
    // answered. Otherwise follow the channel currently selected by the user.
    final usingCheckedFallback = _fallback && _checkedChannel != null;
    final start = usingCheckedFallback ? _checkedChannel! : active;
    final channels = <UpdateChannel>[start];
    if (!start.isOfficial) channels.add(UpdateChannel.official);
    _downloadChannel = start;
    _downloadFallback = usingCheckedFallback;
    _changed();

    try {
      final failures = <String>[];
      // A mirror may deliver the EXE, but must never choose its trusted hash.
      String? windowsChecksum;
      for (var i = 0; i < channels.length; i++) {
        final candidate = channels[i];
        if (i > 0) {
          _downloadChannel = candidate;
          _downloadFallback = true;
          _received = 0;
          _total = 0;
          _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);
          _changed();
        }

        // Android still pairs each channel's APK with its own checksum.
        final String checksum;
        try {
          if (platform == ReleasePlatform.windows) {
            checksum = windowsChecksum ??= await _downloader.checksum(
              release,
              UpdateChannel.official,
              cancelToken: token,
            );
          } else {
            checksum = await _downloader.checksum(
              release,
              candidate,
              cancelToken: token,
            );
          }
        } catch (error) {
          if (token.isCancelled) {
            await _finishCancelledDownload();
            return;
          }
          if (platform == ReleasePlatform.windows) {
            throw UpdateException('无法获取 GitHub 官方校验清单：${_errorText(error)}');
          }
          failures.add('${candidate.label}：${_errorText(error)}');
          continue;
        }
        if (token.isCancelled) {
          await _finishCancelledDownload();
          return;
        }

        try {
          final file = await _downloader.download(
            release,
            candidate,
            expectedSha256: checksum,
            onProgress: _onProgress,
            cancelToken: token,
          );
          if (_disposed) return;
          if (token.isCancelled) {
            await _finishCancelledDownload();
            return;
          }
          if (platform == ReleasePlatform.android) {
            try {
              await _verifyAndroidUpdateArchive(release, file.path);
            } on Object {
              // Never leave an unverified APK where the installer can use it.
              await _pruneCache(includePartials: true);
              rethrow;
            }
            if (_disposed) return;
            if (token.isCancelled) {
              await _finishCancelledDownload();
              return;
            }
          }
          final pending = _PendingUpdate(
            release: release,
            path: file.path,
            bytes: file.bytes,
            sha256: file.sha256,
            channel: candidate,
            downloadFallback: _downloadFallback,
          );
          final saved = await _prefs.setString(
            _pendingUpdateKey,
            jsonEncode(pending.toJson()),
          );
          if (!saved) {
            throw const UpdateException('无法保存待安装更新，请重试。');
          }
          if (_disposed) return;
          if (token.isCancelled) {
            await _finishCancelledDownload();
            return;
          }
          await _pruneCache(keepPath: file.path, includePartials: true);
          if (_disposed) return;
          if (token.isCancelled) {
            await _finishCancelledDownload();
            return;
          }
          _downloadedPath = file.path;
          _downloadedBytes = file.bytes;
          _downloadedSha256 = file.sha256;
          _downloadChannel = candidate;
          _received = file.bytes;
          _total = file.bytes;
          _status = AppUpdateStatus.ready;
          _error = null;
          _changed();
          return;
        } catch (error) {
          if (token.isCancelled) {
            await _finishCancelledDownload();
            return;
          }
          failures.add('${candidate.label}：${_errorText(error)}');
        }
      }
      if (token.isCancelled) {
        await _finishCancelledDownload();
        return;
      }
      throw UpdateException(
        failures.isEmpty ? '无法获取更新校验文件' : '更新下载未完成。${failures.join('；')}',
      );
    } catch (error) {
      if (_disposed) return;
      if (token.isCancelled) {
        await _finishCancelledDownload();
        return;
      }
      _status = AppUpdateStatus.failed;
      _error = _errorText(error);
      _changed();
    } finally {
      if (identical(_cancelToken, token)) _cancelToken = null;
    }
  }

  void _onProgress(int received, int total) {
    if (_disposed) return;
    _received = received < 0 ? 0 : received;
    _total = total < 0 ? 0 : total;
    final now = DateTime.now();
    if (now.difference(_lastProgressNotify).inMilliseconds >= 100) {
      _lastProgressNotify = now;
      _changed();
    }
  }

  Future<void> _finishCancelledDownload() async {
    await _discardPendingUpdate();
    if (_disposed) return;
    _status = AppUpdateStatus.available;
    _downloadChannel = null;
    _downloadFallback = false;
    _received = 0;
    _total = 0;
    _error = null;
    _installHint = null;
    _changed();
  }

  void cancelDownload() {
    _cancelToken?.cancel('已取消下载');
  }

  Future<void> _rejectReadyUpdate(String message) async {
    await _discardPendingUpdate();
    if (_disposed) return;
    _downloadedPath = null;
    _downloadedBytes = 0;
    _downloadedSha256 = null;
    _received = _total = 0;
    _installHint = null;
    _status = AppUpdateStatus.failed;
    _error = message;
    _changed();
  }

  /// Hands the verified file to the platform installer. Permission/setup errors
  /// are surfaced as a hint so the downloaded file can be retried later.
  Future<void> installUpdate() async {
    final running = _installFuture;
    if (running != null) {
      await running;
      return;
    }
    final path = _downloadedPath;
    if (!supported || _disposed || path == null) return;
    final future = _runInstall(path);
    _installFuture = future;
    try {
      await future;
    } finally {
      if (identical(_installFuture, future)) _installFuture = null;
    }
  }

  Future<void> _runInstall(String path) async {
    _installHint = null;
    _changed();
    try {
      if (platform == ReleasePlatform.android) {
        final release = _release;
        if (release == null) {
          await _rejectReadyUpdate('缺少更新信息，请重新检查更新。');
          return;
        }
        try {
          await _verifyAndroidUpdateArchive(release, path);
        } on UpdateException catch (error) {
          await _rejectReadyUpdate(error.message);
          return;
        } on Object {
          await _rejectReadyUpdate('无法核验更新安装包的签名，请重新下载。');
          return;
        }
        if (_disposed) return;
      }
      if (platform == ReleasePlatform.windows &&
          !await _matchesWindowsChecksum(File(path), _downloadedSha256)) {
        await _rejectReadyUpdate('安装包已更改或无法读取，请重新下载。');
        return;
      }
      if (_disposed) return;
      final outcome = await _installer(path);
      if (_disposed) return;
      _installHint = switch (outcome) {
        InstallUpdateOutcome.permissionRequired =>
          platform == ReleasePlatform.windows
              ? 'Windows 安装程序尚未启动，请关闭占用文件的程序后重试。'
              : '请先允许“清影”安装未知应用，返回后再点“安装更新”。',
        InstallUpdateOutcome.started =>
          platform == ReleasePlatform.windows
              ? '已启动 Windows 安装程序，请按提示完成安装。'
              : '已打开系统安装界面，请按提示确认覆盖安装。',
      };
    } catch (error) {
      if (_disposed) return;
      final detail = error is PlatformException
          ? (error.message ?? error.code)
          : error.toString();
      _installHint = '无法启动系统安装器：$detail';
    }
    _changed();
  }

  String _errorText(Object error) {
    if (error is UpdateException) return error.message;
    if (error is DioException) return describeDioError(error);
    if (error is FormatException) return error.message;
    return error.toString();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelToken?.cancel('页面已关闭');
    super.dispose();
  }
}

class _PendingUpdate {
  const _PendingUpdate({
    required this.release,
    required this.path,
    required this.bytes,
    required this.sha256,
    required this.channel,
    required this.downloadFallback,
  });

  final ReleaseInfo release;
  final String path;
  final int bytes;
  final String sha256;
  final UpdateChannel channel;
  final bool downloadFallback;

  Map<String, Object?> toJson() => {
    'release': {
      'tag': release.tag,
      'title': release.title,
      'notes': release.notes,
      'publishedAt': release.publishedAt?.toIso8601String(),
    },
    'path': path,
    'bytes': bytes,
    'sha256': sha256,
    'platform': release.platform.id,
    if (release.platform == ReleasePlatform.windows) 'checksumSource': 'github',
    'downloadChannel': {'id': channel.id, 'prefix': channel.prefix},
    'downloadFallback': downloadFallback,
  };

  static _PendingUpdate? fromJson(
    Object? raw, {
    required ReleasePlatform platform,
  }) {
    if (raw is! Map) return null;
    final releaseRaw = raw['release'];
    final path = raw['path'];
    final bytes = raw['bytes'];
    final sha256 = raw['sha256'];
    final downloadFallback = raw['downloadFallback'];
    final channel = _channelFromJson(raw['downloadChannel']);
    if (releaseRaw is! Map ||
        path is! String ||
        bytes is! int ||
        bytes <= 0 ||
        sha256 is! String ||
        (downloadFallback != null && downloadFallback is! bool) ||
        channel == null) {
      return null;
    }
    final tag = releaseRaw['tag'];
    final title = releaseRaw['title'];
    final notes = releaseRaw['notes'];
    final publishedRaw = releaseRaw['publishedAt'];
    // Discard Windows records created before official checksums were required.
    if (platform == ReleasePlatform.windows &&
        raw['checksumSource'] != 'github') {
      return null;
    }
    final savedPlatform = raw['platform'];
    if (tag is! String || title is! String || notes is! String) return null;
    final ReleasePlatform? parsedPlatform;
    if (savedPlatform == null) {
      // Legacy records predate Windows support; infer the family from the tag
      // instead of trusting a missing field or the current host.
      parsedPlatform = ReleaseVersion.fromTag(tag) != null
          ? ReleasePlatform.android
          : ReleaseVersion.fromTag(tag, platform: ReleasePlatform.windows) !=
                null
          ? ReleasePlatform.windows
          : null;
    } else {
      parsedPlatform = savedPlatform is String
          ? ReleasePlatform.tryParse(savedPlatform)
          : null;
    }
    if (parsedPlatform != platform) {
      return null;
    }
    final releasePlatform = parsedPlatform!;
    final version = ReleaseVersion.fromTag(tag, platform: releasePlatform);
    if (version == null) return null;
    DateTime? publishedAt;
    if (publishedRaw != null) {
      if (publishedRaw is! String) return null;
      publishedAt = DateTime.tryParse(publishedRaw);
      if (publishedAt == null) return null;
    }
    return _PendingUpdate(
      release: ReleaseInfo(
        version: version,
        tag: tag,
        title: title,
        notes: notes,
        publishedAt: publishedAt,
        platform: releasePlatform,
      ),
      path: path,
      bytes: bytes,
      sha256: sha256,
      channel: channel,
      downloadFallback: downloadFallback == true,
    );
  }

  static UpdateChannel? _channelFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final prefix = raw['prefix'];
    if (id == UpdateChannel.domestic.id) return UpdateChannel.domestic;
    if (id == UpdateChannel.official.id) return UpdateChannel.official;
    if (id == 'custom' && prefix is String) {
      return UpdateChannel.tryCustom(prefix);
    }
    return null;
  }
}
