// AGP 9 compiles Kotlin on its own; only the Compose compiler plugin is added, at the Kotlin version.
plugins {
    alias(libs.plugins.android.application) apply false
    alias(libs.plugins.kotlin.compose) apply false
}
