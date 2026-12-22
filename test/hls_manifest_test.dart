import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/hls_manifest.dart';

void main() {
  test('parses all variants and resolves their URLs', () {
    final parsed = HlsManifestParser.parse(
      Uri.parse('https://cdn.test/video/master.m3u8'),
      '#EXTM3U\n'
      '#EXT-X-STREAM-INF:BANDWIDTH=400000,RESOLUTION=640x360\n'
      '../low/index.m3u8\n'
      '#EXT-X-STREAM-INF:BANDWIDTH=1200000,CODECS="avc1.4d401f"\n'
      'high/index.m3u8\n',
    );

    expect(parsed.master, isNotNull);
    expect(parsed.master!.variants, hasLength(2));
    expect(
      parsed.master!.variants[0].uri.toString(),
      'https://cdn.test/low/index.m3u8',
    );
    expect(parsed.master!.variants[1].bandwidth, 1200000);
  });

  test('parses AES IV, media sequence and byte ranges', () {
    final parsed = HlsManifestParser.parse(
      Uri.parse('https://cdn.test/video/index.m3u8'),
      '#EXTM3U\n'
      '#EXT-X-VERSION:4\n'
      '#EXT-X-TARGETDURATION:6\n'
      '#EXT-X-MEDIA-SEQUENCE:7\n'
      '#EXT-X-KEY:METHOD=AES-128,URI="key.bin",IV=0x01\n'
      '#EXT-X-BYTERANGE:100@200\n'
      '#EXTINF:6,\nmedia.ts\n'
      '#EXT-X-BYTERANGE:80\n'
      '#EXTINF:6,\nmedia.ts\n'
      '#EXT-X-ENDLIST\n',
    );

    final media = parsed.media!;
    expect(media.mediaSequence, 7);
    expect(media.segments, hasLength(2));
    expect(media.segments[0].sequence, 7);
    expect(media.segments[0].byteRange!.start, 200);
    expect(media.segments[1].byteRange!.start, 300);
    expect(media.segments[0].key!.iv!.last, 1);
  });

  test('download plan survives JSON round trip for the Android bridge', () {
    final parsed = HlsManifestParser.parse(
      Uri.parse('https://cdn.test/video/index.m3u8'),
      '#EXTM3U\n#EXTINF:4,\nsegment.ts\n#EXT-X-ENDLIST\n',
    );
    final plan = HlsDownloadPlan(
      sourceUri: parsed.media!.uri,
      selectedVariant: null,
      playlist: parsed.media!,
    );
    final restored = HlsDownloadPlan.fromJson(
      jsonDecode(jsonEncode(plan.toJson())) as Map<String, dynamic>,
    );
    expect(restored.sourceUri, plan.sourceUri);
    expect(
      restored.playlist.segments.single.uri,
      plan.playlist.segments.single.uri,
    );
  });
}
