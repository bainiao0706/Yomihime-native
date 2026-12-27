package yomihime

import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.webkit.WebViewProvider
import kotlinx.serialization.json.*
import org.chromium.support_lib_glue.SupportLibWebViewChromiumFactory
import xyz.nulldev.androidcompat.webkit.KcefWebSettings
import java.io.BufferedReader
import java.io.ByteArrayInputStream
import java.io.PrintStream
import java.lang.reflect.Proxy
import java.nio.charset.Charset
import java.util.Base64
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/** The worker owns Android callbacks. The Flutter process owns native WebView2 windows. */
class Edge(private val input: BufferedReader, private val output: PrintStream) {
    private data class WebAck(
        val result: String,
        val status: Int? = null,
        val title: String? = null,
    )

    private class WebViewState {
        @Volatile var client: WebViewClient = WebViewClient()
        @Volatile var chromeClient: WebChromeClient = WebChromeClient()
        @Volatile var current: String = ""
        @Volatile var currentTitle: String = ""
        @Volatile var closed: Boolean = false
        val lock = Any()
        val history = ArrayDeque<String>()
        val jsInterfaces = LinkedHashMap<String, Any>()
        val injectedInterfaces = HashSet<String>()
    }

    private val sequence = AtomicInteger()
    @Volatile private var active: String? = null

    @Synchronized fun begin(source: String?) { active = source }
    @Synchronized fun answer(result: JsonObject) {
        active = null
        output.println(result)
    }

    @Synchronized private fun invokeAck(
        id: Int,
        action: String,
        value: String,
        ua: String,
        headers: Map<*, *>? = null,
    ): WebAck {
        val source = requireNotNull(active) { "No active page request" }
        output.println(buildJsonObject {
            put("web", action); put("source", source); put("id", id)
            put("value", value); put("ua", ua)
            putJsonObject("headers") { headers?.forEach { (k, v) -> put(k.toString(), v.toString()) } }
        })
        val ack = Json.parseToJsonElement(input.readLine() ?: error("Reader closed")).jsonObject
        ack["error"]?.let { error(it.jsonPrimitive.content) }
        return WebAck(
            result = ack.getValue("result").jsonPrimitive.content,
            status = ack["status"]?.jsonPrimitive?.intOrNull,
            title = ack["title"]?.jsonPrimitive?.contentOrNull,
        )
    }

    @Synchronized private fun invoke(
        id: Int,
        action: String,
        value: String,
        ua: String,
        headers: Map<*, *>? = null,
    ): String = invokeAck(id, action, value, ua, headers).result

    fun injectScript(script: String, id: Int = 0): String =
        invoke(id, "injectScript", script, "")

