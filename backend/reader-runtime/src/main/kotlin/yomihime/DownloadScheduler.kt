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

        const val DEFAULT_MAX_RETRIES = 3
        const val DEFAULT_RETRY_BASE_DELAY_MS = 100L
        const val MAX_RETRY_AFTER_MS = 30_000L
        const val STREAM_BUFFER_BYTES = 32 * 1024
        const val MAX_IMAGE_BYTES = 50L * 1024 * 1024

        private val TASK_ID_REGEX = Regex("^[A-Za-z0-9_-]{1,64}$")

        internal fun isConservativeMode(): Boolean =
            System.getProperty("yomihime.conservative") == "true"

        internal fun validateTaskId(taskId: String) {
            require(TASK_ID_REGEX.matches(taskId)) {
                "Invalid taskId '$taskId': must match ^[A-Za-z0-9_-]{1,64}$"
            }
        }

        internal fun parseRetryAfterMs(headerValue: String?, nowMillis: Long = System.currentTimeMillis()): Long? {
            val raw = headerValue?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            raw.toLongOrNull()?.let { seconds ->
                return (seconds.coerceAtLeast(0L) * 1000L).coerceAtMost(MAX_RETRY_AFTER_MS)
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
    )

    private class ChapterTask(
        val taskId: String,
        val outputDir: File,
        val client: OkHttpClient,
        val requestFactory: (DownloadPageSpec) -> Request,
        pages: List<DownloadPageSpec>,
    ) {
        val total: Int = pages.size
        val readyQueue = ArrayDeque<PageWorkItem>(pages.size)
        val delayedQueue = PriorityQueue<PageWorkItem>(compareBy { it.notBeforeNanos })
        val activeCalls = LinkedHashSet<Call>()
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
    ): JsonObject {
        validateTaskId(taskId)
        val safeOutputDir = validateOutputDir(outputDir)
        val task = ChapterTask(
            taskId = taskId,
            outputDir = safeOutputDir,
            client = sourceClient,
            requestFactory = requestFactory,
            pages = pages,
        )
        lock.withLock {
            check(!shutdownRequested) { "DownloadScheduler has been shut down" }
            val existing = tasks[taskId]
            if (existing != null && (existing.state == "queued" || existing.state == "running")) {
                throw IllegalArgumentException("Download task '$taskId' is already active")
            }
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
        val outputDirToClean: File?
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
            outputDirToClean = task.outputDir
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
        outputDirToClean?.let { dir ->
            cleanupTempFiles(dir)
        }
        return response
    }

    fun shutdown() {
        val callsToCancel = ArrayList<Call>()
        val dirsToClean = ArrayList<File>()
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
                    dirsToClean.add(task.outputDir)
                }
            }
            tasks.clear()
            terminal.clear()
            queuedChapters.clear()
            activeChapters.clear()
            condition.signalAll()
        }
        for (call in callsToCancel) {
            runCatching { call.cancel() }
        }
        workerPool.shutdownNow()
        runCatching { schedulerThread.interrupt() }
        runCatching { schedulerThread.join(2000L) }
        for (dir in dirsToClean) {
            cleanupTempFiles(dir)
        }
    }

    private fun cleanupTempFiles(dir: File) {
        if (!dir.isDirectory) return
        runCatching {
            dir.listFiles { f -> f.isFile && f.extension == "tmp" && f.nameWithoutExtension.toIntOrNull() != null }
                ?.forEach { tmp -> runCatching { tmp.delete() } }
        }
    }

    private fun runSchedulerLoop() {
        while (true) {
            val dispatches = ArrayList<Pair<ChapterTask, PageWorkItem>>()
            lock.withLock {
                if (shutdownRequested) return

                val now = System.nanoTime()
                var earliestDelayNanos = Long.MAX_VALUE

                // 1. Promote due delayed items (Retry-After / retry backoff) to readyQueue.
                for (chapter in activeChapters) {
                    while (true) {
                        val head = chapter.delayedQueue.peek() ?: break
                        if (head.notBeforeNanos <= now) {
                            chapter.delayedQueue.poll()
                            chapter.readyQueue.addLast(head)
                        } else {
                            if (head.notBeforeNanos < earliestDelayNanos) {
                                earliestDelayNanos = head.notBeforeNanos
                            }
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

                // 4. Round-robin dispatch across active chapters up to effectiveMaxGlobalImages.
                val maxGlobalImages = effectiveMaxGlobalImagesLocked()
                while (globalActiveRequests < maxGlobalImages && activeChapters.isNotEmpty()) {
                    var dispatched = false
                    val count = activeChapters.size
                    for (offset in 0 until count) {
                        val candidateIdx = (rrCursor + offset) % count
                        val chapter = activeChapters[candidateIdx]
                        val item = chapter.readyQueue.removeFirstOrNull() ?: continue
                        rrCursor = (candidateIdx + 1) % count
                        globalActiveRequests++
                        if (globalActiveRequests > globalPeakRequests) {
                            globalPeakRequests = globalActiveRequests
                        }
                        chapter.inFlightCount++
                        if (chapter.inFlightCount > chapter.peakRequests) {
                            chapter.peakRequests = chapter.inFlightCount
                        }
                        dispatches.add(chapter to item)
                        dispatched = true
                        break
                    }
                    if (!dispatched) break
                }

                // Recompute earliest delayed item if nothing was dispatched.
                if (dispatches.isEmpty()) {
                    for (chapter in activeChapters) {
                        val head = chapter.delayedQueue.peek()
                        if (head != null && head.notBeforeNanos < earliestDelayNanos) {
                            earliestDelayNanos = head.notBeforeNanos
                        }
                    }
                    try {
                        if (earliestDelayNanos != Long.MAX_VALUE) {
                            val waitNanos = earliestDelayNanos - System.nanoTime()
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
            for ((chapter, item) in dispatches) {
                try {
                    workerPool.execute { executePage(chapter, item) }
                } catch (e: Exception) {
                    finishFailure(chapter, item, null, "Worker pool rejected task: ${e.message}")
                }
            }
        }
    }

    private sealed interface PageOutcome {
        data class Success(val finalPath: String) : PageOutcome
        data class RetryAfterDelay(val delayMs: Long) : PageOutcome
        data class Failure(val error: String) : PageOutcome
        data object Cancelled : PageOutcome
    }

    private fun executePage(chapter: ChapterTask, item: PageWorkItem) {
        if (chapter.cancelled || shutdownRequested) {
            releasePermitOnly(chapter, null)
            return
        }

        var activeCall: Call? = null
        val tmpFile = File(chapter.outputDir, "${item.spec.index}.tmp")
        val finalFile = File(chapter.outputDir, "${item.spec.index}.img")

        val outcome: PageOutcome = try {
            val request = chapter.requestFactory(item.spec)
            if (chapter.cancelled || shutdownRequested) {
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
                                PageOutcome.RetryAfterDelay(retryAfterMs)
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
                            streamAndValidateImage(chapter, response.body.byteStream(), tmpFile, finalFile)
                        }
                    }
                }
            }
        } catch (e: IOException) {
            runCatching { tmpFile.delete() }
            if (chapter.cancelled || shutdownRequested || activeCall?.isCanceled() == true) {
                PageOutcome.Cancelled
            } else if (item.attempt < maxRetries) {
                val backoffMs = (retryBaseDelayMs * (1L shl item.attempt.coerceAtMost(6)))
                    .coerceAtMost(MAX_RETRY_AFTER_MS)
                PageOutcome.RetryAfterDelay(backoffMs)
            } else {
                PageOutcome.Failure((e.message ?: e.toString()).take(300))
            }
        } catch (e: Throwable) {
            runCatching { tmpFile.delete() }
            if (e is VirtualMachineError || e is ThreadDeath) throw e
            if (chapter.cancelled || shutdownRequested) {
                PageOutcome.Cancelled
            } else {
                PageOutcome.Failure((e.message ?: e.toString()).take(300))
            }
        }

        when (outcome) {
            is PageOutcome.Success -> finishSuccess(chapter, item, activeCall, outcome.finalPath)
            is PageOutcome.RetryAfterDelay -> requeueWithDelay(chapter, item, activeCall, outcome.delayMs)
            is PageOutcome.Failure -> finishFailure(chapter, item, activeCall, outcome.error)
            PageOutcome.Cancelled -> {
                runCatching { tmpFile.delete() }
                releasePermitOnly(chapter, activeCall)
            }
        }
    }

    private fun streamAndValidateImage(
        chapter: ChapterTask,
        inputStream: java.io.InputStream,
        tmpFile: File,
        finalFile: File,
    ): PageOutcome {
        chapter.outputDir.mkdirs()
        val buffer = ByteArray(STREAM_BUFFER_BYTES)
        val header = ByteArray(16)
        var headerLen = 0
        var totalBytes = 0L

        try {
            FileOutputStream(tmpFile).use { out ->
                while (true) {
                    if (chapter.cancelled || shutdownRequested || Thread.currentThread().isInterrupted) {
                        runCatching { tmpFile.delete() }
                        return PageOutcome.Cancelled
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
                runCatching { tmpFile.delete() }
                return PageOutcome.Cancelled
            }

            if (totalBytes <= 0L) {
                runCatching { tmpFile.delete() }
                return PageOutcome.Failure("Empty image response")
            }

            if (!hasValidImageMagic(header, headerLen)) {
                runCatching { tmpFile.delete() }
                return PageOutcome.Failure("Invalid image data (unrecognized magic bytes)")
            }

            moveAtomically(tmpFile, finalFile)
            return PageOutcome.Success(finalFile.absolutePath)
        } catch (e: Throwable) {
            runCatching { tmpFile.delete() }
            throw e
        }
    }

    private fun moveAtomically(tmpFile: File, finalFile: File) {
        try {
            Files.move(
                tmpFile.toPath(),
                finalFile.toPath(),
                StandardCopyOption.REPLACE_EXISTING,
                StandardCopyOption.ATOMIC_MOVE,
            )
        } catch (_: Exception) {
            try {
                Files.move(
                    tmpFile.toPath(),
                    finalFile.toPath(),
                    StandardCopyOption.REPLACE_EXISTING,
                )
            } catch (_: Exception) {
                Files.copy(
                    tmpFile.toPath(),
                    finalFile.toPath(),
                    StandardCopyOption.REPLACE_EXISTING,
                )
                runCatching { tmpFile.delete() }
            }
        }
    }

    private fun releasePermitOnly(chapter: ChapterTask, call: Call?) {
        lock.withLock {
            if (call != null) chapter.activeCalls.remove(call)
            chapter.inFlightCount = (chapter.inFlightCount - 1).coerceAtLeast(0)
            globalActiveRequests = (globalActiveRequests - 1).coerceAtLeast(0)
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

    private fun finishSuccess(chapter: ChapterTask, item: PageWorkItem, call: Call?, finalPath: String) {
        lock.withLock {
            if (call != null) chapter.activeCalls.remove(call)
            chapter.inFlightCount = (chapter.inFlightCount - 1).coerceAtLeast(0)
            globalActiveRequests = (globalActiveRequests - 1).coerceAtLeast(0)
            if (!chapter.cancelled && !shutdownRequested) {
                chapter.completed++
                chapter.files[item.spec.index] = finalPath
                finalizeChapterIfDoneLocked(chapter)
            }
            condition.signalAll()
        }
    }

    private fun finishFailure(chapter: ChapterTask, item: PageWorkItem, call: Call?, error: String) {
        lock.withLock {
            if (call != null) chapter.activeCalls.remove(call)
            chapter.inFlightCount = (chapter.inFlightCount - 1).coerceAtLeast(0)
            globalActiveRequests = (globalActiveRequests - 1).coerceAtLeast(0)
            if (!chapter.cancelled && !shutdownRequested) {
                chapter.failed++
                chapter.errors[item.spec.index] = error.take(300)
                finalizeChapterIfDoneLocked(chapter)
            }
            condition.signalAll()
        }
    }

    private fun requeueWithDelay(chapter: ChapterTask, item: PageWorkItem, call: Call?, delayMs: Long) {
        lock.withLock {
            if (call != null) chapter.activeCalls.remove(call)
            // Release global and per-chapter permits BEFORE waiting.
            chapter.inFlightCount = (chapter.inFlightCount - 1).coerceAtLeast(0)
            globalActiveRequests = (globalActiveRequests - 1).coerceAtLeast(0)
            if (!chapter.cancelled && !shutdownRequested) {
                item.attempt++
                item.notBeforeNanos = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(delayMs.coerceAtLeast(0L))
                chapter.delayedQueue.add(item)
            }
            condition.signalAll()
        }
    }
}
