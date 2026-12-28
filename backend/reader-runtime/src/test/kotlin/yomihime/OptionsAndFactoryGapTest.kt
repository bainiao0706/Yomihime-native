package yomihime

import android.content.Context
import androidx.preference.Preference
import androidx.preference.PreferenceScreen
import eu.kanade.tachiyomi.App
import eu.kanade.tachiyomi.createAppModule
import eu.kanade.tachiyomi.source.ConfigurableSource
import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.source.SourceFactory
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.SMangaUpdate
import eu.kanade.tachiyomi.source.online.HttpSource
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.koin.core.context.GlobalContext
import org.koin.core.context.startKoin
import org.objectweb.asm.ClassWriter
import org.objectweb.asm.Opcodes
import xyz.nulldev.androidcompat.AndroidCompat
import xyz.nulldev.androidcompat.AndroidCompatInitializer
import xyz.nulldev.androidcompat.androidCompatModule
import xyz.nulldev.ts.config.configManagerModule
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.PrintStream
import java.nio.file.Files
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

class MixedGapHttpSource : HttpSource() {
    override val name: String = "Mixed HTTP Source"
    override val lang: String = "zh"
    override val baseUrl: String = "https://mixed.example.invalid"
    override val supportsLatest: Boolean = false

    override suspend fun getSearchManga(page: Int, query: String, filters: FilterList): MangasPage =
        MangasPage(emptyList(), false)

    override suspend fun getMangaUpdate(
        manga: SManga,
        chapters: List<SChapter>,
        fetchDetails: Boolean,
        fetchChapters: Boolean,
    ): SMangaUpdate = SMangaUpdate(manga, chapters)

    override suspend fun getPageList(chapter: SChapter): List<Page> = emptyList()
}

class MixedGapNonHttpSource : Source {
    override val id: Long = 88001L
    override val name: String = "Mixed Non-HTTP Source"
    override val supportsLatest: Boolean = false

    override suspend fun getPopularManga(page: Int): MangasPage = MangasPage(emptyList(), false)
    override suspend fun getLatestUpdates(page: Int): MangasPage = MangasPage(emptyList(), false)
    override suspend fun getSearchManga(page: Int, query: String, filters: FilterList): MangasPage =
        MangasPage(emptyList(), false)

    override suspend fun getMangaUpdate(
        manga: SManga,
        chapters: List<SChapter>,
        fetchDetails: Boolean,
        fetchChapters: Boolean,
    ): SMangaUpdate = SMangaUpdate(manga, chapters)

    override suspend fun getPageList(chapter: SChapter): List<Page> = emptyList()
}

class MixedGapSourceFactory : SourceFactory {
    override fun createSources(): List<Source> = listOf(
        MixedGapHttpSource(),
        MixedGapNonHttpSource(),
    )
}

class OnlyNonHttpGapFactory : SourceFactory {
    override fun createSources(): List<Source> = listOf(
        MixedGapNonHttpSource(),
    )
}

class OptionsAndFactoryGapTest {
    private class ActionButtonPreference(context: Context) : Preference(context)
    private class PlainUnknownPreference(context: Context) : Preference(context)

    private class SeekBarSource(
        private val prefKey: String,
        private val minVal: Int,
        private val maxVal: Int,
        private val stepVal: Int,
        private val defaultVal: Int,
        private val initialVal: Int,
        private val onChanged: (Int) -> Unit = {},
    ) : HttpSource(), ConfigurableSource {
        override val name: String = "SeekBar Gap Source"
        override val lang: String = "zh"
        override val baseUrl: String = "https://seekbar.example.invalid"
        override val supportsLatest: Boolean = false

        override fun setupPreferenceScreen(screen: PreferenceScreen) {
            val pref = createSeekBarPreference(
                screen.context,
                min = minVal,
                max = maxVal,
                step = stepVal,
                value = initialVal,
            )
            pref.key = prefKey
            pref.title = "页数限制"
            pref.summary = "每页显示 %s 项"
            pref.setDefaultValue(defaultVal)
            pref.setOnPreferenceChangeListener { _, newValue ->
                onChanged(newValue as Int)
                true
            }
            screen.addPreference(pref)
        }

        override suspend fun getSearchManga(page: Int, query: String, filters: FilterList): MangasPage =
            MangasPage(emptyList(), false)

        override suspend fun getMangaUpdate(
            manga: SManga,
            chapters: List<SChapter>,
            fetchDetails: Boolean,
            fetchChapters: Boolean,
        ): SMangaUpdate = SMangaUpdate(manga, chapters)

        override suspend fun getPageList(chapter: SChapter): List<Page> = emptyList()
    }

