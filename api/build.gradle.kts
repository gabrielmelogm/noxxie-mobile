import org.jetbrains.kotlin.gradle.dsl.JvmTarget

// Kotlin puro, sem Android: os testes rodam na JVM e o app só depende deste módulo.
plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
}

kotlin { compilerOptions { jvmTarget = JvmTarget.JVM_17 } }
java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

dependencies {
    api(libs.serialization.json)
    api(libs.coroutines.core)
    api(libs.okhttp)
    testImplementation(kotlin("test"))
    testImplementation(libs.mockwebserver)
}

tasks.test { useJUnitPlatform() }
