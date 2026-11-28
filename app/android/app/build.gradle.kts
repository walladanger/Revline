import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing. One permanent key signs every Revline APK, so a new version installs over the
// old one and the app keeps its data (Android refuses an update signed with a different key).
// The key is never in the repo. It comes from, in this order:
//   CI  environment: REVLINE_KEYSTORE (file path), REVLINE_KEYSTORE_PASSWORD, REVLINE_KEY_ALIAS,
//       REVLINE_KEY_PASSWORD (the Builds workflow fills these from the repo's secrets)
//   PC  android/key.properties: storeFile, storePassword, keyAlias, keyPassword
//       (written by tools/make-signing-key.ps1; git-ignored)
// With neither, a release build falls back to the debug key and says so, unless
// REVLINE_REQUIRE_RELEASE_KEY=true (set by the Builds workflow whenever the key secrets exist),
// which stops the build instead.
val signingProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

// Trimmed: a secret pasted or piped in may carry a trailing newline. The key script only allows
// passwords without spaces at either end, so trimming never changes a real password.
fun signingValue(env: String, prop: String): String? =
    System.getenv(env)?.trim()?.takeIf { it.isNotEmpty() }
        ?: signingProps.getProperty(prop)?.trim()?.takeIf { it.isNotEmpty() }

val releaseStoreFile = signingValue("REVLINE_KEYSTORE", "storeFile")
val releaseStorePassword = signingValue("REVLINE_KEYSTORE_PASSWORD", "storePassword")
val releaseKeyAlias = signingValue("REVLINE_KEY_ALIAS", "keyAlias")
val releaseKeyPassword = signingValue("REVLINE_KEY_PASSWORD", "keyPassword")
val missingSigning = listOf(
    "keystore file" to releaseStoreFile,
    "keystore password" to releaseStorePassword,
    "key alias" to releaseKeyAlias,
    "key password" to releaseKeyPassword,
).filter { it.second == null }.map { it.first }
val hasReleaseKey = missingSigning.isEmpty()
val requireReleaseKey = System.getenv("REVLINE_REQUIRE_RELEASE_KEY") == "true"

android {
    namespace = "com.revline.revline"
    // API 37 is required by flutter_local_notifications 23 / androidx.core 1.19 (compile only;
    // targetSdk and minSdk are unchanged).
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Required by flutter_local_notifications.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.revline.revline"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                val ks = file(releaseStoreFile!!)
                if (!ks.isFile) {
                    throw GradleException("Revline release keystore not found: ${ks.path}")
                }
                storeFile = ks
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = when {
                hasReleaseKey -> signingConfigs.getByName("release")
                requireReleaseKey -> throw GradleException(
                    "REVLINE_REQUIRE_RELEASE_KEY is set but the release key is incomplete " +
                        "(missing: ${missingSigning.joinToString()}). Run tools/make-signing-key.ps1 " +
                        "on the PC; it sets the repo secrets the Builds workflow reads."
                )
                else -> {
                    logger.warn(
                        "Revline: no release key (missing: ${missingSigning.joinToString()}); release " +
                            "build signed with the DEBUG key. It will not install over a properly signed Revline."
                    )
                    signingConfigs.getByName("debug")
                }
            }
        }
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // USB OTG serial drivers: FTDI, CH340, CP210x, PL2303, CDC-ACM (MIT licence).
    implementation("com.github.mik3y:usb-serial-for-android:v3.9.0")
}
