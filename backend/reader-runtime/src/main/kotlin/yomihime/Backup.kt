@file:OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
package yomihime

import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import kotlinx.serialization.protobuf.ProtoBuf
import kotlinx.serialization.protobuf.ProtoNumber

// Read-only subset of the Tachiyomi backup wire format. No credentials,
// preferences, extensions or filesystem paths are restored.
@Serializable private data class Backup(
    @ProtoNumber(1) val books: List<Book> = emptyList(),
    @ProtoNumber(2) val categories: List<Category> = emptyList(),
)
@Serializable private data class Category(
    @ProtoNumber(1) val name: String = "",
    @ProtoNumber(2) val order: Int = 0,
)
@Serializable private data class Book(
    @ProtoNumber(1) val source: Long = 0,
    @ProtoNumber(2) val url: String = "",
    @ProtoNumber(3) val title: String = "",
    @ProtoNumber(9) val cover: String = "",
    @ProtoNumber(16) val chapters: List<Chapter> = emptyList(),
    @ProtoNumber(17) val categories: List<Int> = emptyList(),
    @ProtoNumber(18) val tracking: List<Tracking> = emptyList(),
    @ProtoNumber(100) val favorite: Boolean = true,
    @ProtoNumber(104) val history: List<Visit> = emptyList(),
    @ProtoNumber(109) val notes: String = "",
)
@Serializable private data class Chapter(
    @ProtoNumber(1) val url: String = "",
    @ProtoNumber(2) val name: String = "",
    @ProtoNumber(4) val read: Boolean = false,
    @ProtoNumber(5) val bookmark: Boolean = false,
    @ProtoNumber(6) val page: Int = 0,
    @ProtoNumber(10) val order: Int = 0,
)
@Serializable private data class Visit(
    @ProtoNumber(1) val url: String = "",
    @ProtoNumber(2) val timestamp: Long = 0,
)
@Serializable private data class Tracking(
    @ProtoNumber(1) val syncId: Int = 0,
    @ProtoNumber(2) val libraryId: Long = 0L,
    @ProtoNumber(3) val mediaIdInt: Int = 0,
    @ProtoNumber(5) val title: String = "",
    @ProtoNumber(6) val lastChapterRead: Float = 0f,
    @ProtoNumber(8) val score: Float = 0f,
    @ProtoNumber(9) val status: Int = 0,
    @ProtoNumber(10) val startedReadingDate: Long = 0L,
    @ProtoNumber(11) val finishedReadingDate: Long = 0L,
    @ProtoNumber(12) val private: Boolean = false,
    @ProtoNumber(100) val mediaId: Long = 0L,
)

private val SYNC_ID_TO_SERVICE = mapOf(
    1 to "mal",
    2 to "anilist",
    3 to "kitsu",
    4 to "shikimori",
    5 to "bangumi",
    6 to "mangaupdates",
    7 to "mangabaka",
)

private val SERVICE_TO_SYNC_ID = SYNC_ID_TO_SERVICE.entries.associate { (id, svc) -> svc to id }

fun readBackup(file: File): JsonObject {
    require(file.isFile) { "Backup file not found" }
    val limit = 48 * 1024 * 1024
    val raw = file.inputStream().buffered().use { input ->
        input.mark(2)
        val gz = input.read() == 31 && input.read() == 139
        input.reset()
        if (!gz && file.length() > limit) {
            throw IllegalArgumentException("Invalid backup size")
        }
        (if (gz) GZIPInputStream(input) else input).use { it.readNBytes(limit + 1) }
    }
    require(raw.size in 1..limit) { "Invalid backup size" }
    val backup = ProtoBuf.decodeFromByteArray(Backup.serializer(), raw)
    val books = backup.books
    val labels = backup.categories.filter { it.name.isNotBlank() }.associate { it.order to it.name }
    require(books.isNotEmpty()) { "No manga in backup" }
    return buildJsonObject {
        put("total", books.size)
        putJsonArray("books") {
            books.filter { it.favorite && it.source != 0L && it.url.isNotBlank() }.forEach { b ->
                val visits = mutableMapOf<String, Long>()
                b.history.forEach { v ->
                    if (v.url.isNotBlank() && v.timestamp > 0L) {
                        val prev = visits[v.url] ?: 0L
                        if (v.timestamp > prev) visits[v.url] = v.timestamp
                    }
                }
                addJsonObject {
                    put("source", b.source.toString())
                    put("title", b.title.ifBlank { b.url })
                    put("url", b.url)
                    put("cover", b.cover)
                    put("note", b.notes)
                    putJsonArray("labels") {
                        b.categories.mapNotNull { labels[it] }.filter { it.isNotBlank() }.distinct().forEach { add(it) }
                    }
                    putJsonArray("tracking") {
                        b.tracking.forEach { t ->
                            val mediaId = if (t.mediaId > 0L) t.mediaId else t.mediaIdInt.toLong()
                            if (t.syncId <= 0 || mediaId <= 0L) return@forEach
                            addJsonObject {
                                put("syncId", t.syncId)
                                SYNC_ID_TO_SERVICE[t.syncId]?.let { put("service", it) }
                                put("libraryId", t.libraryId)
                                put("mediaId", mediaId)
                                put("title", t.title)
                                put("lastChapterRead", t.lastChapterRead)
                                put("status", t.status)
                                put("score", t.score)
                                put("startedReadingDate", t.startedReadingDate)
                                put("finishedReadingDate", t.finishedReadingDate)
                                put("private", t.private)
                            }
                        }
                    }
                    putJsonArray("chapters") {
                        b.chapters
                            .filter { it.url.isNotBlank() }
                            .sortedByDescending { it.order }
                            .groupBy { it.url }
                            .values
                            .forEach { group ->
                                val c = group.first()
                                addJsonObject {
                                    put("url", c.url)
                                    put("name", c.name.ifBlank { c.url })
                                    put("finished", if (group.any { it.read }) 1 else 0)
                                    put("bookmark", if (group.any { it.bookmark }) 1 else 0)
                                    put("page", group.maxOf { it.page.coerceIn(0, Int.MAX_VALUE - 1) } + 1)
                                    put("visited", (visits[c.url] ?: 0L).coerceIn(0L, 253402300799999L) * 1000)
                                }
                            }
                    }
                }
            }
        }
    }
}

