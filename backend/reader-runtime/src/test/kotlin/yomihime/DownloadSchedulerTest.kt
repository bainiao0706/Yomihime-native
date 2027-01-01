package yomihime

import com.sun.net.httpserver.HttpServer
import eu.kanade.tachiyomi.App
import eu.kanade.tachiyomi.network.NetworkHelper
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Request
import java.io.File
import java.net.InetSocketAddress
import java.nio.file.Files
import java.util.Base64
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue

class DownloadSchedulerTest {
    @Test
    fun retryAfterIsBoundedBeforeConvertingSeconds() {
        assertEquals(0L, DownloadScheduler.parseRetryAfterMs("-1"))
        assertEquals(2_000L, DownloadScheduler.parseRetryAfterMs("2"))
        assertEquals(DownloadScheduler.MAX_RETRY_AFTER_MS, DownloadScheduler.parseRetryAfterMs(Long.MAX_VALUE.toString()))
    }

    @Test
    fun invalidPageIndicesAreRejectedBeforeScheduling() {
        val root = createTempRoot("scheduler-invalid")
        val scheduler = DownloadScheduler(root)
        val client = okhttp3.OkHttpClient()
        try {
            for (indices in listOf(listOf(-1), listOf(0, 0))) {
                assertFailsWith<IllegalArgumentException> {
                    scheduler.enqueue("job", root, indices.map { DownloadPageSpec(it, "") }, client) { error("unexpected request") }
                }
                assertEquals("not_found", scheduler.status("job")["state"]!!.jsonPrimitive.content)
            }
        } finally {
            scheduler.shutdown()
            root.delete()
        }
    }

    @Test
    fun terminalHistoryIsBounded() {
        val root = Files.createTempDirectory("scheduler-history").toFile()
        val scheduler = DownloadScheduler(root)
        val client = okhttp3.OkHttpClient()
        try {
            repeat(100) { scheduler.enqueue("job$it", root, emptyList(), client) { error("no pages") } }
            assertEquals("not_found", scheduler.status("job0")["state"]!!.jsonPrimitive.content)
            assertEquals("completed", scheduler.status("job99")["state"]!!.jsonPrimitive.content)
        } finally {
            scheduler.shutdown()
            root.delete()
        }
    }

    private val validPng = Base64.getDecoder().decode(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==",
    )

    private inline fun withConservativeCleared(block: () -> Unit) {
        val prev = System.getProperty("yomihime.conservative")
        System.clearProperty("yomihime.conservative")
        try {
            block()
        } finally {
            if (prev == null) {
                System.clearProperty("yomihime.conservative")
            } else {
                System.setProperty("yomihime.conservative", prev)
            }
        }
    }

    private fun createTempRoot(prefix: String): File =
        Files.createTempDirectory(prefix).toFile()

    private fun waitForTerminal(
        scheduler: DownloadScheduler,
        taskIds: List<String>,
        timeoutMs: Long = 30_000L,
    ) {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (System.nanoTime() < deadline) {
            val allDone = taskIds.all { id ->
                val state = scheduler.status(id)["state"]!!.jsonPrimitive.content
                state == "completed" || state == "failed" || state == "cancelled"
            }
            if (allDone) return
            Thread.sleep(15L)
        }
        val states = taskIds.associateWith { scheduler.status(it)["state"]?.jsonPrimitive?.content }
        error("Timed out waiting for tasks to finish: $states")
    }

