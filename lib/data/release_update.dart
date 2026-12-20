import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show appBuildName, appBuildNumber;
import 'package:xml/xml.dart';

import '../app_version.dart';

const updateRepository = 'shanhaiguanwu/qingying';
const _github = 'https://github.com';

class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The release channel and installer format for one platform.
enum ReleasePlatform {
  android('android', 'Android'),
  windows('windows', 'Windows');

  const ReleasePlatform(this.id, this.label);

  final String id;
  final String label;

  static ReleasePlatform? tryParse(String? id) {
    for (final value in values) {
      if (value.id == id) return value;
    }
    return null;
  }
}

/// The platform this process is running on. The updater is only supported on
/// Android and Windows, so other hosts fall back to the Android code path in
/// tests and diagnostics without enabling update checks.
ReleasePlatform get defaultReleasePlatform => !kIsWeb && Platform.isWindows
    ? ReleasePlatform.windows
    : ReleasePlatform.android;

/// A release version.
///
/// Android tags are `qingying-v<name>-<build>`; Windows tags are
/// `qingying-windows-v<name>-<build>`. The build number is the primary order.
class ReleaseVersion implements Comparable<ReleaseVersion> {
  const ReleaseVersion(this.major, this.minor, this.patch, this.build);

  final int major, minor, patch, build;

  /// Seeded from the platform's compiled defaults, then replaced on Android
  /// startup with the installed package version reported by `PackageManager`.
  static ReleaseVersion current = ReleaseVersion._nameAndBuild(
    !kIsWeb && Platform.isAndroid
        ? androidAppVersionName
        : (appBuildName ?? appVersionName),
    !kIsWeb && Platform.isAndroid
        ? androidAppVersionCode
        : (int.tryParse(appBuildNumber ?? '') ?? appVersionCode),
  );
  static final _androidTagPattern = RegExp(
    r'^qingying-v(\d{1,6})\.(\d{1,6})\.(\d{1,6})-(\d{1,9})$',
  );
  static final _windowsTagPattern = RegExp(
    r'^qingying-windows-v(\d{1,6})\.(\d{1,6})\.(\d{1,6})-(\d{1,9})$',
  );
  static final _namePattern = RegExp(r'^(\d{1,6})\.(\d{1,6})\.(\d{1,6})$');

  static ReleaseVersion? fromTag(
    String tag, {
    ReleasePlatform platform = ReleasePlatform.android,
  }) {
    final pattern = platform == ReleasePlatform.windows
        ? _windowsTagPattern
        : _androidTagPattern;
    final match = pattern.firstMatch(tag.trim());
    if (match == null) return null;
    return ReleaseVersion(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      int.parse(match.group(4)!),
    );
  }

  static ReleaseVersion _nameAndBuild(String name, int build) {
    final version = fromNameAndBuild(name, build);
    if (version == null) throw FormatException('无效的应用版本：$name（$build）');
    return version;
  }

  /// Parses a package versionName/versionCode. Returns null when it is not in
  /// the numeric `major.minor.patch` form used by release tags.
  static ReleaseVersion? fromNameAndBuild(String name, int build) {
    if (build < 0 || build > 999999999) return null;
    final match = _namePattern.firstMatch(name);
    if (match == null) return null;
    return ReleaseVersion(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      build,
    );
  }

  String get name => '$major.$minor.$patch';

  /// The number-only display label. The final numeric segment is the build
  /// number and keeps increasing with every release (for example
  /// `1.1.0.28`); do not wrap it in parentheses or add 第…版.
  String get label => '$name.$build';

  String assetNameFor(ReleasePlatform platform) => switch (platform) {
    ReleasePlatform.android => 'qingying-$name-$build-release.apk',
    ReleasePlatform.windows => 'Qingying-$name-windows-x64-setup.exe',
  };

  String checksumNameFor(ReleasePlatform platform) => switch (platform) {
    ReleasePlatform.android => '${assetNameFor(platform)}.sha256',
    ReleasePlatform.windows => 'SHA256SUMS.txt',
  };

