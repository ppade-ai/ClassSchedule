import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 发布签名：key.properties 不入库（android/.gitignore 已忽略），
// 里面指向仓库外的 keystore。
//
// ★ 正式包**绝不能**在没有 key.properties 时静默退回 debug 签名：
//   签名一变，已安装用户就装不上更新（INSTALL_FAILED_UPDATE_INCOMPATIBLE），
//   唯一出路是卸载重装 —— 本地课表随之全部清空。以前这里静默回退，
//   任何一台干净机器 `flutter build apk --release` 都会产出一个"看起来是正式版"
//   的错签名包，所以现在改成**直接失败**，只留一个显式逃生门：
//     flutter build apk --release -PallowDebugSigning=true
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        FileInputStream(keystorePropertiesFile).use { load(it) }
    }
}

/** 本次调用是否在构建 release/profile 包（debug 构建不受签名约束） */
val isReleaseBuild = gradle.startParameter.taskNames.any {
    val t = it.lowercase()
    t.contains("release") || t.contains("profile")
}

/** 显式允许用 debug 签名（本地着玩/没有 keystore 的贡献者） */
val allowDebugSigning =
    (System.getenv("KEBIAO_ALLOW_DEBUG_SIGNING") ?: "").equals("true", ignoreCase = true) ||
        (project.findProperty("allowDebugSigning") as String?)?.equals("true", ignoreCase = true) == true

if (isReleaseBuild && !keystorePropertiesFile.exists() && !allowDebugSigning) {
    throw GradleException(
        """
        |缺少 android/key.properties（发布签名），已中止构建。
        |
        |正规发布必须用固定 keystore 签名：换签名会让已安装用户无法覆盖升级，
        |只能卸载重装，本地课表会被清空。
        |
        |如果你只是本地构建着玩，请显式声明：
        |  flutter build apk --release -PallowDebugSigning=true
        |（或改用 flutter build apk --debug）
        """.trimMargin()
    )
}

android {
    namespace = "com.kebiao.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    // 兼容性修复（2026-08-17）：默认 extractNativeLibs=false 在部分华为/鸿蒙 ROM
    // 上导致 native 库不落地 → 启动秒退。改为传统打包（so 落地解压）。
    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // 课表 App 固定包名
        applicationId = "com.kebiao.app"
        // 最低支持 Android 8.0 (API 26) —— v1.5 已确认
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // 有 key.properties 就用正式签名；没有则只在**显式声明**时退回 debug 签名
            // （见文件顶部：默认直接失败，避免发出无法覆盖安装的包）。
            // 换签名会让已安装用户无法覆盖升级（必须卸载，课表会清空），一经启用不得再改。
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                logger.warn(
                    "⚠️  正在用 debug 签名构建 release 包（-PallowDebugSigning=true）：" +
                        "该产物不能覆盖安装正式版，只能自己装着玩。"
                )
                signingConfig = signingConfigs.getByName("debug")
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
