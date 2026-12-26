import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../domain/models.dart';
import '../platform/video_quality.dart';
import 'hls_ads.dart';
import 'hls_manifest.dart';

class CheckedEpisode extends Episode {
  final CleanPlaylist? playlist;
  final Uri? sample;
  final AdFilterVerdict adVerdict;
  final HlsDownloadPlan? downloadPlan;
  final List<HlsQualityOption> qualityOptions;
  final Uri? masterPlaylistUri;
  final bool hasMediaRenditions;
  const CheckedEpisode(
    super.name,
    super.url,
    super.headers,
    this.playlist, [
    this.sample,
    this.adVerdict = AdFilterVerdict.uncertain,
    this.downloadPlan,
    this.qualityOptions = const [],
    this.masterPlaylistUri,
    this.hasMediaRenditions = false,
  ]);
}

class _PlaylistProbeResult {
  const _PlaylistProbeResult({
    required this.uri,
    required this.playlist,
    required this.sample,
    required this.adVerdict,
    required this.downloadPlan,
    this.qualityOptions = const [],
    this.masterPlaylistUri,
    this.hasMediaRenditions = false,
  });

  final Uri uri;
  final CleanPlaylist? playlist;
  final Uri sample;
  final AdFilterVerdict adVerdict;
  final HlsDownloadPlan? downloadPlan;
  final List<HlsQualityOption> qualityOptions;
  final Uri? masterPlaylistUri;
  final bool hasMediaRenditions;
}

class MediaAccessException extends FormatException {
  final int statusCode;
  final bool regionRestricted;
  MediaAccessException(this.statusCode, {this.regionRestricted = false})
    : super(
        regionRestricted
            ? '媒体服务限制当前地区播放，请使用其他线路'
            : '媒体服务器拒绝播放（HTTP $statusCode），请切换线路',
      );
}

/// Checks a small part of the actual media, not just the parser response.
class MediaProbe {
  static Future<Episode> check(Episode episode, {bool filterAds = true}) async {
    if (episode is CheckedEpisode && (filterAds || episode.playlist == null)) {
      return episode;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final result = await _playlist(
        client,
        Uri.parse(episode.url),
        episode.headers,
        0,
        filterAds,
      );
      return CheckedEpisode(
        episode.name,
        result.uri.toString(),
        episode.headers,
        result.playlist,
        result.sample,
        result.adVerdict,
        result.downloadPlan,
        result.qualityOptions,
        result.masterPlaylistUri,
        result.hasMediaRenditions,
      );
    } on HandshakeException {
      throw const FormatException('媒体服务器证书校验失败，请切换线路');
    } on TimeoutException {
      throw const FormatException('媒体服务器响应超时，请重试或切换线路');
    } on SocketException {
      throw const FormatException('无法连接媒体服务器，请重试或切换线路');
    } finally {
      client.close(force: true);
    }
  }

  static void _validate(List<int> bytes) {
    if (bytes.isEmpty) throw const FormatException('媒体服务器返回空内容，请切换线路');
    final prefix = utf8
        .decode(bytes.take(128).toList(), allowMalformed: true)
        .trimLeft()
        .toLowerCase();
    if (prefix.startsWith('<!doctype') || prefix.startsWith('<html')) {
      throw const FormatException('媒体地址返回了网页，请切换线路');
    }
  }

  static Future<(Uri, List<int>)> _read(
    HttpClient client,
    Uri uri,
    Map<String, String> headers,
    int limit,
  ) async {
    try {
      return await _readOnce(client, uri, headers, limit);
    } on HttpException {
      // A CDN may close a pooled connection before the next GET starts.
      return _readOnce(client, uri, headers, limit);
    }
  }

