import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/models.dart';

/// A stable identity for a playback line across a refreshed film object.
String playbackLineKey(PlayLine line) =>
    jsonEncode([line.metadata['code']?.toString() ?? '', line.name]);

/// Small, local recovery hints: per-film line preference, last successful
/// line, and a short cooldown after a line fails repeatedly.
class PlaybackRecoveryMemory {
  static const preferredLinesKey = 'playbackRecoveryPreferredLines';
  static const recentLinesKey = 'playbackRecoveryRecentLines';
  static const lineHealthKey = 'playbackRecoveryLineHealth';
  static const failureThreshold = 2;
  static const failureCooldown = Duration(minutes: 10);

  final SharedPreferences prefs;
  final DateTime Function() clock;
  PlaybackRecoveryMemory(this.prefs, {DateTime Function()? clock})
    : clock = clock ?? DateTime.now;

  String _filmKey(String source, String filmId) => jsonEncode([source, filmId]);

  String _healthKey(String source, String filmId, String lineKey) =>
      jsonEncode([source, filmId, lineKey]);

  Map<String, String> _readStrings(String key) {
    final raw = prefs.getString(key);
    if (raw == null) return {};
    try {
      final value = jsonDecode(raw);
      if (value is! Map) return {};
      return {
        for (final entry in value.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  Map<String, Map<String, Object?>> _readHealth() {
    final raw = prefs.getString(lineHealthKey);
    if (raw == null) return {};
    try {
      final value = jsonDecode(raw);
      if (value is! Map) return {};
      return {
        for (final entry in value.entries)
          if (entry.key is String && entry.value is Map)
            entry.key as String: Map<String, Object?>.from(entry.value as Map),
      };
    } catch (_) {
      return {};
    }
  }

  String? preferredLineKey(String source, String filmId) =>
      _readStrings(preferredLinesKey)[_filmKey(source, filmId)];

  String? recentLineKey(String source, String filmId) =>
      _readStrings(recentLinesKey)[_filmKey(source, filmId)];

  Future<void> preferLine(String source, String filmId, String lineKey) async {
    final values = _readStrings(preferredLinesKey);
    values[_filmKey(source, filmId)] = lineKey;
    await prefs.setString(preferredLinesKey, jsonEncode(values));
  }

  Future<void> clearPreferredLine(String source, String filmId) async {
    final values = _readStrings(preferredLinesKey);
    values.remove(_filmKey(source, filmId));
    await prefs.setString(preferredLinesKey, jsonEncode(values));
  }

  /// Remembers the last successful line and clears its failure cooldown.
  Future<void> recordSuccess(
    String source,
    String filmId,
    String lineKey,
  ) async {
    final recent = _readStrings(recentLinesKey);
    recent[_filmKey(source, filmId)] = lineKey;
    await prefs.setString(recentLinesKey, jsonEncode(recent));
    final health = _readHealth();
    if (health.remove(_healthKey(source, filmId, lineKey)) != null) {
      await prefs.setString(lineHealthKey, jsonEncode(health));
    }
  }

  bool isCoolingDown(
    String source,
    String filmId,
    String lineKey, {
    DateTime? now,
  }) {
    final value = _readHealth()[_healthKey(source, filmId, lineKey)];
    if (value == null) return false;
    final failures = value['failures'];
    final last = value['last'];
    if (failures is! int || last is! int || failures < failureThreshold) {
      return false;
    }
    final elapsed = (now ?? clock()).millisecondsSinceEpoch - last;
    return elapsed >= 0 && elapsed < failureCooldown.inMilliseconds;
  }

  Future<void> recordLineFailure(
    String source,
    String filmId,
    String lineKey, {
    DateTime? now,
  }) async {
    final health = _readHealth();
    final key = _healthKey(source, filmId, lineKey);
    final current = health[key];
    final at = (now ?? clock()).millisecondsSinceEpoch;
    var failures = 1;
    if (current != null) {
      final previous = current['failures'];
      final last = current['last'];
      if (previous is int && last is int && at - last >= 0 &&
          at - last < failureCooldown.inMilliseconds) {
        failures = previous + 1;
      }
    }
    health[key] = {'failures': failures, 'last': at};
    await prefs.setString(lineHealthKey, jsonEncode(health));
  }
}