    private class MixedPrefSource : HttpSource(), ConfigurableSource {
        override val name: String = "Mixed Pref Source"
        override val lang: String = "zh"
        override val baseUrl: String = "https://pref.example.invalid"
        override val supportsLatest: Boolean = false

        override fun setupPreferenceScreen(screen: PreferenceScreen) {
            screen.addPreference(
                PlainUnknownPreference(screen.context).apply {
                    key = "click_pref"
                    title = "打开诊断窗口"
                    setOnPreferenceClickListener { true }
                },
            )
            screen.addPreference(
                ActionButtonPreference(screen.context).apply {
                    key = "btn_pref"
                    title = "清除缓存"
                },
            )
            screen.addPreference(
                PlainUnknownPreference(screen.context).apply {
                    key = "unknown_pref"
                    title = "自定义控件"
                },
            )
        }

        override suspend fun getSearchManga(page: Int, query: String, filters: FilterList): MangasPage =
            MangasPage(emptyList(), false)

        override suspend fun getMangaUpdate(
            manga: SManga,
            chapters: List<SChapter>,
            fetchDetails: Boolean,
            fetchChapters: Boolean,
        ): SMangaUpdate = SMangaUpdate(manga, chapters)

        override suspend fun getPageList(chapter: SChapter): List<Page> = emptyList()
    }

    companion object {
        private val seekBarClass: Class<*> by lazy {
            val internalName = "androidx/preference/SeekBarPreference"
            val superName = "androidx/preference/Preference"
            val cw = ClassWriter(ClassWriter.COMPUTE_MAXS)
            cw.visit(Opcodes.V17, Opcodes.ACC_PUBLIC or Opcodes.ACC_SUPER, internalName, null, superName, null)

            for (fieldName in listOf("min", "max", "seekBarIncrement", "value")) {
                cw.visitField(Opcodes.ACC_PRIVATE, fieldName, "I", null, null).visitEnd()
            }

            cw.visitMethod(Opcodes.ACC_PUBLIC, "<init>", "(Landroid/content/Context;)V", null, null).apply {
                visitCode()
                visitVarInsn(Opcodes.ALOAD, 0)
                visitVarInsn(Opcodes.ALOAD, 1)
                visitMethodInsn(Opcodes.INVOKESPECIAL, superName, "<init>", "(Landroid/content/Context;)V", false)
                visitVarInsn(Opcodes.ALOAD, 0)
                visitInsn(Opcodes.ICONST_0)
                visitFieldInsn(Opcodes.PUTFIELD, internalName, "min", "I")
                visitVarInsn(Opcodes.ALOAD, 0)
                visitIntInsn(Opcodes.BIPUSH, 100)
                visitFieldInsn(Opcodes.PUTFIELD, internalName, "max", "I")
                visitVarInsn(Opcodes.ALOAD, 0)
                visitInsn(Opcodes.ICONST_1)
                visitFieldInsn(Opcodes.PUTFIELD, internalName, "seekBarIncrement", "I")
                visitVarInsn(Opcodes.ALOAD, 0)
                visitInsn(Opcodes.ICONST_0)
                visitFieldInsn(Opcodes.PUTFIELD, internalName, "value", "I")
                visitInsn(Opcodes.RETURN)
                visitMaxs(0, 0)
                visitEnd()
            }

            for ((fieldName, getter, setter) in listOf(
                Triple("min", "getMin", "setMin"),
                Triple("max", "getMax", "setMax"),
                Triple("seekBarIncrement", "getSeekBarIncrement", "setSeekBarIncrement"),
                Triple("value", "getValue", "setValue"),
            )) {
                cw.visitMethod(Opcodes.ACC_PUBLIC, getter, "()I", null, null).apply {
                    visitCode()
                    visitVarInsn(Opcodes.ALOAD, 0)
                    visitFieldInsn(Opcodes.GETFIELD, internalName, fieldName, "I")
                    visitInsn(Opcodes.IRETURN)
                    visitMaxs(0, 0)
                    visitEnd()
                }
                cw.visitMethod(Opcodes.ACC_PUBLIC, setter, "(I)V", null, null).apply {
                    visitCode()
                    visitVarInsn(Opcodes.ALOAD, 0)
                    visitVarInsn(Opcodes.ILOAD, 1)
                    visitFieldInsn(Opcodes.PUTFIELD, internalName, fieldName, "I")
                    visitInsn(Opcodes.RETURN)
                    visitMaxs(0, 0)
                    visitEnd()
                }
            }

            cw.visitEnd()
            val bytes = cw.toByteArray()
            val loader = object : ClassLoader(Preference::class.java.classLoader) {
                fun define(): Class<*> = defineClass("androidx.preference.SeekBarPreference", bytes, 0, bytes.size)
            }
            loader.define()
        }

        private fun createSeekBarPreference(
            context: Context,
            min: Int,
            max: Int,
            step: Int,
            value: Int,
        ): Preference {
            val pref = seekBarClass.getDeclaredConstructor(Context::class.java).newInstance(context) as Preference
            seekBarClass.getMethod("setMin", Int::class.javaPrimitiveType).invoke(pref, min)
            seekBarClass.getMethod("setMax", Int::class.javaPrimitiveType).invoke(pref, max)
            seekBarClass.getMethod("setSeekBarIncrement", Int::class.javaPrimitiveType).invoke(pref, step)
            seekBarClass.getMethod("setValue", Int::class.javaPrimitiveType).invoke(pref, value)
            return pref
        }
    }