private fun JsonObject.str(key: String): String =
    (this[key] as? JsonPrimitive)?.contentOrNull ?: ""

private fun JsonObject.intOr(key: String, default: Int = 0): Int =
    (this[key] as? JsonPrimitive)?.intOrNull ?: default

private fun JsonObject.longOr(key: String, default: Long = 0L): Long =
    (this[key] as? JsonPrimitive)?.longOrNull ?: default

private fun JsonObject.floatOr(key: String, default: Float = 0f): Float =
    (this[key] as? JsonPrimitive)?.floatOrNull?.takeIf { it.isFinite() } ?: default

private fun JsonObject.boolOr(key: String, default: Boolean = false): Boolean =
    (this[key] as? JsonPrimitive)?.booleanOrNull ?: default

internal fun parseTrackStatus(el: JsonElement?): Int {
    val prim = el as? JsonPrimitive ?: return 0
    if (!prim.isString) return prim.intOrNull ?: 0
    val raw = prim.content.trim()
    if (raw.isEmpty()) return 0
    raw.toIntOrNull()?.let { return it }
    return when (raw.uppercase()) {
        "READING" -> 1
        "COMPLETED" -> 2
        "PAUSED", "ON_HOLD" -> 3
        "DROPPED" -> 4
        "PLANNING", "PLAN_TO_READ" -> 5
        "REPEATING" -> 6
        else -> 0
    }
}

internal fun parseTrackDateMs(el: JsonElement?): Long {
    val prim = el as? JsonPrimitive ?: return 0L
    if (!prim.isString) return (prim.longOrNull ?: 0L).coerceAtLeast(0L)
    val raw = prim.content.trim()
    if (raw.isEmpty()) return 0L
    raw.toLongOrNull()?.let { return it.coerceAtLeast(0L) }
    return runCatching {
        LocalDate.parse(raw)
            .atStartOfDay(ZoneOffset.UTC)
            .toInstant()
            .toEpochMilli()
            .coerceAtLeast(0L)
    }.getOrDefault(0L)
}

private fun extractTrackingEntries(obj: JsonObject): List<Pair<String, JsonObject>> {
    val raw = obj["tracking"]?.takeUnless { it is JsonNull } ?: obj["tracks"] ?: return emptyList()
    return when (raw) {
        is JsonArray -> raw.mapNotNull { it as? JsonObject }.map { "" to it }
        is JsonObject -> raw.entries.mapNotNull { (svc, value) ->
            val trackObj = value as? JsonObject ?: return@mapNotNull null
            svc to trackObj
        }
        else -> emptyList()
    }
}

