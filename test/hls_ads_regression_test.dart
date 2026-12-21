import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/hls_ads.dart';

const _start = '#EXTM3U\n#EXT-X-TARGETDURATION:10\n';
const _end = '#EXT-X-ENDLIST\n';
const _cut = '#EXT-X-DISCONTINUITY\n';
final _base = Uri.parse('https://cdn.test/show/index.m3u8');

String _main(int count) => List.generate(
  count,
  (i) => '#EXTINF:4,\nhttps://cdn.test/show/main\${i}.ts\n',
).join();

String _shortReel({
  required int count,
  required String cadence,
  required String tail,
}) => List.generate(
  count,
  (i) =>
      '#EXTINF:${i == count - 1 ? tail : cadence},\nhttps://ads.test/reel/a$i.ts\n',
).join();

void main() {
  test('source-independent scoring removes 29.28 second short reel', () {
    final raw =
        '$_start${_main(80)}$_cut${_shortReel(count: 15, cadence: "2", tail: "1.28")}$_cut${_main(80)}$_end';
    final clean = CleanPlaylist.filter(_base, raw);

    expect(clean, isNotNull);
    expect(clean!.removedMs, 29280);
    expect(clean.cuts, [(320000, 349280)]);
    expect(clean.text, isNot(contains('ads.test')));
  });

  test('source-independent scoring removes 40.68 second short reel', () {
    final raw =
        '$_start${_main(80)}$_cut${_shortReel(count: 21, cadence: "2", tail: "0.68")}$_cut${_main(80)}$_end';
    final clean = CleanPlaylist.filter(_base, raw);

    expect(clean, isNotNull);
    expect(clean!.removedMs, 40680);
    expect(clean.cuts, [(320000, 360680)]);
    expect(clean.text, isNot(contains('ads.test')));
  });

  test('source-independent scoring removes a 44 second short reel', () {
    final raw =
        '$_start${_main(80)}$_cut${_shortReel(count: 22, cadence: "2", tail: "2")}$_cut${_main(80)}$_end';
    final clean = CleanPlaylist.filter(_base, raw);

    expect(clean, isNotNull);
    expect(clean!.removedMs, 44000);
    expect(clean.cuts, [(320000, 364000)]);
    expect(clean.text, isNot(contains('ads.test')));
  });

  test('source-independent scoring accepts a three-second cadence', () {
    final raw =
        '$_start${_main(80)}$_cut${_shortReel(count: 11, cadence: "3", tail: "1.5")}$_cut${_main(80)}$_end';
    final clean = CleanPlaylist.filter(_base, raw);

    expect(clean, isNotNull);
    expect(clean!.removedMs, 31500);
    expect(clean.cuts, [(320000, 351500)]);
  });

  test('similar short block without a stable cadence remains untouched', () {
    final block = List.generate(
      12,
      (i) =>
          '#EXTINF:${(i.isEven ? 2.4 : 3.7)},\nhttps://backup.test/reel/a$i.ts\n',
    ).join();
    final raw = '$_start${_main(80)}$_cut$block$_cut${_main(80)}$_end';

    expect(CleanPlaylist.filter(_base, raw), isNull);
  });

  test('ad path keywords remove an unmarked inserted reel', () {
    final block = List.generate(
      5,
      (i) =>
          '#EXTINF:${i == 4 ? 2 : 3},\nhttps://cdn.test/guanggao/reel/ad$i.ts\n',
    ).join();
    final raw = '$_start${_main(80)}$_cut$block$_cut${_main(80)}$_end';

    final clean = CleanPlaylist.filter(_base, raw);

    expect(clean, isNotNull);
    expect(clean!.removedMs, 14000);
    expect(clean.text, isNot(contains('/guanggao/')));
  });

  test('a named alternate-content block remains untouched without an ad shape', () {
    final block = List.generate(
      5,
      (i) =>
          '#EXTINF:${i == 4 ? 2 : 3},\nhttps://cdn.test/backup/reel$i.ts\n',
    ).join();
    final raw = '$_start${_main(80)}$_cut$block$_cut${_main(80)}$_end';

    expect(CleanPlaylist.filter(_base, raw), isNull);
  });

  test('ad filename is enough when the provider keeps the same directory', () {
    const block =
        '#EXTINF:4,\nhttps://cdn.test/show/ad0.ts\n'
        '#EXTINF:4,\nhttps://cdn.test/show/ad1.ts\n';
    final raw = '$_start${_main(80)}$_cut$block$_cut${_main(80)}$_end';

    final clean = CleanPlaylist.filter(_base, raw);

    expect(clean, isNotNull);
    expect(clean!.removedMs, 8000);
    expect(clean.text, isNot(contains('/show/ad')));
  });

  test('SCTE35 daterange removes a marked ad interval', () {
    final raw =
        '$_start${_main(80)}'
        '#EXT-X-DATERANGE:ID="ad-1",PLANNED-DURATION=8.0,SCTE35-OUT=0x01\n'
        '#EXTINF:4,\nhttps://cdn.test/ads/one.ts\n'
        '#EXTINF:4,\nhttps://cdn.test/ads/two.ts\n'
        '#EXT-X-DATERANGE:ID="ad-1",DURATION=8.0,SCTE35-IN=0x02\n'
        '${_main(80)}$_end';

    final clean = CleanPlaylist.filter(_base, raw);

    expect(clean, isNotNull);
    expect(clean!.removedMs, 8000);
    expect(clean.text, isNot(contains('SCTE35-')));
    expect(clean.text, isNot(contains('/ads/')));
  });

  test('unbounded daterange remains untouched', () {
    final raw =
        '$_start${_main(80)}'
        '#EXT-X-DATERANGE:ID="ad-2",SCTE35-OUT=0x01\n'
        '#EXTINF:4,\nhttps://cdn.test/ads/one.ts\n'
        '${_main(80)}$_end';

    expect(CleanPlaylist.filter(_base, raw), isNull);
  });

  test('analysis distinguishes cleaned, no-ad, and uncertain playlists', () {
    final cleaned = CleanPlaylist.analyze(
      _base,
      '$_start${_main(80)}$_cut${_shortReel(count: 15, cadence: "2", tail: "1.28")}$_cut${_main(80)}$_end',
    );
    expect(cleaned.verdict, AdFilterVerdict.cleaned);
    expect(cleaned.playlist, isNotNull);

    final plain = CleanPlaylist.analyze(_base, '$_start${_main(80)}$_end');
    expect(plain.verdict, AdFilterVerdict.noAds);
    expect(plain.playlist, isNull);

    final live = CleanPlaylist.analyze(_base, '$_start${_main(80)}');
    expect(live.verdict, AdFilterVerdict.uncertain);
    expect(live.playlist, isNull);
  });
}
