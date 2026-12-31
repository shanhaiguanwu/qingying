import 'package:integration_test/integration_test.dart';

import 'line_probe_acceptance_test.dart' as line_probe_acceptance;
import 'line_probe_android_test.dart' as line_probe_android;
import 'playback_recovery_center_test.dart' as recovery_center;
import 'source_recovery_test.dart' as source_recovery;
import 'video_quality_test.dart' as video_quality;

/// Single-APK runner for physical Android device sign-off so OEMs that prompt
/// on every USB install (e.g. HyperOS/MIUI) only require one confirmation.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  line_probe_android.main();
  video_quality.runVideoQualityTests();
  recovery_center.main();
  source_recovery.main();
  line_probe_acceptance.main();
}