  bool isNewerThan(ReleaseVersion other) => compareTo(other) > 0;

  @override
  int compareTo(ReleaseVersion other) {
    final byBuild = build.compareTo(other.build);
    if (byBuild != 0) return byBuild;
    final byMajor = major.compareTo(other.major);
    if (byMajor != 0) return byMajor;
    final byMinor = minor.compareTo(other.minor);
    if (byMinor != 0) return byMinor;
    return patch.compareTo(other.patch);
  }

  @override
  bool operator ==(Object other) =>
      other is ReleaseVersion &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch &&
      other.build == build;

  @override
  int get hashCode => Object.hash(major, minor, patch, build);

  @override
  String toString() => 'ReleaseVersion($label)';
}

/// Where release metadata and APK downloads are fetched from.
///
/// GitHub accelerators accept the full GitHub URL after their prefix. The
/// built-in domestic channel uses that convention.
class UpdateChannel {
  const UpdateChannel._(this.id, this.label, this.prefix);

  final String id, label, prefix;

  static const domestic = UpdateChannel._(
    'domestic',
    '国内镜像（默认）',
    'https://gh-proxy.com/',
  );
  static const official = UpdateChannel._('official', 'GitHub 官方直连', '');

  factory UpdateChannel.custom(String value) {
    final prefix = normalizeCustomPrefix(value);
    if (prefix == null) {
      throw const FormatException('镜像前缀需为 http(s) 地址，且不能包含账号、查询参数或片段');
    }
    return UpdateChannel._('custom', '自定义镜像', prefix);
  }

  bool get isOfficial => id == official.id;

  /// Returns a normalized prefix ending in `/`, or null when invalid.
  static String? normalizeCustomPrefix(String value) {
    var input = value.trim();
    if (input.isEmpty || RegExp(r'\s').hasMatch(input)) return null;
    if (!input.endsWith('/')) input = '$input/';
    final uri = Uri.tryParse(input);
    if (uri == null ||
        !uri.isAbsolute ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    return input;
  }

  static UpdateChannel? tryCustom(String? value) {
    if (value == null) return null;
    final prefix = normalizeCustomPrefix(value);
    if (prefix == null) return null;
    return UpdateChannel._('custom', '自定义镜像', prefix);
  }

  /// A GitHub URL is either used directly or appended to the mirror prefix.
  String resolve(String githubUrl) =>
      isOfficial ? githubUrl : '$prefix$githubUrl';

  @override
  bool operator ==(Object other) =>
      other is UpdateChannel &&
      other.id == id &&
      other.label == label &&
      other.prefix == prefix;

  @override
  int get hashCode => Object.hash(id, label, prefix);

  @override
  String toString() => 'UpdateChannel($id, $prefix)';
}

class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.tag,
    required this.title,
    required this.notes,
    required this.publishedAt,
    this.platform = ReleasePlatform.android,
    this.assetSha256,
    this.assetSize,
  });

  final ReleaseVersion version;
  final String tag, title, notes;
  final DateTime? publishedAt;
  final ReleasePlatform platform;
  final String? assetSha256;
  final int? assetSize;

  String get assetName => version.assetNameFor(platform);
  String get checksumName => version.checksumNameFor(platform);
  String get pageUrl => '$_github/$updateRepository/releases/tag/$tag';

  Uri assetUri(UpdateChannel channel) => Uri.parse(
    channel.resolve(
      '$_github/$updateRepository/releases/download/$tag/$assetName',
    ),
  );

  Uri checksumUri(UpdateChannel channel) => Uri.parse(
    channel.resolve(
      '$_github/$updateRepository/releases/download/$tag/$checksumName',
    ),
  );
}

class ReleaseCheck {
  const ReleaseCheck(
    this.release, {
    required this.channel,
    this.fallback = false,
  });

