import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'hls_ads.dart';

enum SourceAdMark { unknown, hasAds, noAds }

class AdSourceMarkStore {
  static const manualKey = 'adSourceManualMarks';
  static const autoKey = 'adSourceAutoMarks';

  final SharedPreferences prefs;
  const AdSourceMarkStore(this.prefs);

  Map<String, String> _read(String key) {
    final raw = prefs.getString(key);
    if (raw == null) return <String, String>{};
    try {
      return Map<String, String>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return <String, String>{};
    }
  }

  SourceAdMark mark(String sourceKey) {
    final manual = _read(manualKey)[sourceKey];
    final value = manual ?? _read(autoKey)[sourceKey];
    return switch (value) {
      'hasAds' => SourceAdMark.hasAds,
      'noAds' => SourceAdMark.noAds,
      _ => SourceAdMark.unknown,
    };
  }

  String label(String sourceKey) => switch (mark(sourceKey)) {
    SourceAdMark.hasAds => '有广告',
    SourceAdMark.noAds => '无广告',
    SourceAdMark.unknown => '未知',
  };

  Future<void> setManual(String sourceKey, SourceAdMark value) async {
    final marks = _read(manualKey);
    if (value == SourceAdMark.unknown) {
      marks.remove(sourceKey);
    } else {
      marks[sourceKey] = value.name;
    }
    await prefs.setString(manualKey, jsonEncode(marks));
  }

  Future<void> recordAutomatic(
    String sourceKey,
    AdFilterVerdict verdict,
  ) async {
    if (verdict == AdFilterVerdict.uncertain ||
        _read(manualKey).containsKey(sourceKey)) {
      return;
    }
    final marks = _read(autoKey);
    marks[sourceKey] =
        verdict == AdFilterVerdict.cleaned ? 'hasAds' : 'noAds';
    await prefs.setString(autoKey, jsonEncode(marks));
  }
}
