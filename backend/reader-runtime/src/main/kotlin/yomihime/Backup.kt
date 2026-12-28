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

// Read-only subset of the Tachiyomi/Suwayomi backup wire format. No credentials,
// preferences, extensions or filesystem paths are restored.
// Field 109 is intentionally omitted on the read model so ProtoBuf skips it
// regardless of whether it is wire type 0 (Suwayomi varint version) or wire
// type 2 (legacy embedded UTF-8 note); scanField109 extracts it directly.
@Serializable private data class Backup(
    @ProtoNumber(1) val books: List<Book> = emptyList(),
    @ProtoNumber(2) val categories: List<Category> = emptyList(),
)

@Serializable private data class WriteBackup(
    @ProtoNumber(1) val books: List<WriteBook> = emptyList(),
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
    @ProtoNumber(112) val memo: ByteArray = ByteArray(0),
    @ProtoNumber(9000) val meta: Map<String, String> = emptyMap(),
)

@Serializable private data class WriteBook(
    @ProtoNumber(1) val source: Long = 0,
    @ProtoNumber(2) val url: String = "",
    @ProtoNumber(3) val title: String = "",
    @ProtoNumber(9) val cover: String = "",
    @ProtoNumber(16) val chapters: List<Chapter> = emptyList(),
    @ProtoNumber(17) val categories: List<Int> = emptyList(),
    @ProtoNumber(18) val tracking: List<Tracking> = emptyList(),
    @ProtoNumber(100) val favorite: Boolean = true,
    @ProtoNumber(104) val history: List<Visit> = emptyList(),
    @ProtoNumber(109) val version: Long = 0L,
    @ProtoNumber(112) val memo: ByteArray = ByteArray(0),
    @ProtoNumber(9000) val meta: Map<String, String> = emptyMap(),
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

private const val META_BACKUP_FORMAT = "yomihime.backup.format"
private const val META_NOTES = "yomihime.v1.notes"
private const val META_TRACK_PREFIX = "yomihime.track."
private const val META_FIELDS = "yomihime.track.fields."
private const val META_TRACK_META_PREFIX = "yomihime.track.meta."
private const val META_TRACK_CONDITIONAL_PREFIX = "yomihime.track.conditional."

private val SYNC_ID_TO_SERVICE = mapOf(
    1 to "mal",
    2 to "anilist",
    3 to "kitsu",
    4 to "shikimori",
    5 to "bangumi",
    6 to "komga",
    7 to "mangaupdates",
    8 to "kavita",
    9 to "suwayomi",
    11 to "mangabaka",
)

private val SERVICE_TO_SYNC_ID = SYNC_ID_TO_SERVICE.entries.associate { (id, svc) -> svc to id }

private val STANDARD_ONLY_SYNC_IDS = setOf(8, 9, 11)
private val AMBIGUOUS_SYNC_IDS = setOf(6, 7)

// Canonical Yomihime status codes:
// 1 = READING, 2 = COMPLETED, 3 = ON_HOLD/PAUSED, 4 = DROPPED,
// 5 = PLAN_TO_READ/PLANNING, 6 = REPEATING/REREADING, 0 = UNKNOWN.
// Wire values verified against backend/server TrackerManager & tracker classes.
private val CANONICAL_TO_WIRE_STATUS: Map<String, Map<Int, Int>> = mapOf(
    "mal" to mapOf(1 to 1, 2 to 2, 3 to 3, 4 to 4, 5 to 6, 6 to 7),
    "anilist" to mapOf(1 to 1, 2 to 2, 3 to 3, 4 to 4, 5 to 5, 6 to 6),
    "kitsu" to mapOf(1 to 1, 2 to 2, 3 to 3, 4 to 4, 5 to 5),
    "shikimori" to mapOf(1 to 1, 2 to 2, 3 to 3, 4 to 4, 5 to 5, 6 to 6),
    "bangumi" to mapOf(1 to 3, 2 to 2, 3 to 4, 4 to 5, 5 to 1),
    "mangaupdates" to mapOf(1 to 0, 2 to 2, 3 to 4, 4 to 3, 5 to 1),
    "mangabaka" to mapOf(1 to 1, 2 to 2, 3 to 3, 4 to 4, 5 to 5, 6 to 6),
)

private val WIRE_TO_CANONICAL_STATUS: Map<String, Map<Int, Int>> =
    CANONICAL_TO_WIRE_STATUS.mapValues { (_, table) ->
        table.entries.associate { (canonical, wire) -> wire to canonical }
    }

internal fun statusToWire(service: String, canonical: Int): Int {
    val normalized = service.trim().lowercase()
    val table = CANONICAL_TO_WIRE_STATUS[normalized]
    if (table != null) {
        return table[canonical] ?: if (normalized == "mangaupdates") -1 else 0
    }
    return if (canonical in 1..6) canonical else 0
}

internal fun statusFromWire(service: String?, wire: Int, legacy: Boolean): Int {
    if (legacy) return if (wire in 1..6) wire else 0
    val normalized = service?.trim()?.lowercase() ?: return 0
    val table = WIRE_TO_CANONICAL_STATUS[normalized]
    if (table != null) {
        return table[wire] ?: 0
    }
    return if (wire in 1..6) wire else 0
}

private data class Field109Scan(
    val legacyNotes: Map<Int, String>,
    val varintVersionBooks: Set<Int>,
)

// Single-pass scan over top-level Backup.books (field 1, wire type 2) to inspect
// field 109 wire type per book:
// - wire type 2: legacy embedded UTF-8 note string
// - wire type 0: standard Suwayomi varint version
private fun scanField109(raw: ByteArray): Field109Scan {
    val input = ProtoWireReader(raw)
    val legacyNotes = mutableMapOf<Int, String>()
    val varintVersionBooks = mutableSetOf<Int>()
    var index = 0
    while (input.hasRemaining()) {
        val tag = input.readTag()
        if (tag != 10) {
            input.skipField(tag and 7)
            continue
        }
        val (start, end) = input.readBytesSlice()
        val book = ProtoWireReader(raw, start, end)
        while (book.hasRemaining()) {
            val fieldTag = book.readTag()
            val fieldNum = fieldTag ushr 3
            val wireType = fieldTag and 7
            when {
                fieldNum == 109 && wireType == 2 -> legacyNotes[index] = book.readString()
                fieldNum == 109 && wireType == 0 -> {
                    book.readVarint()
                    varintVersionBooks.add(index)
                }
                else -> book.skipField(wireType)
            }
        }
        index++
    }
    return Field109Scan(legacyNotes = legacyNotes, varintVersionBooks = varintVersionBooks)
}

private fun Map<String, String>.hasStandardFormatMeta(): Boolean =
    containsKey(META_BACKUP_FORMAT) ||
        containsKey(META_NOTES) ||
        keys.any { it.startsWith(META_TRACK_PREFIX) }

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
    val scan = scanField109(raw)
    val books = backup.books
    val labels = backup.categories.filter { it.name.isNotBlank() }.associate { it.order to it.name }
    require(books.isNotEmpty()) { "No manga in backup" }

    val backupHasStandardSyncId = books.any { b -> b.tracking.any { it.syncId in STANDARD_ONLY_SYNC_IDS } }
    val backupHasStandardMeta = books.any { b -> b.meta.hasStandardFormatMeta() }
    val backupHasVarint109 = scan.varintVersionBooks.isNotEmpty()
    val backupHasMemo = books.any { b -> b.memo.isNotEmpty() }
    val backupHasLegacy109 = scan.legacyNotes.isNotEmpty()

    val bookFormats = books.mapIndexed { index, b ->
        val bookHasLegacy109 = index in scan.legacyNotes
        val bookHasStandardEvidence =
            (index in scan.varintVersionBooks) ||
                b.meta.hasStandardFormatMeta() ||
                b.memo.isNotEmpty() ||
                backupHasStandardSyncId
        when {
            bookHasStandardEvidence -> "standard"
            bookHasLegacy109 -> "legacy_embedded"
            backupHasStandardMeta || backupHasVarint109 || backupHasMemo -> "standard"
            backupHasLegacy109 -> "legacy_embedded"
            else -> "ambiguous"
        }
    }

    val detectedFormat = when {
        bookFormats.any { it == "standard" } -> "standard"
        bookFormats.any { it == "legacy_embedded" } -> "legacy_embedded"
        else -> "ambiguous"
    }

    return buildJsonObject {
        put("total", books.size)
        put("format", detectedFormat)
        putJsonArray("books") {
            books.forEachIndexed { index, b ->
                if (!b.favorite || b.source == 0L || b.url.isBlank()) return@forEachIndexed
                val bookFormat = bookFormats[index]
                val legacy = bookFormat == "legacy_embedded"
                val isV2Backup = b.meta[META_BACKUP_FORMAT] == "2"
                val visits = mutableMapOf<String, Long>()
                b.history.forEach { v ->
                    if (v.url.isNotBlank() && v.timestamp > 0L) {
                        val prev = visits[v.url] ?: 0L
                        if (v.timestamp > prev) visits[v.url] = v.timestamp
                    }
                }
                val note = when {
                    b.meta.containsKey(META_NOTES) -> b.meta[META_NOTES].orEmpty()
                    legacy -> scan.legacyNotes[index].orEmpty()
                    else -> ""
                }
                val memo = if (b.memo.isNotEmpty()) b.memo.toString(Charsets.UTF_8) else ""

                addJsonObject {
                    put("source", b.source.toString())
                    put("title", b.title.ifBlank { b.url })
                    put("url", b.url)
                    put("cover", b.cover)
                    put("note", note)
                    put("memo", memo)
                    put("format", bookFormat)
                    putJsonArray("labels") {
                        b.categories.mapNotNull { labels[it] }.filter { it.isNotBlank() }.distinct().forEach { add(it) }
                    }
                    putJsonArray("tracking") {
                        b.tracking.forEach { t ->
                            val mediaId = if (t.mediaId > 0L) t.mediaId else t.mediaIdInt.toLong()
                            if (t.syncId <= 0 || mediaId <= 0L) return@forEach
                            val isAmbiguousEntry = bookFormat == "ambiguous" && t.syncId in AMBIGUOUS_SYNC_IDS
                            addJsonObject {
                                put("syncId", t.syncId)
                                if (isAmbiguousEntry) {
                                    put("service", "ambiguous")
                                    put("ambiguous", true)
                                    put("reason", "无法区分旧内置版与原版备份格式，syncId=${t.syncId} 存在平台歧义")
                                    put("hasMeta", false)
                                    put("libraryId", t.libraryId)
                                    put("mediaId", mediaId)
                                    put("title", t.title)
                                    put("lastChapterRead", t.lastChapterRead)
                                    put("status", 0)
                                    put("score", t.score)
                                    put("startedReadingDate", t.startedReadingDate)
                                    put("finishedReadingDate", t.finishedReadingDate)
                                    put("private", t.private)
                                } else {
                                    val service = when {
                                        legacy && t.syncId == 6 -> "mangaupdates"
                                        legacy && t.syncId == 7 -> "mangabaka"
                                        else -> SYNC_ID_TO_SERVICE[t.syncId]
                                    }
                                    // Unknown IDs must never silently map to another platform.
                                    put("service", service ?: "unsupported")
                                    val canonical = statusFromWire(service, t.status, legacy)
                                    val explicitMetaFlag =
                                        b.meta["$META_TRACK_META_PREFIX${t.syncId}"]
                                            ?: b.meta["$META_TRACK_CONDITIONAL_PREFIX${t.syncId}"]
                                    val hasMeta = when {
                                        explicitMetaFlag != null -> explicitMetaFlag.equals("true", ignoreCase = true)
                                        isV2Backup -> false
                                        else -> canonical > 0 ||
                                            t.score > 0f ||
                                            t.startedReadingDate > 0L ||
                                            t.finishedReadingDate > 0L ||
                                            t.private ||
                                            t.title.isNotBlank() ||
                                            t.libraryId > 0L
                                    }
                                    put("hasMeta", hasMeta)
                                    put("libraryId", t.libraryId)
                                    put("mediaId", mediaId)
                                    put("title", t.title)
                                    put("lastChapterRead", t.lastChapterRead)
                                    val fields = b.meta["$META_FIELDS${t.syncId}"]?.split(",")?.toSet()
                                    fun present(key: String, nonDefault: Boolean) =
                                        hasMeta && (fields?.contains(key) ?: nonDefault)
                                    if (present("status", canonical > 0)) put("status", canonical)
                                    if (present("score", t.score > 0f)) put("score", t.score)
                                    if (present("startDate", t.startedReadingDate > 0L)) put("startedReadingDate", t.startedReadingDate)
                                    if (present("finishDate", t.finishedReadingDate > 0L)) put("finishedReadingDate", t.finishedReadingDate)
                                    if (present("private", t.private)) put("private", t.private)
                                }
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
        "REPEATING", "REREADING" -> 6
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
        val memo: ByteArray,
        val version: Long,
        val explicitMeta: Map<Int, String>,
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
        val memoStr = obj.str("memo")
        val memo = if (memoStr.isNotEmpty()) memoStr.toByteArray(Charsets.UTF_8) else ByteArray(0)
        val version = obj.longOr("version", 0L).coerceAtLeast(0L)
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
        val explicitMeta = mutableMapOf<Int, String>()
        val tracking = extractTrackingEntries(obj).mapNotNull { (fallbackService, tr) ->
            val serviceName = tr.str("service").trim().ifEmpty { fallbackService.trim() }.lowercase()
            val syncId = tr.intOr("syncId", 0).takeIf { it > 0 }
                ?: SERVICE_TO_SYNC_ID[serviceName]
                ?: return@mapNotNull null
            val resolvedService = SYNC_ID_TO_SERVICE[syncId] ?: serviceName
            val mediaId = tr.longOr("mediaId", 0L).takeIf { it > 0L }
                ?: tr.longOr("media", 0L).takeIf { it > 0L }
                ?: return@mapNotNull null
            val startedReadingDate = parseTrackDateMs(tr["startedReadingDate"])
                .takeIf { it > 0L }
                ?: parseTrackDateMs(tr["startDate"])
            val finishedReadingDate = parseTrackDateMs(tr["finishedReadingDate"])
                .takeIf { it > 0L }
                ?: parseTrackDateMs(tr["finishDate"])
            val hasMeta = tr.boolOr("hasMeta", true)
            if (hasMeta) {
                explicitMeta[syncId] = listOf("status", "score", "private", "startDate", "finishDate")
                    .filter { key ->
                        (tr[key] ?: when (key) {
                            "startDate" -> tr["startedReadingDate"]
                            "finishDate" -> tr["finishedReadingDate"]
                            else -> null
                        })?.let { it !is JsonNull } == true
                    }.joinToString(",")
            }
            val canonicalStatus = parseTrackStatus(tr["status"])
            Tracking(
                syncId = syncId,
                libraryId = tr.longOr("libraryId", 0L),
                mediaIdInt = if (mediaId in 1L..Int.MAX_VALUE.toLong()) mediaId.toInt() else 0,
                title = tr.str("title"),
                lastChapterRead = tr.floatOr(
                    "lastChapterRead",
                    tr.floatOr("syncedProgress", tr.floatOr("synced", 0f)),
                ).coerceAtLeast(0f),
                score = tr.floatOr("score", 0f).coerceAtLeast(0f),
                status = statusToWire(resolvedService, canonicalStatus),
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
                memo = memo,
                version = version,
                explicitMeta = explicitMeta,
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
        WriteBook(
            source = b.source,
            url = b.url,
            title = b.title,
            cover = b.cover,
            chapters = b.chapters,
            categories = b.labels.mapNotNull { categoryOrder[it] },
            tracking = b.tracking,
            favorite = true,
            history = b.history,
            version = b.version,
            memo = b.memo,
            meta = buildMap {
                put(META_BACKUP_FORMAT, "2")
                put(META_NOTES, b.notes)
                for ((id, fields) in b.explicitMeta) {
                    put("$META_TRACK_META_PREFIX$id", "true")
                    put("$META_FIELDS$id", fields)
                }
            },
        )
    }

    require(books.isNotEmpty()) { "No exportable online manga in backup" }
    val backup = WriteBackup(books = books, categories = categories)
    val bytes = ProtoBuf.encodeToByteArray(WriteBackup.serializer(), backup)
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
