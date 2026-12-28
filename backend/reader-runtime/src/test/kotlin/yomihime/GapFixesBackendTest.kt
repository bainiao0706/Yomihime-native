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
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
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
import kotlinx.serialization.protobuf.ProtoBuf
import kotlinx.serialization.protobuf.ProtoNumber
import okhttp3.Request
import org.koin.core.context.GlobalContext
import org.koin.core.context.startKoin
import xyz.nulldev.androidcompat.AndroidCompat
import xyz.nulldev.androidcompat.AndroidCompatInitializer
import xyz.nulldev.androidcompat.androidCompatModule
import xyz.nulldev.ts.config.configManagerModule
import java.io.ByteArrayOutputStream
import java.io.FileOutputStream
import java.io.PrintStream
import java.nio.file.Files
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.zip.GZIPOutputStream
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
                        "mangaupdates": {"media": 9876543210123, "synced": 7, "status": "on_hold", "score": 7.0, "title": "MU Title"},
                        "mangabaka": {"media": 7007, "synced": 8, "status": "REPEATING", "score": 9.5, "title": "MB Title", "private": true}
                      }
                    }
                  ]
                }
                """.trimIndent(),
            ).jsonObject

            assertEquals(1, writeBackup(file, payload))
            val restored = readBackup(file)
            assertEquals("standard", restored["format"]!!.jsonPrimitive.content)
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
            assertEquals(7, byService.getValue("mangaupdates")["syncId"]!!.jsonPrimitive.int)
            assertEquals(3, byService.getValue("mangaupdates")["status"]!!.jsonPrimitive.int)
            assertEquals(9876543210123L, byService.getValue("mangaupdates")["mediaId"]!!.jsonPrimitive.long)
            assertEquals(11, byService.getValue("mangabaka")["syncId"]!!.jsonPrimitive.int)
            assertEquals(6, byService.getValue("mangabaka")["status"]!!.jsonPrimitive.int)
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
            assertEquals(listOf(1, 2, 3, 4, 5, 7, 11), tracking.map { it["syncId"]!!.jsonPrimitive.int })
            assertEquals(1700000000000L, tracking[0]["startedReadingDate"]!!.jsonPrimitive.long)
            assertEquals(1700050000000L, tracking[0]["finishedReadingDate"]!!.jsonPrimitive.long)
            assertEquals(5, tracking[1]["status"]!!.jsonPrimitive.int)
        } finally {
            file.delete()
        }
    }

    @OptIn(ExperimentalSerializationApi::class)
    @Serializable
    private data class RawTrack(
        @ProtoNumber(1) val syncId: Int = 0,
        @ProtoNumber(6) val lastChapterRead: Float = 0f,
        @ProtoNumber(9) val status: Int = 0,
        @ProtoNumber(100) val mediaId: Long = 0L,
    )

    @OptIn(ExperimentalSerializationApi::class)
    @Serializable
    private data class LegacyEmbeddedBook(
        @ProtoNumber(1) val source: Long = 0L,
        @ProtoNumber(2) val url: String = "",
        @ProtoNumber(3) val title: String = "",
        @ProtoNumber(18) val tracking: List<RawTrack> = emptyList(),
        @ProtoNumber(100) val favorite: Boolean = true,
        @ProtoNumber(109) val legacyNote: String = "",
    )

    @OptIn(ExperimentalSerializationApi::class)
    @Serializable
    private data class LegacyEmbeddedBackup(
        @ProtoNumber(1) val books: List<LegacyEmbeddedBook> = emptyList(),
    )

    @OptIn(ExperimentalSerializationApi::class)
    @Serializable
    private data class StandardSuwayomiBook(
        @ProtoNumber(1) val source: Long = 0L,
        @ProtoNumber(2) val url: String = "",
        @ProtoNumber(3) val title: String = "",
        @ProtoNumber(18) val tracking: List<RawTrack> = emptyList(),
        @ProtoNumber(100) val favorite: Boolean = true,
        @ProtoNumber(109) val version: Long = 0L,
        @ProtoNumber(112) val memo: ByteArray = ByteArray(0),
        @ProtoNumber(9000) val meta: Map<String, String> = emptyMap(),
    )

    @OptIn(ExperimentalSerializationApi::class)
    @Serializable
    private data class StandardSuwayomiBackup(
        @ProtoNumber(1) val books: List<StandardSuwayomiBook> = emptyList(),
    )

    @OptIn(ExperimentalSerializationApi::class)
    @Serializable
    private data class AmbiguousBook(
        @ProtoNumber(1) val source: Long = 0L,
        @ProtoNumber(2) val url: String = "",
        @ProtoNumber(3) val title: String = "",
        @ProtoNumber(18) val tracking: List<RawTrack> = emptyList(),
        @ProtoNumber(100) val favorite: Boolean = true,
    )

    @OptIn(ExperimentalSerializationApi::class)
    @Serializable
    private data class AmbiguousBackup(
        @ProtoNumber(1) val books: List<AmbiguousBook> = emptyList(),
    )

    @OptIn(ExperimentalSerializationApi::class)
    @Test
    fun a01LegacyString109NoteAndLegacySyncIdMapping() {
        val file = Files.createTempFile("yomihime-a01-legacy109", ".tachibk").toFile()
        try {
            val backup = LegacyEmbeddedBackup(
                books = listOf(
                    LegacyEmbeddedBook(
                        source = 100L,
                        url = "/legacy-book",
                        title = "Legacy Book",
                        legacyNote = "旧版字符串109笔记",
                        tracking = listOf(
                            RawTrack(syncId = 5, mediaId = 501L, lastChapterRead = 3.5f, status = 1),
                            RawTrack(syncId = 6, mediaId = 601L, lastChapterRead = 4.0f, status = 5),
                            RawTrack(syncId = 7, mediaId = 701L, lastChapterRead = 8.25f, status = 6),
                        ),
                    ),
                ),
            )
            val bytes = ProtoBuf.encodeToByteArray(LegacyEmbeddedBackup.serializer(), backup)
            GZIPOutputStream(FileOutputStream(file)).use { it.write(bytes) }

            val restored = readBackup(file)
            assertEquals("legacy_embedded", restored["format"]!!.jsonPrimitive.content)
            val book = restored["books"]!!.jsonArray.single().jsonObject
            assertEquals("legacy_embedded", book["format"]!!.jsonPrimitive.content)
            assertEquals("旧版字符串109笔记", book["note"]!!.jsonPrimitive.content)
            assertEquals("", book["memo"]!!.jsonPrimitive.content)

            val bySyncId = book["tracking"]!!.jsonArray
                .map { it.jsonObject }
                .associateBy { it["syncId"]!!.jsonPrimitive.int }

            assertEquals("bangumi", bySyncId.getValue(5)["service"]!!.jsonPrimitive.content)
            assertEquals(1, bySyncId.getValue(5)["status"]!!.jsonPrimitive.int)

            assertEquals("mangaupdates", bySyncId.getValue(6)["service"]!!.jsonPrimitive.content)
            assertEquals(5, bySyncId.getValue(6)["status"]!!.jsonPrimitive.int)

            assertEquals("mangabaka", bySyncId.getValue(7)["service"]!!.jsonPrimitive.content)
            assertEquals(6, bySyncId.getValue(7)["status"]!!.jsonPrimitive.int)
        } finally {
            file.delete()
        }
    }

    @OptIn(ExperimentalSerializationApi::class)
    @Test
    fun a01StandardVarint109WithMetaNotesAndIndependentMemo() {
        val file = Files.createTempFile("yomihime-a01-std109", ".tachibk").toFile()
        try {
            val backup = StandardSuwayomiBackup(
                books = listOf(
                    StandardSuwayomiBook(
                        source = 200L,
                        url = "/std-book-1",
                        title = "Standard With Note And Memo",
                        version = 4L,
                        memo = """{"suwayomi_memo":true}""".toByteArray(Charsets.UTF_8),
                        meta = mapOf("yomihime.v1.notes" to "Meta note stays separate"),
                        tracking = listOf(
                            RawTrack(syncId = 6, mediaId = 600L, status = 1),
                            RawTrack(syncId = 7, mediaId = 700L, status = 0),
                            RawTrack(syncId = 8, mediaId = 800L, status = 1),
                            RawTrack(syncId = 9, mediaId = 900L, status = 1),
                            RawTrack(syncId = 11, mediaId = 1100L, status = 6),
                            RawTrack(syncId = 99, mediaId = 9900L, status = 1),
                        ),
                    ),
                    StandardSuwayomiBook(
                        source = 201L,
                        url = "/std-book-2",
                        title = "Standard Memo Only",
                        version = 2L,
                        memo = "raw-memo-only".toByteArray(Charsets.UTF_8),
                    ),
                ),
            )
            val bytes = ProtoBuf.encodeToByteArray(StandardSuwayomiBackup.serializer(), backup)
            GZIPOutputStream(FileOutputStream(file)).use { it.write(bytes) }

            val restored = readBackup(file)
            assertEquals("standard", restored["format"]!!.jsonPrimitive.content)
            val books = restored["books"]!!.jsonArray.map { it.jsonObject }
            assertEquals(2, books.size)

            val b1 = books[0]
            assertEquals("standard", b1["format"]!!.jsonPrimitive.content)
            assertEquals("Meta note stays separate", b1["note"]!!.jsonPrimitive.content)
            assertEquals("""{"suwayomi_memo":true}""", b1["memo"]!!.jsonPrimitive.content)

            val bySyncId = b1["tracking"]!!.jsonArray
                .map { it.jsonObject }
                .associateBy { it["syncId"]!!.jsonPrimitive.int }
            assertEquals("komga", bySyncId.getValue(6)["service"]!!.jsonPrimitive.content)
            assertEquals("mangaupdates", bySyncId.getValue(7)["service"]!!.jsonPrimitive.content)
            assertEquals(1, bySyncId.getValue(7)["status"]!!.jsonPrimitive.int)
            assertEquals("kavita", bySyncId.getValue(8)["service"]!!.jsonPrimitive.content)
            assertEquals("suwayomi", bySyncId.getValue(9)["service"]!!.jsonPrimitive.content)
            assertEquals("mangabaka", bySyncId.getValue(11)["service"]!!.jsonPrimitive.content)
            assertEquals(6, bySyncId.getValue(11)["status"]!!.jsonPrimitive.int)
            assertEquals("unsupported", bySyncId.getValue(99)["service"]!!.jsonPrimitive.content)

            val b2 = books[1]
            assertEquals("", b2["note"]!!.jsonPrimitive.content)
            assertEquals("raw-memo-only", b2["memo"]!!.jsonPrimitive.content)
        } finally {
            file.delete()
        }
    }

    @OptIn(ExperimentalSerializationApi::class)
    @Test
    fun a01AmbiguousBackupFlagsSyncId6And7() {
        val file = Files.createTempFile("yomihime-a01-ambiguous", ".tachibk").toFile()
        try {
            val backup = AmbiguousBackup(
                books = listOf(
                    AmbiguousBook(
                        source = 300L,
                        url = "/ambiguous-book",
                        title = "Ambiguous Book",
                        tracking = listOf(
                            RawTrack(syncId = 1, mediaId = 10L, status = 1),
                            RawTrack(syncId = 6, mediaId = 60L, status = 2),
                            RawTrack(syncId = 7, mediaId = 70L, status = 1),
                        ),
                    ),
                ),
            )
            val bytes = ProtoBuf.encodeToByteArray(AmbiguousBackup.serializer(), backup)
            GZIPOutputStream(FileOutputStream(file)).use { it.write(bytes) }

            val restored = readBackup(file)
            assertEquals("ambiguous", restored["format"]!!.jsonPrimitive.content)
            val book = restored["books"]!!.jsonArray.single().jsonObject
            assertEquals("ambiguous", book["format"]!!.jsonPrimitive.content)

            val bySyncId = book["tracking"]!!.jsonArray
                .map { it.jsonObject }
                .associateBy { it["syncId"]!!.jsonPrimitive.int }

            assertEquals("mal", bySyncId.getValue(1)["service"]!!.jsonPrimitive.content)
            assertNull(bySyncId.getValue(1)["ambiguous"])

            for (ambiguousId in listOf(6, 7)) {
                val entry = bySyncId.getValue(ambiguousId)
                assertEquals("ambiguous", entry["service"]!!.jsonPrimitive.content)
                assertTrue(entry["ambiguous"]!!.jsonPrimitive.boolean)
                val reason = entry["reason"]!!.jsonPrimitive.content
                assertTrue(reason.contains("syncId=$ambiguousId"), "Unexpected reason: $reason")
                assertEquals(0, entry["status"]!!.jsonPrimitive.int)
            }
        } finally {
            file.delete()
        }
    }

    @Test
    fun a01AllSevenPlatformsBidirectionalStatusAndUnknownRemainZero() {
        // Explicit wire-code verification against backend/server Tracker classes
        assertEquals(6, statusToWire("mal", 5))
        assertEquals(7, statusToWire("mal", 6))
        assertEquals(5, statusFromWire("mal", 6, legacy = false))
        assertEquals(6, statusFromWire("mal", 7, legacy = false))
        assertEquals(0, statusFromWire("mal", 5, legacy = false))

        assertEquals(3, statusToWire("bangumi", 1))
        assertEquals(2, statusToWire("bangumi", 2))
        assertEquals(4, statusToWire("bangumi", 3))
        assertEquals(5, statusToWire("bangumi", 4))
        assertEquals(1, statusToWire("bangumi", 5))
        assertEquals(1, statusFromWire("bangumi", 3, legacy = false))
        assertEquals(5, statusFromWire("bangumi", 1, legacy = false))

        assertEquals(0, statusToWire("mangaupdates", 1))
        assertEquals(2, statusToWire("mangaupdates", 2))
        assertEquals(4, statusToWire("mangaupdates", 3))
        assertEquals(3, statusToWire("mangaupdates", 4))
        assertEquals(1, statusToWire("mangaupdates", 5))
        assertEquals(-1, statusToWire("mangaupdates", 0))
        assertEquals(1, statusFromWire("mangaupdates", 0, legacy = false))
        assertEquals(0, statusFromWire("mangaupdates", -1, legacy = false))

        val supportedByPlatform = mapOf(
            "mal" to listOf(1, 2, 3, 4, 5, 6),
            "anilist" to listOf(1, 2, 3, 4, 5, 6),
            "kitsu" to listOf(1, 2, 3, 4, 5),
            "shikimori" to listOf(1, 2, 3, 4, 5, 6),
            "bangumi" to listOf(1, 2, 3, 4, 5),
            "mangaupdates" to listOf(1, 2, 3, 4, 5),
            "mangabaka" to listOf(1, 2, 3, 4, 5, 6),
        )

        for ((service, statuses) in supportedByPlatform) {
            for (canonical in statuses) {
                val wire = statusToWire(service, canonical)
                assertEquals(
                    canonical,
                    statusFromWire(service, wire, legacy = false),
                    "Failed round-trip for $service canonical=$canonical wire=$wire",
                )
            }
            assertEquals(0, statusFromWire(service, 99, legacy = false), "Unknown 99 for $service")
            val unknownWire = statusToWire(service, 0)
            assertEquals(0, statusFromWire(service, unknownWire, legacy = false), "Unknown 0 for $service")
        }

        // Full writeBackup -> readBackup round-trip with unknown statuses 0 and 99
        val file = Files.createTempFile("yomihime-a01-unknown-status", ".tachibk").toFile()
        try {
            val payload = Json.parseToJsonElement(
                """
                {
                  "books": [
                    {
                      "source": "500",
                      "url": "/unknown-status",
                      "title": "Unknown Status Book",
                      "tracking": [
                        {"service": "mal", "mediaId": 1, "status": 0},
                        {"service": "anilist", "mediaId": 2, "status": 99},
                        {"service": "bangumi", "mediaId": 3, "status": 0},
                        {"service": "mangaupdates", "mediaId": 4, "status": 0},
                        {"service": "mangaupdates", "mediaId": 5, "status": 99},
                        {"service": "mangabaka", "mediaId": 6, "status": 0}
                      ]
                    }
                  ]
                }
                """.trimIndent(),
            ).jsonObject
            assertEquals(1, writeBackup(file, payload))
            val tracking = readBackup(file)["books"]!!.jsonArray.single().jsonObject["tracking"]!!.jsonArray
                .map { it.jsonObject }
            assertEquals(6, tracking.size)
            for (entry in tracking) {
                assertEquals(
                    0,
                    entry["status"]!!.jsonPrimitive.int,
                    "Expected unknown status to stay 0 for ${entry["service"]}",
                )
            }
        } finally {
            file.delete()
        }
    }

    @Test
    fun a01HasMetaFalseDecimalProgressAndMultilineChineseEmojiNotes() {
        val file = Files.createTempFile("yomihime-a01-meta-decimal-notes", ".tachibk").toFile()
        try {
            val multilineNote = "第一行中文笔记 📚\n第二行：角色「爱丽丝」✨\n第三行 ❤️‍🔥"
            val payload = Json.parseToJsonElement(
                """
                {
                  "books": [
                    {
                      "source": "600",
                      "url": "/rich-book",
                      "title": "Rich Book",
                      "note": ${Json.encodeToString(JsonPrimitive.serializer(), JsonPrimitive(multilineNote))},
                      "memo": "{\"independent\":true}",
                      "tracking": [
                        {"service": "mal", "mediaId": 1001, "lastChapterRead": 0.5, "status": 5, "hasMeta": true},
                        {"service": "anilist", "mediaId": 2002, "syncedProgress": 7.75, "status": 0, "hasMeta": false},
                        {"service": "bangumi", "mediaId": 5005, "synced": 12.5, "status": 1, "hasMeta": true}
                      ]
                    }
                  ]
                }
                """.trimIndent(),
            ).jsonObject

            assertEquals(1, writeBackup(file, payload))
            val restored = readBackup(file)
            assertEquals("standard", restored["format"]!!.jsonPrimitive.content)
            val book = restored["books"]!!.jsonArray.single().jsonObject
            assertEquals(multilineNote, book["note"]!!.jsonPrimitive.content)
            assertEquals("""{"independent":true}""", book["memo"]!!.jsonPrimitive.content)

            val byService = book["tracking"]!!.jsonArray
                .map { it.jsonObject }
                .associateBy { it["service"]!!.jsonPrimitive.content }

            val mal = byService.getValue("mal")
            assertTrue(mal["hasMeta"]!!.jsonPrimitive.boolean)
            assertEquals(0.5f, mal["lastChapterRead"]!!.jsonPrimitive.float)
            assertEquals(5, mal["status"]!!.jsonPrimitive.int)

            val anilist = byService.getValue("anilist")
            assertFalse(anilist["hasMeta"]!!.jsonPrimitive.boolean)
            assertEquals(7.75f, anilist["lastChapterRead"]!!.jsonPrimitive.float)
            assertEquals(0, anilist["status"]!!.jsonPrimitive.int)

            val bangumi = byService.getValue("bangumi")
            assertTrue(bangumi["hasMeta"]!!.jsonPrimitive.boolean)
            assertEquals(12.5f, bangumi["lastChapterRead"]!!.jsonPrimitive.float)
            assertEquals(1, bangumi["status"]!!.jsonPrimitive.int)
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
