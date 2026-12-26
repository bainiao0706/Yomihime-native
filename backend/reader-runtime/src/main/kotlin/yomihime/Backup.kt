@file:OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
package yomihime

import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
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
    @ProtoNumber(100) val favorite: Boolean = true,
    @ProtoNumber(104) val history: List<Visit> = emptyList(),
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
                    putJsonArray("labels") {
                        b.categories.mapNotNull { labels[it] }.filter { it.isNotBlank() }.distinct().forEach { add(it) }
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

fun writeBackup(file: File, payload: JsonObject): Int {
    val rawBooks = payload["books"] as? JsonArray ?: JsonArray(emptyList())
    data class ParsedBook(
        val source: Long,
        val url: String,
        val title: String,
        val cover: String,
        val labels: List<String>,
        val chapters: List<Chapter>,
        val history: List<Visit>,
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
        parsed.add(
            ParsedBook(
                source = sourceLong,
                url = url,
                title = title,
                cover = cover,
                labels = labels,
                chapters = chapters,
                history = history,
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
            favorite = true,
            history = b.history,
        )
    }

    val backup = Backup(books = books, categories = categories)
    val bytes = ProtoBuf.encodeToByteArray(Backup.serializer(), backup)
    val parentDir = file.absoluteFile.parentFile ?: File(".")
    parentDir.mkdirs()
    val tmpPath = Files.createTempFile(parentDir.toPath(), ".${file.name}.", ".tmp")
    try {
        FileOutputStream(tmpPath.toFile()).use { fos ->
            val out = BufferedOutputStream(fos)
            val gz = GZIPOutputStream(out)
            gz.write(bytes)
            gz.finish()
            out.flush()
            fos.fd.sync()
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