    private fun ensureApp(): App {
        val existing = GlobalContext.getOrNull()
        if (existing != null) return existing.get<android.app.Application>() as App
        val app = App()
        startKoin { modules(createAppModule(app), androidCompatModule(), configManagerModule()) }
        AndroidCompatInitializer().init()
        AndroidCompat().startApp(app)
        return app
    }

    private fun buildFactoryJar(factoryClassName: String): File {
        val classesDir = File("build/classes/kotlin/test/yomihime")
        assertTrue(classesDir.isDirectory, "Missing test classes at ${classesDir.absolutePath}")
        val manifest = """
            <?xml version="1.0" encoding="utf-8"?>
            <manifest xmlns:android="http://schemas.android.com/apk/res/android"
                package="yomihime.gap.test"
                android:versionCode="1"
                android:versionName="1.4.0">
                <application>
                    <meta-data android:name="tachiyomi.extension.class" android:value="$factoryClassName" />
                </application>
            </manifest>
        """.trimIndent()
        val jar = Files.createTempFile("yomihime-a09-factory-", ".jar").toFile()
        val includePrefixes = listOf("MixedGapHttpSource", "MixedGapNonHttpSource", "MixedGapSourceFactory", "OnlyNonHttpGapFactory")
        ZipOutputStream(FileOutputStream(jar)).use { zos ->
            zos.putNextEntry(ZipEntry("AndroidManifest.xml"))
            zos.write(manifest.toByteArray(Charsets.UTF_8))
            zos.closeEntry()
            classesDir.listFiles().orEmpty()
                .filter { f -> f.isFile && f.extension == "class" && includePrefixes.any { f.name.startsWith(it) } }
                .forEach { cls ->
                    zos.putNextEntry(ZipEntry("yomihime/${cls.name}"))
                    zos.write(cls.readBytes())
                    zos.closeEntry()
                }
        }
        return jar
    }

