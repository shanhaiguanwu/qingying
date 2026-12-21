import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qingying/data/ad_source_rules.dart';
import 'package:qingying/data/hls_ads.dart';

void main() {
  late SharedPreferences prefs;
  late AdSourceMarkStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = AdSourceMarkStore(prefs);
  });

  test('automatic verdicts persist by source and uncertain stays unknown', () async {
    expect(store.mark('lzm3u8'), SourceAdMark.unknown);
    await store.recordAutomatic('lzm3u8', AdFilterVerdict.uncertain);
    expect(store.mark('lzm3u8'), SourceAdMark.unknown);

    await store.recordAutomatic('lzm3u8', AdFilterVerdict.cleaned);
    expect(store.mark('lzm3u8'), SourceAdMark.hasAds);

    final restored = AdSourceMarkStore(await SharedPreferences.getInstance());
    expect(restored.mark('lzm3u8'), SourceAdMark.hasAds);
    expect(restored.label('lzm3u8'), '有广告');
  });

  test('manual mark overrides automatic result until cleared', () async {
    await store.recordAutomatic('bfzym3u8', AdFilterVerdict.cleaned);
    await store.setManual('bfzym3u8', SourceAdMark.noAds);
    expect(store.mark('bfzym3u8'), SourceAdMark.noAds);

    await store.recordAutomatic('bfzym3u8', AdFilterVerdict.cleaned);
    expect(store.mark('bfzym3u8'), SourceAdMark.noAds);

    await store.setManual('bfzym3u8', SourceAdMark.unknown);
    expect(store.mark('bfzym3u8'), SourceAdMark.hasAds);
  });

  test('manual mark persists independently for each source', () async {
    await store.setManual('jinyingm3u8', SourceAdMark.hasAds);
    await store.setManual('slm3u8', SourceAdMark.noAds);

    final restored = AdSourceMarkStore(await SharedPreferences.getInstance());
    expect(restored.mark('jinyingm3u8'), SourceAdMark.hasAds);
    expect(restored.mark('slm3u8'), SourceAdMark.noAds);
    expect(restored.mark('sdm3u8'), SourceAdMark.unknown);
  });

  test('invalid persisted data falls back to unknown', () async {
    await prefs.setString(AdSourceMarkStore.manualKey, '{bad json');
    expect(store.mark('zuidam3u8'), SourceAdMark.unknown);
  });
}
