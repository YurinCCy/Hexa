import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val includeOfflineModel = providers.gradleProperty("hexaIncludeOfflineModel")
    .orElse(providers.environmentVariable("HEXA_INCLUDE_OFFLINE_MODEL"))
    .map(String::toBooleanStrict)
    .getOrElse(true)
val offlineModelAssets = providers.gradleProperty("hexaOfflineModelDir")
    .orElse(providers.environmentVariable("HEXA_OFFLINE_MODEL_DIR"))
    .map { file(it) }
    .getOrElse(rootProject.file("../local-model-assets"))
val releaseSigningFile = rootProject.file("key.properties")
val releaseSigning = Properties().apply {
    if (releaseSigningFile.isFile) {
        releaseSigningFile.inputStream().use(::load)
    }
}

android {
    namespace = "dev.hexa.hexa"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.hexa.hexa"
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
        create("release") {
            keyAlias = releaseSigning.getProperty("keyAlias")
            keyPassword = releaseSigning.getProperty("keyPassword")
            storePassword = releaseSigning.getProperty("storePassword")
            storeFile = releaseSigning.getProperty("storeFile")?.let { rootProject.file(it) }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            proguardFiles("proguard-rules.pro")
        }
    }

    if (includeOfflineModel) {
        sourceSets.getByName("main").assets.srcDir(offlineModelAssets)
        androidResources.noCompress += "onnx"
    }
}

if (includeOfflineModel) {
    val modelFiles = listOf("encoder.onnx", "decoder.onnx", "tokens.json", "NOTICE.txt")
        .map { offlineModelAssets.resolve("ocsr/$it") }
    val verifyOfflineModelAssets = tasks.register("verifyOfflineModelAssets") {
        doLast {
            val missing = modelFiles.filterNot { it.isFile && it.length() > 0 }
            if (missing.isNotEmpty()) {
                throw GradleException(
                    "Missing offline model assets: ${missing.joinToString()}. " +
                        "Export the pinned model as described in README.md, " +
                        "or set HEXA_INCLUDE_OFFLINE_MODEL=false for a build without recognition.",
                )
            }
        }
    }
    tasks.matching { it.name == "preBuild" }.configureEach {
        dependsOn(verifyOfflineModelAssets)
    }
}

dependencies {
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.22.0")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