    @Test
    fun oneByOneCapsPeakRequestsAtOne() = withConservativeCleared {
        val root = createTempRoot("yomihime-dl-1x1-")
        val helper = NetworkHelper(App())
        val inFlight = AtomicInteger(0)
        val serverPeak = AtomicInteger(0)
        val totalHits = AtomicInteger(0)
        val pool = Executors.newFixedThreadPool(16)
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 64)
        server.executor = pool
        server.createContext("/") { exchange ->
            val current = inFlight.incrementAndGet()
            serverPeak.accumulateAndGet(current, ::maxOf)
            totalHits.incrementAndGet()
            try {
                Thread.sleep(35L)
                exchange.responseHeaders.add("Content-Type", "image/png")
                exchange.sendResponseHeaders(200, validPng.size.toLong())
                exchange.responseBody.use { it.write(validPng) }
            } finally {
                inFlight.decrementAndGet()
            }
        }
        server.start()
        val port = server.address.port
        val scheduler = DownloadScheduler(
            allowedRootDir = root,
            onLimitsChanged = { maxImg, conservative -> helper.updateDownloadLimits(maxImg, conservative) },
        )
        try {
            scheduler.setLimits(1, 1)
            val client = helper.downloadClientFor(helper.client, maxRequests = 1, maxPerHost = 1)
            val taskIds = listOf("ch_1", "ch_2")
            for (taskId in taskIds) {
                val pages = (0 until 4).map { idx ->
                    DownloadPageSpec(idx, "http://127.0.0.1:$port/$taskId/$idx.png", "http://127.0.0.1:$port/$taskId/$idx.png")
                }
                scheduler.enqueue(
                    taskId = taskId,
                    outputDir = File(root, taskId),
                    pages = pages,
                    sourceClient = client,
                    requestFactory = { spec -> Request.Builder().url(spec.imageUrl!!).build() },
                )
            }
            waitForTerminal(scheduler, taskIds)

            assertEquals(8, totalHits.get())
            assertEquals(1, serverPeak.get(), "Expected server peak concurrent requests == 1")
            for (taskId in taskIds) {
                val st = scheduler.status(taskId)
                assertEquals("completed", st["state"]!!.jsonPrimitive.content)
                assertEquals(4, st["completed"]!!.jsonPrimitive.int)
                assertEquals(0, st["failed"]!!.jsonPrimitive.int)
                assertEquals(1, st["globalPeakRequests"]!!.jsonPrimitive.int)
                assertEquals(1, st["peakChapters"]!!.jsonPrimitive.int)
                for (i in 0 until 4) {
                    val f = File(File(root, taskId), "$i.img")
                    assertTrue(f.isFile && f.readBytes().contentEquals(validPng))
                }
            }
        } finally {
            scheduler.shutdown()
            server.stop(0)
            pool.shutdownNow()
            helper.closeCache()
            root.deleteRecursively()
        }
    }

    @Test
    fun twelveBy128BreaksOldCeilingAndRespectsGlobalCap() = withConservativeCleared {
        val root = createTempRoot("yomihime-dl-12x128-")
        val helper = NetworkHelper(App())
        val inFlight = AtomicInteger(0)
        val serverPeak = AtomicInteger(0)
        val totalHits = AtomicInteger(0)
        val pool = Executors.newFixedThreadPool(128)
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 256)
        server.executor = pool
        server.createContext("/") { exchange ->
            val current = inFlight.incrementAndGet()
            serverPeak.accumulateAndGet(current, ::maxOf)
            totalHits.incrementAndGet()
            try {
                Thread.sleep(60L)
                exchange.responseHeaders.add("Content-Type", "image/png")
                exchange.sendResponseHeaders(200, validPng.size.toLong())
                exchange.responseBody.use { it.write(validPng) }
            } finally {
                inFlight.decrementAndGet()
            }
        }
        server.start()
        val port = server.address.port
        val scheduler = DownloadScheduler(
            allowedRootDir = root,
            onLimitsChanged = { maxImg, conservative -> helper.updateDownloadLimits(maxImg, conservative) },
        )
        try {
            scheduler.setLimits(12, 128)
            val client = helper.downloadClientFor(helper.client, maxRequests = 128, maxPerHost = 64)
            val chapterCount = 12
            val pagesPerChapter = 16
            val totalPages = chapterCount * pagesPerChapter
            val taskIds = (1..chapterCount).map { "bench_ch_$it" }

            val startNanos = System.nanoTime()
            for (taskId in taskIds) {
                val pages = (0 until pagesPerChapter).map { idx ->
                    val url = "http://127.0.0.1:$port/$taskId/$idx.png"
                    DownloadPageSpec(idx, url, url)
                }
                scheduler.enqueue(
                    taskId = taskId,
                    outputDir = File(root, taskId),
                    pages = pages,
                    sourceClient = client,
                    requestFactory = { spec -> Request.Builder().url(spec.imageUrl!!).build() },
                )
            }
            waitForTerminal(scheduler, taskIds, timeoutMs = 30_000L)
            val elapsedSec = (System.nanoTime() - startNanos) / 1_000_000_000.0
            val throughput = totalPages / elapsedSec.coerceAtLeast(0.001)

            val lastStatus = scheduler.status(taskIds.last())
            val peakChapters = lastStatus["peakChapters"]!!.jsonPrimitive.int
            val globalPeak = lastStatus["globalPeakRequests"]!!.jsonPrimitive.int

            println(
                String.format(
                    Locale.US,
                    "[DownloadScheduler Benchmark 12/128] totalPages=%d peakChapters=%d serverPeakRequests=%d globalPeakRequests=%d elapsed=%.3fs throughput=%.1f pages/s",
                    totalPages,
                    peakChapters,
                    serverPeak.get(),
                    globalPeak,
                    elapsedSec,
                    throughput,
                ),
            )

            assertEquals(totalPages, totalHits.get())
            assertTrue(
                serverPeak.get() >= 24,
                "Expected server peak concurrent requests >= 24 (breaking old ceiling), got ${serverPeak.get()}",
            )
            assertTrue(
                serverPeak.get() <= 128,
                "Expected server peak concurrent requests <= 128, got ${serverPeak.get()}",
            )
            assertTrue(
                peakChapters > 4,
                "Expected peak active chapters > 4, got $peakChapters",
            )
            assertTrue(
                globalPeak <= 128,
                "Expected globalPeakRequests <= 128, got $globalPeak",
            )

            for (taskId in taskIds) {
                val st = scheduler.status(taskId)
                assertEquals("completed", st["state"]!!.jsonPrimitive.content)
                assertEquals(pagesPerChapter, st["completed"]!!.jsonPrimitive.int)
                assertEquals(0, st["failed"]!!.jsonPrimitive.int)
                val dir = File(root, taskId)
                val tmpFiles = dir.listFiles { f -> f.name.endsWith(".tmp") }.orEmpty()
                assertEquals(0, tmpFiles.size, "Expected no .tmp files left in $dir")
                for (i in 0 until pagesPerChapter) {
                    val f = File(dir, "$i.img")
                    assertTrue(f.isFile && f.readBytes().contentEquals(validPng))
                }
            }
        } finally {
            scheduler.shutdown()
            server.stop(0)
            pool.shutdownNow()
            helper.closeCache()
            root.deleteRecursively()
        }
    }

    @Test
    fun loweringLimitsMidFlightDropsZeroTasks() = withConservativeCleared {
        val root = createTempRoot("yomihime-dl-lower-")
        val helper = NetworkHelper(App())
        val pool = Executors.newFixedThreadPool(64)
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 128)
        server.executor = pool
        server.createContext("/") { exchange ->
            Thread.sleep(45L)
            exchange.responseHeaders.add("Content-Type", "image/png")
            exchange.sendResponseHeaders(200, validPng.size.toLong())
            exchange.responseBody.use { it.write(validPng) }
        }
        server.start()
        val port = server.address.port
        val scheduler = DownloadScheduler(
            allowedRootDir = root,
            onLimitsChanged = { maxImg, conservative -> helper.updateDownloadLimits(maxImg, conservative) },
        )
        try {
            scheduler.setLimits(8, 32)
            val client = helper.downloadClientFor(helper.client, maxRequests = 32, maxPerHost = 32)
            val taskIds = (1..6).map { "lower_ch_$it" }
            for (taskId in taskIds) {
                val pages = (0 until 10).map { idx ->
                    val url = "http://127.0.0.1:$port/$taskId/$idx.png"
                    DownloadPageSpec(idx, url, url)
                }
                scheduler.enqueue(
                    taskId = taskId,
                    outputDir = File(root, taskId),
                    pages = pages,
                    sourceClient = client,
                    requestFactory = { spec -> Request.Builder().url(spec.imageUrl!!).build() },
                )
            }

            // Let requests start in-flight, then lower limits sharply.
            Thread.sleep(40L)
            val updated = scheduler.setLimits(2, 4)
            assertEquals(2, updated.maxChapters)
            assertEquals(4, updated.maxGlobalImages)

            waitForTerminal(scheduler, taskIds, timeoutMs = 30_000L)

            for (taskId in taskIds) {
                val st = scheduler.status(taskId)
                assertEquals("completed", st["state"]!!.jsonPrimitive.content, "Task $taskId should complete")
                assertEquals(10, st["completed"]!!.jsonPrimitive.int)
                assertEquals(0, st["failed"]!!.jsonPrimitive.int)
            }
        } finally {
            scheduler.shutdown()
            server.stop(0)
            pool.shutdownNow()
            helper.closeCache()
            root.deleteRecursively()
        }
    }

    @Test
    fun cancelStopsInFlightCallsAndCleansTempFiles() = withConservativeCleared {
        val root = createTempRoot("yomihime-dl-cancel-")
        val helper = NetworkHelper(App())
        val entered = AtomicInteger(0)
        val pool = Executors.newFixedThreadPool(32)
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 64)
        server.executor = pool
        server.createContext("/") { exchange ->
            entered.incrementAndGet()
            try {
                exchange.responseHeaders.add("Content-Type", "image/png")
                exchange.sendResponseHeaders(200, validPng.size.toLong())
                exchange.responseBody.use { out ->
                    // Write partial header then stall so .tmp file exists mid-flight.
                    out.write(validPng, 0, 8)
                    out.flush()
                    Thread.sleep(600L)
                    out.write(validPng, 8, validPng.size - 8)
                }
            } catch (_: Throwable) {
                // Client cancelled connection.
            }
        }
        server.start()
        val port = server.address.port
        val scheduler = DownloadScheduler(allowedRootDir = root)
        try {
            scheduler.setLimits(4, 4)
            val client = helper.downloadClientFor(helper.client, maxRequests = 4, maxPerHost = 4)
            val outDir = File(root, "cancel_ch")
            val pages = (0 until 20).map { idx ->
                val url = "http://127.0.0.1:$port/cancel/$idx.png"
                DownloadPageSpec(idx, url, url)
            }
            scheduler.enqueue(
                taskId = "cancel_ch",
                outputDir = outDir,
                pages = pages,
                sourceClient = client,
                requestFactory = { spec -> Request.Builder().url(spec.imageUrl!!).build() },
            )

            // Wait until at least one request is actively streaming.
            val waitDeadline = System.nanoTime() + 5_000_000_000L
            while (entered.get() == 0 && System.nanoTime() < waitDeadline) {
                Thread.sleep(10L)
            }
            assertTrue(entered.get() > 0, "Expected at least one in-flight request before cancel")
            Thread.sleep(50L)

            val unrelated = File(outDir, "999.tmp")
            outDir.mkdirs()
            unrelated.writeText("other download")
            val cancelStart = System.nanoTime()
            val cancelRes = scheduler.cancel("cancel_ch")
            val cancelMs = (System.nanoTime() - cancelStart) / 1_000_000L
            assertTrue(cancelRes["ok"]!!.jsonPrimitive.boolean)
            assertEquals("cancelled", cancelRes["state"]!!.jsonPrimitive.content)
            assertTrue(cancelMs < 500L, "Expected cancel() to return fast, took ${cancelMs}ms")

            // Retry the same output page before the cancelled workers drain.
            scheduler.enqueue(
                taskId = "retry_ch",
                outputDir = outDir,
                pages = pages.take(1),
                sourceClient = client,
                requestFactory = { spec -> Request.Builder().url(spec.imageUrl!!).build() },
            )
            waitForTerminal(scheduler, listOf("retry_ch"))
            assertEquals("completed", scheduler.status("retry_ch")["state"]!!.jsonPrimitive.content)
            assertTrue(File(outDir, "0.img").readBytes().contentEquals(validPng))

            val st = scheduler.status("cancel_ch")
            assertEquals("cancelled", st["state"]!!.jsonPrimitive.content)
            assertTrue(st["completed"]!!.jsonPrimitive.int < 20)
            assertEquals("other download", unrelated.readText())
            val leftoverTmps = outDir.listFiles { f -> f.name.endsWith(".tmp") && f != unrelated }.orEmpty()
            assertEquals(0, leftoverTmps.size, "Expected all .tmp files to be cleaned up after cancel")
        } finally {
            scheduler.shutdown()
            server.stop(0)
            pool.shutdownNow()
            helper.closeCache()
            root.deleteRecursively()
        }
    }

    @Test
    fun http429RetryAfterReleasesPermitForOtherRequests() = withConservativeCleared {
        val root = createTempRoot("yomihime-dl-429-")
        val helper = NetworkHelper(App())
        val chAHits = AtomicInteger(0)
        val pool = Executors.newFixedThreadPool(16)
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 64)
        server.executor = pool
        server.createContext("/chA/") { exchange ->
            val hit = chAHits.incrementAndGet()
            if (hit == 1) {
                exchange.responseHeaders.add("Retry-After", "1")
                exchange.sendResponseHeaders(429, -1)
                exchange.close()
            } else {
                exchange.responseHeaders.add("Content-Type", "image/png")
                exchange.sendResponseHeaders(200, validPng.size.toLong())
                exchange.responseBody.use { it.write(validPng) }
            }
        }
        server.createContext("/chB/") { exchange ->
            Thread.sleep(20L)
            exchange.responseHeaders.add("Content-Type", "image/png")
            exchange.sendResponseHeaders(200, validPng.size.toLong())
            exchange.responseBody.use { it.write(validPng) }
        }
        server.start()
        val port = server.address.port
        val scheduler = DownloadScheduler(allowedRootDir = root)
        try {
            // Only ONE global image permit, two active chapters!
            scheduler.setLimits(2, 1)
            val client = helper.downloadClientFor(helper.client, maxRequests = 4, maxPerHost = 4)

            val startNanos = System.nanoTime()
            scheduler.enqueue(
                taskId = "chapter_A",
                outputDir = File(root, "chapter_A"),
                pages = listOf(
                    DownloadPageSpec(0, "http://127.0.0.1:$port/chA/0.png", "http://127.0.0.1:$port/chA/0.png"),
                ),
                sourceClient = client,
                requestFactory = { spec -> Request.Builder().url(spec.imageUrl!!).build() },
            )
            scheduler.enqueue(
                taskId = "chapter_B",
                outputDir = File(root, "chapter_B"),
                pages = (0 until 3).map { idx ->
                    val url = "http://127.0.0.1:$port/chB/$idx.png"
                    DownloadPageSpec(idx, url, url)
                },
                sourceClient = client,
                requestFactory = { spec -> Request.Builder().url(spec.imageUrl!!).build() },
            )

            // Chapter B MUST finish BEFORE Chapter A's 1s Retry-After expires!
            waitForTerminal(scheduler, listOf("chapter_B"), timeoutMs = 5_000L)
            val chBElapsedMs = (System.nanoTime() - startNanos) / 1_000_000L
            assertEquals("completed", scheduler.status("chapter_B")["state"]!!.jsonPrimitive.content)
            assertTrue(
                chBElapsedMs < 800L,
                "Expected chapter_B to complete while chapter_A waited on Retry-After (<800ms), took ${chBElapsedMs}ms",
            )

            // Then Chapter A succeeds on its retry after the 1s Retry-After delay.
            waitForTerminal(scheduler, listOf("chapter_A"), timeoutMs = 5_000L)
            val stA = scheduler.status("chapter_A")
            assertEquals("completed", stA["state"]!!.jsonPrimitive.content)
            assertEquals(1, stA["completed"]!!.jsonPrimitive.int)
            assertEquals(0, stA["failed"]!!.jsonPrimitive.int)
            assertEquals(2, chAHits.get())
        } finally {
            scheduler.shutdown()
            server.stop(0)
            pool.shutdownNow()
            helper.closeCache()
            root.deleteRecursively()
        }
    }

    @Test
    fun retryCapFailsAfterMaxAttempts() = withConservativeCleared {
        val root = createTempRoot("yomihime-dl-retrycap-")
        val helper = NetworkHelper(App())
        val hits = AtomicInteger(0)
        val pool = Executors.newFixedThreadPool(8)
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 32)
        server.executor = pool
        server.createContext("/") { exchange ->
            hits.incrementAndGet()
            exchange.sendResponseHeaders(500, -1)
            exchange.close()
        }
        server.start()
        val port = server.address.port
        val scheduler = DownloadScheduler(
            allowedRootDir = root,
            maxRetries = 3,
            retryBaseDelayMs = 20L,
        )
        try {
            val client = helper.downloadClientFor(helper.client, maxRequests = 4, maxPerHost = 4)
            scheduler.enqueue(
                taskId = "retry_cap_task",
                outputDir = File(root, "retry_cap_task"),
                pages = listOf(
                    DownloadPageSpec(0, "http://127.0.0.1:$port/fail.png", "http://127.0.0.1:$port/fail.png"),
                ),
                sourceClient = client,
                requestFactory = { spec -> Request.Builder().url(spec.imageUrl!!).build() },
            )
            waitForTerminal(scheduler, listOf("retry_cap_task"), timeoutMs = 10_000L)

            val st = scheduler.status("retry_cap_task")
            assertEquals("failed", st["state"]!!.jsonPrimitive.content)
            assertEquals(0, st["completed"]!!.jsonPrimitive.int)
            assertEquals(1, st["failed"]!!.jsonPrimitive.int)
            assertEquals(4, hits.get(), "Expected 1 initial attempt + 3 retries = 4 total attempts")
            val errMsg = st["errors"]!!.jsonObject["0"]?.jsonPrimitive?.content.orEmpty()
            assertTrue(errMsg.contains("500"), "Expected error message to mention HTTP 500, got: $errMsg")
        } finally {
            scheduler.shutdown()
            server.stop(0)
            pool.shutdownNow()
            helper.closeCache()
            root.deleteRecursively()
        }
    }

    @Test
    fun pathTraversalTaskIdAndOutputDirRejected() = withConservativeCleared {
        val root = createTempRoot("yomihime-dl-sec-")
        val outside = createTempRoot("yomihime-dl-outside-")
        val helper = NetworkHelper(App())
        val scheduler = DownloadScheduler(allowedRootDir = root)
        try {
            val dummyPages = listOf(DownloadPageSpec(0, "http://127.0.0.1:1/0.png", "http://127.0.0.1:1/0.png"))
            val dummyFactory: (DownloadPageSpec) -> Request = { spec -> Request.Builder().url(spec.imageUrl!!).build() }

            val badTaskIds = listOf("", "../escape", "dir/file", "dir\\file", "has space", "a".repeat(65))
            for (badId in badTaskIds) {
                assertFailsWith<IllegalArgumentException>("Expected taskId '$badId' to be rejected") {
                    scheduler.enqueue(badId, File(root, "ok"), dummyPages, helper.client, dummyFactory)
                }
            }

            val badDirs = listOf(
                File(root, "../escape"),
                File(root, "sub/../../escape"),
                outside,
                File(""),
            )
            for (badDir in badDirs) {
                assertFailsWith<IllegalArgumentException>("Expected outputDir '${badDir.path}' to be rejected") {
                    scheduler.enqueue("valid_task_1", badDir, dummyPages, helper.client, dummyFactory)
                }
            }
        } finally {
            scheduler.shutdown()
            helper.closeCache()
            root.deleteRecursively()
            outside.deleteRecursively()
        }
    }
}
