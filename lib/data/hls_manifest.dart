import 'dart:convert';
import 'dart:typed_data';

class HlsByteRange {
  const HlsByteRange({required this.length, required this.start});

  final int length;
  final int start;

  int get end => start + length - 1;

  Map<String, Object> toJson() => {'length': length, 'start': start};

  static HlsByteRange fromJson(Map<String, dynamic> json) =>
      HlsByteRange(length: json['length'] as int, start: json['start'] as int);
}

class HlsKey {
  const HlsKey({required this.method, this.uri, this.iv});

  final String method;
  final Uri? uri;
  final Uint8List? iv;

  Map<String, Object?> toJson() => {
    'method': method,
    'uri': uri?.toString(),
    'iv': iv == null ? null : base64Encode(iv!),
  };

  static HlsKey fromJson(Map<String, dynamic> json) => HlsKey(
    method: json['method'] as String,
    uri: (json['uri'] as String?) == null
        ? null
        : Uri.parse(json['uri'] as String),
    iv: (json['iv'] as String?) == null
        ? null
        : Uint8List.fromList(base64Decode(json['iv'] as String)),
  );
}

class HlsInitSegment {
  const HlsInitSegment({required this.uri, this.byteRange});

  final Uri uri;
  final HlsByteRange? byteRange;

  Map<String, Object?> toJson() => {
    'uri': uri.toString(),
    'byteRange': byteRange?.toJson(),
  };

  static HlsInitSegment fromJson(Map<String, dynamic> json) => HlsInitSegment(
    uri: Uri.parse(json['uri'] as String),
    byteRange: json['byteRange'] == null
        ? null
        : HlsByteRange.fromJson(
            Map<String, dynamic>.from(json['byteRange'] as Map),
          ),
  );
}

class HlsSegment {
  const HlsSegment({
    required this.uri,
    required this.sequence,
    required this.discontinuitySequence,
    required this.durationMs,
    this.byteRange,
    this.key,
    this.initSegment,
    this.discontinuity = false,
    this.gap = false,
  });

  final Uri uri;
  final int sequence;
  final int discontinuitySequence;
  final int durationMs;
  final HlsByteRange? byteRange;
  final HlsKey? key;
  final HlsInitSegment? initSegment;
  final bool discontinuity;
  final bool gap;

  Map<String, Object?> toJson() => {
    'uri': uri.toString(),
    'sequence': sequence,
    'discontinuitySequence': discontinuitySequence,
    'durationMs': durationMs,
    'byteRange': byteRange?.toJson(),
    'key': key?.toJson(),
    'initSegment': initSegment?.toJson(),
    'discontinuity': discontinuity,
    'gap': gap,
  };

  static HlsSegment fromJson(Map<String, dynamic> json) => HlsSegment(
    uri: Uri.parse(json['uri'] as String),
    sequence: json['sequence'] as int,
    discontinuitySequence: json['discontinuitySequence'] as int,
    durationMs: json['durationMs'] as int,
    byteRange: json['byteRange'] == null
        ? null
        : HlsByteRange.fromJson(
            Map<String, dynamic>.from(json['byteRange'] as Map),
          ),
    key: json['key'] == null
        ? null
        : HlsKey.fromJson(Map<String, dynamic>.from(json['key'] as Map)),
    initSegment: json['initSegment'] == null
        ? null
        : HlsInitSegment.fromJson(
            Map<String, dynamic>.from(json['initSegment'] as Map),
          ),
    discontinuity: json['discontinuity'] as bool? ?? false,
    gap: json['gap'] as bool? ?? false,
  );
}

class HlsMediaPlaylist {
  const HlsMediaPlaylist({
    required this.uri,
    required this.mediaSequence,
    required this.targetDurationMs,
    required this.version,
    required this.endList,
    required this.segments,
    this.unsupportedTags = const <String>{},
  });

  final Uri uri;
  final int mediaSequence;
  final int targetDurationMs;
  final int version;
  final bool endList;
  final List<HlsSegment> segments;
  final Set<String> unsupportedTags;

  Map<String, Object?> toJson() => {
    'uri': uri.toString(),
    'mediaSequence': mediaSequence,
    'targetDurationMs': targetDurationMs,
    'version': version,
    'endList': endList,
    'segments': segments.map((segment) => segment.toJson()).toList(),
    'unsupportedTags': unsupportedTags.toList(),
  };

