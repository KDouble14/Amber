plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.kdouble14.amber"
    // ultralytics_yolo 与 google_mlkit_text_recognition 都要求 compileSdk 36
    compileSdk = 36
    // ultralytics_yolo 默认 NDK r28（16KB page size）
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.kdouble14.amber"
        // YOLO 插件（LiteRT）要求 minSdk 24；ML Kit common 18.11+ 要求 23
        minSdk = 24
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // 个人自装：先用 debug 签名打 release 包；要正式签名时改成自己的 keystore
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    packaging {
        jniLibs {
            // LiteRT / ML Kit 的 .so 保持默认压缩方式即可
            useLegacyPackaging = false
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
    // EXIF 读取（含 InputStream / FileDescriptor 两种构造）
    implementation("androidx.exifinterface:exifinterface:1.3.7")

    // google_mlkit_text_recognition 对中文等非拉丁脚本只声明了 compileOnly，
    // 宿主必须显式引入中文模型（随 APK 打包、离线可用、不依赖 Google Play 服务）
    implementation("com.google.mlkit:text-recognition-chinese:16.0.1")
    // 端上语义（M4）：Chinese-CLIP 文字塔 ONNX 推理；AAR 带 arm64-v8a / armeabi-v7a / x86_64
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.22.0")
}