  final ReleaseInfo release;

  /// The channel that actually answered the metadata request.
  final UpdateChannel channel;

  /// True when a non-official channel failed and the official host answered.
  final bool fallback;
}

/// Parses the latest applicable release for [platform] from a GitHub Atom feed.
///
/// Asset URLs are derived from the fixed repository, validated tag and
/// version, never from links embedded in the feed body.
ReleaseInfo parseLatestRelease(
  String xmlText, {
  ReleasePlatform platform = ReleasePlatform.android,
}) {
  if (xmlText.length > 2 * 1024 * 1024) {
    throw const FormatException('更新信息过大');
  }
  final XmlDocument document;
  try {
    document = XmlDocument.parse(xmlText);
  } on XmlException {
    throw const FormatException('更新源返回的不是有效的 Atom 信息');
  }

  ReleaseInfo? best;
  for (final entry in document.descendants.whereType<XmlElement>().where(
    (element) => element.name.local == 'entry',
  )) {
    String? alternate;
    for (final link in entry.childElements.where(
      (element) => element.name.local == 'link',
    )) {
      if (link.getAttribute('rel') == 'alternate' &&
          link.getAttribute('type') == 'text/html') {
        alternate = link.getAttribute('href');
        break;
      }
    }
    if (alternate == null) continue;
    final segments = Uri.tryParse(alternate)?.pathSegments;
    final tagAt = segments?.indexOf('tag') ?? -1;
    if (segments == null || tagAt < 0 || tagAt + 1 >= segments.length) {
      continue;
    }
    final tag = segments[tagAt + 1];
    final version = ReleaseVersion.fromTag(tag, platform: platform);
    if (version == null) continue;

    String? childText(String name) {
      for (final child in entry.childElements) {
        if (child.name.local == name) return child.innerText.trim();
      }
      return null;
    }

    final rawTitle = childText('title') ?? '';
    final title = rawTitle.isEmpty
        ? '清影 ${platform.label} ${version.label}'
        : _plainText(rawTitle).replaceAll(RegExp(r'\s+'), ' ').trim();
    final notes = _plainText(childText('content') ?? '');
    final candidate = ReleaseInfo(
      version: version,
      tag: tag,
      title: title,
      notes: notes.length > 2000 ? '${notes.substring(0, 2000)}…' : notes,
      publishedAt: DateTime.tryParse(childText('updated') ?? ''),
      platform: platform,
    );
    if (best == null || candidate.version.compareTo(best.version) > 0) {
      best = candidate;
    }
  }
  if (best != null) return best;
  throw FormatException('更新源里还没有可用的 ${platform.label} 发布版本');
}

