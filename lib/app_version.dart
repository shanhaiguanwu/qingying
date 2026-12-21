/// Default for the Windows package and tests. Keep them aligned with
/// `version:` in `pubspec.yaml`. Android is versioned independently so its
/// updater releases do not change the Windows executable metadata or installer.
const appVersionName = '1.1.0';
const appVersionCode = 31;

/// Compile-time fallback for Android before `PackageManager` reports the
/// installed package at startup. Keep these aligned with
/// `android/version.properties`; tests guard against drift.
const androidAppVersionName = '1.1.0';
const androidAppVersionCode = 36;
