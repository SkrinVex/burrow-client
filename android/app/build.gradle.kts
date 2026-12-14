import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.skrinvex.burrow"
    // flutter_local_notifications собирается против Android 17 (API 37).
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Нужно плагину уведомлений (java.time на старых Android).
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.skrinvex.burrow"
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

    // Ключ подписи релиза: из переменных окружения (CI, секреты репозитория) или из
    // android/key.properties (локально; файл в git не попадает). Нет ключа — релизная
    // сборка подписывается отладочным, чтобы `flutter run --release` работал.
    val keyProps = Properties().apply {
        val f = rootProject.file("key.properties")
        if (f.exists()) f.inputStream().use { load(it) }
    }
    fun signing(env: String, prop: String): String? =
        System.getenv(env)?.takeIf { it.isNotEmpty() } ?: keyProps.getProperty(prop)
    val storePath = signing("BURROW_KEYSTORE", "storeFile")

    signingConfigs {
        if (storePath != null) {
            create("release") {
                storeFile = file(storePath)
                storePassword = signing("BURROW_KEYSTORE_PASSWORD", "storePassword")
                keyAlias = signing("BURROW_KEY_ALIAS", "keyAlias")
                keyPassword = signing("BURROW_KEY_PASSWORD", "keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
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
    // Пуши FCM. Без google-services.json Firebase просто не включается,
    // и приложение работает через UnifiedPush.
    implementation(platform("com.google.firebase:firebase-bom:35.3.0"))
    implementation("com.google.firebase:firebase-messaging")
    implementation("androidx.media3:media3-exoplayer:1.9.2")
    implementation("androidx.camera:camera-core:1.6.1")
    implementation("androidx.camera:camera-camera2:1.6.1")
    implementation("androidx.camera:camera-lifecycle:1.6.1")
    implementation("androidx.camera:camera-video:1.6.1")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

// UnifiedPush тянет tink (JVM), защищённое хранилище — tink-android: классы одни и те же.
// Оставляем одну библиотеку — Android-сборку новой версии.
configurations.all {
    resolutionStrategy.dependencySubstitution {
        substitute(module("com.google.crypto.tink:tink"))
            .using(module("com.google.crypto.tink:tink-android:1.24.0"))
    }
}

// google-services.json кладётся в android/app/ (в git его нет — см. README).
// Нет файла — сборка без FCM.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}
