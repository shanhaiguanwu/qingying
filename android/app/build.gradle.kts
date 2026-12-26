import java.util.Properties
import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Android releases are versioned separately from the Windows installer. The
// in-app updater compares PackageManager's versionCode with the release tag.
// Keep version.properties in sync with lib/app_version.dart (checked by tests).
val androidVersionFile = rootProject.file("version.properties")
require(androidVersionFile.isFile) { "Missing android/version.properties" }
val androidVersion = Properties().apply {
    androidVersionFile.inputStream().use { load(it) }
}
val qingyingVersionName = providers.gradleProperty("qingyingVersionName")
    .orElse(androidVersion.getProperty("VERSION_NAME"))
    .get()
val qingyingVersionCode = providers.gradleProperty("qingyingVersionCode")
    .orElse(androidVersion.getProperty("VERSION_CODE"))
    .get()
    .toIntOrNull()
    ?: throw GradleException("Android VERSION_CODE must be an integer")
require(Regex("""\d{1,6}\.\d{1,6}\.\d{1,6}""").matches(qingyingVersionName)) {
    "Android VERSION_NAME must use major.minor.patch"
}
require(qingyingVersionCode in 1..999_999_999) {
    "Android VERSION_CODE must be between 1 and 999999999"
}
// Flutter adds 1000 * ABI to split-per-abi versionCodes. Release tags use the
// universal build number, so a split build would compare against the wrong
// installed version and could never install a later universal APK.
if (providers.gradleProperty("split-per-abi").orNull?.toBoolean() == true) {
    throw GradleException(
        "清影应用内更新只支持 universal APK：请运行 flutter build apk --release，不要使用 --split-per-abi。"
    )
}

val localSigning = Properties()
val signingRoot = providers.gradleProperty("qingyingSigningRoot")
    .orElse(providers.gradleProperty("QINGYINGSIGNINGROOT"))
    .map { rootProject.file(it) }.getOrElse(rootProject.file(".."))
val localSigningFile = signingRoot.resolve(".local/release-signing.properties")
if (signingRoot != rootProject.file("..")) {
    require(localSigningFile.isFile) { "Missing release signing configuration" }
}
if (localSigningFile.isFile) localSigningFile.inputStream().use { localSigning.load(it) }
// Never silently fall back to the Android debug keystore for release builds.
// Local debugging without the release keystore must opt in explicitly via
// -PallowDebugReleaseSigning=true.
val allowDebugReleaseSigning = providers.gradleProperty("allowDebugReleaseSigning")
    .orNull?.toBoolean() == true
// Opt-in side-by-side builds for reviewing UI without replacing an installation
// signed with a release key that is unavailable on this machine.
val layoutPreview = providers.gradleProperty("qingyingLayoutPreview")
    .orElse(providers.gradleProperty("QINGYINGLAYOUTPREVIEW"))
    .orNull == "true"

android {
    namespace = "app.qingying.qingying"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.qingying.qingying"
        if (layoutPreview) applicationIdSuffix = ".layoutpreview"
        manifestPlaceholders["appLabel"] = if (layoutPreview) "清影·布局预览" else "清影"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Deliberately not flutter.versionCode/flutter.versionName: pubspec.yaml
        // stays on the Windows version. Local release fixtures may override with
        // --android-project-arg=qingyingVersionName=X.Y.Z (and VersionCode=B).
        versionCode = qingyingVersionCode
        versionName = qingyingVersionName
    }

    signingConfigs {
        if (localSigningFile.isFile) {
            create("localRelease") {
                storeFile = signingRoot.resolve(localSigning.getProperty("storeFile"))
                storePassword = localSigning.getProperty("storePassword")
                keyAlias = localSigning.getProperty("keyAlias")
                keyPassword = localSigning.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = when {
                localSigningFile.isFile -> signingConfigs.getByName("localRelease")
                allowDebugReleaseSigning -> signingConfigs.getByName("debug")
                else -> null
            }
        }
    }
}

gradle.taskGraph.whenReady {
    val runningRelease = allTasks.any { task ->
        task.project == project && task.name.contains("Release", ignoreCase = true)
    }
    if (runningRelease && !localSigningFile.isFile && !allowDebugReleaseSigning) {
        throw GradleException(
            "缺少正式签名配置 .local/release-signing.properties：正式 Release 构建禁止静默回退 debug 签名。" +
                "请按 AGENTS.md 恢复正式签名配置与密钥，或仅在本地调试时显式传入 -PallowDebugReleaseSigning=true。"
        )
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
