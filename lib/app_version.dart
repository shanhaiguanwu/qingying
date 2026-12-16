/// Fallback values for the current app version. Keep them aligned with
/// `version:` in `pubspec.yaml`.
///
/// Android startup replaces these with the installed package's `PackageInfo`,
/// so `--build-name` / `--build-number` builds still compare against the
/// version the device actually has. The versionCode and GitHub Release build
/// number use the same value; tests guard against drift in the defaults.
const appVersionName = '1.1.0';
const appVersionCode = 21;
