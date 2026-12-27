# Bundled Third-Party Components

This document lists the major third-party runtime libraries and packages bundled into Yomihime-native Windows releases, along with their versions and licenses. Top-level upstream project licenses are also included in `THIRD_PARTY_LICENSES/` (`Komikku-Apache-2.0.txt`, `PicaComic-MIT.txt`, `Suwayomi-Server-MPL-2.0.txt`).

## Embedded Java Runtime (`plugins-jvm/jre/`)

- **Eclipse Temurin 21 JRE** (custom `jlink` image built in CI from `actions/setup-java` with `distribution: temurin`): licensed under **GPL-2.0 with Classpath Exception**.
- Complete upstream JRE legal notices and per-module license files are bundled at `plugins-jvm/jre/legal/`.
- **Non-Temurin local builds**: Local developer bundles created with a non-Temurin JDK (such as Oracle JDK) are strictly for **local preview only** and **must NOT be publicly redistributed**.

## Bundled JVM Extension Runtime Libraries (`plugins-jvm/lib/`)

Versions are pinned in `backend/gradle/libs.versions.toml` and assembled by `:reader-runtime:installDist`.

| Component | Artifact / Coordinate | Version | License | Notes |
| --- | --- | --- | --- | --- |
| Kotlin Standard Library & Reflection | `org.jetbrains.kotlin:kotlin-stdlib-jdk8`, `kotlin-reflect` | `2.4.21` | Apache-2.0 | Core Kotlin runtime |
| Kotlinx Coroutines | `org.jetbrains.kotlinx:kotlinx-coroutines-core`, `kotlinx-coroutines-jdk8` | `1.11.0` | Apache-2.0 | Async runtime |
| Kotlinx Serialization | `org.jetbrains.kotlinx:kotlinx-serialization-json`, `kotlinx-serialization-json-okio`, `kotlinx-serialization-protobuf` | `1.13.0` | Apache-2.0 | JSON / Protobuf serialization |
| OkHttp | `com.squareup.okhttp3:okhttp`, `logging-interceptor`, `okhttp-dnsoverhttps`, `okhttp-brotli`, `okhttp-zstd` | `5.5.1` | Apache-2.0 | HTTP client for extensions |
| Okio | `com.squareup.okio:okio` | `3.18.2` | Apache-2.0 | I/O library for OkHttp/serialization |
| Jsoup | `org.jsoup:jsoup` | `1.24.1` | MIT | HTML parsing for extensions |
| dex2jar | `de.femtopedia.dex2jar:dex-translator`, `dex-tools` | `2.4.39` | Apache-2.0 | DEX-to-JAR translation for APK extensions |
| SLF4J | `org.slf4j:slf4j-api` | `2.0.20` | MIT | Logging facade |
| Logback | `ch.qos.logback:logback-classic` | `1.6.8` | EPL-1.0 / LGPL-2.1 | Logging backend |
| GraalJS / Polyglot | `org.graalvm.polyglot:polyglot`, `js-community` | `25.6.5.1` | UPL-1.0 / MIT | JS engine substitute for `duktape-android`/`quickjs` |
| ICU4J | `com.ibm.icu:icu4j` | `79.1` | Unicode-3.0 | Internationalization & date formatting |
| TwelveMonkeys ImageIO | `com.twelvemonkeys.common:*`, `com.twelvemonkeys.imageio:*` | `3.15.3` | BSD-3-Clause | JPEG / WebP ImageIO plugins |
| JCEF | `org.jetbrains.intellij.deps.jcef:jcef` | `144.0.15-g72717cf-chromium-144.0.7559.172-api-1.21-262-b37` | BSD-3-Clause | Included via `libs.bundles.shared` |
| Suwayomi Android Stubs | `com.github.Suwayomi:android-jar` | `1.0.0` | Apache-2.0 | Android API stub classes (`AndroidCompat`) |
| Android `apksig` | `com.android.tools.build:apksig` | `9.5.3` | Apache-2.0 | Bundled in `plugins-jvm/lib/` via `reader-runtime` (`implementation(libs.apksig)`); used for APK v1/v2/v3/v3.1 signature verification |
| Bouncy Castle Provider | `org.bouncycastle:bcprov-jdk18on` | `1.87` | Bouncy Castle Licence (MIT-equivalent) | Bundled in `plugins-jvm/lib/` via `reader-runtime` (`implementation(libs.bouncycastle)`); JCA/JCE crypto provider (e.g. `AES/CBC/PKCS7Padding`) for extensions |
| Apache Commons Compress | `org.apache.commons:commons-compress` | `1.28.0` | Apache-2.0 | Bundled in `plugins-jvm/lib/` via `reader-runtime` (`implementation(libs.commonscompress)`); archive and compression handling |

## Flutter / Dart Native & Desktop Packages

Resolved versions are recorded in `frontend_flutter/pubspec.lock`.

| Package | Version / Revision | License | Notes |
| --- | --- | --- | --- |
| `sqlite3` | `2.1.0` | MIT | Dart FFI bindings for SQLite |
| `sqlite3_flutter_libs` | `0.5.42` | MIT (wrapper) / Public Domain (SQLite) | Bundles native `sqlite3` library |
| `flutter_inappwebview` | git `venera-app/flutter_inappwebview` @ `3ef899b` | Apache-2.0 | Windows WebView2 integration (uses system Microsoft Edge WebView2 Runtime) |
| `flutter_avif` | `1.0.1` | MIT (plugin) / BSD-2-Clause (`libavif`/`dav1d`) | Native AVIF decoding |
| `archive` | `3.6.1` | MIT | ZIP / archive handling |
| `crypto` | `3.0.5` | BSD-3-Clause | Cryptographic hashing |
| `ffi` | `2.2.0` | BSD-3-Clause | Dart C FFI utilities |
| `win32` | `5.15.0` | BSD-3-Clause | Win32 API bindings (transitive dependency) |
| `pdf` | `3.11.1` | Apache-2.0 | PDF generation for chapter export |
| `url_launcher` | `6.3.0` | BSD-3-Clause | Opening external URLs (OAuth authorization and source pages) |
| `material_ui` | `1.14.0` | BSD-3-Clause | Material Design UI library (migrated from `flutter/material.dart`) |
| `cupertino_ui` | `1.1.8` | BSD-3-Clause | Cupertino Design UI library (migrated from `flutter/cupertino.dart`) |
