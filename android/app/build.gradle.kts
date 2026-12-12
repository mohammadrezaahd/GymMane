import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("coahos-signing.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}
val unsignedCandidate = System.getenv("COAHOS_UNSIGNED_CANDIDATE") == "1"
val signingReady = keystorePropertiesFile.exists() &&
    listOf("keyAlias", "keyPassword", "storeFile", "storePassword").all { !keystoreProperties.getProperty(it).isNullOrBlank() } &&
    keystoreProperties.getProperty("storeFile")?.let { file(it).isFile } == true

android {
    namespace = "com.gymmane.app"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // Permanent product identity. Keep namespace for existing native bridge class names.
        applicationId = "com.mohammadrezaahd.coahos"
        minSdk = 24
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }

    if (signingReady && !unsignedCandidate) {
        signingConfigs {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = keystoreProperties["storeFile"]?.let { file(it) }
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // Never distribute an APK signed by Flutter's debug certificate.
            signingConfig = if (signingReady && !unsignedCandidate) signingConfigs.getByName("release") else null
        }
    }
}

// Every distribution format uses the same monotonically increasing versionCode.
gradle.taskGraph.whenReady {
    if (allTasks.any { it.project == project && it.name.contains("Release", ignoreCase = true) } &&
        !signingReady && !unsignedCandidate) {
        throw GradleException("coahOS release signing is required. Configure android/coahos-signing.properties. Unsigned CI candidates must explicitly set COAHOS_UNSIGNED_CANDIDATE=1.")
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation("androidx.wear.tiles:tiles:1.4.1")
    implementation("androidx.wear:wear-ongoing:1.0.0")
    implementation("androidx.wear.protolayout:protolayout:1.2.1")
    implementation("androidx.wear.watchface:watchface-complications-data-source:1.2.1")
    implementation("androidx.concurrent:concurrent-futures:1.2.0")
    implementation("com.google.guava:guava:33.3.1-android")
}

flutter {
    source = "../.."
}