  static HlsMediaPlaylist fromJson(Map<String, dynamic> json) =>
      HlsMediaPlaylist(
        uri: Uri.parse(json['uri'] as String),
        mediaSequence: json['mediaSequence'] as int,
        targetDurationMs: json['targetDurationMs'] as int,
        version: json['version'] as int,
        endList: json['endList'] as bool,
        segments: (json['segments'] as List)
            .map(
              (item) =>
                  HlsSegment.fromJson(Map<String, dynamic>.from(item as Map)),
            )
            .toList(),
        unsupportedTags: (json['unsupportedTags'] as List? ?? const [])
            .whereType<String>()
            .toSet(),
      );

  String renderLocalPlaylist(List<String> segmentNames) {
    if (segmentNames.length != segments.length) {
      throw ArgumentError('分片数量与本地文件数量不一致');
    }
    final lines = <String>[
      '#EXTM3U',
      '#EXT-X-VERSION:$version',
      '#EXT-X-TARGETDURATION:${(targetDurationMs / 1000).ceil()}',
      '#EXT-X-MEDIA-SEQUENCE:$mediaSequence',
    ];
    String? lastMap;
    var keyWritten = false;
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      if (segment.discontinuity) lines.add('#EXT-X-DISCONTINUITY');
      final init = segment.initSegment;
      if (init != null) {
        final mapName = 'init-${i.toString().padLeft(6, '0')}.mp4';
        if (mapName != lastMap) {
          lines.add('#EXT-X-MAP:URI="$mapName"');
          lastMap = mapName;
        }
      }
      if (segment.key != null && segment.key!.method != 'NONE' && !keyWritten) {
        // Segments are decrypted before they are made visible to media_kit.
        lines.add('#EXT-X-KEY:METHOD=NONE');
        keyWritten = true;
      }
      lines.add('#EXTINF:${segment.durationMs / 1000},');
      lines.add(segmentNames[i]);
    }
    if (endList) lines.add('#EXT-X-ENDLIST');
    return '${lines.join('\n')}\n';
  }
}

class HlsVariant {
  const HlsVariant({
    required this.uri,
    required this.bandwidth,
    this.averageBandwidth,
    this.codecs,
    this.resolution,
    this.audioGroup,
    this.subtitlesGroup,
  });

  final Uri uri;
  final int bandwidth;
  final int? averageBandwidth;
  final String? codecs;
  final String? resolution;
  final String? audioGroup;
  final String? subtitlesGroup;

  Map<String, Object?> toJson() => {
    'uri': uri.toString(),
    'bandwidth': bandwidth,
    'averageBandwidth': averageBandwidth,
    'codecs': codecs,
    'resolution': resolution,
    'audioGroup': audioGroup,
    'subtitlesGroup': subtitlesGroup,
  };

  static HlsVariant fromJson(Map<String, dynamic> json) => HlsVariant(
    uri: Uri.parse(json['uri'] as String),
    bandwidth: json['bandwidth'] as int,
    averageBandwidth: json['averageBandwidth'] as int?,
    codecs: json['codecs'] as String?,
    resolution: json['resolution'] as String?,
    audioGroup: json['audioGroup'] as String?,
    subtitlesGroup: json['subtitlesGroup'] as String?,
  );
}

class HlsMasterPlaylist {
  const HlsMasterPlaylist({
    required this.uri,
    required this.variants,
    required this.hasMediaRenditions,
  });

  final Uri uri;
  final List<HlsVariant> variants;
  final bool hasMediaRenditions;
}

class HlsPlaylist {
  const HlsPlaylist({this.master, this.media});

  final HlsMasterPlaylist? master;
  final HlsMediaPlaylist? media;

  bool get isMaster => master != null;
}

class HlsManifestParser {
  static HlsPlaylist parse(Uri uri, String text) {
    final normalized = text.replaceAll('\r\n', '\n').trimLeft();
    if (!normalized.startsWith('#EXTM3U')) {
      throw const FormatException('无效的 HLS 播放列表');
    }
    if (normalized.contains('#EXT-X-STREAM-INF:')) {
      return HlsPlaylist(master: _parseMaster(uri, normalized));
    }
    return HlsPlaylist(media: _parseMedia(uri, normalized));
  }

