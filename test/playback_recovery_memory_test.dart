import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/playback_recovery_memory.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;
  late DateTime now;
  late PlaybackRecoveryMemory memory;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 12, 21, 23);
    memory = PlaybackRecoveryMemory(prefs, clock: () => now);
  });

  test('本片线路偏好与最近成功线路按片源和影片隔离并持久化', () async {
    await memory.preferLine('source-a', 'film', 'line-a');
    await memory.recordSuccess('source-a', 'film', 'line-b');
    await memory.preferLine('source-b', 'film', 'line-c');

    final restored = PlaybackRecoveryMemory(prefs);
    expect(restored.preferredLineKey('source-a', 'film'), 'line-a');
    expect(restored.recentLineKey('source-a', 'film'), 'line-b');
    expect(restored.preferredLineKey('source-b', 'film'), 'line-c');
    expect(restored.recentLineKey('source-b', 'film'), isNull);

    await memory.clearPreferredLine('source-a', 'film');
    expect(memory.preferredLineKey('source-a', 'film'), isNull);
    expect(memory.recentLineKey('source-a', 'film'), 'line-b');
  });

  test('连续两次失败进入短期冷却，成功会清除健康记录', () async {
    expect(memory.isCoolingDown('source', 'film', 'line'), isFalse);
    await memory.recordLineFailure('source', 'film', 'line');
    expect(memory.isCoolingDown('source', 'film', 'line'), isFalse);
    now = now.add(const Duration(seconds: 2));
    await memory.recordLineFailure('source', 'film', 'line');
    expect(memory.isCoolingDown('source', 'film', 'line'), isTrue);
    expect(
      memory.isCoolingDown(
        'source',
        'film',
        'line',
        now: now.add(PlaybackRecoveryMemory.failureCooldown),
      ),
      isFalse,
    );

    await memory.recordSuccess('source', 'film', 'line');
    expect(memory.isCoolingDown('source', 'film', 'line'), isFalse);
    expect(memory.recentLineKey('source', 'film'), 'line');
  });

  test('过期后的再次失败重新从一次开始，损坏数据安全回退', () async {
    await memory.recordLineFailure('source', 'film', 'line');
    await memory.recordLineFailure('source', 'film', 'line');
    expect(memory.isCoolingDown('source', 'film', 'line'), isTrue);
    now = now.add(PlaybackRecoveryMemory.failureCooldown);
    await memory.recordLineFailure('source', 'film', 'line');
    expect(memory.isCoolingDown('source', 'film', 'line'), isFalse);
    now = now.add(const Duration(seconds: 1));
    await memory.recordLineFailure('source', 'film', 'line');
    expect(memory.isCoolingDown('source', 'film', 'line'), isTrue);

    await prefs.setString(PlaybackRecoveryMemory.preferredLinesKey, '{bad');
    await prefs.setString(PlaybackRecoveryMemory.lineHealthKey, '[]');
    expect(memory.preferredLineKey('source', 'film'), isNull);
    expect(memory.recentLineKey('source', 'film'), isNull);
    expect(memory.isCoolingDown('source', 'film', 'line'), isFalse);
  });
}
