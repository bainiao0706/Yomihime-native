package yomihime

import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.float
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.protobuf.ProtoBuf
import kotlinx.serialization.protobuf.ProtoNumber
import java.io.FileOutputStream
import java.nio.file.Files
import java.util.zip.GZIPOutputStream
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue

class BackupTest {
    @Test
    fun absentFieldsStayAbsentButExplicitZeroAndFalseSurvive() {
        val file = java.io.File.createTempFile("presence", ".tachibk")
        try {
            val snapshot = Json.parseToJsonElement("""{"books":[{"source":"123","url":"/x","title":"M",
                "tracks":{"anilist":{"media":12,"status":"reading","hasMeta":true},
                "mal":{"media":34,"score":0,"private":false,"hasMeta":true}}}]}""").jsonObject
            writeBackup(file, snapshot)
            val tracks = readBackup(file)["books"]!!.jsonArray.single().jsonObject["tracking"]!!.jsonArray
                .associate { it.jsonObject["service"]!!.jsonPrimitive.content to it.jsonObject }
            val ani = tracks.getValue("anilist")
            assertEquals(1, ani["status"]!!.jsonPrimitive.int)
            assertEquals(null, ani["private"])
            assertEquals(null, ani["score"])
            assertEquals(null, ani["startedReadingDate"])
            assertEquals(false, tracks.getValue("mal")["private"]!!.jsonPrimitive.boolean)
            assertEquals(0f, tracks.getValue("mal")["score"]!!.jsonPrimitive.float)
        } finally {
            file.delete()
        }
    }

    @Test
    fun emptyExportPreservesReadableBackup() {
        val file = Files.createTempFile("yomihime-backup", ".tachibk").toFile()
        try {
            val payload = Json.parseToJsonElement("""{"books":[{"source":"12","url":"/one","title":"中文"}]}""").jsonObject
            assertEquals(1, writeBackup(file, payload))
            val original = readBackup(file)
            assertFailsWith<IllegalArgumentException> {
                writeBackup(file, Json.parseToJsonElement("""{"books":[{"source":"local"}]}""").jsonObject)
            }
            assertEquals(original, readBackup(file))
        } finally {
            file.delete()
        }
    }

