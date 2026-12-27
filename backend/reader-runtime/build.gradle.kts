plugins {
    application
    id(libs.plugins.kotlin.jvm.get().pluginId)
    id(libs.plugins.kotlin.serialization.get().pluginId)
}

// Compile the extension ABI and Android shims only. No server project dependency.
dependencies {
    implementation(projects.androidCompat)
    implementation(projects.androidCompat.config)
    compileOnly(libs.android.stubs)
    testCompileOnly(libs.android.stubs)
    testImplementation(libs.bundles.sharedTest)
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
    implementation(libs.bundles.shared)
    implementation(libs.bundles.okhttp)
    implementation(libs.okio)
    implementation(libs.injekt)
    implementation(libs.serialization.xml.core)
    implementation(libs.serialization.xml)
    implementation(libs.asm)
    implementation(libs.sort)
    implementation(libs.commonscompress)
    implementation(libs.apksig)
    implementation(libs.bouncycastle)
}
application { mainClass.set("yomihime.WorkerKt") }
tasks.register<Jar>("fixtureJar") {
    archiveFileName.set("fixture.jar")
    from(sourceSets.test.get().output)
    exclude("yomihime/**")
}
kotlin.sourceSets.main { kotlin.srcDir("../extension-api/src/main/kotlin") }

tasks.test { useJUnitPlatform() }
