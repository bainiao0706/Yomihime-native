package yomihime

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InterruptedIOException
import java.net.URI
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.PriorityQueue
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock
import kotlin.math.sign

data class DownloadPageSpec(
    val index: Int,
    val url: String,
    val imageUrl: String? = null,
)

data class DownloadLimitsSnapshot(
    val maxChapters: Int,
    val maxGlobalImages: Int,
    val conservative: Boolean,
)

class DownloadScheduler(
    private val allowedRootDir: File? = null,
    private val maxRetries: Int = DEFAULT_MAX_RETRIES,
    private val retryBaseDelayMs: Long = DEFAULT_RETRY_BASE_DELAY_MS,
    private val onLimitsChanged: ((maxGlobalImages: Int, conservative: Boolean) -> Unit)? = null,
) {
    companion object {
        const val MIN_CHAPTERS = 1
        const val MAX_CHAPTERS = 12
        const val DEFAULT_CHAPTERS = 4

        const val MIN_GLOBAL_IMAGES = 1
        const val MAX_GLOBAL_IMAGES = 128
        const val DEFAULT_GLOBAL_IMAGES = 16
        const val MAX_REQUESTS_PER_HOST = 64

        const val DEFAULT_MAX_RETRIES = 3
        const val DEFAULT_RETRY_BASE_DELAY_MS = 100L
        const val MAX_RETRY_AFTER_MS = 30_000L
        const val STREAM_BUFFER_BYTES = 32 * 1024
        const val MAX_IMAGE_BYTES = 50L * 1024 * 1024

        private val TASK_ID_REGEX = Regex("^[A-Za-z0-9_-]{1,64}$")

        internal fun isConservativeMode(): Boolean =
            System.getProperty("yomihime.conservative") == "true"

        internal fun extractHost(rawUrl: String?): String? {
            val raw = rawUrl?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            return runCatching {
                URI(raw).host?.takeIf { it.isNotEmpty() }?.lowercase()
            }.getOrNull()
        }

        internal fun validateTaskId(taskId: String) {
            require(TASK_ID_REGEX.matches(taskId)) {
                "Invalid taskId '$taskId': must match ^[A-Za-z0-9_-]{1,64}$"
            }
        }

        internal fun parseRetryAfterMs(headerValue: String?, nowMillis: Long = System.currentTimeMillis()): Long? {
            val raw = headerValue?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            raw.toLongOrNull()?.let { seconds ->
                return seconds.coerceIn(0L, MAX_RETRY_AFTER_MS / 1000L) * 1000L
            }
            return runCatching {
                val targetMs = ZonedDateTime.parse(raw, DateTimeFormatter.RFC_1123_DATE_TIME)
                    .toInstant()
                    .toEpochMilli()
                (targetMs - nowMillis).coerceIn(0L, MAX_RETRY_AFTER_MS)
            }.getOrNull()
        }

        internal fun hasValidImageMagic(header: ByteArray, length: Int): Boolean {
            if (length < 2) return false
            // PNG: 89 50 4E 47 0D 0A 1A 0A
            if (length >= 8 &&
                header[0] == 0x89.toByte() &&
                header[1] == 0x50.toByte() &&
                header[2] == 0x4E.toByte() &&
                header[3] == 0x47.toByte() &&
                header[4] == 0x0D.toByte() &&
                header[5] == 0x0A.toByte() &&
                header[6] == 0x1A.toByte() &&
                header[7] == 0x0A.toByte()
            ) return true

            // JPEG: FF D8 FF
            if (length >= 3 &&
                header[0] == 0xFF.toByte() &&
                header[1] == 0xD8.toByte() &&
                header[2] == 0xFF.toByte()
            ) return true

            // GIF: GIF87a or GIF89a
            if (length >= 6 &&
                header[0] == 0x47.toByte() &&
                header[1] == 0x49.toByte() &&
                header[2] == 0x46.toByte() &&
                header[3] == 0x38.toByte() &&
                (header[4] == 0x37.toByte() || header[4] == 0x39.toByte()) &&
                header[5] == 0x61.toByte()
            ) return true

            // WebP: RIFF....WEBP
            if (length >= 12 &&
                header[0] == 0x52.toByte() &&
                header[1] == 0x49.toByte() &&
                header[2] == 0x46.toByte() &&
                header[3] == 0x46.toByte() &&
                header[8] == 0x57.toByte() &&
                header[9] == 0x45.toByte() &&
                header[10] == 0x42.toByte() &&
                header[11] == 0x50.toByte()
            ) return true

            // BMP: BM
            if (header[0] == 0x42.toByte() && header[1] == 0x4D.toByte()) return true

            // JXL codestream: FF 0A
            if (header[0] == 0xFF.toByte() && header[1] == 0x0A.toByte()) return true

            // JXL container: 00 00 00 0C 4A 58 4C 20 0D 0A 87 0A
            if (length >= 12 &&
                header[0] == 0x00.toByte() &&
                header[1] == 0x00.toByte() &&
                header[2] == 0x00.toByte() &&
                header[3] == 0x0C.toByte() &&
                header[4] == 0x4A.toByte() &&
                header[5] == 0x58.toByte() &&
                header[6] == 0x4C.toByte() &&
                header[7] == 0x20.toByte() &&
                header[8] == 0x0D.toByte() &&
                header[9] == 0x0A.toByte() &&
                header[10] == 0x87.toByte() &&
                header[11] == 0x0A.toByte()
            ) return true

            // TIFF: II*\0 or MM\0*
            if (length >= 4 &&
                ((header[0] == 0x49.toByte() && header[1] == 0x49.toByte() && header[2] == 0x2A.toByte() && header[3] == 0x00.toByte()) ||
                    (header[0] == 0x4D.toByte() && header[1] == 0x4D.toByte() && header[2] == 0x00.toByte() && header[3] == 0x2A.toByte()))
            ) return true

            // AVIF / HEIF ISOBMFF: ....ftyp(avif|avis|mif1|msf1)
            if (length >= 12 &&
                header[4] == 0x66.toByte() &&
                header[5] == 0x74.toByte() &&
                header[6] == 0x79.toByte() &&
                header[7] == 0x70.toByte()
            ) {
                val brand = String(header, 8, 4, Charsets.US_ASCII)
                if (brand == "avif" || brand == "avis" || brand == "mif1" || brand == "msf1") {
                    return true
                }
            }

            return false
        }
    }

    private class PageWorkItem(
        val spec: DownloadPageSpec,
        var attempt: Int = 0,
        var notBeforeNanos: Long = 0L,
        var hostKey: String? = extractHost(spec.imageUrl) ?: extractHost(spec.url),
    )

    private class ChapterTask(
        val taskId: String,
        val outputDir: File,
        val client: OkHttpClient,
        val requestFactory: (DownloadPageSpec) -> Request,
        pages: List<DownloadPageSpec>,
        val sourceId: String? = null,
    ) {
        val total: Int = pages.size
        val indices = HashSet<Int>()
        val readyQueue = ArrayDeque<PageWorkItem>(pages.size)
        val delayedQueue = PriorityQueue<PageWorkItem>(
            Comparator { a, b -> (a.notBeforeNanos - b.notBeforeNanos).sign },
        )
        val activeCalls = LinkedHashSet<Call>()
        val activeThreads = LinkedHashSet<Thread>()
        val hostNotBeforeNanos = HashMap<String, Long>()
        val errors = LinkedHashMap<Int, String>()
        val files = LinkedHashMap<Int, String>()
        @Volatile
        var cancelled: Boolean = false
        var state: String = if (pages.isEmpty()) "completed" else "queued"
        var active: Boolean = false
        var inFlightCount: Int = 0
        var peakRequests: Int = 0
        var completed: Int = 0
        var failed: Int = 0

        init {
            for (page in pages) {
                require(page.index >= 0 && indices.add(page.index)) { "Invalid or duplicate page index: ${page.index}" }
                readyQueue.addLast(PageWorkItem(page))
            }
        }
    }

    private val lock = ReentrantLock()
    private val condition = lock.newCondition()

    private var configuredMaxChapters: Int = DEFAULT_CHAPTERS
    private var configuredMaxGlobalImages: Int = DEFAULT_GLOBAL_IMAGES

    private val tasks = LinkedHashMap<String, ChapterTask>()
    private val terminal = LinkedHashMap<String, JsonObject>()

    // Lock is reentrant. Snapshot once and release clients, source closures
    // and page queues as soon as the task leaves the active set.
    private fun retire(task: ChapterTask) {
        if (tasks[task.taskId] !== task) return
        terminal[task.taskId] = status(task.taskId)
        tasks.remove(task.taskId)
        while (terminal.size > 64) terminal.remove(terminal.keys.first())
    }
    private val queuedChapters = ArrayDeque<ChapterTask>()
    private val activeChapters = ArrayList<ChapterTask>()
    private var rrCursor: Int = 0

    private var globalActiveRequests: Int = 0
    private var globalPeakRequests: Int = 0
    private var peakActiveChapters: Int = 0
    private var shutdownRequested: Boolean = false
    private val hostActiveRequests = HashMap<String, Int>()

    private val workerThreadCounter = AtomicInteger(1)
    private val workerPool: ThreadPoolExecutor = ThreadPoolExecutor(
        MAX_GLOBAL_IMAGES,
        MAX_GLOBAL_IMAGES,
        30L,
        TimeUnit.SECONDS,
        LinkedBlockingQueue(),
    ) { runnable ->
        Thread(runnable, "yomihime-dl-worker-${workerThreadCounter.getAndIncrement()}").apply {
            isDaemon = true
        }
    }.apply {
        allowCoreThreadTimeOut(true)
    }

    private val schedulerThread: Thread = Thread({ runSchedulerLoop() }, "yomihime-dl-scheduler").apply {
        isDaemon = true
        start()
    }

    private fun resolveAllowedRoots(): List<Path> {
        if (allowedRootDir != null) {
            return listOf(allowedRootDir.canonicalFile.toPath())
        }
        val roots = ArrayList<Path>(2)
        System.getProperty("suwayomi.tachidesk.config.server.rootDir")
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?.let { roots.add(File(it).canonicalFile.toPath()) }
        System.getProperty("java.io.tmpdir")
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?.let { roots.add(File(it).canonicalFile.toPath()) }
        return roots
    }

    internal fun validateOutputDir(outputDir: File): File {
        val rawPath = outputDir.path.trim()
        require(rawPath.isNotEmpty()) { "outputDir must not be blank" }
        val segments = rawPath.split('/', '\\')
        require(segments.none { it == ".." }) {
            "outputDir must not contain path traversal segments: $rawPath"
        }
        val canonical = outputDir.canonicalFile
        val canonicalPath = canonical.toPath()
        val roots = resolveAllowedRoots()
        if (roots.isNotEmpty()) {
            require(roots.any { root -> canonicalPath.startsWith(root) }) {
                "outputDir escapes allowed root directory: $rawPath"
            }
        }
        return canonical
    }

    private fun effectiveMaxChaptersLocked(): Int =
        if (isConservativeMode()) 1 else configuredMaxChapters

    private fun effectiveMaxGlobalImagesLocked(): Int =
        if (isConservativeMode()) 1 else configuredMaxGlobalImages

    private fun effectiveMaxPerHostLocked(): Int =
        if (isConservativeMode()) 1 else minOf(configuredMaxGlobalImages, MAX_REQUESTS_PER_HOST)

    fun currentLimits(): DownloadLimitsSnapshot = lock.withLock {
        val conservative = isConservativeMode()
        DownloadLimitsSnapshot(
            maxChapters = if (conservative) 1 else configuredMaxChapters,
            maxGlobalImages = if (conservative) 1 else configuredMaxGlobalImages,
            conservative = conservative,
        )
    }

    fun setLimits(maxChapters: Int, maxGlobalImages: Int): DownloadLimitsSnapshot {
        val clampedChapters = maxChapters.coerceIn(MIN_CHAPTERS, MAX_CHAPTERS)
        val clampedImages = maxGlobalImages.coerceIn(MIN_GLOBAL_IMAGES, MAX_GLOBAL_IMAGES)
        val snapshot = lock.withLock {
            configuredMaxChapters = clampedChapters
            configuredMaxGlobalImages = clampedImages
            val conservative = isConservativeMode()
            condition.signalAll()
            DownloadLimitsSnapshot(
                maxChapters = if (conservative) 1 else configuredMaxChapters,
                maxGlobalImages = if (conservative) 1 else configuredMaxGlobalImages,
                conservative = conservative,
            )
        }
        onLimitsChanged?.invoke(snapshot.maxGlobalImages, snapshot.conservative)
        return snapshot
    }

    fun enqueue(
        taskId: String,
        outputDir: File,
        pages: List<DownloadPageSpec>,
        sourceClient: OkHttpClient,
        requestFactory: (DownloadPageSpec) -> Request,
    ): JsonObject = enqueue(
        taskId = taskId,
        outputDir = outputDir,
        pages = pages,
        sourceClient = sourceClient,
        sourceId = null,
        requestFactory = requestFactory,
    )

    fun enqueue(
        taskId: String,
        outputDir: File,
        pages: List<DownloadPageSpec>,
        sourceClient: OkHttpClient,
        sourceId: String?,
        requestFactory: (DownloadPageSpec) -> Request,
    ): JsonObject {
        validateTaskId(taskId)
        val safeOutputDir = validateOutputDir(outputDir)
        val task = ChapterTask(
            taskId = taskId,
            outputDir = safeOutputDir,
            client = sourceClient,
            requestFactory = requestFactory,
            pages = pages,
            sourceId = sourceId,
        )
        lock.withLock {
            check(!shutdownRequested) { "DownloadScheduler has been shut down" }
            val existing = tasks[taskId]
            if (existing != null && (existing.state == "queued" || existing.state == "running")) {
                throw IllegalArgumentException("Download task '$taskId' is already active")
            }
            require(tasks.values.none { other ->
                other.outputDir == safeOutputDir && task.indices.any { it in other.indices }
            }) { "Another task is already writing these pages" }
            terminal.remove(taskId)
            tasks[taskId] = task
            if (task.total == 0) retire(task)
            if (task.total > 0) {
                queuedChapters.addLast(task)
                condition.signalAll()
            }
            return buildJsonObject {
                put("ok", true)
                put("taskId", task.taskId)
                put("state", task.state)
                put("total", task.total)
            }
        }
    }

    fun status(taskId: String): JsonObject {
        validateTaskId(taskId)
        return lock.withLock {
            val task = tasks[taskId]
            if (task == null) {
                terminal[taskId]?.let { summary ->
                    return@withLock buildJsonObject {
                        summary.forEach { (key, value) -> put(key, value) }
                        put("globalActiveRequests", globalActiveRequests)
                        put("activeChapters", activeChapters.size)
                        put("activeRequests", 0)
                    }
                }
                buildJsonObject {
                    put("taskId", taskId)
                    put("state", "not_found")
                    put("completed", 0)
                    put("total", 0)
                    put("failed", 0)
                    put("activeRequests", 0)
                    put("peakRequests", 0)
                    put("activeChapters", activeChapters.size)
                    put("peakChapters", peakActiveChapters)
                    put("globalActiveRequests", globalActiveRequests)
                    put("globalPeakRequests", globalPeakRequests)
                    putJsonObject("errors") {}
                    putJsonObject("files") {}
                }
            } else {
                buildJsonObject {
                    put("taskId", task.taskId)
                    put("state", task.state)
                    put("completed", task.completed)
                    put("total", task.total)
                    put("failed", task.failed)
                    put("activeRequests", task.inFlightCount)
                    put("peakRequests", task.peakRequests)
                    put("activeChapters", activeChapters.size)
                    put("peakChapters", peakActiveChapters)
                    put("globalActiveRequests", globalActiveRequests)
                    put("globalPeakRequests", globalPeakRequests)
                    putJsonObject("errors") {
                        for ((idx, msg) in task.errors) {
                            put(idx.toString(), msg)
                        }
                    }
                    putJsonObject("files") {
                        for ((idx, path) in task.files) {
                            put(idx.toString(), path)
                        }
                    }
                }
            }
        }
    }

    fun cancel(taskId: String): JsonObject {
        validateTaskId(taskId)
        val callsToCancel: List<Call>
        val response: JsonObject
        lock.withLock {
            val task = tasks[taskId]
            if (task == null) {
                return buildJsonObject {
                    put("ok", false)
                    put("taskId", taskId)
                    put("state", "not_found")
                    put("completed", 0)
                    put("total", 0)
                    put("failed", 0)
                }
            }
            task.cancelled = true
            task.state = "cancelled"
            task.readyQueue.clear()
            task.delayedQueue.clear()
            queuedChapters.remove(task)
            val removedIdx = activeChapters.indexOf(task)
            if (removedIdx >= 0) {
                activeChapters.removeAt(removedIdx)
                if (activeChapters.isNotEmpty()) {
                    rrCursor %= activeChapters.size
                } else {
                    rrCursor = 0
                }
            }
            task.active = false
            callsToCancel = task.activeCalls.toList()
            // A pool thread may take another task as soon as we release the lock.
            task.activeThreads.forEach { it.interrupt() }
            retire(task)
            response = buildJsonObject {
                put("ok", true)
                put("taskId", task.taskId)
                put("state", task.state)
                put("completed", task.completed)
                put("total", task.total)
                put("failed", task.failed)
            }
            condition.signalAll()
        }
        for (call in callsToCancel) {
            runCatching { call.cancel() }
        }
        return response
    }

    fun cancelAndDrainForSources(sourceIds: Set<String>, timeoutMs: Long = 5_000L) {
        if (sourceIds.isEmpty()) return
        val matchedTasks = ArrayList<ChapterTask>()
        val callsToCancel = ArrayList<Call>()
        lock.withLock {
            val candidates = tasks.values.filter { it.sourceId != null && it.sourceId in sourceIds }
            for (task in candidates) {
                matchedTasks.add(task)
                task.cancelled = true
                task.state = "cancelled"
                task.readyQueue.clear()
                task.delayedQueue.clear()
                queuedChapters.remove(task)
                val removedIdx = activeChapters.indexOf(task)
                if (removedIdx >= 0) {
                    activeChapters.removeAt(removedIdx)
                    if (activeChapters.isNotEmpty()) {
                        rrCursor %= activeChapters.size
                    } else {
                        rrCursor = 0
                    }
                }
                task.active = false
                callsToCancel.addAll(task.activeCalls)
                task.activeThreads.forEach { it.interrupt() }
                retire(task)
            }
            if (matchedTasks.isNotEmpty()) {
                condition.signalAll()
            }
        }
        if (matchedTasks.isEmpty()) return
        for (call in callsToCancel) {
            runCatching { call.cancel() }
        }
        val deadlineNanos = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs.coerceAtLeast(0L))
        lock.withLock {
            while (matchedTasks.any { it.inFlightCount > 0 }) {
                val remaining = deadlineNanos - System.nanoTime()
                if (remaining <= 0L) break
                try {
                    condition.awaitNanos(remaining)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    break
                }
            }
        }
    }

    fun shutdown() {
        val callsToCancel = ArrayList<Call>()
        lock.withLock {
            if (shutdownRequested) return
            shutdownRequested = true
            for (task in tasks.values) {
                if (task.state == "queued" || task.state == "running") {
                    task.cancelled = true
                    task.state = "cancelled"
                    task.readyQueue.clear()
                    task.delayedQueue.clear()
                    task.active = false
                    callsToCancel.addAll(task.activeCalls)
                    task.activeThreads.forEach { it.interrupt() }
                }
            }
            tasks.clear()
            terminal.clear()
            queuedChapters.clear()
            activeChapters.clear()
            hostActiveRequests.clear()
            condition.signalAll()
        }
        for (call in callsToCancel) {
            runCatching { call.cancel() }
        }
        workerPool.shutdownNow()
        runCatching { schedulerThread.interrupt() }
        runCatching { schedulerThread.join(2000L) }
    }

    private fun pollEligibleItemLocked(
        chapter: ChapterTask,
        now: Long,
        maxPerHost: Int,
        onHostCooldown: (Long) -> Unit,
    ): PageWorkItem? {
        for (i in chapter.readyQueue.indices) {
            val item = chapter.readyQueue[i]
            val host = item.hostKey
            if (host != null) {
                val cooldownUntil = chapter.hostNotBeforeNanos[host]
                if (cooldownUntil != null) {
                    if (cooldownUntil - now <= 0L) {
                        chapter.hostNotBeforeNanos.remove(host)
                    } else {
                        onHostCooldown(cooldownUntil)
                        continue
                    }
                }
                val activeForHost = hostActiveRequests.getOrDefault(host, 0)
                if (activeForHost >= maxPerHost) {
                    continue
                }
            }
            return chapter.readyQueue.removeAt(i)
        }
        return null
    }

    private fun runSchedulerLoop() {
        while (true) {
            val dispatches = ArrayList<Triple<ChapterTask, PageWorkItem, String?>>()
            lock.withLock {
                if (shutdownRequested) return

                val now = System.nanoTime()
                var earliestDelayNanos: Long? = null
                fun considerEarliest(candidate: Long) {
                    val current = earliestDelayNanos
                    if (current == null || candidate - current < 0L) {
                        earliestDelayNanos = candidate
                    }
                }

                // 1. Promote due delayed items (Retry-After / retry backoff) to readyQueue.
                for (chapter in activeChapters) {
                    while (true) {
                        val head = chapter.delayedQueue.peek() ?: break
                        if (head.notBeforeNanos - now <= 0L) {
                            chapter.delayedQueue.poll()
                            chapter.readyQueue.addLast(head)
                        } else {
                            considerEarliest(head.notBeforeNanos)
                            break
                        }
                    }
                }

                // 2. Finalize finished active chapters.
                var idx = 0
                while (idx < activeChapters.size) {
                    val chapter = activeChapters[idx]
                    if (chapter.cancelled) {
                        activeChapters.removeAt(idx)
                        chapter.active = false
                        continue
                    }
                    if (chapter.readyQueue.isEmpty() &&
                        chapter.delayedQueue.isEmpty() &&
                        chapter.inFlightCount == 0
                    ) {
                        activeChapters.removeAt(idx)
                        chapter.active = false
                        chapter.state = if (chapter.failed > 0) "failed" else "completed"
                        retire(chapter)
                        continue
                    }
                    idx++
                }
                if (activeChapters.isNotEmpty()) {
                    rrCursor %= activeChapters.size
                } else {
                    rrCursor = 0
                }

                // 3. Admit queued chapters up to effectiveMaxChapters.
                val maxChapters = effectiveMaxChaptersLocked()
                while (activeChapters.size < maxChapters && queuedChapters.isNotEmpty()) {
                    val next = queuedChapters.removeFirst()
                    if (next.cancelled) continue
                    if (next.total == 0) {
                        next.state = "completed"
                        continue
                    }
                    next.active = true
                    next.state = "running"
                    activeChapters.add(next)
                    if (activeChapters.size > peakActiveChapters) {
                        peakActiveChapters = activeChapters.size
                    }
                }

                // 4. Round-robin dispatch across active chapters up to effectiveMaxGlobalImages & effectiveMaxPerHost.
                val maxGlobalImages = effectiveMaxGlobalImagesLocked()
                val maxPerHost = effectiveMaxPerHostLocked()
                while (globalActiveRequests < maxGlobalImages && activeChapters.isNotEmpty()) {
                    var dispatched = false
                    val count = activeChapters.size
                    for (offset in 0 until count) {
                        val candidateIdx = (rrCursor + offset) % count
                        val chapter = activeChapters[candidateIdx]
                        val item = pollEligibleItemLocked(chapter, now, maxPerHost, ::considerEarliest) ?: continue
                        val dispatchedHost = item.hostKey
                        rrCursor = (candidateIdx + 1) % count
                        globalActiveRequests++
                        if (globalActiveRequests > globalPeakRequests) {
                            globalPeakRequests = globalActiveRequests
                        }
                        if (dispatchedHost != null) {
                            hostActiveRequests[dispatchedHost] = (hostActiveRequests[dispatchedHost] ?: 0) + 1
                        }
                        chapter.inFlightCount++
                        if (chapter.inFlightCount > chapter.peakRequests) {
                            chapter.peakRequests = chapter.inFlightCount
                        }
                        dispatches.add(Triple(chapter, item, dispatchedHost))
                        dispatched = true
                        break
                    }
                    if (!dispatched) break
                }

                // Recompute earliest delayed item if nothing was dispatched.
                if (dispatches.isEmpty()) {
                    for (chapter in activeChapters) {
                        val head = chapter.delayedQueue.peek()
                        if (head != null) {
                            considerEarliest(head.notBeforeNanos)
                        }
                    }
                    val wakeAt = earliestDelayNanos
                    try {
                        if (wakeAt != null) {
                            val waitNanos = wakeAt - System.nanoTime()
                            if (waitNanos > 0L) {
                                condition.awaitNanos(waitNanos)
                            }
                        } else {
                            condition.await()
                        }
                    } catch (_: InterruptedException) {
                        if (shutdownRequested) return
                    }
                }
            }

            // Submit outside the scheduler lock.
            for ((chapter, item, dispatchedHost) in dispatches) {
                try {
                    workerPool.execute { executePage(chapter, item, dispatchedHost) }
                } catch (e: Exception) {
                    finishFailure(chapter, item, null, dispatchedHost, null, "Worker pool rejected task: ${e.message}")
                }
            }
        }
    }

    private sealed interface PageOutcome {
        data class Success(val finalPath: String) : PageOutcome
        data class RetryAfterDelay(val delayMs: Long, val cooldownHost: String? = null) : PageOutcome
        data class RequeueHostWait(val notBeforeNanos: Long) : PageOutcome
        data class Failure(val error: String) : PageOutcome
        data object Cancelled : PageOutcome
    }

    private fun executePage(chapter: ChapterTask, item: PageWorkItem, dispatchedHost: String?) {
        val workerThread = Thread.currentThread()
        val canStart = lock.withLock {
            if (chapter.cancelled || shutdownRequested) {
                false
            } else {
                chapter.activeThreads.add(workerThread)
                true
            }
        }
        if (!canStart) {
            releasePermitOnly(chapter, null, dispatchedHost, workerThread)
            return
        }

        var activeCall: Call? = null
        var activeHost: String? = dispatchedHost
        var accounted = false
        val finalFile = File(chapter.outputDir, "${item.spec.index}.img")

        try {
            val outcome: PageOutcome = try {
                val request = chapter.requestFactory(item.spec)
                val resolvedHost = request.url.host.lowercase()
                var hostTransferOutcome: PageOutcome? = null
                if (resolvedHost != activeHost) {
                    hostTransferOutcome = lock.withLock {
                        item.hostKey = resolvedHost
                        if (chapter.cancelled || shutdownRequested) {
                            PageOutcome.Cancelled
                        } else {
                            val now = System.nanoTime()
                            val notBefore = chapter.hostNotBeforeNanos[resolvedHost]
                            if (notBefore != null && notBefore - now > 0L) {
                                PageOutcome.RequeueHostWait(notBefore)
                            } else {
                                val currentForHost = hostActiveRequests[resolvedHost] ?: 0
                                val maxPerHost = effectiveMaxPerHostLocked()
                                if (currentForHost >= maxPerHost) {
                                    PageOutcome.RequeueHostWait(0L)
                                } else {
                                    val prevHost = activeHost
                                    if (prevHost != null) {
                                        val rem = (hostActiveRequests[prevHost] ?: 0) - 1
                                        if (rem <= 0) hostActiveRequests.remove(prevHost) else hostActiveRequests[prevHost] = rem
                                    }
                                    hostActiveRequests[resolvedHost] = currentForHost + 1
                                    activeHost = resolvedHost
                                    null
                                }
                            }
                        }
                    }
                }
                if (hostTransferOutcome != null) {
                    hostTransferOutcome
                } else if (chapter.cancelled || shutdownRequested) {
                    PageOutcome.Cancelled
                } else {
                    val call = chapter.client.newCall(request)
                    activeCall = call
                    val registered = lock.withLock {
                        if (chapter.cancelled || shutdownRequested) {
                            false
                        } else {
                            chapter.activeCalls.add(call)
                            true
                        }
                    }
                    if (!registered) {
                        runCatching { call.cancel() }
                        PageOutcome.Cancelled
                    } else {
                        call.execute().use { response ->
                            val code = response.code
                            if (code == 429 || (code == 503 && response.header("Retry-After") != null)) {
                                val retryAfterMs = parseRetryAfterMs(response.header("Retry-After"))
                                    ?: (retryBaseDelayMs * (1L shl item.attempt.coerceAtMost(6))).coerceAtMost(MAX_RETRY_AFTER_MS)
                                if (item.attempt < maxRetries) {
                                    PageOutcome.RetryAfterDelay(retryAfterMs, cooldownHost = resolvedHost)
                                } else {
                                    PageOutcome.Failure("HTTP $code after ${item.attempt + 1} attempts")
                                }
                            } else if (code == 408 || code in 500..599) {
                                if (item.attempt < maxRetries) {
                                    val backoffMs = (retryBaseDelayMs * (1L shl item.attempt.coerceAtMost(6)))
                                        .coerceAtMost(MAX_RETRY_AFTER_MS)
                                    PageOutcome.RetryAfterDelay(backoffMs)
                                } else {
                                    PageOutcome.Failure("HTTP $code after ${item.attempt + 1} attempts")
                                }
                            } else if (!response.isSuccessful) {
                                PageOutcome.Failure("HTTP $code")
                            } else {
                                streamAndValidateImage(chapter, response.body.byteStream(), finalFile)
                            }
                        }
                    }
                }
            } catch (e: IOException) {
                if (chapter.cancelled || shutdownRequested) {
                    PageOutcome.Cancelled
                } else if (item.attempt < maxRetries) {
                    val backoffMs = (retryBaseDelayMs * (1L shl item.attempt.coerceAtMost(6)))
                        .coerceAtMost(MAX_RETRY_AFTER_MS)
                    PageOutcome.RetryAfterDelay(backoffMs)
                } else {
                    PageOutcome.Failure((e.message ?: e.toString()).take(300))
                }
            } catch (e: Throwable) {
                if (e is VirtualMachineError || e is ThreadDeath) throw e
                if (chapter.cancelled || shutdownRequested) {
                    PageOutcome.Cancelled
                } else {
                    PageOutcome.Failure((e.message ?: e.toString()).take(300))
                }
            }

            accounted = true
            when (outcome) {
                is PageOutcome.Success -> finishSuccess(chapter, item, activeCall, activeHost, workerThread, outcome.finalPath)
                is PageOutcome.RetryAfterDelay -> requeueWithDelay(
                    chapter,
                    item,
                    activeCall,
                    activeHost,
                    workerThread,
                    outcome.delayMs,
                    outcome.cooldownHost,
                )
                is PageOutcome.RequeueHostWait -> requeueForResolvedHost(
                    chapter,
                    item,
                    activeCall,
                    activeHost,
                    workerThread,
                    outcome.notBeforeNanos,
                )
                is PageOutcome.Failure -> finishFailure(chapter, item, activeCall, activeHost, workerThread, outcome.error)
                PageOutcome.Cancelled -> {
                    releasePermitOnly(chapter, activeCall, activeHost, workerThread)
                }
            }
        } finally {
            if (!accounted) {
                runCatching { releasePermitOnly(chapter, activeCall, activeHost, workerThread) }
            }
            // Clear any stale interrupt status before returning this thread to workerPool.
            Thread.interrupted()
        }
    }

    private fun requeueForResolvedHost(
        chapter: ChapterTask,
        item: PageWorkItem,
        call: Call?,
        activeHost: String?,
        workerThread: Thread?,
        notBeforeNanos: Long,
    ) {
        lock.withLock {
            releaseAccountingLocked(chapter, call, activeHost, workerThread)
            if (!chapter.cancelled && !shutdownRequested) {
                if (notBeforeNanos > 0L) {
                    item.notBeforeNanos = notBeforeNanos
                    chapter.delayedQueue.add(item)
                } else {
                    item.notBeforeNanos = 0L
                    chapter.readyQueue.addLast(item)
                }
            }
            condition.signalAll()
        }
    }

    private fun streamAndValidateImage(
        chapter: ChapterTask,
        inputStream: java.io.InputStream,
        finalFile: File,
    ): PageOutcome {
        if (chapter.cancelled || shutdownRequested) {
            return PageOutcome.Cancelled
        }
        chapter.outputDir.mkdirs()
        // Never reuse or sweep another worker's temporary file, even on immediate retry.
        val tmpFile = Files.createTempFile(chapter.outputDir.toPath(), "${finalFile.name}-", ".tmp").toFile()
        val buffer = ByteArray(STREAM_BUFFER_BYTES)
        val header = ByteArray(16)
        var headerLen = 0
        var totalBytes = 0L

        try {
            FileOutputStream(tmpFile).use { out ->
                while (true) {
                    if (chapter.cancelled || shutdownRequested) {
                        return PageOutcome.Cancelled
                    }
                    if (Thread.currentThread().isInterrupted) {
                        throw InterruptedIOException("Interrupted while streaming image")
                    }
                    val read = inputStream.read(buffer)
                    if (read < 0) break
                    if (read == 0) continue
                    if (headerLen < header.size) {
                        val toCopy = minOf(read, header.size - headerLen)
                        System.arraycopy(buffer, 0, header, headerLen, toCopy)
                        headerLen += toCopy
                    }
                    totalBytes += read
                    if (totalBytes > MAX_IMAGE_BYTES) {
                        throw IOException("Image exceeds maximum size of $MAX_IMAGE_BYTES bytes")
                    }
                    out.write(buffer, 0, read)
                }
                out.flush()
            }

            if (chapter.cancelled || shutdownRequested) {
                return PageOutcome.Cancelled
            }

            if (totalBytes <= 0L) {
                return PageOutcome.Failure("Empty image response")
            }

            if (!hasValidImageMagic(header, headerLen)) {
                return PageOutcome.Failure("Invalid image data (unrecognized magic bytes)")
            }

            // Publication and cancellation share a linearization point. Once
            // moved, this worker must never unlink a later retry's output.
            return lock.withLock {
                if (chapter.cancelled || shutdownRequested || tasks[chapter.taskId] !== chapter) {
                    return@withLock PageOutcome.Cancelled
                }
                try {
                    Files.move(tmpFile.toPath(), finalFile.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
                } catch (_: java.nio.file.AtomicMoveNotSupportedException) {
                    Files.move(tmpFile.toPath(), finalFile.toPath(), StandardCopyOption.REPLACE_EXISTING)
                }
                PageOutcome.Success(finalFile.absolutePath)
            }
        } finally {
            runCatching { tmpFile.delete() }
        }
    }

    private fun releaseAccountingLocked(
        chapter: ChapterTask,
        call: Call?,
        dispatchedHost: String?,
        workerThread: Thread?,
    ) {
        if (call != null) chapter.activeCalls.remove(call)
        if (workerThread != null) chapter.activeThreads.remove(workerThread)
        if (dispatchedHost != null) {
            val remaining = (hostActiveRequests[dispatchedHost] ?: 0) - 1
            if (remaining <= 0) {
                hostActiveRequests.remove(dispatchedHost)
            } else {
                hostActiveRequests[dispatchedHost] = remaining
            }
        }
        chapter.inFlightCount = (chapter.inFlightCount - 1).coerceAtLeast(0)
        globalActiveRequests = (globalActiveRequests - 1).coerceAtLeast(0)
    }

    private fun releasePermitOnly(
        chapter: ChapterTask,
        call: Call?,
        dispatchedHost: String?,
        workerThread: Thread?,
    ) {
        lock.withLock {
            releaseAccountingLocked(chapter, call, dispatchedHost, workerThread)
            condition.signalAll()
        }
    }

    private fun finalizeChapterIfDoneLocked(chapter: ChapterTask) {
        if (!chapter.cancelled &&
            chapter.active &&
            chapter.readyQueue.isEmpty() &&
            chapter.delayedQueue.isEmpty() &&
            chapter.inFlightCount == 0
        ) {
            val removedIdx = activeChapters.indexOf(chapter)
            if (removedIdx >= 0) {
                activeChapters.removeAt(removedIdx)
                if (activeChapters.isNotEmpty()) {
                    rrCursor %= activeChapters.size
                } else {
                    rrCursor = 0
                }
            }
            chapter.active = false
            chapter.state = if (chapter.failed > 0) "failed" else "completed"
            retire(chapter)
        }
    }

    private fun finishSuccess(
        chapter: ChapterTask,
        item: PageWorkItem,
        call: Call?,
        dispatchedHost: String?,
        workerThread: Thread?,
        finalPath: String,
    ) {
        lock.withLock {
            releaseAccountingLocked(chapter, call, dispatchedHost, workerThread)
            if (!chapter.cancelled && !shutdownRequested) {
                chapter.completed++
                chapter.files[item.spec.index] = finalPath
                finalizeChapterIfDoneLocked(chapter)
            }
            condition.signalAll()
        }
    }

    private fun finishFailure(
        chapter: ChapterTask,
        item: PageWorkItem,
        call: Call?,
        dispatchedHost: String?,
        workerThread: Thread?,
        error: String,
    ) {
        lock.withLock {
            releaseAccountingLocked(chapter, call, dispatchedHost, workerThread)
            if (!chapter.cancelled && !shutdownRequested) {
                chapter.failed++
                chapter.errors[item.spec.index] = error.take(300)
                finalizeChapterIfDoneLocked(chapter)
            }
            condition.signalAll()
        }
    }

    private fun requeueWithDelay(
        chapter: ChapterTask,
        item: PageWorkItem,
        call: Call?,
        dispatchedHost: String?,
        workerThread: Thread?,
        delayMs: Long,
        cooldownHost: String?,
    ) {
        lock.withLock {
            // Release global, per-host, and per-chapter permits BEFORE waiting.
            releaseAccountingLocked(chapter, call, dispatchedHost, workerThread)
            if (!chapter.cancelled && !shutdownRequested) {
                val now = System.nanoTime()
                val targetNanos = now + TimeUnit.MILLISECONDS.toNanos(delayMs.coerceAtLeast(0L))
                if (cooldownHost != null && delayMs > 0L) {
                    if (chapter.hostNotBeforeNanos.size > 512) {
                        chapter.hostNotBeforeNanos.entries.removeIf { it.value - now <= 0L }
                    }
                    val existing = chapter.hostNotBeforeNanos[cooldownHost]
                    if (existing == null || targetNanos - existing > 0L) {
                        chapter.hostNotBeforeNanos[cooldownHost] = targetNanos
                    }
                }
                item.attempt++
                item.notBeforeNanos = targetNanos
                chapter.delayedQueue.add(item)
            }
            condition.signalAll()
        }
    }
}