  static HlsMasterPlaylist _parseMaster(Uri uri, String text) {
    final lines = const LineSplitter().convert(text);
    final variants = <HlsVariant>[];
    var hasMediaRenditions = false;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.startsWith('#EXT-X-MEDIA:')) hasMediaRenditions = true;
      if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;
      final attributes = _attributes(
        line.substring('#EXT-X-STREAM-INF:'.length),
      );
      String? child;
      for (var j = i + 1; j < lines.length; j++) {
        final candidate = lines[j].trim();
        if (candidate.isEmpty || candidate.startsWith('#')) continue;
        child = candidate;
        i = j;
        break;
      }
      if (child == null) continue;
      variants.add(
        HlsVariant(
          uri: uri.resolve(child),
          bandwidth: int.tryParse(attributes['BANDWIDTH'] ?? '') ?? 0,
          averageBandwidth: int.tryParse(attributes['AVERAGE-BANDWIDTH'] ?? ''),
          codecs: attributes['CODECS'],
          resolution: attributes['RESOLUTION'],
          audioGroup: attributes['AUDIO'],
          subtitlesGroup: attributes['SUBTITLES'],
        ),
      );
    }
    if (variants.isEmpty) throw const FormatException('HLS 主列表没有播放变体');
    return HlsMasterPlaylist(
      uri: uri,
      variants: variants,
      hasMediaRenditions: hasMediaRenditions,
    );
  }

  static HlsMediaPlaylist _parseMedia(Uri uri, String text) {
    final lines = const LineSplitter().convert(text);
    var mediaSequence = 0;
    var targetDurationMs = 0;
    var version = 3;
    var endList = false;
    var pendingDurationMs = 0;
    HlsByteRange? pendingRange;
    HlsByteRange? previousRange;
    HlsKey? key;
    HlsInitSegment? initSegment;
    var discontinuitySequence = 0;
    var discontinuity = false;
    var gap = false;
    final segments = <HlsSegment>[];
    final unsupported = <String>{};

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
        mediaSequence = int.tryParse(line.split(':').last.trim()) ?? 0;
      } else if (line.startsWith('#EXT-X-TARGETDURATION:')) {
        targetDurationMs =
            ((double.tryParse(line.split(':').last.trim()) ?? 0) * 1000)
                .round();
      } else if (line.startsWith('#EXT-X-VERSION:')) {
        version = int.tryParse(line.split(':').last.trim()) ?? version;
      } else if (line == '#EXT-X-ENDLIST') {
        endList = true;
      } else if (line.startsWith('#EXTINF:')) {
        final seconds = double.tryParse(line.substring(8).split(',').first);
        if (seconds == null || !seconds.isFinite || seconds <= 0) {
          throw const FormatException('HLS 分片时长无效');
        }
        pendingDurationMs = (seconds * 1000).round();
      } else if (line.startsWith('#EXT-X-KEY:')) {
        final attributes = _attributes(line.substring('#EXT-X-KEY:'.length));
        final method = attributes['METHOD'];
        if (method == null) throw const FormatException('HLS 密钥缺少 METHOD');
        if (method == 'NONE') {
          key = null;
        } else {
          final rawUri = attributes['URI'];
          key = HlsKey(
            method: method,
            uri: rawUri == null ? null : uri.resolve(rawUri),
            iv: _parseIv(attributes['IV']),
          );
        }
      } else if (line.startsWith('#EXT-X-MAP:')) {
        final attributes = _attributes(line.substring('#EXT-X-MAP:'.length));
        final rawUri = attributes['URI'];
        if (rawUri == null) throw const FormatException('HLS 初始化分片缺少 URI');
        initSegment = HlsInitSegment(
          uri: uri.resolve(rawUri),
          byteRange: _parseRange(attributes['BYTERANGE'], previousRange),
        );
      } else if (line.startsWith('#EXT-X-BYTERANGE:')) {
        pendingRange = _parseRange(
          line.substring('#EXT-X-BYTERANGE:'.length),
          previousRange,
        );
      } else if (line == '#EXT-X-DISCONTINUITY') {
        discontinuity = true;
        discontinuitySequence++;
      } else if (line == '#EXT-X-GAP') {
        gap = true;
      } else if (line.startsWith('#EXT-X-PART:') ||
          line.startsWith('#EXT-X-PRELOAD-HINT:') ||
          line.startsWith('#EXT-X-SERVER-CONTROL:') ||
          line.startsWith('#EXT-X-SKIP:')) {
        unsupported.add(line.split(':').first);
      } else if (!line.startsWith('#')) {
        if (pendingDurationMs <= 0) {
          throw const FormatException('HLS 分片缺少 EXTINF');
        }
        final segmentRange = pendingRange;
        final segment = HlsSegment(
          uri: uri.resolve(line),
          sequence: mediaSequence + segments.length,
          discontinuitySequence: discontinuitySequence,
          durationMs: pendingDurationMs,
          byteRange: segmentRange,
          key: key,
          initSegment: initSegment,
          discontinuity: discontinuity,
          gap: gap,
        );
        segments.add(segment);
        previousRange = segmentRange;
        pendingRange = null;
        pendingDurationMs = 0;
        discontinuity = false;
        gap = false;
      }
    }
    if (segments.isEmpty) throw const FormatException('HLS 清单没有媒体分片');
    if (targetDurationMs <= 0) {
      targetDurationMs = segments
          .map((segment) => segment.durationMs)
          .reduce((a, b) => a > b ? a : b);
    }
    return HlsMediaPlaylist(
      uri: uri,
      mediaSequence: mediaSequence,
      targetDurationMs: targetDurationMs,
      version: version,
      endList: endList,
      segments: segments,
      unsupportedTags: unsupported,
    );
  }

  static HlsByteRange? _parseRange(String? value, HlsByteRange? previous) {
    if (value == null || value.isEmpty) return null;
    final parts = value.split('@');
    final length = int.tryParse(parts.first.trim());
    if (length == null || length <= 0) {
      throw const FormatException('HLS 字节范围无效');
    }
    final start = parts.length == 2
        ? int.tryParse(parts[1].trim())
        : previous == null
        ? null
        : previous.end + 1;
    if (start == null || start < 0) {
      throw const FormatException('HLS 字节范围缺少起点');
    }
    return HlsByteRange(length: length, start: start);
  }

  static Uint8List? _parseIv(String? value) {
    if (value == null || value.isEmpty) return null;
    final normalized = value.startsWith('0x') || value.startsWith('0X')
        ? value.substring(2)
        : value;
    if (normalized.length > 32) throw const FormatException('HLS IV 长度错误');
    final padded = normalized.padLeft(32, '0');
    final bytes = <int>[];
    for (var i = 0; i < padded.length; i += 2) {
      bytes.add(int.parse(padded.substring(i, i + 2), radix: 16));
    }
    return Uint8List.fromList(bytes);
  }

  static Map<String, String> _attributes(String value) {
    final result = <String, String>{};
    final matches = RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)').allMatches(value);
    for (final match in matches) {
      var item = match.group(2)!.trim();
      if (item.length >= 2 && item.startsWith('"') && item.endsWith('"')) {
        item = item.substring(1, item.length - 1);
      }
      result[match.group(1)!] = item;
    }
    return result;
  }
}

class HlsDownloadPlan {
  const HlsDownloadPlan({
    required this.sourceUri,
    required this.selectedVariant,
    required this.playlist,
  });

  final Uri sourceUri;
  final HlsVariant? selectedVariant;
  final HlsMediaPlaylist playlist;

  Map<String, Object?> toJson() => {
    'version': 1,
    'sourceUri': sourceUri.toString(),
    'selectedVariant': selectedVariant?.toJson(),
    'playlist': playlist.toJson(),
  };

  static HlsDownloadPlan fromJson(Map<String, dynamic> json) => HlsDownloadPlan(
    sourceUri: Uri.parse(json['sourceUri'] as String),
    selectedVariant: json['selectedVariant'] == null
        ? null
        : HlsVariant.fromJson(
            Map<String, dynamic>.from(json['selectedVariant'] as Map),
          ),
    playlist: HlsMediaPlaylist.fromJson(
      Map<String, dynamic>.from(json['playlist'] as Map),
    ),
  );
}