/// Parses the GitHub Releases API response and selects the highest stable
/// release for [platform].
///
/// Unlike the Atom feed, the REST response has explicit `draft` and
/// `prerelease` flags. We ignore both and also require the release to carry
/// the exact install and checksum assets. GitHub supplies a `sha256:` asset
/// digest that is retained for a second check against the `.sha256` asset.
ReleaseInfo parseLatestReleaseJson(
  String jsonText, {
  ReleasePlatform platform = ReleasePlatform.android,
}) {
  if (jsonText.length > 2 * 1024 * 1024) {
    throw const FormatException('更新信息过大');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(jsonText);
  } on FormatException {
    throw const FormatException('更新源返回的不是有效的 GitHub Release 信息');
  }
  if (decoded is! List) {
    throw const FormatException('更新源返回的不是有效的 GitHub Release 信息');
  }
  ReleaseInfo? best;
  for (final raw in decoded) {
    if (raw is! Map) continue;
    if (raw['draft'] == true || raw['prerelease'] == true) continue;
    final tagRaw = raw['tag_name'];
    if (tagRaw is! String) continue;
    final tag = tagRaw.trim();
    final version = ReleaseVersion.fromTag(tag, platform: platform);
    if (version == null) continue;
    var hasAsset = false;
    var hasChecksum = false;
    String? assetSha256;
    int? assetSize;
    final assetsRaw = raw['assets'];
    if (assetsRaw is List) {
      for (final asset in assetsRaw) {
        if (asset is! Map) continue;
        final name = asset['name'];
        if (name == version.assetNameFor(platform)) {
          hasAsset = true;
          final size = asset['size'];
          if (size is int && size > 0) assetSize = size;
          final digest = asset['digest'];
          if (digest is String && digest.startsWith('sha256:')) {
            final value = digest.substring(7).toLowerCase();
            if (RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
              assetSha256 = value;
            }
          }
        } else if (name == version.checksumNameFor(platform)) {
          hasChecksum = true;
        }
      }
    }
    if (!hasAsset || !hasChecksum) continue;
    final nameRaw = raw['name'];
    final titleRaw = nameRaw is String ? nameRaw.trim() : '';
    final title = titleRaw.isEmpty
        ? '清影 ${platform.label} ${version.label}'
        : _plainText(titleRaw).replaceAll(RegExp(r'\s+'), ' ').trim();
    final bodyRaw = raw['body'];
    final notes = _plainText(bodyRaw is String ? bodyRaw : '');
    final publishedRaw = raw['published_at'];
    final candidate = ReleaseInfo(
      version: version,
      tag: tag,
      title: title,
      notes: notes.length > 2000 ? '${notes.substring(0, 2000)}…' : notes,
      publishedAt: publishedRaw is String
          ? DateTime.tryParse(publishedRaw)
          : null,
      platform: platform,
      assetSha256: assetSha256,
      assetSize: assetSize,
    );
    if (best == null || candidate.version.compareTo(best.version) > 0) {
      best = candidate;
    }
  }
  if (best != null) return best;
  throw FormatException('更新源里还没有可用的 ${platform.label} 发布版本');
}

String _plainText(String html) {
  final withLines = html
      .replaceAll(
        RegExp(r'</(?:p|li|h[1-6]|div|tr)>', caseSensitive: false),
        '\n',
      )
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  return withLines
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .split(RegExp(r'\r?\n'))
      .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
      .where((line) => line.isNotEmpty)
      .join('\n')
      .trim();
}

/// Parses a checksum asset such as `a2c276...  qingying-1.0.0-20-release.apk`
/// or a multi-line `SHA256SUMS.txt`, returning the line for [assetName].
String parseReleaseChecksum(String text, {required String assetName}) {
  final lines = text.trim().split(RegExp(r'\r?\n'));
  final pattern = RegExp(r'^([a-fA-F0-9]{64})(?:\s+\*?(.+))?$');
  var sawNamedEntry = false;
  for (final raw in lines) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final match = pattern.firstMatch(line);
    if (match == null) {
      throw const UpdateException('更新校验文件格式不正确');
    }
    final named = match.group(2)?.trim();
    if (named != null && named.isNotEmpty) {
      sawNamedEntry = true;
      if (named == assetName) return match.group(1)!.toLowerCase();
    } else if (lines.length == 1) {
      return match.group(1)!.toLowerCase();
    }
  }
  if (sawNamedEntry) {
    throw const UpdateException('更新校验文件对应的安装包名称不一致');
  }
  throw const UpdateException('更新校验文件格式不正确');
}

/// The Windows release's `SHA256SUMS.txt` lists several assets. Only the
/// platform's own setup executable is used, and every checksum line must be
/// structurally valid so a malformed manifest cannot be mistaken for a match.
String parseWindowsSetupChecksum(String text, {required String assetName}) {
  if (!assetName.endsWith('-windows-x64-setup.exe')) {
    throw const UpdateException('Windows 更新校验文件对应的安装包名称不一致');
  }
  final pattern = RegExp(r'^([a-fA-F0-9]{64})\s+\*?(.+)$');
  String? selected;
  for (final raw in text.trim().split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final match = pattern.firstMatch(line);
    if (match == null) {
      throw const UpdateException('更新校验文件格式不正确');
    }
    if (match.group(2)!.trim() == assetName) {
      selected = match.group(1)!.toLowerCase();
    }
  }
  if (selected == null) {
    throw const UpdateException('更新校验文件对应的安装包名称不一致');
  }
  return selected;
}