    @Test
    fun a08NumberPreferenceSerializesMetadataAndClampsAndSnapsOnWrite() {
        assertEquals(15, clampAndSnapNumber(13, 10, 20, 5))
        assertEquals(10, clampAndSnapNumber(12, 10, 20, 5))
        assertEquals(10, clampAndSnapNumber(-5, 10, 20, 5))
        assertEquals(20, clampAndSnapNumber(99, 10, 20, 5))
        assertEquals(7, clampAndSnapNumber(50, 7, 3, 0))

        val app = ensureApp()
        val key = "seekbar_${System.nanoTime()}"
        val seenValues = mutableListOf<Int>()
        val source = SeekBarSource(
            prefKey = key,
            minVal = 10,
            maxVal = 30,
            stepVal = 5,
            defaultVal = 15,
            initialVal = 15,
            onChanged = { seenValues.add(it) },
        )

        val initial = preferences(app, source, null).jsonArray.single().jsonObject
        assertEquals("number", initial["type"]!!.jsonPrimitive.content)
        assertEquals(10, initial["min"]!!.jsonPrimitive.int)
        assertEquals(30, initial["max"]!!.jsonPrimitive.int)
        assertEquals(5, initial["step"]!!.jsonPrimitive.int)
        assertEquals(15, initial["default"]!!.jsonPrimitive.int)
        assertEquals(15, initial["value"]!!.jsonPrimitive.int)
        assertEquals("页数限制", initial["title"]!!.jsonPrimitive.content)
        assertEquals("页数限制", initial["name"]!!.jsonPrimitive.content)
        assertEquals("每页显示 %s 项", initial["summary"]!!.jsonPrimitive.content)
        assertEquals(key, initial["key"]!!.jsonPrimitive.content)

        val clsName = seekBarClass.name
        fun writeVal(raw: Int) {
            val edit = Json.parseToJsonElement(
                """{"key":"$key","class":"$clsName","value":$raw}""",
            ).jsonObject
            assertTrue(preferences(app, source, edit).jsonPrimitive.boolean)
        }

        writeVal(22)
        assertEquals(20, preferences(app, source, null).jsonArray.single().jsonObject["value"]!!.jsonPrimitive.int)

        writeVal(23)
        assertEquals(25, preferences(app, source, null).jsonArray.single().jsonObject["value"]!!.jsonPrimitive.int)

        writeVal(999)
        assertEquals(30, preferences(app, source, null).jsonArray.single().jsonObject["value"]!!.jsonPrimitive.int)

        writeVal(-5)
        assertEquals(10, preferences(app, source, null).jsonArray.single().jsonObject["value"]!!.jsonPrimitive.int)

        assertEquals(listOf(20, 25, 30, 10), seenValues)
    }

    @Test
    fun a08ButtonLikeAndUnknownPreferencesEmitReadOnlyReasons() {
        val app = ensureApp()
        val source = MixedPrefSource()
        val items = preferences(app, source, null).jsonArray.map { it.jsonObject }
        assertEquals(3, items.size)

        val clickPref = items[0]
        assertEquals("readonly", clickPref["type"]!!.jsonPrimitive.content)
        assertTrue(clickPref["readOnly"]!!.jsonPrimitive.boolean)
        assertTrue(clickPref["unsupported"]!!.jsonPrimitive.boolean)
        assertFalse(clickPref["clickable"]!!.jsonPrimitive.boolean)
        assertEquals("该按钮依赖原生界面事件，当前内置版暂不支持触发", clickPref["reason"]!!.jsonPrimitive.content)

        val btnPref = items[1]
        assertEquals("readonly", btnPref["type"]!!.jsonPrimitive.content)
        assertTrue(btnPref["readOnly"]!!.jsonPrimitive.boolean)
        assertTrue(btnPref["unsupported"]!!.jsonPrimitive.boolean)
        assertFalse(btnPref["clickable"]!!.jsonPrimitive.boolean)
        assertEquals("该按钮依赖原生界面事件，当前内置版暂不支持触发", btnPref["reason"]!!.jsonPrimitive.content)

        val unknownPref = items[2]
        assertEquals("readonly", unknownPref["type"]!!.jsonPrimitive.content)
        assertTrue(unknownPref["readOnly"]!!.jsonPrimitive.boolean)
        assertTrue(unknownPref["unsupported"]!!.jsonPrimitive.boolean)
        assertEquals("PlainUnknownPreference", unknownPref["preferenceClass"]!!.jsonPrimitive.content)
        assertTrue(unknownPref["reason"]!!.jsonPrimitive.content.isNotBlank())

        val editBtn = Json.parseToJsonElement(
            """{"key":"btn_pref","class":"${ActionButtonPreference::class.java.name}","value":"x"}""",
        ).jsonObject
        assertFailsWith<IllegalStateException> {
            preferences(app, source, editBtn)
        }
    }