    @Suppress("DEPRECATION", "UNCHECKED_CAST")
    fun start() {
        val ready = CountDownLatch(1)
        thread(isDaemon = true, name = "Android-UI") {
            Looper.prepareMainLooper()
            ready.countDown()
            Looper.loop()
        }
        check(ready.await(4, TimeUnit.SECONDS)) { "Android Looper failed" }
        val handler = Handler(Looper.getMainLooper())
        SupportLibWebViewChromiumFactory.setUseWebView2(true)
        WebView.setProviderFactory { view ->
            val id = sequence.incrementAndGet()
            val settings = KcefWebSettings()
            val state = WebViewState()

            fun isMobileUa(ua: String?) = !ua.isNullOrEmpty() && MOBILE_UA_REGEX.containsMatchIn(ua)

            fun webResourceRequest(
                url: String,
                method: String = "GET",
                headers: Map<*, *>? = null,
            ): WebResourceRequest {
                val parsedUri = Uri.parse(url)
                val headerMap = buildMap<String, String> {
                    headers?.forEach { (k, v) ->
                        if (k != null && v != null) put(k.toString(), v.toString())
                    }
                }
                return object : WebResourceRequest {
                    override fun getUrl(): Uri = parsedUri
                    override fun isForMainFrame(): Boolean = true
                    override fun isRedirect(): Boolean = false
                    override fun hasGesture(): Boolean = false
                    override fun getMethod(): String = method
                    override fun getRequestHeaders(): Map<String, String> = headerMap
                }
            }

            fun buildInterfaceStubScript(name: String): String {
                val encodedName = JsonPrimitive(name).toString()
                return "(function(){var n=$encodedName;var m=Symbol.for('__yomihimeStub');if(!window[n]){var target={};target[m]=true;window[n]=new Proxy(target,{get:function(t,p){if(p===m)return true;if(typeof p==='symbol'||p==='then')return undefined;if(p in t)return t[p];return function(){return undefined;};}});}})();"
            }

            fun flushJsInterfaceStubs() {
                if (active == null) return
                val pending = synchronized(state.lock) {
                    if (state.jsInterfaces.isEmpty()) return
                    state.jsInterfaces.keys.filter { it !in state.injectedInterfaces }
                }
                for (name in pending) {
                    val ok = runCatching { injectScript(buildInterfaceStubScript(name), id) }.isSuccess
                    if (ok) {
                        synchronized(state.lock) {
                            if (name in state.jsInterfaces) {
                                state.injectedInterfaces.add(name)
                            }
                        }
                    }
                }
            }

            fun completeNavigation(
                fallbackUrl: String,
                method: String,
                headers: Map<*, *>?,
                ack: WebAck,
                pushHistory: Boolean,
            ) {
                state.current = ack.result.ifEmpty { fallbackUrl }
                if (pushHistory && state.current.isNotEmpty()) {
                    synchronized(state.lock) {
                        if (state.history.lastOrNull() != state.current) {
                            state.history.addLast(state.current)
                        }
                    }
                }
                val status = ack.status
                if (status != null && status >= 400) {
                    val safeStatus = status.coerceIn(400, 599)
                    val req = webResourceRequest(state.current, method, headers)
                    val resp = WebResourceResponse(
                        "text/html",
                        "utf-8",
                        safeStatus,
                        "HTTP $safeStatus",
                        emptyMap(),
                        ByteArrayInputStream(ByteArray(0)),
                    )
                    handler.post { if (!state.closed) state.client.onReceivedHttpError(view, req, resp) }
                }
                val title = ack.title
                if (!title.isNullOrEmpty()) {
                    state.currentTitle = title
                    handler.post { if (!state.closed) state.chromeClient.onReceivedTitle(view, title) }
                }
                handler.post {
                    if (!state.closed) {
                        state.client.onPageFinished(view, state.current)
                        state.chromeClient.onProgressChanged(view, 100)
                    }
                }
            }

            fun loadHtml(
                data: String,
                mimeType: String?,
                encoding: String?,
                baseUrl: String?,
                historyUrl: String?,
            ) {
                if (state.closed) return
                val targetUrl = historyUrl?.takeIf { it.isNotEmpty() }
                    ?: baseUrl?.takeIf { it.isNotEmpty() }
                    ?: "about:blank"
                val payload = buildJsonObject {
                    put("data", data)
                    put("mimeType", mimeType?.takeIf { it.isNotEmpty() } ?: "text/html")
                    put("encoding", encoding?.takeIf { it.isNotEmpty() } ?: "utf-8")
                    if (!baseUrl.isNullOrEmpty()) put("baseUrl", baseUrl)
                }.toString()
                flushJsInterfaceStubs()
                handler.post { if (!state.closed) state.client.onPageStarted(view, targetUrl, null) }
                try {
                    val ack = invokeAck(id, "loadData", payload, settings.userAgentString.orEmpty())
                    completeNavigation(targetUrl, "GET", null, ack, pushHistory = true)
                } catch (e: Exception) {
                    handler.post { if (!state.closed) state.client.onReceivedError(view, -1, e.message, targetUrl) }
                }
            }

            Proxy.newProxyInstance(WebViewProvider::class.java.classLoader, arrayOf(WebViewProvider::class.java)) { proxy, method, args ->
                when (method.name) {
                    "init" -> {
                        val initial = args?.getOrNull(0) as? Map<*, *>
                        if (initial != null) {
                            synchronized(state.lock) {
                                initial.forEach { (k, v) ->
                                    val name = k?.toString().orEmpty()
                                    if (name.isNotEmpty() && v != null) state.jsInterfaces[name] = v
                                }
                            }
                        }
                        null
                    }
                    "getSettings" -> settings
                    "getContentWidth" -> if (isMobileUa(settings.userAgentString)) 390 else 1280
                    "getContentHeight" -> if (isMobileUa(settings.userAgentString)) 844 else 900
                    "getUrl", "getOriginalUrl" -> state.current
                    "getTitle" -> state.currentTitle
                    "getWebViewClient" -> state.client
                    "setWebViewClient" -> { state.client = args?.getOrNull(0) as? WebViewClient ?: WebViewClient(); null }
                    "getWebChromeClient" -> state.chromeClient
                    "setWebChromeClient" -> { state.chromeClient = args?.getOrNull(0) as? WebChromeClient ?: WebChromeClient(); null }
                    "addJavascriptInterface" -> {
                        val obj = args?.getOrNull(0)
                        val name = args?.getOrNull(1)?.toString().orEmpty()
                        if (obj != null && name.isNotEmpty()) {
                            val needsInject = synchronized(state.lock) {
                                state.jsInterfaces[name] = obj
                                active != null && name !in state.injectedInterfaces
                            }
                            if (needsInject) {
                                val ok = runCatching { injectScript(buildInterfaceStubScript(name), id) }.isSuccess
                                if (ok) {
                                    synchronized(state.lock) {
                                        if (name in state.jsInterfaces) {
                                            state.injectedInterfaces.add(name)
                                        }
                                    }
                                }
                            }
                        }
                        null
                    }
                    "removeJavascriptInterface" -> {
                        val name = args?.getOrNull(0)?.toString().orEmpty()
                        if (name.isNotEmpty()) {
                            synchronized(state.lock) {
                                state.jsInterfaces.remove(name)
                                state.injectedInterfaces.remove(name)
                            }
                            if (active != null) {
                                val encoded = JsonPrimitive(name).toString()
                                runCatching {
                                    injectScript(
                                        "(function(){var n=$encoded;var m=Symbol.for('__yomihimeStub');try{if(window[n]&&window[n][m]===true){delete window[n];}}catch(_){}})();",
                                        id,
                                    )
                                }
                            }
                        }
                        null
                    }
                    "canGoBack" -> synchronized(state.lock) { state.history.size > 1 }
                    "goBack" -> {
                        if (state.closed) return@newProxyInstance null
                        val target = synchronized(state.lock) {
                            if (state.history.size > 1) state.history.removeLast()
                            state.history.lastOrNull().orEmpty()
                        }
                        try {
                            val ack = invokeAck(id, "goBack", "", settings.userAgentString.orEmpty())
                            val navigated = ack.result
                            if (navigated.isNotEmpty()) {
                                handler.post { if (!state.closed) state.client.onPageStarted(view, navigated, null) }
                                synchronized(state.lock) {
                                    if (state.history.isEmpty() || state.history.last() != navigated) {
                                        if (state.history.isNotEmpty()) state.history.removeLast()
                                        state.history.addLast(navigated)
                                    }
                                }
                                completeNavigation(navigated, "GET", null, ack, pushHistory = false)
                            } else if (target.isNotEmpty()) {
                                state.current = target
                            }
                        } catch (e: Exception) {
                            handler.post { if (!state.closed) state.client.onReceivedError(view, -1, e.message, target) }
                        }
                        null
                    }
                    "clearHistory" -> {
                        synchronized(state.lock) {
                            state.history.clear()
                            if (state.current.isNotEmpty()) state.history.addLast(state.current)
                        }
                        null
                    }
                    "destroy" -> { state.closed = true; null }
                    "stopLoading" -> {
                        if (state.closed) return@newProxyInstance null
                        runCatching { invoke(id, "stop", "", "") }
                        null
                    }
                    "reload" -> {
                        if (state.closed) return@newProxyInstance null
                        val url = state.current
                        handler.post { if (!state.closed) state.client.onPageStarted(view, url, null) }
                        try {
                            val ack = invokeAck(id, "reload", "", settings.userAgentString.orEmpty())
                            completeNavigation(url, "GET", null, ack, pushHistory = false)
                        } catch (e: Exception) {
                            handler.post { if (!state.closed) state.client.onReceivedError(view, -1, e.message, url) }
                        }
                        null
                    }
                    "loadUrl" -> {
                        if (state.closed) return@newProxyInstance null
                        val url = args?.getOrNull(0)?.toString().orEmpty()
                        val headers = args?.getOrNull(1) as? Map<*, *>
                        val req = webResourceRequest(url, "GET", headers)
                        val overridden = runCatching { state.client.shouldOverrideUrlLoading(view, req) }.getOrDefault(false)
                        if (!overridden) {
                            val intercepted = runCatching { state.client.shouldInterceptRequest(view, req) }.getOrNull()
                            if (intercepted != null) {
                                val stream = intercepted.data
                                if (stream == null) {
                                    handler.post { if (!state.closed) state.client.onReceivedError(view, -1, "Intercepted response has no data", url) }
                                } else {
                                    val interceptedBytes = runCatching {
                                        stream.use { it.readNBytes(MAX_INTERCEPT_BYTES + 1) }
                                    }.getOrNull()
                                    if (interceptedBytes == null || interceptedBytes.size > MAX_INTERCEPT_BYTES) {
                                        handler.post { if (!state.closed) state.client.onReceivedError(view, -1, "Intercepted response exceeds size limit", url) }
                                    } else {
                                        val enc = intercepted.encoding?.takeIf { it.isNotEmpty() } ?: "utf-8"
                                        val charset = runCatching { Charset.forName(enc) }.getOrDefault(Charsets.UTF_8)
                                        loadHtml(
                                            data = String(interceptedBytes, charset),
                                            mimeType = intercepted.mimeType,
                                            encoding = enc,
                                            baseUrl = url,
                                            historyUrl = url,
                                        )
                                    }
                                }
                            } else {
                                flushJsInterfaceStubs()
                                handler.post { if (!state.closed) state.client.onPageStarted(view, url, null) }
                                try {
                                    val ack = invokeAck(id, "load", url, settings.userAgentString.orEmpty(), headers)
                                    completeNavigation(url, "GET", headers, ack, pushHistory = true)
                                } catch (e: Exception) {
                                    handler.post { if (!state.closed) state.client.onReceivedError(view, -1, e.message, url) }
                                }
                            }
                        }
                        null
                    }
                    "postUrl" -> {
                        if (state.closed) return@newProxyInstance null
                        val url = args?.getOrNull(0)?.toString().orEmpty()
                        val postData = args?.getOrNull(1) as? ByteArray ?: ByteArray(0)
                        if (postData.size > MAX_POST_DATA_BYTES) {
                            handler.post { if (!state.closed) state.client.onReceivedError(view, -1, "POST body exceeds size limit", url) }
                            return@newProxyInstance null
                        }
                        val payload = buildJsonObject {
                            put("url", url)
                            put("data", Base64.getEncoder().encodeToString(postData))
                        }.toString()
                        flushJsInterfaceStubs()
                        handler.post { if (!state.closed) state.client.onPageStarted(view, url, null) }
                        try {
                            val ack = invokeAck(id, "postUrl", payload, settings.userAgentString.orEmpty())
                            completeNavigation(url, "POST", null, ack, pushHistory = true)
                        } catch (e: Exception) {
                            handler.post { if (!state.closed) state.client.onReceivedError(view, -1, e.message, url) }
                        }
                        null
                    }
                    "loadData" -> {
                        if (state.closed) return@newProxyInstance null
                        loadHtml(
                            data = args?.getOrNull(0)?.toString().orEmpty(),
                            mimeType = args?.getOrNull(1)?.toString(),
                            encoding = args?.getOrNull(2)?.toString(),
                            baseUrl = null,
                            historyUrl = null,
                        )
                        null
                    }
                    "loadDataWithBaseURL" -> {
                        if (state.closed) return@newProxyInstance null
                        loadHtml(
                            data = args?.getOrNull(1)?.toString().orEmpty(),
                            mimeType = args?.getOrNull(2)?.toString(),
                            encoding = args?.getOrNull(3)?.toString(),
                            baseUrl = args?.getOrNull(0)?.toString(),
                            historyUrl = args?.getOrNull(4)?.toString(),
                        )
                        null
                    }
                    "evaluateJavaScript" -> {
                        if (state.closed) return@newProxyInstance null
                        val callback = args?.getOrNull(1) as? ValueCallback<String>
                        val script = args?.getOrNull(0)?.toString().orEmpty().removePrefix("javascript:")
                        val result = runCatching { invoke(id, "eval", script, "") }.getOrDefault("null")
                        handler.post { if (!state.closed) callback?.onReceiveValue(result) }
                        null
                    }
                    "hashCode" -> System.identityHashCode(proxy)
                    "equals" -> proxy === args?.getOrNull(0)
                    "toString" -> "WebView2-$id"
                    else -> when (method.returnType) {
                        Boolean::class.javaPrimitiveType -> false
                        Int::class.javaPrimitiveType -> 0
                        Float::class.javaPrimitiveType -> 0f
                        Long::class.javaPrimitiveType -> 0L
                        else -> null
                    }
                }
            } as WebViewProvider
        }
    }

    private companion object {
        val MOBILE_UA_REGEX = Regex("Mobile|Android|iPhone", RegexOption.IGNORE_CASE)
        const val MAX_INTERCEPT_BYTES = 16 * 1024 * 1024
        const val MAX_POST_DATA_BYTES = 16 * 1024 * 1024
    }
}
