package yomihime

import com.sun.net.httpserver.HttpServer
import eu.kanade.tachiyomi.App
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.network.isImageRequest
import eu.kanade.tachiyomi.network.shouldThrottleRequest
import okhttp3.Dns
import okhttp3.OkHttpClient
import okhttp3.Request
import java.net.InetAddress
import java.net.InetSocketAddress
import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class NetworkPacingTest {
    private val pacingProps = listOf(
        "yomihime.conservative",
        "yomihime.conservativeIntervalMs",
        "yomihime.conservativeThrottleImages",
    )

    private inline fun withSystemProperties(overrides: Map<String, String?>, block: () -> Unit) {
        val previous = pacingProps.associateWith { System.getProperty(it) }
        try {
            for ((key, value) in overrides) {
                if (value == null) {
                    System.clearProperty(key)
                } else {
                    System.setProperty(key, value)
                }
            }
            block()
        } finally {
            for ((key, value) in previous) {
                if (value == null) {
                    System.clearProperty(key)
                } else {
                    System.setProperty(key, value)
                }
            }
        }
    }

    private inline fun withLoopbackServer(block: (server: HttpServer, port: Int, hits: AtomicInteger) -> Unit) {
        val hits = AtomicInteger(0)
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/") { exchange ->
            hits.incrementAndGet()
            val body = "ok".toByteArray(Charsets.UTF_8)
            exchange.responseHeaders.add("Cache-Control", "no-store")
            exchange.responseHeaders.add("Content-Type", "text/plain; charset=utf-8")
            exchange.sendResponseHeaders(200, body.size.toLong())
            exchange.responseBody.use { it.write(body) }
        }
        server.start()
        try {
            block(server, server.address.port, hits)
        } finally {
            server.stop(0)
        }
    }

    private fun executeGet(client: OkHttpClient, request: Request): Int {
        client.newCall(request).execute().use { response ->
            response.body.bytes()
            return response.code
        }
    }

    private fun elapsedMsSince(startNanos: Long): Long =
        (System.nanoTime() - startNanos) / 1_000_000L

    @Test
    fun sameHostDocumentRequestsArePacedByConservativeInterval() {
        withLoopbackServer { _, port, hits ->
            withSystemProperties(
                mapOf(
                    "yomihime.conservative" to "true",
                    "yomihime.conservativeIntervalMs" to "250",
                    "yomihime.conservativeThrottleImages" to "false",
                ),
            ) {
                val helper = NetworkHelper(App())
                try {
                    val req1 = Request.Builder()
                        .url("http://127.0.0.1:$port/chapter/1")
                        .header("Accept", "text/html")
                        .build()
                    val req2 = Request.Builder()
                        .url("http://127.0.0.1:$port/chapter/2")
                        .header("Accept", "text/html")
                        .build()

                    val start = System.nanoTime()
                    assertEquals(200, executeGet(helper.client, req1))
                    assertEquals(200, executeGet(helper.client, req2))
                    val elapsedMs = elapsedMsSince(start)

                    assertEquals(2, hits.get())
                    assertTrue(
                        elapsedMs >= 200L,
                        "Expected same-host document requests to be paced >= 200ms, took ${elapsedMs}ms",
                    )
                } finally {
                    helper.closeCache()
                }
            }
        }
    }

    @Test
    fun crossHostRequestsDoNotBlockEachOther() {
        withLoopbackServer { _, port, hits ->
            withSystemProperties(
                mapOf(
                    "yomihime.conservative" to "true",
                    "yomihime.conservativeIntervalMs" to "600",
                    "yomihime.conservativeThrottleImages" to "false",
                ),
            ) {
                val helper = NetworkHelper(App())
                try {
                    val loopback = InetAddress.getByName("127.0.0.1")
                    val client = helper.client.newBuilder()
                        .dns(
                            object : Dns {
                                override fun lookup(hostname: String): List<InetAddress> =
                                    if (hostname == "alpha.loopback.test" || hostname == "beta.loopback.test") {
                                        listOf(loopback)
                                    } else {
                                        Dns.SYSTEM.lookup(hostname)
                                    }
                            },
                        )
                        .build()

                    val reqA = Request.Builder()
                        .url("http://alpha.loopback.test:$port/page")
                        .header("Accept", "text/html")
                        .build()
                    val reqB = Request.Builder()
                        .url("http://beta.loopback.test:$port/page")
                        .header("Accept", "text/html")
                        .build()

                    val start = System.nanoTime()
                    assertEquals(200, executeGet(client, reqA))
                    assertEquals(200, executeGet(client, reqB))
                    val elapsedMs = elapsedMsSince(start)

                    assertEquals(2, hits.get())
                    assertTrue(
                        elapsedMs < 400L,
                        "Expected distinct hosts not to block each other (< 400ms), took ${elapsedMs}ms",
                    )
                } finally {
                    helper.closeCache()
                }
            }
        }
    }

    @Test
    fun pureImageRequestsRespectThrottleImagesFlag() {
        withLoopbackServer { _, port, hits ->
            withSystemProperties(
                mapOf(
                    "yomihime.conservative" to "true",
                    "yomihime.conservativeIntervalMs" to "350",
                    "yomihime.conservativeThrottleImages" to "false",
                ),
            ) {
                val helper = NetworkHelper(App())
                try {
                    val acceptImg1 = Request.Builder()
                        .url("http://127.0.0.1:$port/image/1")
                        .header("Accept", "image/webp,image/png")
                        .build()
                    val acceptImg2 = Request.Builder()
                        .url("http://127.0.0.1:$port/image/2")
                        .header("Accept", "image/webp,image/png")
                        .build()

                    val startAccept = System.nanoTime()
                    assertEquals(200, executeGet(helper.client, acceptImg1))
                    assertEquals(200, executeGet(helper.client, acceptImg2))
                    val acceptElapsedMs = elapsedMsSince(startAccept)
                    assertTrue(
                        acceptElapsedMs < 200L,
                        "Expected pure Accept image requests to bypass pacing, took ${acceptElapsedMs}ms",
                    )

                    val extImg1 = Request.Builder()
                        .url("http://127.0.0.1:$port/assets/page1.png")
                        .header("Accept", "*/*")
                        .build()
                    val extImg2 = Request.Builder()
                        .url("http://127.0.0.1:$port/assets/page2.png")
                        .header("Accept", "*/*")
                        .build()

                    val startExt = System.nanoTime()
                    assertEquals(200, executeGet(helper.client, extImg1))
                    assertEquals(200, executeGet(helper.client, extImg2))
                    val extElapsedMs = elapsedMsSince(startExt)
                    assertTrue(
                        extElapsedMs < 200L,
                        "Expected .png image requests to bypass pacing, took ${extElapsedMs}ms",
                    )

                    System.setProperty("yomihime.conservativeIntervalMs", "250")
                    System.setProperty("yomihime.conservativeThrottleImages", "true")

                    val startThrottled = System.nanoTime()
                    assertEquals(200, executeGet(helper.client, extImg1))
                    assertEquals(200, executeGet(helper.client, acceptImg1))
                    val throttledElapsedMs = elapsedMsSince(startThrottled)
                    assertTrue(
                        throttledElapsedMs >= 200L,
                        "Expected image requests to be paced when conservativeThrottleImages=true, took ${throttledElapsedMs}ms",
                    )

                    assertEquals(6, hits.get())
                } finally {
                    helper.closeCache()
                }
            }
        }
    }

    @Test
    fun mixedNavigationAcceptHeaderIsThrottledEvenWhenThrottleImagesIsFalse() {
        val mixedNavReq = Request.Builder()
            .url("https://example.invalid/manga/123")
            .header("Accept", "text/html,application/xhtml+xml,image/avif,image/webp,*/*")
            .build()
        assertFalse(isImageRequest(mixedNavReq))
        assertTrue(shouldThrottleRequest(mixedNavReq, conservative = true, throttleImages = false))

        val nonImageMimeTypes = listOf(
            "text/html",
            "application/xhtml",
            "application/json",
            "text/plain",
            "text/javascript",
            "application/javascript",
            "application/xml",
            "text/xml",
            "text/css",
        )
        for (mime in nonImageMimeTypes) {
            val singleHeader = Request.Builder()
                .url("https://example.invalid/resource")
                .header("Accept", "$mime,image/webp,*/*")
                .build()
            assertFalse(isImageRequest(singleHeader), "Expected mixed Accept containing $mime not to be image")

            val multiHeader = Request.Builder()
                .url("https://example.invalid/resource")
                .addHeader("Accept", "image/webp")
                .addHeader("Accept", mime)
                .build()
            assertFalse(isImageRequest(multiHeader), "Expected multi Accept headers containing $mime not to be image")
        }

        withLoopbackServer { _, port, hits ->
            withSystemProperties(
                mapOf(
                    "yomihime.conservative" to "true",
                    "yomihime.conservativeIntervalMs" to "250",
                    "yomihime.conservativeThrottleImages" to "false",
                ),
            ) {
                val helper = NetworkHelper(App())
                try {
                    val nav1 = Request.Builder()
                        .url("http://127.0.0.1:$port/manga/1")
                        .header("Accept", "text/html,application/xhtml+xml,image/avif,image/webp,*/*")
                        .build()
                    val nav2 = Request.Builder()
                        .url("http://127.0.0.1:$port/manga/2")
                        .header("Accept", "text/html,application/xhtml+xml,image/avif,image/webp,*/*")
                        .build()

                    val start = System.nanoTime()
                    assertEquals(200, executeGet(helper.client, nav1))
                    assertEquals(200, executeGet(helper.client, nav2))
                    val elapsedMs = elapsedMsSince(start)

                    assertEquals(2, hits.get())
                    assertTrue(
                        elapsedMs >= 200L,
                        "Expected mixed navigation Accept requests to be paced >= 200ms, took ${elapsedMs}ms",
                    )
                } finally {
                    helper.closeCache()
                }
            }
        }
    }

    @Test
    fun secFetchDestOverridesPathAndAcceptHeuristics() {
        val explicitImage = Request.Builder()
            .url("https://example.invalid/api/blob")
            .header("Sec-Fetch-Dest", "image")
            .header("Accept", "text/html,application/xhtml+xml")
            .build()
        assertTrue(isImageRequest(explicitImage))

        for (dest in listOf("document", "iframe", "script", "style", "fetch", "empty", "xhr", " DOCUMENT ")) {
            val req = Request.Builder()
                .url("https://example.invalid/assets/page.png")
                .header("Sec-Fetch-Dest", dest)
                .header("Accept", "image/webp,image/png")
                .build()
            assertFalse(isImageRequest(req), "Expected Sec-Fetch-Dest=$dest to force non-image classification")
        }

        withLoopbackServer { _, port, hits ->
            withSystemProperties(
                mapOf(
                    "yomihime.conservative" to "true",
                    "yomihime.conservativeIntervalMs" to "350",
                    "yomihime.conservativeThrottleImages" to "false",
                ),
            ) {
                val helper = NetworkHelper(App())
                try {
                    val img1 = Request.Builder()
                        .url("http://127.0.0.1:$port/blob/1")
                        .header("Sec-Fetch-Dest", "image")
                        .header("Accept", "text/html")
                        .build()
                    val img2 = Request.Builder()
                        .url("http://127.0.0.1:$port/blob/2")
                        .header("Sec-Fetch-Dest", "image")
                        .header("Accept", "text/html")
                        .build()

                    val startImg = System.nanoTime()
                    assertEquals(200, executeGet(helper.client, img1))
                    assertEquals(200, executeGet(helper.client, img2))
                    val imgElapsedMs = elapsedMsSince(startImg)
                    assertTrue(
                        imgElapsedMs < 200L,
                        "Expected Sec-Fetch-Dest: image to bypass pacing, took ${imgElapsedMs}ms",
                    )

                    System.setProperty("yomihime.conservativeIntervalMs", "250")
                    val doc1 = Request.Builder()
                        .url("http://127.0.0.1:$port/assets/fake1.png")
                        .header("Sec-Fetch-Dest", "document")
                        .header("Accept", "image/webp,image/png")
                        .build()
                    val doc2 = Request.Builder()
                        .url("http://127.0.0.1:$port/assets/fake2.png")
                        .header("Sec-Fetch-Dest", "document")
                        .header("Accept", "image/webp,image/png")
                        .build()

                    val startDoc = System.nanoTime()
                    assertEquals(200, executeGet(helper.client, doc1))
                    assertEquals(200, executeGet(helper.client, doc2))
                    val docElapsedMs = elapsedMsSince(startDoc)
                    assertTrue(
                        docElapsedMs >= 200L,
                        "Expected Sec-Fetch-Dest: document to be paced >= 200ms, took ${docElapsedMs}ms",
                    )

                    assertEquals(4, hits.get())
                } finally {
                    helper.closeCache()
                }
            }
        }
    }

    @Test
    fun conservativeDisabledSkipsPacing() {
        withLoopbackServer { _, port, hits ->
            withSystemProperties(
                mapOf(
                    "yomihime.conservative" to "false",
                    "yomihime.conservativeIntervalMs" to "500",
                    "yomihime.conservativeThrottleImages" to "true",
                ),
            ) {
                val helper = NetworkHelper(App())
                try {
                    val req1 = Request.Builder()
                        .url("http://127.0.0.1:$port/doc/1")
                        .header("Accept", "text/html")
                        .build()
                    val req2 = Request.Builder()
                        .url("http://127.0.0.1:$port/doc/2")
                        .header("Accept", "text/html")
                        .build()

                    val start = System.nanoTime()
                    assertEquals(200, executeGet(helper.client, req1))
                    assertEquals(200, executeGet(helper.client, req2))
                    val elapsedMs = elapsedMsSince(start)

                    assertEquals(2, hits.get())
                    assertTrue(
                        elapsedMs < 200L,
                        "Expected pacing disabled when yomihime.conservative=false, took ${elapsedMs}ms",
                    )
                } finally {
                    helper.closeCache()
                }
            }
        }
    }
}