    @Test
    fun roundTripsChaptersOrderNoteAndAllSevenTrackers() {
        val file = Files.createTempFile("yomihime-backup-full", ".tachibk").toFile()
        try {
            val payload = Json.parseToJsonElement(
                """
                {
                  "books": [
                    {
                      "source": "42",
                      "url": "/manga/42",
                      "title": "Test Manga",
                      "cover": "https://example.com/c.jpg",
                      "note": "Read up to arc 3\nFavorite character: Alice",
                      "labels": ["Favorites", "Action"],
                      "chapters": [
                        {"url": "/ch/3", "name": "Ch. 3", "page": 1, "finished": 0, "bookmark": 1, "visited": 1700000300000},
                        {"url": "/ch/2", "name": "Ch. 2", "page": 12, "finished": 0, "bookmark": 0, "visited": 1700000200000},
                        {"url": "/ch/1", "name": "Ch. 1", "page": 20, "finished": 1, "bookmark": 0, "visited": 1700000100000}
                      ],
                      "tracking": [
                        {"service": "mal", "libraryId": 101, "mediaId": 1001, "title": "MAL Title", "lastChapterRead": 12.5, "status": 1, "score": 8.5, "startedReadingDate": 1700000000000, "finishedReadingDate": 1700050000000, "private": false},
                        {"service": "anilist", "libraryId": 102, "mediaId": 2002, "title": "AniList Title", "lastChapterRead": 15.0, "status": 2, "score": 9.0, "startedReadingDate": 1700000000000, "finishedReadingDate": 0, "private": true},
                        {"service": "kitsu", "mediaId": 3003, "title": "Kitsu Title", "lastChapterRead": 5.0, "status": 1, "score": 7.5},
                        {"service": "shikimori", "mediaId": 4004, "title": "Shiki Title", "lastChapterRead": 4.0, "status": 3, "score": 8.0},
                        {"service": "bangumi", "mediaId": 5005, "title": "BGM Title", "lastChapterRead": 6.0, "status": 1, "score": 8.0},
                        {"service": "mangaupdates", "mediaId": 9876543210123, "title": "MU Title", "lastChapterRead": 7.0, "status": 1, "score": 7.0},
                        {"service": "mangabaka", "mediaId": 7007, "title": "MB Title", "lastChapterRead": 8.0, "status": 1, "score": 9.5, "private": true}
                      ]
                    }
                  ]
                }
                """.trimIndent(),
            ).jsonObject

            assertEquals(1, writeBackup(file, payload))
            val restored = readBackup(file)
            assertEquals(1, restored["total"]!!.jsonPrimitive.int)
            val book = restored["books"]!!.jsonArray.single().jsonObject

            // Note round-trip
            assertEquals("Read up to arc 3\nFavorite character: Alice", book["note"]!!.jsonPrimitive.content)

            // Chapter ordering round-trip
            val chapters = book["chapters"]!!.jsonArray.map { it.jsonObject }
            assertEquals(listOf("/ch/3", "/ch/2", "/ch/1"), chapters.map { it["url"]!!.jsonPrimitive.content })
            assertEquals(1, chapters[0]["bookmark"]!!.jsonPrimitive.int)
            assertEquals(12, chapters[1]["page"]!!.jsonPrimitive.int)
            assertEquals(1, chapters[2]["finished"]!!.jsonPrimitive.int)

            // Tracker bindings round-trip across all 7 services (including 64-bit mediaId)
            val tracking = book["tracking"]!!.jsonArray.map { it.jsonObject }
            assertEquals(7, tracking.size)
            assertEquals(
                listOf("mal", "anilist", "kitsu", "shikimori", "bangumi", "mangaupdates", "mangabaka"),
                tracking.map { it["service"]!!.jsonPrimitive.content },
            )
            assertEquals(listOf(1, 2, 3, 4, 5, 7, 11), tracking.map { it["syncId"]!!.jsonPrimitive.int })

            val mal = tracking[0]
            assertEquals(101L, mal["libraryId"]!!.jsonPrimitive.long)
            assertEquals(1001L, mal["mediaId"]!!.jsonPrimitive.long)
            assertEquals("MAL Title", mal["title"]!!.jsonPrimitive.content)
            assertEquals(12.5f, mal["lastChapterRead"]!!.jsonPrimitive.float)
            assertEquals(1, mal["status"]!!.jsonPrimitive.int)
            assertEquals(8.5f, mal["score"]!!.jsonPrimitive.float)
            assertEquals(1700000000000L, mal["startedReadingDate"]!!.jsonPrimitive.long)
            assertEquals(1700050000000L, mal["finishedReadingDate"]!!.jsonPrimitive.long)
            assertEquals(false, mal["private"]!!.jsonPrimitive.boolean)

            val anilist = tracking[1]
            assertEquals(true, anilist["private"]!!.jsonPrimitive.boolean)

            val mu = tracking[5]
            assertEquals(9876543210123L, mu["mediaId"]!!.jsonPrimitive.long)
        } finally {
            file.delete()
        }
    }

    @OptIn(ExperimentalSerializationApi::class)
    @Serializable
    private data class LegacyBackup(
        @ProtoNumber(1) val books: List<LegacyBook> = emptyList(),
    )

    @OptIn(ExperimentalSerializationApi::class)
    @Serializable
    private data class LegacyBook(
        @ProtoNumber(1) val source: Long = 0,
        @ProtoNumber(2) val url: String = "",
        @ProtoNumber(3) val title: String = "",
        @ProtoNumber(100) val favorite: Boolean = true,
        @ProtoNumber(199) val unknownExtraField: String = "ignored-by-reader",
    )

    @OptIn(ExperimentalSerializationApi::class)
    @Test
    fun legacyBackupWithoutNotesOrTrackersParsesCleanly() {
        val file = Files.createTempFile("yomihime-legacy", ".tachibk").toFile()
        try {
            val legacy = LegacyBackup(
                books = listOf(
                    LegacyBook(
                        source = 99L,
                        url = "/legacy/1",
                        title = "Legacy Title",
                        favorite = true,
                    )
                )
            )
            val bytes = ProtoBuf.encodeToByteArray(LegacyBackup.serializer(), legacy)
            GZIPOutputStream(FileOutputStream(file)).use { it.write(bytes) }

            val restored = readBackup(file)
            val book = restored["books"]!!.jsonArray.single().jsonObject
            assertEquals("99", book["source"]!!.jsonPrimitive.content)
            assertEquals("Legacy Title", book["title"]!!.jsonPrimitive.content)
            assertEquals("", book["note"]!!.jsonPrimitive.content)
            assertTrue(book["tracking"]!!.jsonArray.isEmpty())
        } finally {
            file.delete()
        }
    }
}
