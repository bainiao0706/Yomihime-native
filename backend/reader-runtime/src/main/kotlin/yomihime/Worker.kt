package yomihime

import com.android.apksig.ApkVerifier
import com.googlecode.d2j.dex.Dex2jar
import com.googlecode.d2j.reader.MultiDexFileReader
import com.googlecode.dex2jar.tools.BaksmaliBaseDexExceptionHandler
import eu.kanade.tachiyomi.App
import eu.kanade.tachiyomi.createAppModule
import eu.kanade.tachiyomi.network.GET
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.source.SourceFactory
import eu.kanade.tachiyomi.source.model.*
import eu.kanade.tachiyomi.source.online.HttpSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.*
import net.dongliu.apk.parser.ApkFile
import org.bouncycastle.jce.provider.BouncyCastleProvider
import org.koin.core.context.GlobalContext
import org.koin.core.context.startKoin
import suwayomi.tachidesk.manga.impl.util.ConstructorRepairReader
import xyz.nulldev.androidcompat.*
import xyz.nulldev.androidcompat.webkit.CookieManagerImpl
import xyz.nulldev.ts.config.configManagerModule
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method
import java.net.URLClassLoader
import java.net.URLConnection
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.FileSystems
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.security.Security
import java.util.Base64
import java.util.Locale
import java.util.concurrent.atomic.AtomicLong
import java.util.jar.JarFile
import java.util.zip.GZIPInputStream
import java.util.zip.ZipFile
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import org.w3c.dom.Element
import javax.xml.parsers.DocumentBuilderFactory
import kotlin.system.exitProcess

private const val CONVERT_APK_MAX_BYTES = 64L * 1024 * 1024
private const val IMAGES_BATCH_MAX_TOTAL_BYTES = 64L * 1024L * 1024L
private const val DEFAULT_OP_TIMEOUT_MS = 120_000L
private const val LONG_OP_TIMEOUT_MS = 300_000L

private fun opTimeoutMs(op: String?): Long = when (op) {
    "convert", "images", "backup", "export_backup" -> LONG_OP_TIMEOUT_MS
    else -> DEFAULT_OP_TIMEOUT_MS
}

