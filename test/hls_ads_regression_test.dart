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
}