    @Test
    fun a09PartitionSourcesAndSessionLoadReportAcceptedAndSkipped() {
        val http1 = MixedGapHttpSource()
        val nonHttp = MixedGapNonHttpSource()

        val originalErr = System.err
        val errBuf = ByteArrayOutputStream()
        val partitioned = try {
            System.setErr(PrintStream(errBuf))
            partitionSources(listOf(http1, nonHttp, null))
        } finally {
            System.setErr(originalErr)
        }
        assertEquals(listOf(http1), partitioned.accepted)
        assertEquals(2, partitioned.skipped.size)
        assertEquals(nonHttp.javaClass.name, partitioned.skipped[0].className)
        assertTrue(partitioned.skipped[0].reason.isNotBlank())
        assertEquals("null", partitioned.skipped[1].className)
        assertTrue(partitioned.skipped[1].reason.isNotBlank())

        val allNonHttpEx = assertFailsWith<IllegalStateException> {
            val buf = ByteArrayOutputStream()
            try {
                System.setErr(PrintStream(buf))
                partitionSources(listOf(nonHttp))
            } finally {
                System.setErr(originalErr)
            }
        }
        assertTrue(allNonHttpEx.message!!.contains("Unsupported source"))
        assertTrue(allNonHttpEx.message!!.contains(nonHttp.javaClass.name))

        val app = ensureApp()
        val mixedJar = buildFactoryJar(MixedGapSourceFactory::class.java.name)
        val nonHttpOnlyJar = buildFactoryJar(OnlyNonHttpGapFactory::class.java.name)
        try {
            Session(app).use { session ->
                runBlocking {
                    val report = session.handle(
                        buildJsonObject {
                            put("op", "load")
                            put("jar", mixedJar.absolutePath)
                            put("detailed", true)
                        },
                    ).jsonObject
                    val sources = report["sources"]!!.jsonArray
                    val accepted = report["accepted"]!!.jsonArray
                    val skipped = report["skipped"]!!.jsonArray
                    assertEquals(1, sources.size)
                    assertEquals(sources, accepted)
                    assertEquals("Mixed HTTP Source", accepted[0].jsonObject["name"]!!.jsonPrimitive.content)
                    assertNotNull(accepted[0].jsonObject["id"]?.jsonPrimitive?.content)
                    assertEquals("zh", accepted[0].jsonObject["lang"]!!.jsonPrimitive.content)
                    assertEquals(1, skipped.size)
                    assertEquals(nonHttp.javaClass.name, skipped[0].jsonObject["className"]!!.jsonPrimitive.content)
                    assertTrue(skipped[0].jsonObject["reason"]!!.jsonPrimitive.content.isNotBlank())

                    // Repeated cached loadWithReport preserves skipped entries.
                    val cached = session.loadWithReport(mixedJar)
                    assertEquals(1, cached["skipped"]!!.jsonArray.size)

                    // Default op="load" stays backward-compatible JsonArray.
                    val legacyArray = session.handle(
                        buildJsonObject {
                            put("op", "load")
                            put("jar", mixedJar.absolutePath)
                        },
                    ).jsonArray
                    assertEquals(1, legacyArray.size)
                    assertEquals(accepted[0], legacyArray[0])

                    // Reload preserves structured report.
                    val reloaded = session.handle(
                        buildJsonObject {
                            put("op", "reload")
                            put("jar", mixedJar.absolutePath)
                            put("detailed", true)
                        },
                    ).jsonObject
                    assertEquals(1, reloaded["accepted"]!!.jsonArray.size)
                    assertEquals(1, reloaded["skipped"]!!.jsonArray.size)
                }
            }

            Session(app).use { session ->
                val ex = assertFailsWith<IllegalStateException> {
                    runBlocking {
                        session.handle(
                            buildJsonObject {
                                put("op", "load")
                                put("jar", nonHttpOnlyJar.absolutePath)
                                put("detailed", true)
                            },
                        )
                    }
                }
                assertTrue(ex.message!!.contains("Unsupported source"))
                assertTrue(ex.message!!.contains(nonHttp.javaClass.name))
            }
        } finally {
            mixedJar.delete()
            nonHttpOnlyJar.delete()
        }
    }
}
