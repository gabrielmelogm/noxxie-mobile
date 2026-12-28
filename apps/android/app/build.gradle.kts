plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

// A assinatura de publicação vem de variáveis de ambiente (no CI, dos segredos): a chave
// nunca entra no repositório. Sem elas, o build de release sai sem assinatura.
fun env(name: String) = providers.environmentVariable(name).orNull?.ifBlank { null }
val keystore = env("NOXXIE_KEYSTORE")

android {
    namespace = "dev.noxxie.android"
    compileSdk { version = release(37) { minorApiLevel = 1 } }
    defaultConfig {
        applicationId = "dev.noxxie.android"
        minSdk = 26
        targetSdk = 36
        // O Google Play exige um número maior a cada envio; no CI é o número da execução.
        versionCode = env("NOXXIE_VERSION_CODE")?.toInt() ?: 1
        versionName = env("NOXXIE_VERSION_NAME") ?: "0.1.0"
    }
    signingConfigs {
        if (keystore != null) create("release") {
            storeFile = file(keystore)
            storePassword = env("NOXXIE_KEYSTORE_PASSWORD")
            keyAlias = env("NOXXIE_KEY_ALIAS")
            keyPassword = env("NOXXIE_KEY_PASSWORD") ?: storePassword
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures { compose = true }
}

kotlin {
    compilerOptions {
        freeCompilerArgs.addAll(
            "-opt-in=androidx.compose.material3.ExperimentalMaterial3Api",
            "-opt-in=androidx.compose.foundation.ExperimentalFoundationApi",
            "-opt-in=androidx.compose.foundation.layout.ExperimentalLayoutApi",
        )
    }
}

dependencies {
    implementation(project(":api"))
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.material3)
    implementation(libs.compose.icons)
    implementation(libs.navigation.compose)
    implementation(libs.activity.compose)
    implementation(libs.browser)
    implementation(libs.splashscreen)
    implementation(libs.emojipicker)
    implementation(libs.coil.compose)
    implementation(libs.coil.okhttp)
    implementation(libs.coil.gif)
    implementation(libs.media3.exoplayer)
    implementation(libs.media3.ui)
    implementation(libs.webrtc)
    implementation(libs.segmentation)
    implementation(libs.firebase.messaging)
    debugImplementation(libs.compose.tooling)
}
