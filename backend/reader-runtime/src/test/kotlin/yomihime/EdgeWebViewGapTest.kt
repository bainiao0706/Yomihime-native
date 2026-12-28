package yomihime

import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import eu.kanade.tachiyomi.App
import eu.kanade.tachiyomi.createAppModule
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import org.chromium.support_lib_boundary.util.Features
import org.chromium.support_lib_glue.SupportLibWebViewChromiumFactory
import org.koin.core.context.GlobalContext
import org.koin.core.context.startKoin
import xyz.nulldev.androidcompat.AndroidCompat
import xyz.nulldev.androidcompat.AndroidCompatInitializer
import xyz.nulldev.androidcompat.androidCompatModule
import xyz.nulldev.ts.config.configManagerModule
import java.io.BufferedReader
import java.io.ByteArrayInputStream
import java.io.OutputStream
import java.io.PrintStream
import java.io.Reader
import java.nio.charset.StandardCharsets
import java.util.Base64
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class EdgeWebViewGapTest {
    class SampleBridge {
        @JavascriptInterface
        fun add(a: Int, b: Int): Int = a + b

        @JavascriptInterface
        fun greet(name: String, excited: Boolean): String = if (excited) "hi $name!" else "hi $name"

        @JavascriptInterface
        fun compute(x: Long, y: Double, z: Float): Double = x + y + z

        @Suppress("unused")
        fun secret(): String = "should-not-be-exposed"
    }

    private class QueueHarness {
        val inbound = LinkedBlockingQueue<String>()
        val outbound = LinkedBlockingQueue<String>()

        val reader = object : BufferedReader(Reader.nullReader()) {
            override fun readLine(): String? = inbound.poll(5, TimeUnit.SECONDS)
        }

        private val lineBuffer = StringBuilder()
        val printStream = PrintStream(
            object : OutputStream() {
                override fun write(b: Int) {
                    if (b == '\n'.code) {
                        val line = lineBuffer.toString().removeSuffix("\r")
                        lineBuffer.setLength(0)
                        outbound.put(line)
                    } else {
                        lineBuffer.append(b.toChar())
                    }
                }
            },
            true,
            StandardCharsets.UTF_8,
        )

        fun reset() {
            inbound.clear()
            outbound.clear()
            lineBuffer.setLength(0)
        }

        fun takeJson(): JsonObject {
            val line = outbound.poll(5, TimeUnit.SECONDS)
            assertNotNull(line, "Expected outbound JSON line from Edge")
            return Json.parseToJsonElement(line).jsonObject
        }

        fun sendJson(obj: JsonObject) {
            inbound.put(obj.toString())
        }
    }

    private companion object {
        val harness = QueueHarness()
        val edge = Edge(harness.reader, harness.printStream)
        var started = false
        lateinit var app: App

        fun <T> onUi(block: () -> T): T {
            val done = java.util.concurrent.CompletableFuture<T>()
            android.os.Handler(android.os.Looper.getMainLooper()).post {
                try {
                    done.complete(block())
                } catch (t: Throwable) {
                    done.completeExceptionally(t)
                }
            }
            return done.get(5, TimeUnit.SECONDS)
        }

        fun postUi(block: () -> Unit): java.util.concurrent.CompletableFuture<Unit> {
            val done = java.util.concurrent.CompletableFuture<Unit>()
            android.os.Handler(android.os.Looper.getMainLooper()).post {
                try {
                    block()
                    done.complete(Unit)
                } catch (t: Throwable) {
                    done.completeExceptionally(t)
                }
            }
            return done
        }

        fun createWebView(ctx: App): WebView = onUi { WebView(ctx) }

        fun ensureReady(): Pair<App, Edge> {
            synchronized(this) {
                val existing = GlobalContext.getOrNull()
                if (existing != null) {
                    app = existing.get<android.app.Application>() as App
                } else {
                    app = App()
                    startKoin { modules(createAppModule(app), androidCompatModule(), configManagerModule()) }
                    AndroidCompatInitializer().init()
                    AndroidCompat().startApp(app)
                }
                if (!started) {
                    edge.start()
                    started = true
                }
                harness.reset()
                return app to edge
            }
        }
    }

    private fun drainUntilWebAck(expectedWeb: String, finalResult: String): List<JsonObject> {
        val messages = mutableListOf<JsonObject>()
        while (true) {
            val msg = harness.takeJson()
            messages.add(msg)
            if (msg["web"]?.jsonPrimitive?.contentOrNull == expectedWeb) {
                harness.sendJson(buildJsonObject { put("result", finalResult) })
                return messages
            }
            if (msg["web"] != null) {
                harness.sendJson(buildJsonObject { put("result", "") })
            }
        }
    }

    @Test
    fun jsInterfaceReflectionCollectsOnlyAnnotatedMethods() {
        val entry = Edge.collectJsInterfaceEntry(SampleBridge())
        assertEquals(setOf("add", "compute", "greet"), entry.methodNames.toSet())
        assertFalse("secret" in entry.methodNames)
        assertFalse("getClass" in entry.methodNames)
        assertFalse("toString" in entry.methodNames)
        assertFalse("hashCode" in entry.methodNames)
        assertFalse("wait" in entry.methodNames)
        assertFalse("notify" in entry.methodNames)

        assertTrue(Edge.isValidInterfaceName("AndroidBridge"))
        assertTrue(Edge.isValidInterfaceName("_bridge\$1"))
        assertFalse(Edge.isValidInterfaceName(""))
        assertFalse(Edge.isValidInterfaceName("bad-name"))
        assertFalse(Edge.isValidInterfaceName("123bad"))
        assertFalse(Edge.isValidInterfaceName("__proto__"))
        assertFalse(Edge.isValidInterfaceName("constructor"))
        assertFalse(Edge.isValidInterfaceName("flutter_inappwebview"))

        val script = Edge.buildInterfaceBridgeScript("AndroidBridge", entry.methodNames)
        assertTrue(script.contains("window.flutter_inappwebview.callHandler('yomihimeJsBridge'"))
        assertTrue(script.contains("\"add\""))
        assertFalse(script.contains("\"secret\""))
    }

    @Test
    fun extractHttpOriginNormalizesAndRejectsUnsafeSchemes() {
        assertEquals("https://example.com:443", Edge.extractHttpOrigin("https://example.com/path?a=1"))
        assertEquals("http://example.com:80", Edge.extractHttpOrigin("http://EXAMPLE.COM/"))
        assertEquals("https://example.com:8443", Edge.extractHttpOrigin("https://example.com:8443/x"))
        assertEquals("http://[::1]:8080", Edge.extractHttpOrigin("http://[::1]:8080/test"))
        assertNull(Edge.extractHttpOrigin("about:blank"))
        assertNull(Edge.extractHttpOrigin("file:///C:/secret.txt"))
        assertNull(Edge.extractHttpOrigin("data:text/html,<script></script>"))
        assertNull(Edge.extractHttpOrigin("javascript:alert(1)"))
        assertNull(Edge.extractHttpOrigin(""))
        assertNull(Edge.extractHttpOrigin(null))
    }

    @Test
    fun jsBridgeEnforcesOriginAnnotationAndRemoval() {
        val (ctx, e) = ensureReady()
        val view = createWebView(ctx)
        e.begin("100")
        try {
            val addFuture = postUi { view.addJavascriptInterface(SampleBridge(), "bridge") }

            // First message is injectScript for the bridge proxy.
            val injectMsg = harness.takeJson()
            assertEquals("injectScript", injectMsg["web"]?.jsonPrimitive?.content)
            val viewId = injectMsg["id"]!!.jsonPrimitive.intOrNull!!
            assertTrue(injectMsg["value"]!!.jsonPrimitive.content.contains("yomihimeJsBridge"))
            harness.sendJson(buildJsonObject { put("result", "") })
            addFuture.get(5, TimeUnit.SECONDS)

            val loadFuture = postUi { view.loadUrl("https://example.com/page") }

            // Second message is load.
            val loadMsg = harness.takeJson()
            assertEquals("load", loadMsg["web"]?.jsonPrimitive?.content)

            // Same-origin annotated call succeeds.
            harness.sendJson(
                buildJsonObject {
                    put("jsCall", true)
                    put("id", viewId)
                    put("interface", "bridge")
                    put("method", "add")
                    put("args", buildJsonArray { add(JsonPrimitive(19)); add(JsonPrimitive(23)) })
                    put("origin", "https://example.com")
                },
            )
            assertEquals(42, harness.takeJson()["jsResult"]?.jsonPrimitive?.intOrNull)

            // String + boolean coercion succeeds.
            harness.sendJson(
                buildJsonObject {
                    put("jsCall", true)
                    put("id", viewId)
                    put("interface", "bridge")
                    put("method", "greet")
                    put("args", buildJsonArray { add(JsonPrimitive("world")); add(JsonPrimitive(true)) })
                    put("origin", "https://example.com:443")
                },
            )
            assertEquals("hi world!", harness.takeJson()["jsResult"]?.jsonPrimitive?.content)

            // Long + Double + Float coercion succeeds.
            harness.sendJson(
                buildJsonObject {
                    put("jsCall", true)
                    put("id", viewId)
                    put("interface", "bridge")
                    put("method", "compute")
                    put("args", buildJsonArray { add(JsonPrimitive(10L)); add(JsonPrimitive(2.5)); add(JsonPrimitive(0.5)) })
                    put("origin", "https://example.com")
                },
            )
            assertEquals("13.0", harness.takeJson()["jsResult"]?.jsonPrimitive?.content)

            // Non-annotated method is rejected.
            harness.sendJson(
                buildJsonObject {
                    put("jsCall", true)
                    put("id", viewId)
                    put("interface", "bridge")
                    put("method", "secret")
                    put("args", buildJsonArray {})
                    put("origin", "https://example.com")
                },
            )
            assertNotNull(harness.takeJson()["jsError"]?.jsonPrimitive?.content)

            // Object.getClass is rejected.
            harness.sendJson(
                buildJsonObject {
                    put("jsCall", true)
                    put("id", viewId)
                    put("interface", "bridge")
                    put("method", "getClass")
                    put("args", buildJsonArray {})
                    put("origin", "https://example.com")
                },
            )
            assertNotNull(harness.takeJson()["jsError"]?.jsonPrimitive?.content)

            // Cross-origin, about:blank, and file: origins are rejected.
            for (badOrigin in listOf("https://evil.example", "http://example.com", "about:blank", "file:///a/b")) {
                harness.sendJson(
                    buildJsonObject {
                        put("jsCall", true)
                        put("id", viewId)
                        put("interface", "bridge")
                        put("method", "add")
                        put("args", buildJsonArray { add(JsonPrimitive(1)); add(JsonPrimitive(2)) })
                        put("origin", badOrigin)
                    },
                )
                assertNotNull(harness.takeJson()["jsError"]?.jsonPrimitive?.content, "Expected rejection for $badOrigin")
            }

            // Finish load.
            harness.sendJson(buildJsonObject { put("result", "https://example.com/page") })
            loadFuture.get(5, TimeUnit.SECONDS)

            // Removing interface emits cleanup JS and blocks subsequent calls.
            val removeFuture = postUi { view.removeJavascriptInterface("bridge") }
            val cleanupInject = harness.takeJson()
            assertEquals("injectScript", cleanupInject["web"]?.jsonPrimitive?.content)
            assertTrue(cleanupInject["value"]!!.jsonPrimitive.content.contains("delete window[n]"))
            harness.sendJson(buildJsonObject { put("result", "") })
            val cleanupEval = harness.takeJson()
            assertEquals("eval", cleanupEval["web"]?.jsonPrimitive?.content)
            harness.sendJson(buildJsonObject { put("result", "null") })
            removeFuture.get(5, TimeUnit.SECONDS)

            // Verify removed interface can no longer be invoked.
            val reloadFuture = postUi { view.reload() }
            assertEquals("reload", harness.takeJson()["web"]?.jsonPrimitive?.content)
            harness.sendJson(
                buildJsonObject {
                    put("jsCall", true)
                    put("id", viewId)
                    put("interface", "bridge")
                    put("method", "add")
                    put("args", buildJsonArray { add(JsonPrimitive(1)); add(JsonPrimitive(2)) })
                    put("origin", "https://example.com")
                },
            )
            assertNotNull(harness.takeJson()["jsError"]?.jsonPrimitive?.content)
            harness.sendJson(buildJsonObject { put("result", "https://example.com/page") })
            reloadFuture.get(5, TimeUnit.SECONDS)
        } finally {
            e.answer(buildJsonObject { put("data", "ok") })
        }
    }

    @Test
    fun historySupportsBackForwardAndBranchTruncation() {
        val (ctx, e) = ensureReady()
        val view = createWebView(ctx)
        e.begin("200")
        try {
            assertFalse(onUi { view.canGoBack() })
            assertFalse(onUi { view.canGoForward() })

            val t1 = postUi { view.loadUrl("https://example.com/1") }
            drainUntilWebAck("load", "https://example.com/1")
            t1.get(5, TimeUnit.SECONDS)
            assertFalse(onUi { view.canGoBack() })
            assertFalse(onUi { view.canGoForward() })

            val t2 = postUi { view.loadUrl("https://example.com/2") }
            drainUntilWebAck("load", "https://example.com/2")
            t2.get(5, TimeUnit.SECONDS)
            assertTrue(onUi { view.canGoBack() })
            assertFalse(onUi { view.canGoForward() })

            val back = postUi { view.goBack() }
            drainUntilWebAck("goBack", "https://example.com/1")
            back.get(5, TimeUnit.SECONDS)
            assertFalse(onUi { view.canGoBack() })
            assertTrue(onUi { view.canGoForward() })
            assertEquals("https://example.com/1", onUi { view.url })

            val fwd = postUi { view.goForward() }
            drainUntilWebAck("goForward", "https://example.com/2")
            fwd.get(5, TimeUnit.SECONDS)
            assertTrue(onUi { view.canGoBack() })
            assertFalse(onUi { view.canGoForward() })
            assertEquals("https://example.com/2", onUi { view.url })

            // Back then new navigation truncates forward stack.
            val back2 = postUi { view.goBack() }
            drainUntilWebAck("goBack", "https://example.com/1")
            back2.get(5, TimeUnit.SECONDS)
            val t3 = postUi { view.loadUrl("https://example.com/3") }
            drainUntilWebAck("load", "https://example.com/3")
            t3.get(5, TimeUnit.SECONDS)
            assertTrue(onUi { view.canGoBack() })
            assertFalse(onUi { view.canGoForward() })

            onUi { view.clearHistory() }
            assertFalse(onUi { view.canGoBack() })
            assertFalse(onUi { view.canGoForward() })
        } finally {
            e.answer(buildJsonObject { put("data", "ok") })
        }
    }

    @Test
    fun subresourceInterceptForwardsRequestAndReturnsResponse() {
        val (ctx, e) = ensureReady()
        val view = createWebView(ctx)
        val seen = mutableListOf<Triple<String, String, Boolean>>()
        onUi {
            view.webViewClient = object : WebViewClient() {
                override fun shouldInterceptRequest(
                    view: WebView?,
                    request: WebResourceRequest,
                ): WebResourceResponse? {
                    val url = request.url.toString()
                    seen.add(Triple(url, request.method, request.isForMainFrame))
                    if (url.endsWith("/app.js")) {
                        return WebResourceResponse(
                            "application/javascript",
                            "utf-8",
                            200,
                            "OK",
                            mapOf("X-Intercepted" to "1"),
                            ByteArrayInputStream("window.__ok = true;".toByteArray(StandardCharsets.UTF_8)),
                        )
                    }
                    return null
                }
            }
        }
        e.begin("300")
        try {
            val loadFuture = postUi { view.loadUrl("https://example.com/index.html") }
            val loadMsg = harness.takeJson()
            assertEquals("load", loadMsg["web"]?.jsonPrimitive?.content)
            val viewId = loadMsg["id"]!!.jsonPrimitive.intOrNull!!

            // Forward subresource JS request.
            harness.sendJson(
                buildJsonObject {
                    put("intercept", true)
                    put("id", viewId)
                    put("url", "https://example.com/app.js")
                    put("method", "GET")
                    put("isForMainFrame", false)
                    putJsonObject("headers") { put("Accept", "*/*") }
                },
            )
            val jsReply = harness.takeJson()["interceptResult"]?.jsonObject
            assertNotNull(jsReply)
            assertEquals("application/javascript", jsReply["mimeType"]?.jsonPrimitive?.content)
            assertEquals("utf-8", jsReply["encoding"]?.jsonPrimitive?.content)
            assertEquals(200, jsReply["statusCode"]?.jsonPrimitive?.intOrNull)
            assertEquals("1", jsReply["headers"]?.jsonObject?.get("X-Intercepted")?.jsonPrimitive?.content)
            val decoded = String(
                Base64.getDecoder().decode(jsReply["dataBase64"]!!.jsonPrimitive.content),
                StandardCharsets.UTF_8,
            )
            assertEquals("window.__ok = true;", decoded)

            // Unhandled subresource returns null.
            harness.sendJson(
                buildJsonObject {
                    put("intercept", true)
                    put("id", viewId)
                    put("url", "https://example.com/other.png")
                    put("method", "GET")
                    put("isForMainFrame", false)
                },
            )
            assertTrue(harness.takeJson()["interceptResult"] is JsonNull)

            harness.sendJson(buildJsonObject { put("result", "https://example.com/index.html") })
            loadFuture.get(5, TimeUnit.SECONDS)

            assertTrue(seen.contains(Triple("https://example.com/app.js", "GET", false)))
            assertTrue(seen.contains(Triple("https://example.com/other.png", "GET", false)))
        } finally {
            e.answer(buildJsonObject { put("data", "ok") })
        }
    }

    @Test
    fun webView2FactoryExcludesIsolatedWorldFeaturesAndGuardsCreateWebView() {
        val (ctx, _) = ensureReady()
        val factory = SupportLibWebViewChromiumFactory()
        val prev = SupportLibWebViewChromiumFactory.isUseWebView2()
        try {
            SupportLibWebViewChromiumFactory.setUseWebView2(true)
            assertTrue(SupportLibWebViewChromiumFactory.isUseWebView2())
            val features = factory.supportedFeatures.toSet()
            assertEquals(setOf(Features.USER_AGENT_METADATA), features)
            assertFalse(Features.JS_INJECTION_IN_FRAME_AND_WORLD in features)
            assertFalse(Features.DOCUMENT_START_SCRIPT in features)
            assertFalse(Features.WEB_MESSAGE_LISTENER in features)
            assertFalse(Features.WEB_MESSAGE_ARRAY_BUFFER in features)
            assertFalse(Features.COOKIE_INTERCEPT in features)
            assertFalse(Features.MULTI_PROFILE in features)
            assertFalse(Features.CUSTOM_REQUEST_HEADERS in features)

            val ex = assertFailsWith<UnsupportedOperationException> {
                factory.createWebView(createWebView(ctx))
            }
            assertEquals("Not supported on WebView2", ex.message)

            SupportLibWebViewChromiumFactory.setUseWebView2(false)
            assertFalse(SupportLibWebViewChromiumFactory.isUseWebView2())
            val nonWv2Features = factory.supportedFeatures.toSet()
            assertTrue(Features.DOCUMENT_START_SCRIPT in nonWv2Features)
            assertTrue(Features.JS_INJECTION_IN_FRAME_AND_WORLD in nonWv2Features)
            assertTrue(Features.WEB_MESSAGE_LISTENER in nonWv2Features)
        } finally {
            SupportLibWebViewChromiumFactory.setUseWebView2(prev)
        }
    }

    @Test
    fun jsCallEchoesCorrelationAndRejectsStaleNavSubframeAndBadRequestUrl() {
        val (ctx, e) = ensureReady()
        val view = createWebView(ctx)
        e.begin("400")
        try {
            val addFuture = postUi { view.addJavascriptInterface(SampleBridge(), "bridge") }
            val injectMsg = harness.takeJson()
            val viewId = injectMsg["id"]!!.jsonPrimitive.intOrNull!!
            harness.sendJson(buildJsonObject { put("result", "") })
            addFuture.get(5, TimeUnit.SECONDS)

            val loadFuture = postUi { view.loadUrl("https://example.com/page") }
            val loadMsg = harness.takeJson()
            assertEquals("load", loadMsg["web"]?.jsonPrimitive?.content)
            val activeNavId = loadMsg["navigationId"]?.jsonPrimitive?.intOrNull
            assertNotNull(activeNavId)
            assertTrue(activeNavId > 0)

            // Valid main-frame call echoes full correlation metadata.
            harness.sendJson(
                buildJsonObject {
                    put("jsCall", true)
                    put("type", "jsCall")
                    put("sessionId", 7)
                    put("viewId", viewId)
                    put("navigationId", activeNavId)
                    put("requestId", 101)
                    put("interface", "bridge")
                    put("method", "add")
                    put("args", buildJsonArray { add(JsonPrimitive(2)); add(JsonPrimitive(3)) })
                    put("origin", "https://example.com")
                    put("requestUrl", "https://example.com/page?x=1")
                    put("isMainFrame", true)
                },
            )
            val okReply = harness.takeJson()
            assertEquals(5, okReply["jsResult"]?.jsonPrimitive?.intOrNull)
            assertEquals(7, okReply["sessionId"]?.jsonPrimitive?.intOrNull)
            assertEquals(viewId, okReply["viewId"]?.jsonPrimitive?.intOrNull)
            assertEquals(activeNavId, okReply["navigationId"]?.jsonPrimitive?.intOrNull)
            assertEquals(101, okReply["requestId"]?.jsonPrimitive?.intOrNull)
            assertEquals("jsCall", okReply["type"]?.jsonPrimitive?.content)

            // Stale navigationId is rejected and still echoes correlation metadata.
            harness.sendJson(
                buildJsonObject {
                    put("jsCall", true)
                    put("sessionId", 7)
                    put("viewId", viewId)
                    put("navigationId", activeNavId - 1)
                    put("requestId", 102)
                    put("interface", "bridge")
                    put("method", "add")
                    put("args", buildJsonArray { add(JsonPrimitive(1)); add(JsonPrimitive(1)) })
                    put("origin", "https://example.com")
                    put("requestUrl", "https://example.com/page")
                    put("isMainFrame", true)
                },
            )
            val staleReply = harness.takeJson()
            assertNotNull(staleReply["jsError"]?.jsonPrimitive?.content)
            assertEquals(102, staleReply["requestId"]?.jsonPrimitive?.intOrNull)
            assertEquals(7, staleReply["sessionId"]?.jsonPrimitive?.intOrNull)
            assertEquals(viewId, staleReply["viewId"]?.jsonPrimitive?.intOrNull)
            assertEquals(activeNavId - 1, staleReply["navigationId"]?.jsonPrimitive?.intOrNull)
            assertEquals("jsCall", staleReply["type"]?.jsonPrimitive?.content)

            // Subframe (isMainFrame == false) is rejected.
            harness.sendJson(
                buildJsonObject {
                    put("jsCall", true)
                    put("sessionId", 7)
                    put("viewId", viewId)
                    put("navigationId", activeNavId)
                    put("requestId", 103)
                    put("interface", "bridge")
                    put("method", "add")
                    put("args", buildJsonArray { add(JsonPrimitive(1)); add(JsonPrimitive(1)) })
                    put("origin", "https://example.com")
                    put("requestUrl", "https://example.com/frame")
                    put("isMainFrame", false)
                },
            )
            val subframeReply = harness.takeJson()
            assertNotNull(subframeReply["jsError"]?.jsonPrimitive?.content)
            assertEquals(103, subframeReply["requestId"]?.jsonPrimitive?.intOrNull)

            // Mismatched or empty requestUrl origin is rejected.
            for ((reqId, badReqUrl) in listOf(104 to "https://evil.example/frame", 105 to "", 106 to "about:blank")) {
                harness.sendJson(
                    buildJsonObject {
                        put("jsCall", true)
                        put("sessionId", 7)
                        put("viewId", viewId)
                        put("navigationId", activeNavId)
                        put("requestId", reqId)
                        put("interface", "bridge")
                        put("method", "add")
                        put("args", buildJsonArray { add(JsonPrimitive(1)); add(JsonPrimitive(1)) })
                        put("origin", "https://example.com")
                        put("requestUrl", badReqUrl)
                        put("isMainFrame", true)
                    },
                )
                val badReqReply = harness.takeJson()
                assertNotNull(badReqReply["jsError"]?.jsonPrimitive?.content, "Expected rejection for requestUrl=$badReqUrl")
                assertEquals(reqId, badReqReply["requestId"]?.jsonPrimitive?.intOrNull)
            }

            harness.sendJson(buildJsonObject { put("result", "https://example.com/page") })
            loadFuture.get(5, TimeUnit.SECONDS)
        } finally {
            e.answer(buildJsonObject { put("data", "ok") })
        }
    }

    @Test
    fun historyDoesNotDriftWhenNavigationAckThrowsError() {
        val (ctx, e) = ensureReady()
        val view = createWebView(ctx)
        e.begin("500")
        try {
            val t1 = postUi { view.loadUrl("https://example.com/one") }
            drainUntilWebAck("load", "https://example.com/one")
            t1.get(5, TimeUnit.SECONDS)

            val t2 = postUi { view.loadUrl("https://example.com/two") }
            drainUntilWebAck("load", "https://example.com/two")
            t2.get(5, TimeUnit.SECONDS)

            assertTrue(onUi { view.canGoBack() })
            assertFalse(onUi { view.canGoForward() })
            assertEquals("https://example.com/two", onUi { view.url })

            // Simulate goBack failure from Flutter host.
            val failedBack = postUi { view.goBack() }
            val backMsg = harness.takeJson()
            assertEquals("goBack", backMsg["web"]?.jsonPrimitive?.content)
            harness.sendJson(buildJsonObject { put("error", "navigation failed") })
            failedBack.get(5, TimeUnit.SECONDS)

            // History cursor and current URL must NOT have drifted.
            assertTrue(onUi { view.canGoBack() })
            assertFalse(onUi { view.canGoForward() })
            assertEquals("https://example.com/two", onUi { view.url })

            // Subsequent successful goBack still works cleanly.
            val okBack = postUi { view.goBack() }
            drainUntilWebAck("goBack", "https://example.com/one")
            okBack.get(5, TimeUnit.SECONDS)
            assertFalse(onUi { view.canGoBack() })
            assertTrue(onUi { view.canGoForward() })
            assertEquals("https://example.com/one", onUi { view.url })
        } finally {
            e.answer(buildJsonObject { put("data", "ok") })
        }
    }

    @Test
    fun mainDocumentInterceptIsDeduplicatedPerNavigationIdAndEchoesCorrelation() {
        val (ctx, e) = ensureReady()
        val view = createWebView(ctx)
        var mainDocInterceptCalls = 0
        val seenSubresources = mutableListOf<Pair<String, Boolean>>()
        onUi {
            view.webViewClient = object : WebViewClient() {
                override fun shouldInterceptRequest(
                    view: WebView?,
                    request: WebResourceRequest,
                ): WebResourceResponse? {
                    val url = request.url.toString()
                    if (url == "https://example.com/doc") {
                        mainDocInterceptCalls++
                    } else {
                        seenSubresources.add(url to request.isForMainFrame)
                    }
                    return null
                }
            }
        }
        e.begin("600")
        try {
            val loadFuture = postUi { view.loadUrl("https://example.com/doc") }
            val loadMsg = harness.takeJson()
            assertEquals("load", loadMsg["web"]?.jsonPrimitive?.content)
            val viewId = loadMsg["id"]!!.jsonPrimitive.intOrNull!!
            val navId = loadMsg["navigationId"]!!.jsonPrimitive.intOrNull!!
            assertEquals(1, mainDocInterceptCalls)

            // Duplicate main-document intercept for the same navigationId must be deduplicated.
            harness.sendJson(
                buildJsonObject {
                    put("intercept", true)
                    put("type", "intercept")
                    put("sessionId", 9)
                    put("viewId", viewId)
                    put("navigationId", navId)
                    put("requestId", 201)
                    put("url", "https://example.com/doc#section")
                    put("method", "GET")
                    put("isForMainFrame", true)
                    put("mainFrameReliable", false)
                },
            )
            val dedupReply = harness.takeJson()
            assertTrue(dedupReply["interceptResult"] is JsonNull)
            assertEquals(9, dedupReply["sessionId"]?.jsonPrimitive?.intOrNull)
            assertEquals(viewId, dedupReply["viewId"]?.jsonPrimitive?.intOrNull)
            assertEquals(navId, dedupReply["navigationId"]?.jsonPrimitive?.intOrNull)
            assertEquals(201, dedupReply["requestId"]?.jsonPrimitive?.intOrNull)
            assertEquals("intercept", dedupReply["type"]?.jsonPrimitive?.content)
            assertEquals(1, mainDocInterceptCalls)

            // Subresource with mainFrameReliable=false should not be treated as main frame.
            harness.sendJson(
                buildJsonObject {
                    put("intercept", true)
                    put("type", "intercept")
                    put("sessionId", 9)
                    put("viewId", viewId)
                    put("navigationId", navId)
                    put("requestId", 202)
                    put("url", "https://example.com/script.js")
                    put("method", "GET")
                    put("isForMainFrame", true)
                    put("mainFrameReliable", false)
                },
            )
            val subReply = harness.takeJson()
            assertEquals(202, subReply["requestId"]?.jsonPrimitive?.intOrNull)
            assertEquals("intercept", subReply["type"]?.jsonPrimitive?.content)
            assertEquals(listOf("https://example.com/script.js" to false), seenSubresources)

            harness.sendJson(buildJsonObject { put("result", "https://example.com/doc") })
            loadFuture.get(5, TimeUnit.SECONDS)
        } finally {
            e.answer(buildJsonObject { put("data", "ok") })
        }
    }
}
