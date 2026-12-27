package yomihime

import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import java.io.FileOutputStream
import java.nio.file.Files
import java.util.Base64
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class InspectMetaTest {
    private val validPng = Base64.getDecoder().decode(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==",
    )

    private val validWebp = byteArrayOf(
        0x52, 0x49, 0x46, 0x46,
        0x14, 0x00, 0x00, 0x00,
        0x57, 0x45, 0x42, 0x50,
        0x56, 0x50, 0x38, 0x20,
        0x08, 0x00, 0x00, 0x00,
    )

    @Test
    fun extractsMetadataAndPngIconFromJar() {
        val jar = Files.createTempFile("yomihime-meta-", ".jar").toFile()
        try {
            val manifest = """
                <?xml version="1.0" encoding="utf-8"?>
                <manifest xmlns:android="http://schemas.android.com/apk/res/android"
                    package="eu.kanade.tachiyomi.extension.zh.sampleext"
                    android:versionCode="42"
                    android:versionName="1.4.42">
                    <uses-feature android:name="tachiyomi.extension" />
                    <application android:label="Tachiyomi: Sample Ext">
                        <meta-data android:name="tachiyomi.extension.class" android:value=".SampleExt" />
                        <meta-data android:name="tachiyomi.extension.nsfw" android:value="1" />
                    </application>
                </manifest>
            """.trimIndent()
            ZipOutputStream(FileOutputStream(jar)).use { zos ->
                zos.putNextEntry(ZipEntry("AndroidManifest.xml"))
                zos.write(manifest.toByteArray(Charsets.UTF_8))
                zos.closeEntry()
                zos.putNextEntry(ZipEntry("res/mipmap-xxxhdpi-v4/ic_launcher.png"))
                zos.write(validPng)
                zos.closeEntry()
            }

            val meta = inspectMeta(jar)
            assertEquals("eu.kanade.tachiyomi.extension.zh.sampleext", meta["pkg"]!!.jsonPrimitive.content)
            assertEquals("Sample Ext", meta["name"]!!.jsonPrimitive.content)
            assertEquals("1.4.42", meta["version"]!!.jsonPrimitive.content)
            assertEquals(42L, meta["code"]!!.jsonPrimitive.long)
            assertEquals("zh", meta["lang"]!!.jsonPrimitive.content)
            assertEquals(true, meta["nsfw"]!!.jsonPrimitive.boolean)
            assertEquals(true, meta["hasExtensionFeature"]!!.jsonPrimitive.boolean)
            val icon = Base64.getDecoder().decode(meta["iconBase64"]!!.jsonPrimitive.content)
            assertTrue(icon.contentEquals(validPng))
        } finally {
            jar.delete()
        }
    }

    @Test
    fun extractsWebpIconAndPrefersHigherDensity() {
        val jar = Files.createTempFile("yomihime-meta-webp-", ".jar").toFile()
        try {
            val manifest = """
                <?xml version="1.0" encoding="utf-8"?>
                <manifest xmlns:android="http://schemas.android.com/apk/res/android"
                    package="eu.kanade.tachiyomi.extension.en.webpext"
                    android:versionCode="7"
                    android:versionName="1.5.7">
                    <uses-feature android:name="tachiyomi.extension" />
                    <application android:label="Webp Ext">
                        <meta-data android:name="tachiyomi.extension.class" android:value=".WebpExt" />
                    </application>
                </manifest>
            """.trimIndent()
            ZipOutputStream(FileOutputStream(jar)).use { zos ->
                zos.putNextEntry(ZipEntry("AndroidManifest.xml"))
                zos.write(manifest.toByteArray(Charsets.UTF_8))
                zos.closeEntry()
                zos.putNextEntry(ZipEntry("res/mipmap-mdpi-v4/ic_launcher.png"))
                zos.write(validPng)
                zos.closeEntry()
                zos.putNextEntry(ZipEntry("res/mipmap-xxhdpi-v4/ic_launcher.webp"))
                zos.write(validWebp)
                zos.closeEntry()
            }

            val meta = inspectMeta(jar)
            assertEquals("en", meta["lang"]!!.jsonPrimitive.content)
            assertEquals(false, meta["nsfw"]!!.jsonPrimitive.boolean)
            val icon = Base64.getDecoder().decode(meta["iconBase64"]!!.jsonPrimitive.content)
            assertTrue(icon.contentEquals(validWebp))
        } finally {
            jar.delete()
        }
    }
}