fun writeBackup(file: File, payload: JsonObject): Int {
    val rawBooks = payload["books"] as? JsonArray ?: JsonArray(emptyList())
    data class ParsedBook(
        val source: Long,
        val url: String,
        val title: String,
        val cover: String,
        val notes: String,
        val labels: List<String>,
        val chapters: List<Chapter>,
        val history: List<Visit>,
        val tracking: List<Tracking>,
    )

    val parsed = mutableListOf<ParsedBook>()
    val categoryNames = sortedSetOf<String>()

    for (item in rawBooks) {
        val obj = item as? JsonObject ?: continue
        val sourceStr = obj.str("source")
        val sourceLong = sourceStr.toLongOrNull()
        if (sourceLong == null || sourceLong == 0L) continue
        val url = obj.str("url")
        if (url.isBlank()) continue
        val title = obj.str("title").ifBlank { url }
        val cover = obj.str("cover")
        val notes = obj.str("note").ifEmpty { obj.str("notes") }
        val labels = (obj["labels"] as? JsonArray)
            ?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
            ?.filter { it.isNotBlank() }
            ?.distinct()
            .orEmpty()
        categoryNames.addAll(labels)

        val chapters = mutableListOf<Chapter>()
        val history = mutableListOf<Visit>()
        val rawChapters = (obj["chapters"] as? JsonArray)?.mapNotNull { it as? JsonObject }.orEmpty()
        rawChapters.forEachIndexed { idx, ch ->
            val chUrl = ch.str("url")
            if (chUrl.isBlank()) return@forEachIndexed
            val chName = ch.str("name").ifBlank { chUrl }
            val page = ch.intOr("page", 1)
            val finished = ch.intOr("finished", 0)
            val bookmark = ch.intOr("bookmark", 0)
            val visited = ch.longOr("visited", 0L)
            chapters.add(
                Chapter(
                    url = chUrl,
                    name = chName,
                    read = finished == 1,
                    bookmark = bookmark == 1,
                    page = (page - 1).coerceAtLeast(0),
                    order = rawChapters.size - 1 - idx,
                )
            )
            if (visited > 0L) {
                val ts = visited / 1000L
                if (ts > 0L) {
                    history.add(Visit(url = chUrl, timestamp = ts))
                }
            }
        }
        val tracking = extractTrackingEntries(obj).mapNotNull { (fallbackService, tr) ->
            val serviceName = tr.str("service").trim().ifEmpty { fallbackService.trim() }.lowercase()
            val syncId = tr.intOr("syncId", 0).takeIf { it > 0 }
                ?: SERVICE_TO_SYNC_ID[serviceName]
                ?: return@mapNotNull null
            val mediaId = tr.longOr("mediaId", 0L).takeIf { it > 0L }
                ?: tr.longOr("media", 0L).takeIf { it > 0L }
                ?: return@mapNotNull null
            val startedReadingDate = parseTrackDateMs(tr["startedReadingDate"])
                .takeIf { it > 0L }
                ?: parseTrackDateMs(tr["startDate"])
            val finishedReadingDate = parseTrackDateMs(tr["finishedReadingDate"])
                .takeIf { it > 0L }
                ?: parseTrackDateMs(tr["finishDate"])
            Tracking(
                syncId = syncId,
                libraryId = tr.longOr("libraryId", 0L),
                mediaIdInt = if (mediaId in 1L..Int.MAX_VALUE.toLong()) mediaId.toInt() else 0,
                title = tr.str("title"),
                lastChapterRead = tr.floatOr("lastChapterRead", tr.floatOr("synced", 0f)).coerceAtLeast(0f),
                score = tr.floatOr("score", 0f).coerceAtLeast(0f),
                status = parseTrackStatus(tr["status"]),
                startedReadingDate = startedReadingDate,
                finishedReadingDate = finishedReadingDate,
                private = tr.boolOr("private", false),
                mediaId = mediaId,
            )
        }
        parsed.add(
            ParsedBook(
                source = sourceLong,
                url = url,
                title = title,
                cover = cover,
                notes = notes,
                labels = labels,
                chapters = chapters,
                history = history,
                tracking = tracking,
            )
        )
    }

    val categoryOrder = mutableMapOf<String, Int>()
    val categories = categoryNames.mapIndexed { idx, name ->
        categoryOrder[name] = idx
        Category(name = name, order = idx)
    }
    val books = parsed.map { b ->
        Book(
            source = b.source,
            url = b.url,
            title = b.title,
            cover = b.cover,
            chapters = b.chapters,
            categories = b.labels.mapNotNull { categoryOrder[it] },
            tracking = b.tracking,
            favorite = true,
            history = b.history,
            notes = b.notes,
        )
    }

    require(books.isNotEmpty()) { "No exportable online manga in backup" }
    val backup = Backup(books = books, categories = categories)
    val bytes = ProtoBuf.encodeToByteArray(Backup.serializer(), backup)
    require(bytes.size <= 48 * 1024 * 1024) { "Backup exceeds import size limit" }
    val parentDir = file.absoluteFile.parentFile ?: File(".")
    parentDir.mkdirs()
    val tmpPath = Files.createTempFile(parentDir.toPath(), ".${file.name}.", ".tmp")
    try {
        FileOutputStream(tmpPath.toFile()).use { fos ->
            val out = BufferedOutputStream(fos)
            GZIPOutputStream(out).use { gz ->
                gz.write(bytes)
                gz.finish()
                gz.flush()
                fos.fd.sync()
            }
        }
        try {
            Files.move(
                tmpPath,
                file.toPath(),
                StandardCopyOption.REPLACE_EXISTING,
                StandardCopyOption.ATOMIC_MOVE,
            )
        } catch (_: AtomicMoveNotSupportedException) {
            Files.move(
                tmpPath,
                file.toPath(),
                StandardCopyOption.REPLACE_EXISTING,
            )
        }
    } catch (e: Throwable) {
        runCatching { Files.deleteIfExists(tmpPath) }
        throw e
    }
    return books.size
}