private fun convert(apk: File, target: File) {
    val targetParent = requireNotNull(target.absoluteFile.parentFile) { "Target has no parent directory" }
    val apkParent = requireNotNull(apk.absoluteFile.parentFile) { "APK has no parent directory" }
    require(!target.exists() && targetParent.canonicalFile == apkParent.canonicalFile)
    require(apk.isFile && apk.length() in 1..CONVERT_APK_MAX_BYTES) { "APK file exceeds 64 MiB limit" }
    val handler = BaksmaliBaseDexExceptionHandler()
    val parentPath = targetParent.toPath()
    val tempPath = Files.createTempFile(parentPath, "${target.name}.", ".tmp")
    // Dex2jar opens the destination as a new zip filesystem; remove the 0-byte placeholder first.
    Files.deleteIfExists(tempPath)
    try {
        Dex2jar.from(ConstructorRepairReader(MultiDexFileReader.open(apk.readBytes())))
            .withExceptionHandler(handler).skipDebug(true).dontSanitizeNames(true).computeFrames(true).to(tempPath)
        check(!handler.hasException()) { "DEX conversion failed" }
        FileSystems.newFileSystem(tempPath).use { fs ->
            ZipFile(apk).use { z ->
                val manifestEntry = requireNotNull(z.getEntry("AndroidManifest.xml")) { "Missing AndroidManifest.xml" }
                if (manifestEntry.size > META_MANIFEST_MAX_BYTES) {
                    throw IOException("AndroidManifest.xml exceeds 2 MiB limit")
                }
                val rawManifest = z.getInputStream(manifestEntry).use { it.readNBytes(META_MANIFEST_MAX_BYTES + 1) }
                if (rawManifest.isEmpty() || rawManifest.size > META_MANIFEST_MAX_BYTES) {
                    throw IOException("AndroidManifest.xml missing or exceeds 2 MiB limit")
                }
                val manifestXml = ApkFile(apk).use { it.manifestXml }
                if (manifestXml == null ||
                    manifestXml.length > META_MANIFEST_MAX_BYTES ||
                    manifestXml.toByteArray(Charsets.UTF_8).size > META_MANIFEST_MAX_BYTES
                ) {
                    throw IOException("AndroidManifest.xml missing or exceeds 2 MiB limit")
                }
                Files.writeString(fs.getPath("/AndroidManifest.xml"), manifestXml)
                var totalCopied = 0L
                val buffer = ByteArray(8192)
                for (e in z.entries()) {
                    if (e.isDirectory || !(e.name.startsWith("assets/") || e.name.startsWith("res/") || e.name == "resources.arsc")) continue
                    require('\\' !in e.name && ".." !in e.name.split('/'))
                    val rootPath = fs.getPath("/")
                    val dst = fs.getPath("/" + e.name).normalize()
                    require(dst.startsWith(rootPath) && dst.parent != null && dst != rootPath) { "Invalid zip entry path: ${e.name}" }
                    Files.createDirectories(dst.parent)
                    z.getInputStream(e).use { input ->
                        Files.newOutputStream(dst).use { out ->
                            var n = input.read(buffer)
                            while (n >= 0) {
                                totalCopied += n
                                if (totalCopied > JAR_SIG_MAX_TOTAL_BYTES) {
                                    throw IOException("APK decompressed resources exceed 256 MiB limit")
                                }
                                out.write(buffer, 0, n)
                                n = input.read(buffer)
                            }
                        }
                    }
                }
            }
        }
        try {
            Files.move(tempPath, target.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } catch (_: AtomicMoveNotSupportedException) {
            Files.move(tempPath, target.toPath(), StandardCopyOption.REPLACE_EXISTING)
        }
    } finally {
        runCatching { Files.deleteIfExists(tempPath) }
    }
}

private fun entry(file: File, expectedPackage: String?, expectedCode: String?): String = ZipFile(file).use { z ->
    val parser = DocumentBuilderFactory.newInstance().apply {
        setFeature("http://apache.org/xml/features/disallow-doctype-decl", true)
        isNamespaceAware = true
    }.newDocumentBuilder()
    val manifestEntry = requireNotNull(z.getEntry("AndroidManifest.xml"))
    if (manifestEntry.size > META_MANIFEST_MAX_BYTES) {
        throw IOException("AndroidManifest.xml exceeds 2 MiB limit")
    }
    val manifestBytes = z.getInputStream(manifestEntry).use { it.readNBytes(META_MANIFEST_MAX_BYTES + 1) }
    if (manifestBytes.isEmpty() || manifestBytes.size > META_MANIFEST_MAX_BYTES) {
        throw IOException("AndroidManifest.xml missing or exceeds 2 MiB limit")
    }
    val doc = manifestBytes.inputStream().use { parser.parse(it) }
    val pkg = doc.documentElement.getAttribute("package")
    val meta = doc.getElementsByTagName("meta-data")
    val ns = "http://schemas.android.com/apk/res/android"
    if (expectedPackage != null) {
        require(pkg == expectedPackage && doc.documentElement.getAttributeNS(ns, "versionCode") == expectedCode) {
            "插件包名或版本与仓库索引不匹配"
        }
    }
    for (i in 0 until meta.length) {
        val fields = meta.item(i).attributes
        val key = fields.getNamedItemNS(ns, "name")?.nodeValue
        if (key == "tachiyomi.extension.class" || key == "tachiyomi.extension.factory") {
            val name = fields.getNamedItemNS(ns, "value")?.nodeValue
            if (!name.isNullOrBlank()) {
                return@use if (name.startsWith(".")) pkg + name else name
            }
        }
    }
    error("Missing extension class")
}

private fun sha256Hex(bytes: ByteArray): String {
    val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
    val chars = CharArray(digest.size * 2)
    val hex = "0123456789abcdef"
    for (i in digest.indices) {
        val v = digest[i].toInt() and 0xFF
        chars[i * 2] = hex[v ushr 4]
        chars[i * 2 + 1] = hex[v and 0x0F]
    }
    return String(chars)
}

private fun isJarSignatureEntry(name: String): Boolean {
    val upper = name.uppercase()
    if (!upper.startsWith("META-INF/")) return false
    val rel = upper.removePrefix("META-INF/")
    if ('/' in rel) return false
    return rel == "MANIFEST.MF" ||
        rel.endsWith(".SF") ||
        rel.endsWith(".RSA") ||
        rel.endsWith(".DSA") ||
        rel.endsWith(".EC") ||
        rel.startsWith("SIG-")
}

/**
 * Checks whether an APK Signing Block with v2 or v3 scheme IDs is present.
 * Note: This only detects block presence for reporting on failures —
 * cryptographic APK v1/v2/v3/v3.1 verification is performed by [ApkVerifier].
 */
private fun detectApkSigningBlock(file: File): Pair<Boolean, Boolean> {
    var hasV2 = false
    var hasV3 = false
    try {
        RandomAccessFile(file, "r").use { raf ->
            val fileLen = raf.length()
            if (fileLen < 22) return false to false
            val maxTail = minOf(fileLen, 65535L + 22L).toInt()
            val tailStart = fileLen - maxTail
            val tail = ByteArray(maxTail)
            raf.seek(tailStart)
            raf.readFully(tail)
            var eocdIndex = -1
            for (i in maxTail - 22 downTo 0) {
                if (tail[i] == 0x50.toByte() &&
                    tail[i + 1] == 0x4B.toByte() &&
                    tail[i + 2] == 0x05.toByte() &&
                    tail[i + 3] == 0x06.toByte()
                ) {
                    val commentLen = ((tail[i + 20].toInt() and 0xFF) or
                        ((tail[i + 21].toInt() and 0xFF) shl 8))
                    if (i + 22 + commentLen == maxTail) {
                        eocdIndex = i
                        break
                    }
                }
            }
            if (eocdIndex < 0) return false to false
            val cdOffset = ByteBuffer.wrap(tail, eocdIndex + 16, 4)
                .order(ByteOrder.LITTLE_ENDIAN).int.toLong() and 0xFFFFFFFFL
            if (cdOffset == 0xFFFFFFFFL || cdOffset < 32L || cdOffset > tailStart + eocdIndex) {
                return false to false
            }
            val footer = ByteArray(24)
            raf.seek(cdOffset - 24L)
            raf.readFully(footer)
            val magic = String(footer, 8, 16, Charsets.US_ASCII)
            if (magic != "APK Sig Block 42") return false to false
            val footerSize = ByteBuffer.wrap(footer, 0, 8)
                .order(ByteOrder.LITTLE_ENDIAN).long
            if (footerSize < 24L || footerSize > cdOffset - 8L) return false to false
            val blockStart = cdOffset - footerSize - 8L
            if (blockStart < 0L) return false to false
            val header = ByteArray(8)
            raf.seek(blockStart)
            raf.readFully(header)
            val headerSize = ByteBuffer.wrap(header, 0, 8)
                .order(ByteOrder.LITTLE_ENDIAN).long
            if (headerSize != footerSize) return false to false
            var pos = blockStart + 8L
            val pairsEnd = cdOffset - 24L
            val pairHeader = ByteArray(12)
            while (pos + 12L <= pairsEnd) {
                raf.seek(pos)
                raf.readFully(pairHeader)
                val bb = ByteBuffer.wrap(pairHeader).order(ByteOrder.LITTLE_ENDIAN)
                val pairLen = bb.long
                if (pairLen < 4L || pairLen > pairsEnd - pos - 8L) break
                val id = bb.int
                when (id) {
                    0x7109871a -> hasV2 = true
                    0xf05368c0.toInt(), 0x1b93ad61 -> hasV3 = true
                }
                pos += 8L + pairLen
            }
        }
    } catch (_: Throwable) {
        return false to false
    }
    return hasV2 to hasV3
}

/**
 * Cryptographically verifies APK v1/v2/v3/v3.1 signatures via [ApkVerifier]
 * (`apksig`) and JAR v1 signatures via [JarFile] (`verify = true`).
 *
 * Fails closed (`signatureVerified = false`, `signers = []`) whenever
 * verification fails, no verified signer certificate is present, or an error
 * occurs.
 */
private fun inspectSignature(file: File): JsonObject {
    require(file.isFile) { "插件文件不存在或不是常规文件" }
    return if (file.extension.equals("apk", ignoreCase = true)) {
        inspectApkSignature(file)
    } else {
        inspectJarSignature(file)
    }
}

private fun inspectApkSignature(file: File): JsonObject {
    val (blockV2Present, blockV3Present) = detectApkSigningBlock(file)
    val entryCount = runCatching {
        ZipFile(file).use { zip ->
            var count = 0
            val entries = zip.entries()
            while (entries.hasMoreElements()) {
                val entry = entries.nextElement()
                if (!entry.isDirectory && !isJarSignatureEntry(entry.name)) {
                    count++
                }
            }
            count
        }
    }.getOrDefault(0)
    var verifiedSigners = emptyList<String>()
    var signatureVerified = false
    var scheme = "none"
    var apkV2Present = blockV2Present
    var apkV3Present = blockV3Present
    var hasUnsignedEntry = false
    var error: String? = null
    try {
        val result = ApkVerifier.Builder(file).build().verify()
        apkV2Present = blockV2Present || result.isVerifiedUsingV2Scheme
        apkV3Present = blockV3Present ||
            result.isVerifiedUsingV3Scheme ||
            result.isVerifiedUsingV31Scheme
        if (result.isVerified) {
            val certs = result.signerCertificates
            verifiedSigners = certs
                .map { sha256Hex(it.encoded) }
                .distinct()
                .sorted()
            if (verifiedSigners.isNotEmpty()) {
                signatureVerified = true
                scheme = when {
                    result.isVerifiedUsingV31Scheme -> "apk-v3.1"
                    result.isVerifiedUsingV3Scheme -> "apk-v3"
                    result.isVerifiedUsingV2Scheme -> "apk-v2"
                    result.isVerifiedUsingV1Scheme -> "apk-v1"
                    else -> "none"
                }
                if (scheme == "none") {
                    signatureVerified = false
                    verifiedSigners = emptyList()
                    error = "未能识别已验证的 APK 签名方案"
                }
            } else {
                error = "未找到有效签名证书"
            }
        } else {
            val firstError = result.errors.firstOrNull()?.toString()
            error = (firstError ?: "APK 签名验证未通过").take(300)
            hasUnsignedEntry = result.errors.any {
                val name = it.issue.name
                name.contains("UNSIGNED") ||
                    name.contains("UNPROTECTED") ||
                    name.contains("NO_SIG")
            }
        }
    } catch (e: Exception) {
        verifiedSigners = emptyList()
        signatureVerified = false
        scheme = "none"
        error = (e.message ?: e.toString()).take(300)
    }
    return buildJsonObject {
        putJsonArray("signers") {
            verifiedSigners.forEach { add(it) }
        }
        put("signatureVerified", signatureVerified)
        put("scheme", scheme)
        put("apkV2Present", apkV2Present)
        put("apkV3Present", apkV3Present)
        put("hasUnsignedEntry", hasUnsignedEntry)
        put("entryCount", entryCount)
        if (error != null) put("error", error)
    }
}

private const val JAR_SIG_MAX_TOTAL_BYTES = 256L * 1024 * 1024

private fun inspectJarSignature(file: File): JsonObject {
    val (apkV2Present, apkV3Present) = detectApkSigningBlock(file)
    var commonSigners: MutableSet<String>? = null
    var hasUnsignedEntry = false
    var entryCount = 0
    var v1Failed = false
    var v1Error: String? = null
    var totalRead = 0L
    val buffer = ByteArray(8192)
    try {
        JarFile(file, true).use { jar ->
            val entries = jar.entries()
            while (entries.hasMoreElements()) {
                val entry = entries.nextElement()
                if (entry.isDirectory || isJarSignatureEntry(entry.name)) continue
                entryCount++
                try {
                    jar.getInputStream(entry).use { input ->
                        var n = input.read(buffer)
                        while (n >= 0) {
                            totalRead += n
                            if (totalRead > JAR_SIG_MAX_TOTAL_BYTES) {
                                v1Failed = true
                                v1Error = "JAR decompressed size exceeds limit"
                                break
                            }
                            n = input.read(buffer)
                        }
                    }
                } catch (e: Exception) {
                    v1Failed = true
                    v1Error = (e.message ?: e.toString()).take(300)
                    break
                }
                if (v1Failed) break
                val entrySigners = buildSet {
                    val codeSigners = entry.codeSigners
                    if (!codeSigners.isNullOrEmpty()) {
                        for (cs in codeSigners) {
                            cs.signerCertPath.certificates.firstOrNull()?.encoded?.let {
                                add(sha256Hex(it))
                            }
                        }
                    } else {
                        entry.certificates?.firstOrNull()?.encoded?.let {
                            add(sha256Hex(it))
                        }
                    }
                }
                if (entrySigners.isEmpty()) {
                    hasUnsignedEntry = true
                    commonSigners = mutableSetOf()
                } else if (commonSigners == null) {
                    commonSigners = entrySigners.toMutableSet()
                } else {
                    commonSigners.retainAll(entrySigners)
                }
            }
        }
    } catch (e: Exception) {
        v1Failed = true
        v1Error = (e.message ?: e.toString()).take(300)
    }
    val verifiedSigners = if (!v1Failed && !hasUnsignedEntry && entryCount > 0) {
        commonSigners?.sorted().orEmpty()
    } else {
        emptyList()
    }
    val signatureVerified = verifiedSigners.isNotEmpty()
    val scheme = when {
        signatureVerified -> "v1"
        v1Failed -> "v1-invalid"
        apkV3Present -> "v3-unverified"
        apkV2Present -> "v2-unverified"
        else -> "none"
    }
    return buildJsonObject {
        putJsonArray("signers") {
            verifiedSigners.forEach { add(it) }
        }
        put("signatureVerified", signatureVerified)
        put("scheme", scheme)
        put("apkV2Present", apkV2Present)
        put("apkV3Present", apkV3Present)
        put("hasUnsignedEntry", hasUnsignedEntry)
        put("entryCount", entryCount)
        if (v1Error != null) put("error", v1Error)
    }
}

private const val PROTO_REPO_MAX_BYTES = 16 * 1024 * 1024
private const val PROTO_REPO_MAX_ENTRIES = 10_000
private const val META_MANIFEST_MAX_BYTES = 2 * 1024 * 1024
private const val META_ICON_MAX_BYTES = 256 * 1024
private const val ANDROID_NS = "http://schemas.android.com/apk/res/android"
private const val EXTENSION_FEATURE = "tachiyomi.extension"

internal class ProtoWireReader(
    private val data: ByteArray,
    private var pos: Int = 0,
    private val end: Int = data.size,
) {
    fun hasRemaining(): Boolean = pos < end

    fun readVarint(): Long {
        var result = 0L
        var shift = 0
        for (i in 0 until 10) {
            if (pos >= end) throw IllegalArgumentException("Truncated protobuf varint")
            val b = data[pos++].toInt() and 0xFF
            if (i == 9 && (b and 0x7E) != 0) {
                throw IllegalArgumentException("Malformed protobuf varint")
            }
            result = result or ((b and 0x7F).toLong() shl shift)
            if ((b and 0x80) == 0) return result
            shift += 7
        }
        throw IllegalArgumentException("Malformed protobuf varint")
    }

    fun readTag(): Int {
        val raw = readVarint()
        if (raw <= 0L || raw > 0xFFFFFFFFL) {
            throw IllegalArgumentException("Invalid protobuf tag")
        }
        val tag = raw.toInt()
        if ((tag ushr 3) == 0) {
            throw IllegalArgumentException("Invalid protobuf field number 0")
        }
        return tag
    }

    fun readBytesSlice(): Pair<Int, Int> {
        val len = readVarint()
        if (len < 0L || len > (end - pos).toLong()) {
            throw IllegalArgumentException("Protobuf length out of bounds")
        }
        val start = pos
        pos += len.toInt()
        return start to pos
    }

    fun readString(): String {
        val (s, e) = readBytesSlice()
        return String(data, s, e - s, Charsets.UTF_8)
    }

    fun skipField(wireType: Int) {
        when (wireType) {
            0 -> readVarint()
            1 -> {
                if (end - pos < 8) throw IllegalArgumentException("Truncated 64-bit field")
                pos += 8
            }
            2 -> readBytesSlice()
            5 -> {
                if (end - pos < 4) throw IllegalArgumentException("Truncated 32-bit field")
                pos += 4
            }
            else -> throw IllegalArgumentException("Unsupported protobuf wire type $wireType")
        }
    }
}

private fun decodeProtoResources(data: ByteArray, start: Int, end: Int): Triple<String, String, String> {
    var apkUrl = ""
    var iconUrl = ""
    var jarUrl = ""
    val reader = ProtoWireReader(data, start, end)
    while (reader.hasRemaining()) {
        val tag = reader.readTag()
        val field = tag ushr 3
        val wt = tag and 0x7
        when {
            field == 1 && wt == 2 -> apkUrl = reader.readString()
            field == 2 && wt == 2 -> iconUrl = reader.readString()
            field == 501 && wt == 2 -> jarUrl = reader.readString()
            else -> reader.skipField(wt)
        }
    }
    return Triple(apkUrl, iconUrl, jarUrl)
}

private fun decodeProtoSourceLang(data: ByteArray, start: Int, end: Int): String {
    var lang = ""
    val reader = ProtoWireReader(data, start, end)
    while (reader.hasRemaining()) {
        val tag = reader.readTag()
        val field = tag ushr 3
        val wt = tag and 0x7
        if (field == 3 && wt == 2) {
            lang = reader.readString()
        } else {
            reader.skipField(wt)
        }
    }
    return lang
}

private fun decodeProtoExtension(data: ByteArray, start: Int, end: Int): JsonObject? {
    var name = ""
    var pkg = ""
    var apkUrl = ""
    var iconUrl = ""
    var jarUrl = ""
    var version = ""
    var code = 0L
    var contentWarning = 0L
    val langs = LinkedHashSet<String>()
    val reader = ProtoWireReader(data, start, end)
    while (reader.hasRemaining()) {
        val tag = reader.readTag()
        val field = tag ushr 3
        val wt = tag and 0x7
        when {
            field == 1 && wt == 2 -> name = reader.readString()
            field == 2 && wt == 2 -> pkg = reader.readString()
            field == 3 && wt == 2 -> {
                val (s, e) = reader.readBytesSlice()
                val res = decodeProtoResources(data, s, e)
                if (res.first.isNotEmpty()) apkUrl = res.first
                if (res.second.isNotEmpty()) iconUrl = res.second
                if (res.third.isNotEmpty()) jarUrl = res.third
            }
            field == 5 && wt == 0 -> code = reader.readVarint()
            field == 6 && wt == 2 -> version = reader.readString()
            field == 7 && wt == 0 -> contentWarning = reader.readVarint()
            field == 8 && wt == 2 -> {
                val (s, e) = reader.readBytesSlice()
                val lang = decodeProtoSourceLang(data, s, e).trim()
                if (lang.isNotEmpty()) langs.add(lang)
            }
            else -> reader.skipField(wt)
        }
    }
    if (pkg.isBlank() && name.isBlank()) return null
    val url = jarUrl.ifBlank { apkUrl }
    val lang = if (langs.size == 1) langs.first() else "all"
    val nsfw = contentWarning == 2L || contentWarning == 3L
    return buildJsonObject {
        put("name", name)
        put("pkg", pkg)
        put("url", url)
        put("iconUrl", iconUrl)
        put("version", version)
        put("code", code)
        put("lang", lang)
        put("nsfw", nsfw)
    }
}

private fun decodeProtoExtensionList(
    data: ByteArray,
    start: Int,
    end: Int,
    maxEntries: Int = PROTO_REPO_MAX_ENTRIES,
): List<JsonObject> {
    val entries = mutableListOf<JsonObject>()
    val reader = ProtoWireReader(data, start, end)
    while (reader.hasRemaining() && entries.size < maxEntries) {
        val tag = reader.readTag()
        val field = tag ushr 3
        val wt = tag and 0x7
        if (field == 1 && wt == 2) {
            val (s, e) = reader.readBytesSlice()
            decodeProtoExtension(data, s, e)?.let { entries.add(it) }
        } else {
            reader.skipField(wt)
        }
    }
    return entries
}

private fun JsonObject.strOrEmpty(vararg keys: String): String {
    for (k in keys) {
        val v = (this[k] as? JsonPrimitive)?.contentOrNull
        if (!v.isNullOrBlank()) return v
    }
    return ""
}

private fun normalizeJsonRepoEntry(obj: JsonObject): JsonObject? {
    val name = obj.strOrEmpty("name")
    val pkg = obj.strOrEmpty("pkg", "packageName")
    if (pkg.isBlank() && name.isBlank()) return null
    val resources = obj["resources"] as? JsonObject
    val url = obj.strOrEmpty("jarUrl", "url", "apkUrl", "apk")
        .ifBlank { resources?.strOrEmpty("jarUrl", "apkUrl").orEmpty() }
    val iconUrl = obj.strOrEmpty("iconUrl")
        .ifBlank { resources?.strOrEmpty("iconUrl").orEmpty() }
    val version = obj.strOrEmpty("version", "versionName")
    val code = (obj["code"] as? JsonPrimitive)?.longOrNull
        ?: (obj["versionCode"] as? JsonPrimitive)?.longOrNull
        ?: 0L
    val sources = obj["sources"] as? JsonArray
    val derivedLang = if (sources != null) {
        val langs = sources.mapNotNull { el ->
            (el as? JsonObject)?.strOrEmpty("lang", "language")?.takeIf { it.isNotBlank() }
        }.toSet()
        if (langs.size == 1) langs.first() else "all"
    } else {
        "all"
    }
    val lang = obj.strOrEmpty("lang").ifBlank { derivedLang }
    val nsfwPrim = obj["nsfw"] as? JsonPrimitive
    val cwPrim = obj["contentWarning"] as? JsonPrimitive
    val nsfw = when {
        nsfwPrim != null -> nsfwPrim.booleanOrNull
            ?: ((nsfwPrim.longOrNull ?: 0L) != 0L)
        cwPrim != null -> {
            val cwInt = cwPrim.longOrNull
            if (cwInt != null) {
                cwInt == 2L || cwInt == 3L
            } else {
                val cwText = cwPrim.contentOrNull.orEmpty().uppercase()
                cwText.endsWith("NSFW") || cwText.endsWith("MIXED")
            }
        }
        else -> false
    }
    return buildJsonObject {
        put("name", name)
        put("pkg", pkg)
        put("url", url)
        put("iconUrl", iconUrl)
        put("version", version)
        put("code", code)
        put("lang", lang)
        put("nsfw", nsfw)
        // Preserve the same integrity check as the Dart JSON catalog path.
        obj["sha256"]?.let { put("sha256", it) }
    }
}

private fun tryParseJsonRepo(raw: ByteArray): JsonArray? {
    var offset = 0
    if (raw.size >= 3 &&
        raw[0] == 0xEF.toByte() &&
        raw[1] == 0xBB.toByte() &&
        raw[2] == 0xBF.toByte()
    ) {
        offset = 3
    }
    while (offset < raw.size && raw[offset].toInt().let { it == 0x20 || it == 0x09 || it == 0x0A || it == 0x0D }) {
        offset++
    }
    if (offset >= raw.size) return null
    val first = raw[offset].toInt() and 0xFF
    if (first != '['.code && first != '{'.code) return null
    val text = String(raw, offset, raw.size - offset, Charsets.UTF_8)
    val root = runCatching { Json.parseToJsonElement(text) }.getOrNull() ?: return null
    val items: List<JsonElement> = when (root) {
        is JsonArray -> root
        is JsonObject -> {
            val direct = root["extensions"] as? JsonArray
            val nested = (root["extensionList"] as? JsonObject)?.get("extensions") as? JsonArray
            direct ?: nested ?: emptyList()
        }
        else -> emptyList()
    }
    return buildJsonArray {
        var count = 0
        for (el in items) {
            if (count >= PROTO_REPO_MAX_ENTRIES) break
            (el as? JsonObject)?.let(::normalizeJsonRepoEntry)?.let {
                add(it)
                count++
            }
        }
    }
}

private fun readProtoRepo(file: File): JsonArray {
    require(file.isFile) { "Repo index file not found" }
    val raw = file.inputStream().buffered().use { input ->
        input.mark(2)
        val b0 = input.read()
        val b1 = input.read()
        input.reset()
        val gz = b0 == 0x1F && b1 == 0x8B
        if (!gz && file.length() > PROTO_REPO_MAX_BYTES) {
            throw IllegalArgumentException("Repo index exceeds 16 MiB limit")
        }
        (if (gz) GZIPInputStream(input) else input).use { it.readNBytes(PROTO_REPO_MAX_BYTES + 1) }
    }
    require(raw.size in 1..PROTO_REPO_MAX_BYTES) { "Invalid repo index size" }
    tryParseJsonRepo(raw)?.let { return it }

    // Prefer wrapped lists over legacy entries without retaining offsets for
    // every field in an untrusted index. Bound output across all wrappers.
    val entries = mutableListOf<JsonObject>()
    for (wanted in listOf(101, 1)) {
        val reader = ProtoWireReader(raw)
        var found = false
        while (reader.hasRemaining()) {
            val tag = reader.readTag()
            val wt = tag and 0x7
            if (tag ushr 3 != wanted || wt != 2 || entries.size >= PROTO_REPO_MAX_ENTRIES) {
                reader.skipField(wt)
                continue
            }
            found = true
            val (s, e) = reader.readBytesSlice()
            if (wanted == 101) {
                entries.addAll(decodeProtoExtensionList(raw, s, e, PROTO_REPO_MAX_ENTRIES - entries.size))
            } else {
                val decoded = try {
                    decodeProtoExtension(raw, s, e)
                } catch (_: IllegalArgumentException) {
                    null
                }
                if (decoded != null && decoded.strOrEmpty("pkg").isNotBlank()) entries.add(decoded)
            }
        }
        if (found) break
    }
    return JsonArray(entries)
}

private fun Element.androidAttr(name: String): String =
    getAttributeNS(ANDROID_NS, name).ifEmpty { getAttribute("android:$name") }

private fun isRasterImageBytes(bytes: ByteArray): Boolean {
    if (bytes.size >= 8 &&
        bytes[0] == 0x89.toByte() &&
        bytes[1] == 0x50.toByte() &&
        bytes[2] == 0x4E.toByte() &&
        bytes[3] == 0x47.toByte()
    ) return true
    if (bytes.size >= 12 &&
        bytes[0] == 0x52.toByte() &&
        bytes[1] == 0x49.toByte() &&
        bytes[2] == 0x46.toByte() &&
        bytes[3] == 0x46.toByte() &&
        bytes[8] == 0x57.toByte() &&
        bytes[9] == 0x45.toByte() &&
        bytes[10] == 0x42.toByte() &&
        bytes[11] == 0x50.toByte()
    ) return true
    if (bytes.size >= 3 &&
        bytes[0] == 0xFF.toByte() &&
        bytes[1] == 0xD8.toByte() &&
        bytes[2] == 0xFF.toByte()
    ) return true
    return false
}

private fun cleanExtensionDisplayName(raw: String): String =
    raw.trim().replaceFirst(Regex("^Tachiyomi:\\s*", RegexOption.IGNORE_CASE), "").trim()

private fun deriveExtensionLangFromPkg(pkg: String): String {
    val match = Regex("^eu\\.kanade\\.tachiyomi\\.extension\\.([a-zA-Z0-9_-]+)\\.").find(pkg.trim())
    return match?.groupValues?.getOrNull(1)?.lowercase().orEmpty()
}

private fun iconCandidateRank(entryName: String): Int {
    val lower = entryName.lowercase()
    val extBonus = when {
        lower.endsWith(".png") -> 3
        lower.endsWith(".webp") -> 2
        lower.endsWith(".jpg") || lower.endsWith(".jpeg") -> 1
        else -> return -1
    }
    val fileName = lower.substringAfterLast('/')
    if (lower == "icon.png" || lower == "icon.webp" || lower == "icon.jpg" || lower == "icon.jpeg") {
        return 50 + extBonus
    }
    val isMipmap = lower.startsWith("res/mipmap")
    val isDrawable = lower.startsWith("res/drawable")
    if (!isMipmap && !isDrawable) return -1
    val isLauncher = fileName.startsWith("ic_launcher")
    if (!isLauncher) return -1
    val base = if (isMipmap) 100 else 60
    val density = when {
        "xxxhdpi" in lower -> 50
        "xxhdpi" in lower -> 40
        "xhdpi" in lower -> 30
        "hdpi" in lower -> 20
        "mdpi" in lower -> 10
        else -> 5
    }
    val roundPenalty = if ("_round." in fileName) -4 else 0
    return base + density + roundPenalty + extBonus
}

private fun extractIconBase64(file: File): String {
    if (file.extension.equals("apk", ignoreCase = true)) {
        val fromApkParser = runCatching {
            ApkFile(file).use { apk ->
                apk.allIcons
                    .asSequence()
                    .mapNotNull { face ->
                        val data = face.data ?: return@mapNotNull null
                        if (data.isEmpty() || data.size > META_ICON_MAX_BYTES) return@mapNotNull null
                        if (!isRasterImageBytes(data)) return@mapNotNull null
                        data
                    }
                    .maxByOrNull { it.size }
            }
        }.getOrNull()
        if (fromApkParser != null) {
            return Base64.getEncoder().encodeToString(fromApkParser)
        }
    }
    return ZipFile(file).use { zip ->
        var bestEntry: java.util.zip.ZipEntry? = null
        var bestRank = -1
        val entries = zip.entries()
        while (entries.hasMoreElements()) {
            val entry = entries.nextElement()
            if (entry.isDirectory) continue
            if (entry.size > META_ICON_MAX_BYTES) continue
            val rank = iconCandidateRank(entry.name)
            if (rank > bestRank) {
                bestRank = rank
                bestEntry = entry
            }
        }
        val chosen = bestEntry ?: return@use ""
        val bytes = zip.getInputStream(chosen).use { it.readNBytes(META_ICON_MAX_BYTES + 1) }
        if (bytes.isEmpty() || bytes.size > META_ICON_MAX_BYTES) "" else Base64.getEncoder().encodeToString(bytes)
    }
}

private fun readManifestXml(file: File, isApk: Boolean): String? {
    val raw = ZipFile(file).use { zip ->
        val entry = zip.getEntry("AndroidManifest.xml") ?: return@use null
        if (entry.size > META_MANIFEST_MAX_BYTES) return@use null
        zip.getInputStream(entry).use { it.readNBytes(META_MANIFEST_MAX_BYTES + 1) }
    } ?: return null
    if (raw.isEmpty() || raw.size > META_MANIFEST_MAX_BYTES) return null
    if (!isApk) {
        val text = String(raw, Charsets.UTF_8).removePrefix("\uFEFF")
        if (text.trimStart().startsWith("<")) {
            return text.takeIf { it.length <= META_MANIFEST_MAX_BYTES }
        }
    }
    val xml = ApkFile(file).use { it.manifestXml }
    return xml?.takeIf { it.length <= META_MANIFEST_MAX_BYTES }
}

internal fun inspectMeta(file: File): JsonObject {
    var hasExtensionFeature = false
    var libVersion = ""
    var libVersionCompatible = true
    var nsfw = false
    var iconBase64 = ""
    var pkg = ""
    var name = ""
    var version = ""
    var code = 0L
    var lang = ""
    var error: String? = null
    try {
        require(file.isFile) { "Extension file not found" }
        val isApk = file.extension.equals("apk", ignoreCase = true)
        if (isApk) {
            runCatching {
                ApkFile(file).use { apk ->
                    val apkMeta = apk.apkMeta
                    if (apkMeta != null) {
                        pkg = apkMeta.packageName?.trim().orEmpty()
                        name = apkMeta.label?.trim().orEmpty()
                        version = apkMeta.versionName?.trim().orEmpty()
                        code = apkMeta.versionCode ?: 0L
                    }
                }
            }
        }
        val manifestXml = readManifestXml(file, isApk)
        if (manifestXml != null) {
            val parser = DocumentBuilderFactory.newInstance().apply {
                setFeature("http://apache.org/xml/features/disallow-doctype-decl", true)
                isNamespaceAware = true
            }.newDocumentBuilder()
            val doc = manifestXml.byteInputStream(Charsets.UTF_8).use { parser.parse(it) }
            val root = doc.documentElement
            if (pkg.isEmpty()) {
                pkg = root.getAttribute("package").trim()
            }
            val versionName = root.androidAttr("versionName").trim()
            if (version.isEmpty()) {
                version = versionName
            }
            if (code == 0L) {
                code = root.androidAttr("versionCode").trim().toLongOrNull() ?: 0L
            }
            if (name.isEmpty()) {
                val apps = doc.getElementsByTagName("application")
                if (apps.length > 0) {
                    val appEl = apps.item(0) as? Element
                    val appLabel = appEl?.androidAttr("label")?.trim().orEmpty()
                    if (appLabel.isNotEmpty() && !appLabel.startsWith("@")) {
                        name = appLabel
                    }
                }
            }

            var hasFeatureTag = false
            val features = doc.getElementsByTagName("uses-feature")
            for (i in 0 until features.length) {
                val el = features.item(i) as? Element ?: continue
                if (el.androidAttr("name") == EXTENSION_FEATURE) {
                    hasFeatureTag = true
                    break
                }
            }

            val metaValues = HashMap<String, String>()
            val metas = doc.getElementsByTagName("meta-data")
            for (i in 0 until metas.length) {
                val el = metas.item(i) as? Element ?: continue
                val key = el.androidAttr("name")
                if (key.isNotEmpty()) {
                    metaValues[key] = el.androidAttr("value").trim()
                }
            }

            val hasExtClass = !metaValues["tachiyomi.extension.class"].isNullOrBlank() ||
                !metaValues["tachiyomi.extension.factory"].isNullOrBlank()
            hasExtensionFeature = if (isApk) hasFeatureTag else (hasFeatureTag || hasExtClass)

            val versionParts = versionName.split('.')
            val derivedLib = if (versionParts.size >= 2) {
                val majorSeg = versionParts[0].trim().toIntOrNull()
                val minorSeg = versionParts[1].trim().toIntOrNull()
                if (majorSeg != null && minorSeg != null) "$majorSeg.$minorSeg" else ""
            } else {
                ""
            }
            val metaLib = metaValues["tachiyomix.extensionLib"]?.takeUnless { it.isBlank() || it == "0" }
            libVersion = metaLib ?: derivedLib
            val libParts = libVersion.split('.')
            val major = libParts.getOrNull(0)?.trim()?.toIntOrNull()
            val minor = libParts.getOrNull(1)?.trim()?.toIntOrNull()
            libVersionCompatible = if (major != null && minor != null && libParts.size >= 2) {
                major == 1 && minor in 2..7
            } else {
                libVersion.isEmpty()
            }

            val nsfwVal = metaValues["tachiyomi.extension.nsfw"].orEmpty()
            val cwVal = metaValues["tachiyomix.contentWarning"].orEmpty().uppercase()
            nsfw = nsfwVal == "1" ||
                nsfwVal.equals("true", ignoreCase = true) ||
                cwVal == "2" ||
                cwVal == "3" ||
                cwVal.endsWith("NSFW") ||
                cwVal.endsWith("MIXED")
        } else {
            error = "AndroidManifest.xml missing or exceeds size limit"
            libVersionCompatible = false
        }
        name = cleanExtensionDisplayName(name)
        lang = deriveExtensionLangFromPkg(pkg)
        iconBase64 = runCatching { extractIconBase64(file) }.getOrDefault("")
    } catch (e: Throwable) {
        if (e is VirtualMachineError || e is ThreadDeath) throw e
        error = (e.message ?: e.toString()).take(300)
    }
    return buildJsonObject {
        put("hasExtensionFeature", hasExtensionFeature)
        put("libVersion", libVersion)
        put("libVersionCompatible", libVersionCompatible)
        put("nsfw", nsfw)
        put("iconBase64", iconBase64)
        put("pkg", pkg)
        put("name", name)
        put("version", version)
        put("code", code)
        put("lang", lang)
        if (error != null) put("error", error)
    }
}

internal data class SkippedSource(
    val className: String,
    val reason: String,
)

internal data class PartitionedSources(
    val accepted: List<HttpSource>,
    val skipped: List<SkippedSource>,
)

internal fun partitionSources(
    all: List<*>,
    allowEmpty: Boolean = false,
): PartitionedSources {
    val accepted = mutableListOf<HttpSource>()
    val skipped = mutableListOf<SkippedSource>()
    for (item in all) {
        if (item is HttpSource) {
            accepted.add(item)
        } else {
            val className = item?.javaClass?.name ?: "null"
            val reason = if (item == null) {
                "图源实例为空（null），无法加载"
            } else {
                "不是 HttpSource，当前内置版仅支持 HTTP 图源"
            }
            skipped.add(SkippedSource(className = className, reason = reason))
        }
    }
    if (skipped.isNotEmpty()) {
        System.err.println(
            "Skipped ${skipped.size} unsupported non-HTTP source(s): ${skipped.joinToString(", ") { it.className }}",
        )
    }
    if (accepted.isEmpty() && !allowEmpty) {
        val reason = if (skipped.isNotEmpty()) skipped.joinToString(", ") { it.className } else "<none>"
        error("Unsupported source $reason")
    }
    return PartitionedSources(accepted = accepted, skipped = skipped)
}

internal fun partitionHttpSources(
    all: List<*>,
    allowEmpty: Boolean = false,
): List<HttpSource> = partitionSources(all, allowEmpty).accepted

private fun buildLoadReport(
    accepted: JsonArray,
    skipped: List<SkippedSource>,
): JsonObject = buildJsonObject {
    put("sources", accepted)
    put("accepted", accepted)
    putJsonArray("skipped") {
        skipped.forEach { s ->
            addJsonObject {
                put("className", s.className)
                put("reason", s.reason)
            }
        }
    }
}

private val httpSourceImageRequestMethod: Method? = runCatching {
    HttpSource::class.java.getDeclaredMethod("imageRequest", Page::class.java).apply {
        isAccessible = true
    }
}.getOrNull()

private fun buildSourceImageRequest(source: HttpSource, page: Page): Request {
    val method = httpSourceImageRequestMethod
    if (method != null) {
        try {
            val req = method.invoke(source, page) as? Request
            if (req != null) return req
        } catch (ite: InvocationTargetException) {
            throw (ite.cause ?: ite)
        }
    }
    val url = requireNotNull(page.imageUrl?.takeIf { it.isNotBlank() }) {
        "Missing imageUrl for page ${page.index}"
    }
    return GET(url, source.headers)
}

internal class Session(private val app: App) : AutoCloseable {
    private val loadersByJar = LinkedHashMap<String, Pair<URLClassLoader, Set<String>>>()
    private val skippedByJar = LinkedHashMap<String, List<SkippedSource>>()
    private val manifestExpectationsByJar = LinkedHashMap<String, Pair<String?, String?>>()
    private val sources = mutableMapOf<String, HttpSource>()
    private val downloadScheduler = DownloadScheduler(
        onLimitsChanged = { maxGlobalImages, conservative ->
            resolveNetworkHelper()?.updateDownloadLimits(maxGlobalImages, conservative)
        },
    )

    private fun resolveNetworkHelper(): NetworkHelper? =
        runCatching { GlobalContext.getOrNull()?.get<NetworkHelper>() }.getOrNull()

    override fun close() {
        runCatching { downloadScheduler.shutdown() }
        sources.clear()
        skippedByJar.clear()
        manifestExpectationsByJar.clear()
        loadersByJar.values.toList().asReversed().forEach { (loader, _) ->
            runCatching { loader.close() }
        }
        loadersByJar.clear()
    }
    private fun normalizeJarKey(file: File): String {
        val canonical = runCatching { file.canonicalPath }.getOrElse { file.absolutePath }
        return if (System.getProperty("os.name").orEmpty().startsWith("Windows", ignoreCase = true)) {
            canonical.lowercase(Locale.ROOT)
        } else {
            canonical
        }
    }

    internal fun loadWithReport(file: File, pkg: String? = null, code: String? = null): JsonObject {
        val key = normalizeJarKey(file)
        loadersByJar[key]?.let { (_, ids) ->
            val accepted = buildJsonArray {
                ids.forEach { id ->
                    val s = sources[id] ?: return@forEach
                    addJsonObject {
                        put("id", id); put("name", s.name); put("lang", s.lang)
                    }
                }
            }
            return buildLoadReport(accepted, skippedByJar[key].orEmpty())
        }
        val name = entry(file, pkg, code)
        val loader = ChildFirstURLClassLoader(arrayOf(file.toURI().toURL()), javaClass.classLoader)
        try {
            val main = loader.loadClass(name).getDeclaredConstructor().newInstance()
            val all = if (main is SourceFactory) main.createSources() else listOf(main)
            val partitioned = partitionSources(all, allowEmpty = name == "keiyoushi.runtime.host.RuntimeFactory")
            val found = partitioned.accepted
            val keyed = found.associateBy { it.id.toString() }
            require(keyed.size == found.size && keyed.keys.none { it in sources }) { "Duplicate source ID" }
            val accepted = buildJsonArray {
                keyed.forEach { (id, s) -> addJsonObject {
                    put("id", id); put("name", s.name); put("lang", s.lang)
                } }
            }
            sources.putAll(keyed)
            loadersByJar[key] = loader to keyed.keys
            skippedByJar[key] = partitioned.skipped
            manifestExpectationsByJar[key] = pkg to code
            return buildLoadReport(accepted, partitioned.skipped)
        } catch (e: Throwable) {
            runCatching { loader.close() }
            throw e
        }
    }

    internal fun unload(file: File): Boolean {
        val key = normalizeJarKey(file)
        skippedByJar.remove(key)
        manifestExpectationsByJar.remove(key)
        val existing = loadersByJar.remove(key) ?: return false
        downloadScheduler.cancelAndDrainForSources(existing.second)
        existing.second.forEach { sources.remove(it) }
        runCatching { existing.first.close() }
        return true
    }

    internal fun reloadWithReport(file: File, pkg: String? = null, code: String? = null): JsonObject {
        val key = normalizeJarKey(file)
        val prevExpectation = manifestExpectationsByJar[key]
        val effectivePkg = pkg ?: prevExpectation?.first
        val effectiveCode = code ?: prevExpectation?.second
        skippedByJar.remove(key)
        val existing = loadersByJar.remove(key)
        if (existing != null) {
            downloadScheduler.cancelAndDrainForSources(existing.second)
            existing.second.forEach { sources.remove(it) }
            runCatching { existing.first.close() }
        }
        return loadWithReport(file, effectivePkg, effectiveCode)
    }

    suspend fun handle(q: JsonObject): JsonElement {
        fun field(k: String) = requireNotNull(q.getValue(k).jsonPrimitive.contentOrNull) { "Missing $k" }
        val action = field("op")
        if (action == "ping") return JsonPrimitive("ready")
        if (action == "signature") {
            val target = q["path"]?.jsonPrimitive?.contentOrNull
                ?: q["apk"]?.jsonPrimitive?.contentOrNull
                ?: field("jar")
            return inspectSignature(File(target))
        }
        if (action == "proto_repo") return readProtoRepo(File(field("path")))
        if (action == "meta") return inspectMeta(File(field("path")))
        if (action == "backup") return readBackup(File(field("path")))
        if (action == "export_backup") return JsonPrimitive(writeBackup(File(field("path")), q.getValue("data").jsonObject))
        if (action == "convert") {
            convert(File(field("apk")), File(field("jar")))
            return JsonPrimitive(true)
        }
        val detailed = q["detailed"]?.jsonPrimitive?.booleanOrNull == true
        if (action == "load") {
            val report = loadWithReport(File(field("jar")), q["pkg"]?.jsonPrimitive?.contentOrNull, q["code"]?.jsonPrimitive?.contentOrNull)
            return if (detailed) report else report.getValue("sources")
        }
        if (action == "unload") {
            return JsonPrimitive(unload(File(field("jar"))))
        }
        if (action == "reload") {
            val report = reloadWithReport(
                File(field("jar")),
                q["pkg"]?.jsonPrimitive?.contentOrNull,
                q["code"]?.jsonPrimitive?.contentOrNull,
            )
            return if (detailed) report else report.getValue("sources")
        }
        if (action == "dlSetLimits") {
            val current = downloadScheduler.currentLimits()
            val maxChapters = q["maxChapters"]?.jsonPrimitive?.intOrNull ?: current.maxChapters
            val maxGlobalImages = q["maxGlobalImages"]?.jsonPrimitive?.intOrNull ?: current.maxGlobalImages
            val updated = downloadScheduler.setLimits(maxChapters, maxGlobalImages)
            return buildJsonObject {
                put("ok", true)
                put("maxChapters", updated.maxChapters)
                put("maxGlobalImages", updated.maxGlobalImages)
                put("conservative", updated.conservative)
            }
        }
        if (action == "dlStatus") {
            return downloadScheduler.status(field("taskId"))
        }
        if (action == "dlCancel") {
            return downloadScheduler.cancel(field("taskId"))
        }
        val source = sources.getValue(field("source"))
        return when (action) {
            "site" -> buildJsonObject {
                put("url", source.baseUrl.toHttpUrl().toString())
                put("ua", source.headers["User-Agent"].orEmpty())
                put("latest", source.supportsLatest)
            }
            "session" -> JsonPrimitive(importSession(source, q))
            "filters" -> filterOptions(source.getFilterList())
            "settings" -> preferences(app, source, q["edit"]?.jsonObject)
            "search" -> {
                val page = field("page").toInt()
                val term = field("query")
                val changes = q["filters"]?.jsonObject
                val books = when {
                    q["latest"]?.jsonPrimitive?.booleanOrNull == true -> source.getLatestUpdates(page)
                    term.isEmpty() && changes.isNullOrEmpty() -> source.getPopularManga(page)
                    else -> {
                        val filters = source.getFilterList()
                        filterOptions(filters, changes)
                        source.getSearchManga(page, term, filters)
                    }
                }
                buildJsonObject {
                    put("more", books.hasNextPage)
                    putJsonArray("items") {
                        books.mangas.forEach { book -> addJsonObject {
                            put("title", book.title); put("url", book.url); put("cover", book.thumbnail_url.orEmpty())
                        } }
                    }
                }
            }
            "details" -> {
                val manga = SManga.create().apply { title = field("title"); url = field("url") }
                val update = source.getMangaUpdate(manga, emptyList(), true, false)
                val m = update.manga
                val genres = m.genre
                    ?.split(',')
                    ?.map { it.trim() }
                    ?.filter { it.isNotEmpty() }
                    .orEmpty()
                buildJsonObject {
                    put("title", m.title)
                    put("cover", m.thumbnail_url.orEmpty())
                    put("author", m.author.orEmpty())
                    put("artist", m.artist.orEmpty())
                    put("description", m.description.orEmpty())
                    putJsonArray("genres") {
                        genres.forEach { add(it) }
                    }
                    put("status", m.status)
                }
            }
            "chapters" -> {
                val manga = SManga.create().apply { title = field("title"); url = field("url") }
                val update = source.getMangaUpdate(manga, emptyList(), false, true)
                buildJsonArray {
                    update.chapters.asReversed().forEach { ch -> addJsonObject {
                        put("name", ch.name); put("url", ch.url)
                        if (ch.chapter_number.isFinite() && ch.chapter_number >= 0) put("number", ch.chapter_number)
                        put("scanlator", ch.scanlator.orEmpty())
                        put("uploaded", ch.date_upload)
                    } }
                }
            }
            "pages" -> {
                val chapter = SChapter.create().apply { name = field("name"); url = field("url") }
                val pages = source.getPageList(chapter)
                buildJsonArray {
                    pages.forEach { page -> addJsonObject {
                        put("url", page.url); put("image", page.imageUrl.orEmpty())
                    } }
                }
            }
            "image" -> {
                val page = Page(field("index").toInt(), field("url"), field("image").ifEmpty { null })
                if (page.imageUrl == null) page.imageUrl = source.getImageUrl(page)
                source.getImage(page).use { response ->
                    check(response.isSuccessful) { "HTTP ${response.code}，请在图源中检查登录或站点验证" }
                    val bytes = response.body.byteStream().readNBytes(48 * 1024 * 1024 + 1)
                    require(bytes.size in 1..48 * 1024 * 1024)
                    JsonPrimitive(Base64.getEncoder().encodeToString(bytes))
                }
            }
            "images" -> {
                val rawItems = q["items"]?.jsonArray ?: JsonArray(emptyList())
                val sem = Semaphore(6)
                val aggregateBytes = AtomicLong(0L)
                val results = coroutineScope {
                    rawItems.take(16).map { el ->
                        async(Dispatchers.IO) {
                            sem.withPermit {
                                runCatching {
                                    val obj = el.jsonObject
                                    val idx = obj["index"]?.jsonPrimitive?.intOrNull ?: 0
                                    val pUrl = obj["url"]?.jsonPrimitive?.contentOrNull.orEmpty()
                                    val pImg = obj["image"]?.jsonPrimitive?.contentOrNull.orEmpty()
                                    val page = Page(idx, pUrl, pImg.ifEmpty { null })
                                    if (page.imageUrl == null) page.imageUrl = source.getImageUrl(page)
                                    source.getImage(page).use { response ->
                                        check(response.isSuccessful) { "HTTP ${response.code}" }
                                        val bytes = response.body.byteStream().readNBytes(48 * 1024 * 1024 + 1)
                                        require(bytes.size in 1..48 * 1024 * 1024)
                                        val newTotal = aggregateBytes.addAndGet(bytes.size.toLong())
                                        if (newTotal > IMAGES_BATCH_MAX_TOTAL_BYTES) {
                                            aggregateBytes.addAndGet(-bytes.size.toLong())
                                            error("Batch image payload exceeds 64 MiB aggregate limit")
                                        }
                                        Base64.getEncoder().encodeToString(bytes)
                                    }
                                }.fold(
                                    onSuccess = { b64 -> buildJsonObject { put("data", b64) } },
                                    onFailure = { e ->
                                        if (e is CancellationException || e is VirtualMachineError || e is ThreadDeath) throw e
                                        buildJsonObject { put("error", (e.cause ?: e).toString().take(300)) }
                                    },
                                )
                            }
                        }
                    }.awaitAll()
                }
                JsonArray(results)
            }
            "dlEnqueue" -> {
                val taskId = field("taskId")
                val outputDir = File(field("outputDir"))
                val rawPages = q["pages"]?.jsonArray ?: JsonArray(emptyList())
                val pages = rawPages.mapIndexed { pos, el ->
                    val obj = el.jsonObject
                    val idx = obj["index"]?.jsonPrimitive?.intOrNull ?: pos
                    val pUrl = obj["url"]?.jsonPrimitive?.contentOrNull.orEmpty()
                    val pImg = obj["image"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotEmpty() }
                    DownloadPageSpec(index = idx, url = pUrl, imageUrl = pImg)
                }
                val reqMaxChapters = q["maxChapters"]?.jsonPrimitive?.intOrNull
                val reqMaxGlobalImages = q["maxGlobalImages"]?.jsonPrimitive?.intOrNull
                val limits = if (reqMaxChapters != null || reqMaxGlobalImages != null) {
                    val current = downloadScheduler.currentLimits()
                    downloadScheduler.setLimits(
                        reqMaxChapters ?: current.maxChapters,
                        reqMaxGlobalImages ?: current.maxGlobalImages,
                    )
                } else {
                    downloadScheduler.currentLimits()
                }
                val networkHelper = resolveNetworkHelper()
                val downloadClient = if (networkHelper != null) {
                    networkHelper.downloadClientFor(
                        baseClient = source.client,
                        maxRequests = limits.maxGlobalImages,
                        maxPerHost = minOf(limits.maxGlobalImages, 64),
                    )
                } else {
                    source.client
                }
                downloadScheduler.enqueue(
                    taskId = taskId,
                    outputDir = outputDir,
                    pages = pages,
                    sourceClient = downloadClient,
                    requestFactory = { spec ->
                        val page = Page(spec.index, spec.url, spec.imageUrl)
                        if (page.imageUrl.isNullOrEmpty()) {
                            page.imageUrl = runBlocking { source.getImageUrl(page) }
                        }
                        buildSourceImageRequest(source, page)
                    },
                    sourceId = field("source"),
                )
            }
            else -> error("Unknown request")
        }
    }
}

fun main() {
    val output = System.out
    System.setOut(System.err)
    runCatching { URLConnection.setDefaultUseCaches("jar", false) }
    if (Security.getProvider("BC") == null) {
        Security.addProvider(BouncyCastleProvider())
    }
    CookieManagerImpl.sharedCookieManager()
    val app = App()
    startKoin { modules(createAppModule(app), androidCompatModule(), configManagerModule()) }
    AndroidCompatInitializer().init()
    AndroidCompat().startApp(app)
    val input = System.`in`.bufferedReader(Charsets.UTF_8)
    val edge = Edge(input, output)
    edge.start()
    edge.startReader()
    Session(app).use { session ->
        while (true) {
            val line = edge.nextRequest() ?: break
            if (line.isBlank()) continue
            try {
                val q = Json.parseToJsonElement(line).jsonObject
                val op = q["op"]?.jsonPrimitive?.contentOrNull
                edge.begin(q["source"]?.jsonPrimitive?.contentOrNull)
                val data = runBlocking { withTimeout(opTimeoutMs(op)) { session.handle(q) } }
                edge.answer(buildJsonObject { put("data", data) })
            } catch (e: Throwable) {
                if (e is VirtualMachineError || e is ThreadDeath) throw e
                edge.answer(buildJsonObject { put("error", (e.cause ?: e).toString().take(500)) })
            }
        }
    }
    NetworkHelper.closeAllCaches()
    exitProcess(0)
}