  static Future<(Uri, List<int>)> _readOnce(
    HttpClient client,
    Uri uri,
    Map<String, String> headers,
    int limit,
  ) async {
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 8));
    headers.forEach(request.headers.set);
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-${limit - 1}');
    final response = await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode != 200 && response.statusCode != 206) {
      final errorBytes = <int>[];
      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 8),
        )) {
          errorBytes.addAll(chunk.take(2048 - errorBytes.length));
          if (errorBytes.length >= 2048) break;
        }
      } catch (_) {
        // Keep the status if the optional error body cannot be read completely.
      }
      final body = utf8.decode(errorBytes, allowMalformed: true).toLowerCase();
      throw MediaAccessException(
        response.statusCode,
        regionRestricted:
            response.statusCode == 403 &&
            (body.contains('the region has been denied') ||
                body.contains('not available in your region')),
      );
    }
    var finalUri = uri;
    for (final redirect in response.redirects) {
      finalUri = finalUri.resolveUri(redirect.location);
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 8))) {
      bytes.addAll(chunk.take(limit - bytes.length));
      if (bytes.length >= limit) break;
    }
    _validate(bytes);
    return (finalUri, bytes);
  }

  static Future<_PlaylistProbeResult> _playlist(
    HttpClient client,
    Uri uri,
    Map<String, String> headers,
    int depth,
    bool filterAds,
  ) async {
    if (depth > 3) throw const FormatException('媒体清单嵌套异常，请切换线路');
    final result = await _read(
      client,
      uri,
      headers,
      uri.path.toLowerCase().endsWith('.mp4') ? 4096 : 2 * 1024 * 1024,
    );
    final text = utf8.decode(result.$2, allowMalformed: true).trimLeft();
    if (!text.startsWith('#EXTM3U')) {
      return _PlaylistProbeResult(
        uri: result.$1,
        playlist: null,
        sample: result.$1,
        adVerdict: AdFilterVerdict.uncertain,
        downloadPlan: null,
      );
    }
    final parsed = HlsManifestParser.parse(result.$1, text);
    if (parsed.master != null) {
      final master = parsed.master!;
      final variant = master.variants.reduce(
        (first, second) => first.bandwidth >= second.bandwidth ? first : second,
      );
      final child = await _playlist(
        client,
        variant.uri,
        headers,
        depth + 1,
        filterAds &&
            variant.audioGroup == null &&
            variant.subtitlesGroup == null,
      );
      final plan = child.downloadPlan == null
          ? null
          : HlsDownloadPlan(
              sourceUri: result.$1,
              selectedVariant: variant,
              playlist: child.downloadPlan!.playlist,
            );
      final hasMediaRenditions =
          master.hasMediaRenditions ||
          master.variants.any(
            (v) =>
                (v.audioGroup?.trim().isNotEmpty ?? false) ||
                (v.subtitlesGroup?.trim().isNotEmpty ?? false),
          );
      return _PlaylistProbeResult(
        uri: result.$1,
        // A cleaned child would pin automatic playback to one variant.
        playlist: master.variants.length == 1 && !hasMediaRenditions
            ? child.playlist
            : null,
        sample: child.sample,
        adVerdict: master.variants.length == 1 && !hasMediaRenditions
            ? child.adVerdict
            : AdFilterVerdict.uncertain,
        downloadPlan: plan,
        qualityOptions: HlsQualityCatalog.fromMaster(master),
        masterPlaylistUri: result.$1,
        hasMediaRenditions: hasMediaRenditions,
      );
    }
    final mediaPlaylist = parsed.media!;
    if (!mediaPlaylist.endList) {
      throw const FormatException('当前版本仅支持点播影片');
    }
    // A successful first segment may only be a bumper. Also sample the middle.
    final analysis = filterAds
        ? CleanPlaylist.analyze(result.$1, text)
        : const AdFilterResult(null, AdFilterVerdict.uncertain);
    final clean = analysis.playlist;
    final samples = clean == null
        ? mediaPlaylist.segments
              .map((segment) => segment.uri.toString())
              .toList()
        : const LineSplitter()
              .convert(clean.text)
              .where((v) => v.isNotEmpty && !v.startsWith('#'))
              .toList();
    // At most two small probes. Both must succeed before playback.
    final segments = {samples.first, samples[samples.length ~/ 2]};
    await Future.wait(
      segments.map(
        (segment) => _read(client, result.$1.resolve(segment), headers, 2048),
      ),
      eagerError: true,
    );
    return _PlaylistProbeResult(
      uri: result.$1,
      playlist: clean,
      sample: result.$1.resolve(samples.first),
      adVerdict: analysis.verdict,
      downloadPlan: HlsDownloadPlan(
        sourceUri: result.$1,
        selectedVariant: null,
        playlist: mediaPlaylist,
      ),
    );
  }

  /// Effective sample rate including connection time, excluding URL resolution.
  static Future<double> megabits(
    Episode episode, {
    bool filterAds = true,
  }) async {
    final checked =
        await check(episode, filterAds: filterAds) as CheckedEpisode;
    final uri = checked.sample ?? Uri.parse(checked.url);
    if (!['http', 'https'].contains(uri.scheme)) {
      throw const FormatException('仅支持网络视频');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    final time = Stopwatch()..start();
    try {
      final sample = await _read(
        client,
        uri,
        checked.headers,
        512 * 1024,
      ).timeout(const Duration(seconds: 7));
      final bytes = sample.$2.length;
      if (bytes < 1024) throw const FormatException('样本过小');
      return bytes * 8 / time.elapsedMicroseconds.clamp(1, 1 << 52);
    } finally {
      client.close(force: true);
    }
  }

  static Future<Episode> prepare(
    Episode episode, {
    required bool filterAds,
  }) async {
    if (!filterAds || episode is CheckedEpisode) return episode;
    final uri = Uri.tryParse(episode.url);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        !uri.path.toLowerCase().endsWith('.m3u8')) {
      return episode;
    }
    // Direct links and custom providers may work in the player even if the
    // server rejects range probes. Keep their original playback path.
    try {
      return await check(episode).timeout(const Duration(seconds: 6));
    } on Exception {
      return episode;
    }
  }
}