String releaseFeedUrl(UpdateChannel channel, {int? cacheBuster}) {
  final base = channel.resolve('$_github/$updateRepository/releases.atom');
  return cacheBuster == null ? base : '$base?qingying=$cacheBuster';
}

/// GitHub's Releases API is the authoritative list for filtering drafts,
/// prereleases and choosing the highest stable version. The Atom feed stays
/// available as a text fallback for responses that are not JSON.
String releaseApiUrl(UpdateChannel channel, {int? cacheBuster}) {
  final base = channel.resolve(
    'https://api.github.com/repos/$updateRepository/releases?per_page=100',
  );
  return cacheBuster == null ? base : '$base&qingying=$cacheBuster';
}

abstract interface class ReleaseFeedClient {
  Future<ReleaseCheck> latest(UpdateChannel channel);
}

class DioReleaseFeedClient implements ReleaseFeedClient {
  DioReleaseFeedClient({Dio? dio, ReleasePlatform? platform})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 15),
            ),
          ),
      platform = platform ?? defaultReleasePlatform;

  final Dio _dio;
  final ReleasePlatform platform;

  Map<String, String> get _headers => {
    'Accept':
        'application/vnd.github+json, application/json;q=0.9, '
        'application/atom+xml;q=0.8, application/xml;q=0.7, text/xml;q=0.6',
    'X-GitHub-Api-Version': '2022-11-28',
    'User-Agent': 'Qingying/${ReleaseVersion.current.name} (${platform.label})',
  };

  @override
  Future<ReleaseCheck> latest(UpdateChannel channel) async {
    try {
      final release = await _fetch(channel);
      return ReleaseCheck(release, channel: channel);
    } on UpdateException catch (first) {
      if (channel.isOfficial) {
        throw UpdateException('GitHub 官方直连失败：${first.message}');
      }
      try {
        final release = await _fetch(UpdateChannel.official);
        return ReleaseCheck(
          release,
          channel: UpdateChannel.official,
          fallback: true,
        );
      } on UpdateException catch (second) {
        throw UpdateException(
          '${channel.label}连接失败：${first.message}；'
          'GitHub 官方直连也失败：${second.message}。'
          '请检查网络，或在“更新通道”中切换后重试。',
        );
      }
    }
  }

  Future<ReleaseInfo> _fetch(UpdateChannel channel) async {
    final url = releaseApiUrl(
      channel,
      cacheBuster: DateTime.now().millisecondsSinceEpoch,
    );
    try {
      final response = await _dio.get<String>(
        url,
        options: Options(responseType: ResponseType.plain, headers: _headers),
      );
      final text = response.data ?? '';
      if (text.trimLeft().startsWith('[')) {
        return parseLatestReleaseJson(text, platform: platform);
      }
      return parseLatestRelease(text, platform: platform);
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel) {
        throw const UpdateException('检查已取消');
      }
      throw UpdateException(describeDioError(error));
    } on FormatException catch (error) {
      throw UpdateException(error.message);
    }
  }
}

String describeDioError(DioException error) {
  switch (error.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.transformTimeout:
      return '连接超时';
    case DioExceptionType.connectionError:
      return '无法连接更新源';
    case DioExceptionType.badCertificate:
      return 'HTTPS 证书校验失败';
    case DioExceptionType.cancel:
      return '请求已取消';
    case DioExceptionType.badResponse:
      return '服务器返回 HTTP ${error.response?.statusCode ?? '错误'}';
    case DioExceptionType.unknown:
      return error.message == null ? '网络请求失败' : '网络请求失败（${error.message}）';
  }
}
