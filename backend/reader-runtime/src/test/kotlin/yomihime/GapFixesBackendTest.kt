package yomihime

import android.content.Context
import androidx.preference.Preference
import androidx.preference.PreferenceScreen
import eu.kanade.tachiyomi.App
import eu.kanade.tachiyomi.createAppModule
import eu.kanade.tachiyomi.network.DEFAULT_CONSERVATIVE_HOST_INTERVAL_MS
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.network.isImageRequest
import eu.kanade.tachiyomi.network.resolveConservativeIntervalMs
import eu.kanade.tachiyomi.network.resolveConservativeThrottleImages
import eu.kanade.tachiyomi.network.shouldThrottleRequest
import eu.kanade.tachiyomi.source.ConfigurableSource
import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.source.model.Filter
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.SMangaUpdate
import eu.kanade.tachiyomi.source.online.HttpSource
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.float
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import okhttp3.Request
import org.koin.core.context.GlobalContext
import org.koin.core.context.startKoin
import xyz.nulldev.androidcompat.AndroidCompat
import xyz.nulldev.androidcompat.AndroidCompatInitializer
import xyz.nulldev.androidcompat.androidCompatModule
import xyz.nulldev.ts.config.configManagerModule
import java.io.ByteArrayOutputStream
import java.io.PrintStream
import java.nio.file.Files
import java.time.LocalDate
import java.time.ZoneOffset
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class GapFixesBackendTest {
    private class CustomButtonPreference(context: Context) : Preference(context)

    private class CustomRangeFilter(name: String) : Filter<Int>(name, 0)

    private open class StubHttpSource(
        override val name: String,
        override val lang: String = "zh",
        override val baseUrl: String = "https://example.invalid",
    ) : HttpSource() {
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

    private class ConfigurableStubSource : StubHttpSource("Config Stub"), ConfigurableSource {
        override fun setupPreferenceScreen(screen: PreferenceScreen) {
            screen.addPreference(
                CustomButtonPreference(screen.context).apply {
                    key = "custom_btn"
                    title = "Custom Action"
                    summary = "Unsupported custom widget"
                },
            )
        }
    }

    private class DummyNonHttpSource : Source {
        override val id: Long = 999L
        override val name: String = "Local Non-HTTP"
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

    private fun ensureApp(): App {
        val existing = GlobalContext.getOrNull()
        if (existing != null) return existing.get<android.app.Application>() as App
        val app = App()
        startKoin { modules(createAppModule(app), androidCompatModule(), configManagerModule()) }
        AndroidCompatInitializer().init()
        AndroidCompat().startApp(app)
        return app
    }

    private fun utcMidnightMs(isoDate: String): Long =
        LocalDate.parse(isoDate).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()

    @Test
    fun a01TracksObjectRoundTripsAllSevenServicesWithStringStatusesAndIsoDates() {
        val file = Files.createTempFile("yomihime-a01-obj", ".tachibk").toFile()
        try {
            val payload = Json.parseToJsonElement(
                """
                {
                  "books": [
                    {
                      "source": "42",
                      "url": "/manga/42",
                      "title": "Snapshot Book",
                      "note": "Keep this note",
                      "tracks": {
                        "mal": {"media": 1001, "synced": 12.5, "status": "READING", "startDate": "2025-01-01", "finishDate": "", "score": 8.5, "title": "MAL Title", "private": false},
                        "anilist": {"media": 2002, "synced": 15, "status": "COMPLETED", "startDate": "2024-05-10", "finishDate": "2025-02-20", "score": 9.0, "title": "AniList Title", "private": true},
                        "kitsu": {"media": 3003, "synced": 5, "status": "PAUSED", "startDate": "invalid-date", "finishDate": "", "score": 7.5, "title": "Kitsu Title"},
                        "shikimori": {"media": 4004, "synced": 4, "status": "DROPPED", "score": 6.0, "title": "Shiki Title"},
                        "bangumi": {"media": 5005, "synced": 6, "status": "PLANNING", "score": 8.0, "title": "BGM Title"},
                        "mangaupdates": {"media": 9876543210123, "synced": 7, "status": "REPEATING", "score": 7.0, "title": "MU Title"},
                        "mangabaka": {"media": 7007, "synced": 8, "status": "on_hold", "score": 9.5, "title": "MB Title", "private": true}
                      }
                    }
                  ]
                }
                """.trimIndent(),
            ).jsonObject

            assertEquals(1, writeBackup(file, payload))
            val restored = readBackup(file)
            val book = restored["books"]!!.jsonArray.single().jsonObject
            assertEquals("Keep this note", book["note"]!!.jsonPrimitive.content)

            val byService = book["tracking"]!!.jsonArray
                .map { it.jsonObject }
                .associateBy { it["service"]!!.jsonPrimitive.content }

            assertEquals(
                setOf("mal", "anilist", "kitsu", "shikimori", "bangumi", "mangaupdates", "mangabaka"),
                byService.keys,
            )

            val mal = byService.getValue("mal")
            assertEquals(1, mal["syncId"]!!.jsonPrimitive.int)
            assertEquals(1001L, mal["mediaId"]!!.jsonPrimitive.long)
            assertEquals(12.5f, mal["lastChapterRead"]!!.jsonPrimitive.float)
            assertEquals(1, mal["status"]!!.jsonPrimitive.int)
            assertEquals(8.5f, mal["score"]!!.jsonPrimitive.float)
            assertEquals(utcMidnightMs("2025-01-01"), mal["startedReadingDate"]!!.jsonPrimitive.long)
            assertEquals(0L, mal["finishedReadingDate"]!!.jsonPrimitive.long)
            assertEquals("MAL Title", mal["title"]!!.jsonPrimitive.content)
            assertFalse(mal["private"]!!.jsonPrimitive.boolean)

            val anilist = byService.getValue("anilist")
            assertEquals(2, anilist["syncId"]!!.jsonPrimitive.int)
            assertEquals(2, anilist["status"]!!.jsonPrimitive.int)
            assertEquals(utcMidnightMs("2024-05-10"), anilist["startedReadingDate"]!!.jsonPrimitive.long)
            assertEquals(utcMidnightMs("2025-02-20"), anilist["finishedReadingDate"]!!.jsonPrimitive.long)
            assertTrue(anilist["private"]!!.jsonPrimitive.boolean)

            assertEquals(3, byService.getValue("kitsu")["status"]!!.jsonPrimitive.int)
            assertEquals(0L, byService.getValue("kitsu")["startedReadingDate"]!!.jsonPrimitive.long)
            assertEquals(4, byService.getValue("shikimori")["status"]!!.jsonPrimitive.int)
            assertEquals(5, byService.getValue("bangumi")["status"]!!.jsonPrimitive.int)
            assertEquals(6, byService.getValue("mangaupdates")["status"]!!.jsonPrimitive.int)
            assertEquals(9876543210123L, byService.getValue("mangaupdates")["mediaId"]!!.jsonPrimitive.long)
            assertEquals(3, byService.getValue("mangabaka")["status"]!!.jsonPrimitive.int)
        } finally {
            file.delete()
        }
    }

    @Test
    fun a01TrackingArrayRoundTripsAllSevenServicesWithNumericFields() {
        val file = Files.createTempFile("yomihime-a01-arr", ".tachibk").toFile()
        try {
            val payload = Json.parseToJsonElement(
                """
                {
                  "books": [
                    {
                      "source": "77",
                      "url": "/manga/77",
                      "title": "Array Book",
                      "tracking": [
                        {"service": "mal", "mediaId": 11, "lastChapterRead": 1, "status": 1, "score": 7, "startedReadingDate": 1700000000000, "finishedReadingDate": 1700050000000},
                        {"service": "anilist", "mediaId": 22, "lastChapterRead": 2, "status": "plan_to_read", "score": 8},
                        {"service": "kitsu", "mediaId": 33, "lastChapterRead": 3, "status": 2},
                        {"service": "shikimori", "mediaId": 44, "lastChapterRead": 4, "status": 3},
                        {"service": "bangumi", "mediaId": 55, "lastChapterRead": 5, "status": 4},
                        {"service": "mangaupdates", "mediaId": 66, "lastChapterRead": 6, "status": 5},
                        {"service": "mangabaka", "mediaId": 77, "lastChapterRead": 7, "status": 6}
                      ]
                    }
                  ]
                }
                """.trimIndent(),
            ).jsonObject

            assertEquals(1, writeBackup(file, payload))
            val tracking = readBackup(file)["books"]!!.jsonArray.single().jsonObject["tracking"]!!.jsonArray
                .map { it.jsonObject }
            assertEquals(7, tracking.size)
            assertEquals(
                listOf("mal", "anilist", "kitsu", "shikimori", "bangumi", "mangaupdates", "mangabaka"),
                tracking.map { it["service"]!!.jsonPrimitive.content },
            )
            assertEquals(1700000000000L, tracking[0]["startedReadingDate"]!!.jsonPrimitive.long)
            assertEquals(1700050000000L, tracking[0]["finishedReadingDate"]!!.jsonPrimitive.long)
            assertEquals(5, tracking[1]["status"]!!.jsonPrimitive.int)
        } finally {
            file.delete()
        }
    }

    @Test
    fun a01StatusAndDateParsingHelpersHandleEdgeCases() {
        assertEquals(1, parseTrackStatus(JsonPrimitive("READING")))
        assertEquals(1, parseTrackStatus(JsonPrimitive("reading")))
        assertEquals(2, parseTrackStatus(JsonPrimitive("COMPLETED")))
        assertEquals(3, parseTrackStatus(JsonPrimitive("PAUSED")))
        assertEquals(3, parseTrackStatus(JsonPrimitive("on_hold")))
        assertEquals(4, parseTrackStatus(JsonPrimitive("DROPPED")))
        assertEquals(5, parseTrackStatus(JsonPrimitive("PLANNING")))
        assertEquals(5, parseTrackStatus(JsonPrimitive("plan_to_read")))
        assertEquals(6, parseTrackStatus(JsonPrimitive("REPEATING")))
        assertEquals(4, parseTrackStatus(JsonPrimitive(4)))
        assertEquals(2, parseTrackStatus(JsonPrimitive("2")))
        assertEquals(0, parseTrackStatus(JsonPrimitive("")))
        assertEquals(0, parseTrackStatus(JsonPrimitive("UNKNOWN")))
        assertEquals(0, parseTrackStatus(JsonNull))

        assertEquals(utcMidnightMs("2025-01-01"), parseTrackDateMs(JsonPrimitive("2025-01-01")))
        assertEquals(1700000000000L, parseTrackDateMs(JsonPrimitive(1700000000000L)))
        assertEquals(1700000000000L, parseTrackDateMs(JsonPrimitive("1700000000000")))
        assertEquals(0L, parseTrackDateMs(JsonPrimitive(-100L)))
        assertEquals(0L, parseTrackDateMs(JsonPrimitive("")))
        assertEquals(0L, parseTrackDateMs(JsonPrimitive("2025-02-30")))
        assertEquals(0L, parseTrackDateMs(JsonNull))
    }

    @Test
    fun a04ConservativeIntervalAndThrottleFlagsClampAndDefaultCorrectly() {
        assertEquals(DEFAULT_CONSERVATIVE_HOST_INTERVAL_MS, resolveConservativeIntervalMs(null))
        assertEquals(800L, DEFAULT_CONSERVATIVE_HOST_INTERVAL_MS)
        assertEquals(800L, resolveConservativeIntervalMs(""))
        assertEquals(800L, resolveConservativeIntervalMs("not-a-number"))
        assertEquals(100L, resolveConservativeIntervalMs("10"))
        assertEquals(100L, resolveConservativeIntervalMs("-500"))
        assertEquals(100L, resolveConservativeIntervalMs("100"))
        assertEquals(1500L, resolveConservativeIntervalMs(" 1500 "))
        assertEquals(10000L, resolveConservativeIntervalMs("99999"))

        assertFalse(resolveConservativeThrottleImages(null))
        assertFalse(resolveConservativeThrottleImages("false"))
        assertFalse(resolveConservativeThrottleImages("TRUE"))
        assertTrue(resolveConservativeThrottleImages("true"))
    }

    @Test
    fun a04ImageRequestDetectionAndPacingRespectThrottleImagesFlag() {
        val acceptImg = Request.Builder()
            .url("https://img.example.invalid/chapter/page")
            .header("Accept", "image/webp,image/apng,*/*")
            .build()
        val acceptImgUpper = Request.Builder()
            .url("https://img.example.invalid/fetch")
            .header("Accept", "IMAGE/PNG")
            .build()
        val htmlReq = Request.Builder()
            .url("https://site.example.invalid/api/manga?cover=foo.jpg")
            .header("Accept", "application/json")
            .build()

        assertTrue(isImageRequest(acceptImg))
        assertTrue(isImageRequest(acceptImgUpper))
        assertFalse(isImageRequest(htmlReq))

        for (ext in listOf(".jpg", ".jpeg", ".png", ".webp", ".gif", ".avif", ".bmp", ".jxl", ".JPG")) {
            val req = Request.Builder()
                .url("https://cdn.example.invalid/path/page$ext?token=abc")
                .header("Accept", "*/*")
                .build()
            assertTrue(isImageRequest(req), "Expected extension $ext to be detected as image")
        }

        assertFalse(shouldThrottleRequest(htmlReq, conservative = false, throttleImages = true))
        assertFalse(shouldThrottleRequest(acceptImg, conservative = false, throttleImages = true))
        assertTrue(shouldThrottleRequest(htmlReq, conservative = true, throttleImages = false))
        assertFalse(shouldThrottleRequest(acceptImg, conservative = true, throttleImages = false))
        assertTrue(shouldThrottleRequest(acceptImg, conservative = true, throttleImages = true))

        val helper = NetworkHelper(App())
        try {
            val imgHostReq = Request.Builder().url("https://pace-img.example.invalid/1.webp").build()
            val startSkip = System.nanoTime()
            helper.awaitHostSlotForRequest(imgHostReq, conservative = true, intervalMs = 250L, throttleImages = false)
            helper.awaitHostSlotForRequest(imgHostReq, conservative = true, intervalMs = 250L, throttleImages = false)
            val skipElapsedMs = (System.nanoTime() - startSkip) / 1_000_000L
            assertTrue(skipElapsedMs < 150L, "Expected image request to bypass pacing, took ${skipElapsedMs}ms")

            val startThrottledImg = System.nanoTime()
            helper.awaitHostSlotForRequest(imgHostReq, conservative = true, intervalMs = 150L, throttleImages = true)
            helper.awaitHostSlotForRequest(imgHostReq, conservative = true, intervalMs = 150L, throttleImages = true)
            val throttledImgMs = (System.nanoTime() - startThrottledImg) / 1_000_000L
            assertTrue(throttledImgMs >= 120L, "Expected throttled image request to pace, took ${throttledImgMs}ms")

            val docHostA = Request.Builder().url("https://pace-a.example.invalid/index").build()
            val docHostB = Request.Builder().url("https://pace-b.example.invalid/index").build()
            val startDiffHost = System.nanoTime()
            helper.awaitHostSlotForRequest(docHostA, conservative = true, intervalMs = 400L, throttleImages = false)
            helper.awaitHostSlotForRequest(docHostB, conservative = true, intervalMs = 400L, throttleImages = false)
            val diffHostMs = (System.nanoTime() - startDiffHost) / 1_000_000L
            assertTrue(diffHostMs < 200L, "Expected different hosts to pace independently, took ${diffHostMs}ms")
        } finally {
            helper.closeCache()
        }
    }

    @Test
    fun a08UnsupportedPreferenceAndUnknownFilterAreExplicitlyMarked() {
        val app = ensureApp()
        val source = ConfigurableStubSource()
        val prefs = preferences(app, source, null).jsonArray
        assertEquals(1, prefs.size)
        val item = prefs[0].jsonObject
        assertEquals("readonly", item["type"]!!.jsonPrimitive.content)
        assertTrue(item["readOnly"]!!.jsonPrimitive.boolean)
        assertTrue(item["unsupported"]!!.jsonPrimitive.boolean)
        assertEquals("CustomButtonPreference", item["preferenceClass"]!!.jsonPrimitive.content)

        val editPayload = Json.parseToJsonElement(
            """{"key":"custom_btn","class":"${CustomButtonPreference::class.java.name}","value":"x"}""",
        ).jsonObject
        assertFailsWith<IllegalStateException> {
            preferences(app, source, editPayload)
        }

        val filters = filterOptions(
            listOf(
                Filter.Header("Section"),
                Filter.Separator("Divider"),
                CustomRangeFilter("Page Count"),
            ),
        )
        assertEquals(3, filters.size)

        val header = filters[0].jsonObject
        assertEquals("heading", header["type"]!!.jsonPrimitive.content)
        assertNull(header["unsupported"])

        val separator = filters[1].jsonObject
        assertEquals("heading", separator["type"]!!.jsonPrimitive.content)
        assertNull(separator["unsupported"])

        val unknown = filters[2].jsonObject
        assertEquals("unsupported", unknown["type"]!!.jsonPrimitive.content)
        assertTrue(unknown["readOnly"]!!.jsonPrimitive.boolean)
        assertTrue(unknown["unsupported"]!!.jsonPrimitive.boolean)
        assertEquals("CustomRangeFilter", unknown["filterClass"]!!.jsonPrimitive.content)
    }

    @Test
    fun a09PartitionHttpSourcesKeepsValidSourcesAndFailsOnlyWhenNoneRemain() {
        val http1 = StubHttpSource("HTTP One")
        val http2 = StubHttpSource("HTTP Two")
        val nonHttp = DummyNonHttpSource()

        val originalErr = System.err
        val errBuf = ByteArrayOutputStream()
        val kept = try {
            System.setErr(PrintStream(errBuf))
            partitionHttpSources(listOf(http1, nonHttp, http2))
        } finally {
            System.setErr(originalErr)
        }
        assertEquals(listOf(http1, http2), kept)
        assertTrue(errBuf.toString(Charsets.UTF_8).contains("DummyNonHttpSource"))

        val ex = assertFailsWith<IllegalStateException> {
            val buf = ByteArrayOutputStream()
            try {
                System.setErr(PrintStream(buf))
                partitionHttpSources(listOf(nonHttp))
            } finally {
                System.setErr(originalErr)
            }
        }
        assertTrue(ex.message!!.contains("Unsupported source"))
        assertTrue(ex.message!!.contains("DummyNonHttpSource"))

        assertEquals(emptyList<HttpSource>(), partitionHttpSources(emptyList<Any>(), allowEmpty = true))
        assertFailsWith<IllegalStateException> {
            partitionHttpSources(emptyList<Any>(), allowEmpty = false)
        }
    }
}
