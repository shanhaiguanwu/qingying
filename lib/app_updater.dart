import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/release_update.dart';
import 'data/update_downloader.dart';
import 'platform/native_bridge.dart';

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
/// explicit (or continues in the background after the dialog is hidden) and
/// always verifies the published SHA-256 before handing the file to Android's
/// package installer.
class AppUpdater extends ChangeNotifier {
  AppUpdater(
    this._prefs, {
    ReleaseFeedClient? client,
    UpdateDownloader? downloader,
    Future<String?> Function(String path)? installer,
    bool? supported,
  }) : _client = client ?? DioReleaseFeedClient(),
       _downloader = downloader ?? DioUpdateDownloader(),
       _installer = installer ?? NativeBridge.installUpdate,
       supported = supported ?? (!kIsWeb && Platform.isAndroid);

  static const _channelKey = 'appUpdateChannel';
  static const _customMirrorKey = 'appUpdateCustomMirror';
  static const _skippedBuildKey = 'appUpdateSkippedBuild';

  final SharedPreferences _prefs;
  final ReleaseFeedClient _client;
  final UpdateDownloader _downloader;
  final Future<String?> Function(String path) _installer;

  /// Supports installing an Android APK. Other platforms keep the existing
  /// Android release channel out of their settings UI.
  final bool supported;

  AppUpdateStatus _status = AppUpdateStatus.idle;
  ReleaseInfo? _release;
  UpdateChannel? _checkedChannel;
  bool _fallback = false;
  String? _error;
  UpdateChannel? _downloadChannel;
  int _received = 0;
  int _total = 0;
  String? _downloadedPath;
  String? _installHint;
  DateTime? _lastCheckedAt;
  int _promptSerial = 0;
  bool _autoStarted = false;
  bool _disposed = false;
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
  int get receivedBytes => _received;
  int get totalBytes => _total;
  String? get downloadedPath => _downloadedPath;
  String? get installHint => _installHint;
  DateTime? get lastCheckedAt => _lastCheckedAt;

  /// Incremented only for automatic checks that found an un-skipped update.
  int get promptSerial => _promptSerial;

  bool get hasUpdate =>
      _release != null && _release!.version.isNewerThan(ReleaseVersion.current);
  bool get isChecking => _status == AppUpdateStatus.checking;
  bool get isDownloading => _status == AppUpdateStatus.downloading;
  bool get isReady => _status == AppUpdateStatus.ready;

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

  Future<void> setChannel(UpdateChannel value) async {
    await _prefs.setString(_channelKey, value.id);
    if (value.id == 'custom') {
      await _prefs.setString(_customMirrorKey, value.prefix);
    }
    // Do not discard a file that is already downloading or ready to install.
    if (_downloadFuture == null && _status != AppUpdateStatus.ready) {
      _status = AppUpdateStatus.idle;
      _release = null;
      _checkedChannel = null;
      _fallback = false;
      _error = null;
      _lastCheckedAt = null;
      _downloadedPath = null;
      _installHint = null;
    }
    _changed();
  }

  /// Starts one silent check per app process. Called after app bootstrap.
  Future<void> checkOnLaunch() async {
    if (!supported || _autoStarted) return;
    _autoStarted = true;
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
    _status = AppUpdateStatus.checking;
    _release = null;
    _checkedChannel = null;
    _fallback = false;
    _error = null;
    _downloadChannel = null;
    _received = 0;
    _total = 0;
    _downloadedPath = null;
    _installHint = null;
    _changed();
    try {
      final active = channel;
      final result = await _client.latest(active);
      if (_disposed) return;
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
      if (_disposed) return;
      _status = AppUpdateStatus.failed;
      _error = _errorText(error);
      _changed();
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
    if (release == null || !hasUpdate) return;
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
    _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);

    final active = channel;
    // If the mirror failed during the check, go straight to the host that
    // answered. Otherwise follow the channel currently selected by the user.
    final start = (_fallback && _checkedChannel != null)
        ? _checkedChannel!
        : active;
    final channels = <UpdateChannel>[start];
    if (!start.isOfficial) channels.add(UpdateChannel.official);
    _downloadChannel = start;
    _changed();

    try {
      String? checksum;
      Object? lastChecksumError;
      for (final candidate in channels) {
        try {
          checksum = await _downloader.checksum(
            release,
            candidate,
            cancelToken: token,
          );
          break;
        } catch (error) {
          if (token.isCancelled) break;
          lastChecksumError = error;
        }
      }
      if (token.isCancelled) {
        _finishCancelled();
        return;
      }
      if (checksum == null) {
        throw lastChecksumError ?? const UpdateException('无法获取更新校验文件');
      }

      Object? lastDownloadError;
      for (var i = 0; i < channels.length; i++) {
        final candidate = channels[i];
        if (i > 0) {
          _downloadChannel = candidate;
          _received = 0;
          _total = 0;
          _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);
          _changed();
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
          _downloadedPath = file.path;
          _downloadChannel = candidate;
          _received = file.bytes;
          _total = file.bytes;
          _status = AppUpdateStatus.ready;
          _error = null;
          _changed();
          return;
        } catch (error) {
          if (token.isCancelled) {
            _finishCancelled();
            return;
          }
          lastDownloadError = error;
        }
      }
      if (token.isCancelled) {
        _finishCancelled();
        return;
      }
      final detail = _errorText(
        lastDownloadError ?? const UpdateException('下载更新失败'),
      );
      throw UpdateException(
        channels.length > 1
            ? '${channels.first.label}未能完成下载，GitHub 官方直连也未成功。$detail'
            : detail,
      );
    } catch (error) {
      if (_disposed) return;
      if (token.isCancelled) {
        _finishCancelled();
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

  void _finishCancelled() {
    if (_disposed) return;
    _status = AppUpdateStatus.available;
    _downloadChannel = null;
    _received = 0;
    _total = 0;
    _error = null;
    _installHint = null;
    _changed();
  }

  void cancelDownload() {
    _cancelToken?.cancel('已取消下载');
  }

  /// Hands the verified file to Android. Permission/setup errors are surfaced
  /// as a hint so the already-downloaded file can be installed again later.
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
      final outcome = await _installer(path);
      if (_disposed) return;
      _installHint = outcome == 'permission'
          ? '请先允许“清影”安装未知应用，返回后再点“安装更新”。'
          : '已打开系统安装界面，请按提示确认覆盖安装。';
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
