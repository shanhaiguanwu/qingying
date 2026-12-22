import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/hls_manifest.dart';

/// Desktop downloads run while the app is open. Interrupted jobs are paused.
class DesktopDownloads {
  static final instance = DesktopDownloads();
  final Directory? directory;
  DesktopDownloads({this.directory});
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 60),
    ),
  );
  final _jobs = <Map<String, dynamic>>[];
  final _active = <String, CancelToken>{};
  Future<void>? _loaded;
  Future<void> _writes = Future.value();
  late Directory _root;

  Future<void> _load() async {
    _root =
        directory ??
        Directory(
          p.join((await getApplicationSupportDirectory()).path, 'downloads'),
        );
    await _root.create(recursive: true);
    final file = File(p.join(_root.path, 'tasks.json'));
    if (await file.exists()) {
      final entries = jsonDecode(await file.readAsString()) as List;
      for (final entry in entries) {
        final job = Map<String, dynamic>.from(entry);
        if (!RegExp(r'^\d+$').hasMatch(job['id'].toString())) continue;
        if (job['state'] == 'downloading' || job['state'] == 'queued') {
          job['state'] = 'paused';
        }
        _jobs.add(job);
      }
    }
  }

  Future<void> _save() {
    final data = jsonEncode(_jobs);
    _writes = _writes.catchError((Object _) {}).then((_) async {
      final target = File(p.join(_root.path, 'tasks.json'));
      final temp = File(
        p.join(
          _root.path,
          'tasks.${DateTime.now().microsecondsSinceEpoch}.tmp',
        ),
      );
      await temp.writeAsString(data, flush: true);
      if (await target.exists()) await target.delete();
      await temp.rename(target.path);
    });
    return _writes;
  }

  Future<Object?> invoke(String method, Map<String, dynamic> args) async {
    await (_loaded ??= _load());
    if (method == 'downloadList') {
      await _writes;
      return _jobs
          .map(
            (j) => Map<String, dynamic>.from(j)
              ..remove('headers')
              ..remove('playlist')
              ..remove('hlsPlan')
              ..remove('segmentDigests')
              ..remove('url'),
          )
          .toList();
    }
    if (method == 'downloadEnqueue') {
      final uri = Uri.parse(args['url'] as String);
      if (uri.scheme != 'http' && uri.scheme != 'https') {
        throw const FormatException('仅支持 HTTP/HTTPS 点播缓存');
      }
      final job = <String, dynamic>{
        ...args,
        'id': DateTime.now().microsecondsSinceEpoch.toString(),
        'state': 'queued',
        'bytes': 0,
        'total': 0,
      };
      _jobs.add(job);
      await _save();
      unawaited(_run(job));
      return null;
    }
    final job = _jobs.firstWhere((j) => j['id'] == args['id']);
    final id = job['id'] as String;
    switch (args['action']) {
      case 'pause':
        job['state'] = 'paused';
        _active[id]?.cancel();
      case 'remove':
        job['state'] = 'removed';
        _active[id]?.cancel();
        // Active workers remove their files after cancellation has settled.
        if (!_active.containsKey(id)) await _removeFiles(id);
      case 'resume':
        if (_active.containsKey(id)) throw StateError('任务正在停止，请稍后重试');
        if (job['state'] == 'paused' || job['state'] == 'failed') {
          unawaited(_run(job));
        }
      default:
        throw ArgumentError('未知缓存操作');
    }
    await _save();
    return null;
  }

  Future<void> _removeFiles(String id) async {
    final directory = Directory(p.join(_root.path, id));
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  Future<void> _run(Map<String, dynamic> job) async {
    final id = job['id'] as String;
    final token = CancelToken();
    _active[id] = token;
    job.addAll({'state': 'downloading', 'error': null});
    try {
      final dir = await Directory(p.join(_root.path, id)).create();
      final headers = Map<String, dynamic>.from(job['headers'] as Map? ?? {});
      final url = job['url'] as String;
      final isHls =
          job['hlsPlan'] is Map ||
          job['playlist'] is String ||
          Uri.parse(url).path.toLowerCase().endsWith('.m3u8');
      if (isHls) {
        await _runHls(job, Uri.parse(url), headers, dir, token);
      } else {
        await _runDirect(job, url, headers, dir, token);
      }
      if (token.isCancelled) {
        throw token.cancelError!;
      }
      job['state'] = 'complete';
    } catch (error) {
      if (!token.isCancelled) {
        job['state'] = 'failed';
        // Avoid exposing signed media URLs in the UI or task log.
        job['error'] = error is FormatException
            ? error.message
            : '缓存中断，请检查网络后重试';
      }
    } finally {
      _active.remove(id);
      if (job['state'] == 'removed') await _removeFiles(id);
      await _save();
    }
  }

  Future<void> _runDirect(
    Map<String, dynamic> job,
    String url,
    Map<String, dynamic> headers,
    Directory dir,
    CancelToken token,
  ) async {
    await _removeFiles(job['id'] as String);
    await dir.create(recursive: true);
    final response = await _dio.get<ResponseBody>(
      url,
      options: Options(headers: headers, responseType: ResponseType.stream),
      cancelToken: token,
    );
    final type = response.headers.value('content-type') ?? '';
    if (type.contains('mpegurl')) {
      throw const FormatException('HLS 地址未使用 m3u8 清单路径');
    }
    final file = File(p.join(dir.path, 'video.mp4'));
    job['total'] =
        int.tryParse(response.headers.value('content-length') ?? '') ?? 0;
    job['bytes'] = 0;
    final sink = file.openWrite();
    try {
      await for (final bytes in response.data!.stream) {
        if (token.isCancelled) throw token.cancelError!;
        sink.add(bytes);
        job['bytes'] = (job['bytes'] as int? ?? 0) + bytes.length;
      }
    } finally {
      await sink.close();
    }
    if ((job['bytes'] as int? ?? 0) == 0) {
      throw const FormatException('下载内容为空');
    }
    job['path'] = file.path;
  }

  Future<void> _runHls(
    Map<String, dynamic> job,
    Uri initialUri,
    Map<String, dynamic> headers,
    Directory dir,
    CancelToken token,
  ) async {
    final plan = await _loadOrBuildPlan(job, initialUri, headers, token);
    if (!plan.playlist.endList) {
      throw const FormatException('仅支持已结束的点播 HLS 缓存');
    }
    if (plan.playlist.unsupportedTags.isNotEmpty) {
      throw FormatException(
        '暂不支持此 HLS 标签：${plan.playlist.unsupportedTags.join(', ')}',
      );
    }
    if (plan.playlist.segments.any((segment) => segment.gap)) {
      throw const FormatException('HLS 清单包含不可下载的 GAP 分片');
    }
    if (plan.playlist.segments.any((segment) => segment.initSegment != null)) {
      throw const FormatException('暂不支持带初始化分片的 HLS 缓存');
    }
    final digests = <String, String>{
      ...Map<String, dynamic>.from(job['segmentDigests'] as Map? ?? {})
          .map((key, value) => MapEntry(key, value.toString())),
    };
    job['segmentTotal'] = plan.playlist.segments.length;
    job['segments'] = 0;
    job['selectedVariant'] = plan.selectedVariant?.uri.toString();
    var doneBytes = 0;
    final segmentNames = <String>[];
    for (var index = 0; index < plan.playlist.segments.length; index++) {
      if (token.isCancelled) throw token.cancelError!;
      final segment = plan.playlist.segments[index];
      final name = _segmentName(index, segment);
      final file = File(p.join(dir.path, name));
      final expectedDigest = digests['$index'];
      if (!await _isReusable(file, expectedDigest, segment.byteRange)) {
        if (await file.exists()) await file.delete();
        final data = await _downloadSegment(segment, headers, token);
        final partial = File('${file.path}.part');
        await partial.writeAsBytes(data, flush: true);
        if (await file.exists()) await file.delete();
        await partial.rename(file.path);
        digests['$index'] = sha256.convert(data).toString();
        job['segmentDigests'] = digests;
        await _save();
      }
      doneBytes += await file.length();
      job['bytes'] = doneBytes;
      job['segments'] = index + 1;
      segmentNames.add(name);
      await _save();
    }
    final playlist = File(p.join(dir.path, 'index.m3u8'));
    await playlist.writeAsString(
      plan.playlist.renderLocalPlaylist(segmentNames),
      flush: true,
    );
    job['path'] = playlist.path;
    job['total'] = doneBytes;
  }

  Future<HlsDownloadPlan> _loadOrBuildPlan(
    Map<String, dynamic> job,
    Uri initialUri,
    Map<String, dynamic> headers,
    CancelToken token,
  ) async {
    final stored = job['hlsPlan'];
    if (stored is Map || stored is String) {
      final json = stored is String ? jsonDecode(stored) as Map : stored as Map;
      return HlsDownloadPlan.fromJson(Map<String, dynamic>.from(json));
    }
    final supplied = job['playlist'];
    Uri playlistUri = initialUri;
    String text;
    if (supplied is String && supplied.isNotEmpty) {
      text = supplied;
    } else {
      final response = await _dio.get<String>(
        initialUri.toString(),
        options: Options(headers: headers, responseType: ResponseType.plain),
        cancelToken: token,
      );
      text = response.data ?? '';
      playlistUri = response.realUri;
    }
    var parsed = HlsManifestParser.parse(playlistUri, text);
    HlsVariant? selected;
    if (parsed.master != null) {
      selected = parsed.master!.variants.reduce(
        (first, second) => first.bandwidth >= second.bandwidth ? first : second,
      );
      if (selected.audioGroup != null || selected.subtitlesGroup != null) {
        throw const FormatException('暂不支持独立音轨或字幕轨道的 HLS 缓存');
      }
      final response = await _dio.get<String>(
        selected.uri.toString(),
        options: Options(headers: headers, responseType: ResponseType.plain),
        cancelToken: token,
      );
      playlistUri = response.realUri;
      parsed = HlsManifestParser.parse(playlistUri, response.data ?? '');
    }
    final media = parsed.media;
    if (media == null) throw const FormatException('HLS 清单缺少媒体分片');
    final plan = HlsDownloadPlan(
      sourceUri: playlistUri,
      selectedVariant: selected,
      playlist: media,
    );
    job['hlsPlan'] = plan.toJson();
    await _save();
    return plan;
  }

  Future<List<int>> _downloadSegment(
    HlsSegment segment,
    Map<String, dynamic> headers,
    CancelToken token,
  ) async {
    final requestHeaders = <String, dynamic>{...headers};
    if (segment.byteRange != null) {
      requestHeaders['Range'] =
          'bytes=${segment.byteRange!.start}-${segment.byteRange!.end}';
    }
    final response = await _dio.get<List<int>>(
      segment.uri.toString(),
      options: Options(
        headers: requestHeaders,
        responseType: ResponseType.bytes,
      ),
      cancelToken: token,
    );
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      throw FormatException('HLS 分片返回 HTTP $status');
    }
    var data = response.data ?? const <int>[];
    if (segment.byteRange != null &&
        (status != 206 || data.length != segment.byteRange!.length)) {
      throw const FormatException('HLS 字节范围响应不完整');
    }
    if (data.isEmpty) throw const FormatException('HLS 分片为空');
    final key = segment.key;
    if (key != null && key.method != 'NONE') {
      if (key.method != 'AES-128' || key.uri == null) {
        throw const FormatException('不支持此 HLS 加密类型');
      }
      final keyResponse = await _dio.get<List<int>>(
        key.uri.toString(),
        options: Options(headers: headers, responseType: ResponseType.bytes),
        cancelToken: token,
      );
      final keyBytes = keyResponse.data ?? const <int>[];
      if (keyBytes.length != 16) {
        throw const FormatException('HLS AES-128 密钥长度错误');
      }
      data =
          crypto.Encrypter(
            crypto.AES(
              crypto.Key(Uint8List.fromList(keyBytes)),
              mode: crypto.AESMode.cbc,
            ),
          ).decryptBytes(
            crypto.Encrypted(Uint8List.fromList(data)),
            iv: crypto.IV(key.iv ?? _implicitIv(segment.sequence)),
          );
    }
    return data;
  }

  Future<bool> _isReusable(
    File file,
    String? expectedDigest,
    HlsByteRange? byteRange,
  ) async {
    if (!await file.exists()) return false;
    final length = await file.length();
    if (length == 0 || (byteRange != null && length != byteRange.length)) {
      return false;
    }
    if (expectedDigest == null) return true;
    final actual = await sha256.bind(file.openRead()).first;
    return actual.toString() == expectedDigest;
  }

  static String _segmentName(int index, HlsSegment segment) {
    final path = segment.uri.path.toLowerCase();
    return '$index${path.endsWith('.m4s') ? '.m4s' : '.ts'}';
  }

  static Uint8List _implicitIv(int sequence) {
    final bytes = Uint8List(16);
    var value = sequence;
    for (var i = 15; i >= 0; i--) {
      bytes[i] = value & 0xff;
      value >>= 8;
    }
    return bytes;
  }
}
