package yomihime

import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.webkit.JavascriptInterface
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
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method
import java.lang.reflect.Modifier
import java.lang.reflect.Proxy
import java.net.URI
import java.nio.charset.Charset
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import kotlin.concurrent.thread

/** The worker owns Android callbacks. The Flutter process owns native WebView2 windows. */
class Edge(
    private val input: BufferedReader,
    private val output: PrintStream,
    private val webAckTimeoutMs: Long = DEFAULT_WEB_ACK_TIMEOUT_MS,
) {
    private data class WebAck(
        val result: String,
        val status: Int? = null,
        val title: String? = null,
    )

    internal data class JsInterfaceEntry(
        val instance: Any,
        val methods: List<Method>,
    ) {
        val methodNames: List<String> = methods.mapTo(LinkedHashSet()) { it.name }.toList()
    }

    private class WebViewState(
        @Volatile var rpcGeneration: Long = 0L,
    ) {
        @Volatile var client: WebViewClient = WebViewClient()
        @Volatile var chromeClient: WebChromeClient = WebChromeClient()
        @Volatile var current: String = ""
        @Volatile var pendingUrl: String = ""
        @Volatile var currentTitle: String = ""
        @Volatile var closed: Boolean = false
        @Volatile var navigationId: Int = 0
        val lock = Any()
        val history = mutableListOf<String>()
        var historyIndex: Int = -1
        var mainDocInterceptedNavId: Int = -1
        var mainDocInterceptedUrl: String = ""
        var mainDocDedupConsumed: Boolean = false
        val jsInterfaces = LinkedHashMap<String, JsInterfaceEntry>()
        val injectedInterfaces = HashSet<String>()
    }

    private class RegisteredView(
        val view: WebView,
        val state: WebViewState,
    )

    private val sequence = AtomicInteger()
    private val views = ConcurrentHashMap<Int, RegisteredView>()
    private val outputLock = Any()
    private val rpcGeneration = AtomicLong(0L)
    private val requestQueue = LinkedBlockingQueue<String>()
    private val webQueue = LinkedBlockingQueue<String>()
    private val readerStarted = AtomicBoolean(false)
    @Volatile private var inputEof = false
    @Volatile private var active: String? = null

    private fun writeFrame(frame: JsonObject) {
        synchronized(outputLock) {
            output.println(frame)
            output.flush()
        }
    }

    /**
     * Starts a single dedicated daemon stdin reader thread that reads each line once and
     * routes top-level RPC requests vs. Edge web acks/callbacks into separate queues.
     */
    fun startReader() {
        if (!readerStarted.compareAndSet(false, true)) return
        thread(isDaemon = true, name = "yomihime-stdin-reader") {
            try {
                while (true) {
                    val rawLine = input.readLine() ?: break
                    val line = rawLine.removePrefix("\uFEFF")
                    if (line.isBlank()) continue
                    val parsed = runCatching { Json.parseToJsonElement(line).jsonObject }.getOrNull()
                    if (parsed == null || parsed.containsKey("op")) {
                        requestQueue.put(line)
                    } else {
                        webQueue.put(line)
                    }
                }
            } catch (_: Throwable) {
                // Treat stream read failure as EOF so waiting callers wake up cleanly.
            } finally {
                inputEof = true
                requestQueue.offer(EOF_SENTINEL)
                webQueue.offer(EOF_SENTINEL)
            }
        }
    }

    /** Returns the next top-level RPC request line, or null on EOF. */
    fun nextRequest(): String? {
        if (readerStarted.get()) {
            val line = requestQueue.take()
            return if (line === EOF_SENTINEL) null else line
        }
        val raw = input.readLine() ?: return null
        return raw.removePrefix("\uFEFF")
    }

    private fun bindOrCheckGeneration(state: WebViewState): Boolean {
        val currentGen = rpcGeneration.get()
        if (active == null) return false
        if (state.rpcGeneration == 0L) {
            state.rpcGeneration = currentGen
            return true
        }
        return state.rpcGeneration == currentGen
    }

    private fun isViewGenerationActive(state: WebViewState): Boolean {
        if (active == null) return false
        val gen = state.rpcGeneration
        return gen == 0L || gen == rpcGeneration.get()
    }

    fun begin(source: String?) {
        synchronized(outputLock) {
            rpcGeneration.incrementAndGet()
            webQueue.clear()
            webQueue.offer(GEN_CHANGE_SENTINEL)
            if (inputEof) {
                webQueue.offer(EOF_SENTINEL)
            }
            active = source
        }
    }

    fun answer(result: JsonObject) {
        synchronized(outputLock) {
            active = null
            rpcGeneration.incrementAndGet()
            webQueue.clear()
            webQueue.offer(GEN_CHANGE_SENTINEL)
            if (inputEof) {
                webQueue.offer(EOF_SENTINEL)
            }
            output.println(result)
            output.flush()
        }
    }

    private fun putCorrelation(
        builder: JsonObjectBuilder,
        msg: JsonObject,
        fallbackViewId: Int,
        type: String,
    ) {
        msg["sessionId"]?.let { builder.put("sessionId", it) }
        msg["requestId"]?.let { builder.put("requestId", it) }
        val viewId = msg["viewId"]?.jsonPrimitive?.intOrNull
            ?: msg["id"]?.jsonPrimitive?.intOrNull
            ?: fallbackViewId
        builder.put("viewId", viewId)
        msg["navigationId"]?.let { builder.put("navigationId", it) }
        builder.put("type", type)
    }

    private fun jsErrorReply(msg: JsonObject, fallbackViewId: Int, error: String): JsonObject =
        buildJsonObject {
            putCorrelation(this, msg, fallbackViewId, "jsCall")
            put("jsError", error)
        }

    /**
     * Dispatches a bridged `@JavascriptInterface` call from WebView2.
     *
     * Note: Unlike Android's synchronous `@JavascriptInterface` invocation,
     * WebView2's `window.flutter_inappwebview.callHandler(...)` bridge is
     * asynchronous and returns a JS `Promise` that resolves with `jsResult`
     * or rejects with `jsError`.
     */
    private fun handleJsCall(
        id: Int,
        msg: JsonObject,
    ): JsonObject {
        val iface = msg["interface"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val methodName = msg["method"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val args = (msg["args"] as? JsonArray) ?: buildJsonArray {}
        val callerOrigin = msg["origin"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val requestUrl = msg["requestUrl"]?.jsonPrimitive?.contentOrNull
        val isMainFrame = msg["isMainFrame"]?.jsonPrimitive?.booleanOrNull
        val msgNavigationId = msg["navigationId"]?.jsonPrimitive?.intOrNull

        if (!isValidInterfaceName(iface)) {
            return jsErrorReply(msg, id, "Invalid interface name")
        }
        if (!SAFE_JS_IDENTIFIER.matches(methodName) || methodName in EXCLUDED_OBJECT_METHODS) {
            return jsErrorReply(msg, id, "Method not allowed: $methodName")
        }
        if (isMainFrame == false) {
            return jsErrorReply(msg, id, "JS bridge is restricted to main frame")
        }
        val registered = views[id]
            ?: return jsErrorReply(msg, id, "WebView not found")
        val state = registered.state
        if (state.closed) {
            return jsErrorReply(msg, id, "WebView is closed")
        }
        val activeNavId = state.navigationId
        if (msgNavigationId != null && msgNavigationId != activeNavId) {
            return jsErrorReply(msg, id, "Stale navigationId: $msgNavigationId (active=$activeNavId)")
        }
        val activeUrl = state.pendingUrl.ifEmpty { state.current }
        val activeOrigin = extractHttpOrigin(activeUrl)
        val normalizedCallerOrigin = extractHttpOrigin(callerOrigin)
        if (activeOrigin == null || normalizedCallerOrigin == null || activeOrigin != normalizedCallerOrigin) {
            return jsErrorReply(msg, id, "Origin not allowed: $callerOrigin")
        }
        if (requestUrl != null) {
            val normalizedRequestOrigin = extractHttpOrigin(requestUrl)
            if (normalizedRequestOrigin == null || normalizedRequestOrigin != activeOrigin) {
                return jsErrorReply(msg, id, "Request URL origin not allowed: $requestUrl")
            }
        }
        val entry = synchronized(state.lock) {
            if (state.closed) null else state.jsInterfaces[iface]
        } ?: return jsErrorReply(msg, id, "Interface not found: $iface")

        val candidates = entry.methods.filter {
            it.name == methodName && it.parameterCount == args.size
        }
        if (candidates.isEmpty()) {
            return jsErrorReply(msg, id, "Annotated method not found: $iface.$methodName(${args.size})")
        }
        var selectedMethod: Method? = null
        var coercedArgs: Array<Any?>? = null
        for (candidate in candidates) {
            val coerced = coerceArguments(args, candidate.parameterTypes)
            if (coerced != null) {
                selectedMethod = candidate
                coercedArgs = coerced
                break
            }
        }
        if (selectedMethod == null || coercedArgs == null) {
            return jsErrorReply(msg, id, "Invalid argument types for $iface.$methodName")
        }
        return try {
            if (!selectedMethod.canAccess(entry.instance)) {
                selectedMethod.trySetAccessible()
            }
            val result = selectedMethod.invoke(entry.instance, *coercedArgs)
            buildJsonObject {
                putCorrelation(this, msg, id, "jsCall")
                put("jsResult", toJsonElement(result))
            }
        } catch (e: InvocationTargetException) {
            val target = e.targetException ?: e
            jsErrorReply(msg, id, (target.message ?: target.javaClass.simpleName).take(500))
        } catch (e: Throwable) {
            if (e is VirtualMachineError || e is ThreadDeath) throw e
            jsErrorReply(msg, id, (e.message ?: e.javaClass.simpleName).take(500))
        }
    }

    private fun handleInterceptRequest(id: Int, msg: JsonObject): JsonObject {
        val nullReply = buildJsonObject {
            putCorrelation(this, msg, id, "intercept")
            put("interceptResult", JsonNull)
        }
        val registered = views[id] ?: return nullReply
        val state = registered.state
        if (state.closed) return nullReply
        val url = msg["url"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotEmpty() }
            ?: return nullReply
        val method = msg["method"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotEmpty() } ?: "GET"
        val rawIsForMainFrame = msg["isForMainFrame"]?.jsonPrimitive?.booleanOrNull ?: true
        val mainFrameReliable = msg["mainFrameReliable"]?.jsonPrimitive?.booleanOrNull ?: true
        val msgNavId = msg["navigationId"]?.jsonPrimitive?.intOrNull ?: state.navigationId

        // Deduplicate main-document interception when Edge.loadUrl already called
        // shouldInterceptRequest for this navigation's main document.
        val normalizedUrl = normalizeUrlForDedup(url)
        val duplicateMainDoc = synchronized(state.lock) {
            if (state.mainDocInterceptedNavId == msgNavId &&
                !state.mainDocDedupConsumed &&
                method.equals("GET", ignoreCase = true) &&
                state.mainDocInterceptedUrl.isNotEmpty() &&
                state.mainDocInterceptedUrl == normalizedUrl
            ) {
                state.mainDocDedupConsumed = true
                true
            } else {
                false
            }
        }
        if (duplicateMainDoc) return nullReply

        val activeUrl = state.pendingUrl.ifEmpty { state.current }
        val isForMainFrame = if (!mainFrameReliable) {
            activeUrl.isNotEmpty() && normalizeUrlForDedup(activeUrl) == normalizedUrl
        } else {
            rawIsForMainFrame
        }
        val headers = buildMap<String, String> {
            (msg["headers"] as? JsonObject)?.forEach { (k, v) ->
                val value = (v as? JsonPrimitive)?.contentOrNull
                if (value != null) put(k, value)
            }
        }
        val req = buildWebResourceRequest(
            url = url,
            method = method,
            headers = headers,
            isForMainFrame = isForMainFrame,
        )
        val response = runCatching {
            state.client.shouldInterceptRequest(registered.view, req)
        }.getOrNull() ?: return nullReply
        val bytes = try {
            val stream = response.data
            if (stream == null) {
                ByteArray(0)
            } else {
                stream.use { it.readNBytes(MAX_INTERCEPT_BYTES + 1) }
            }
        } catch (_: Throwable) {
            return nullReply
        }
        if (bytes.size > MAX_INTERCEPT_BYTES) return nullReply
        return buildJsonObject {
            putCorrelation(this, msg, id, "intercept")
            putJsonObject("interceptResult") {
                put("mimeType", response.mimeType?.takeIf { it.isNotEmpty() } ?: "application/octet-stream")
                put("encoding", response.encoding.orEmpty())
                put("statusCode", if (response.statusCode > 0) response.statusCode else 200)
                put("reasonPhrase", response.reasonPhrase?.takeIf { it.isNotEmpty() } ?: "OK")
                putJsonObject("headers") {
                    response.responseHeaders?.forEach { (k, v) ->
                        if (k != null && v != null) put(k, v)
                    }
                }
                put("dataBase64", Base64.getEncoder().encodeToString(bytes))
            }
        }
    }

    @Synchronized private fun invokeAck(
        id: Int,
        action: String,
        value: String,
        ua: String,
        headers: Map<*, *>? = null,
        navigationId: Int? = null,
    ): WebAck {
        val threadName = Thread.currentThread().name
        check(!threadName.startsWith("yomihime-dl-")) {
            "WebView bridge cannot be invoked from background DownloadScheduler thread ($threadName)"
        }
        val registered = views[id]
        val state = registered?.state
        val expectedGen: Long
        val source: String
        val effectiveNavId = navigationId ?: state?.navigationId ?: 0
        synchronized(outputLock) {
            expectedGen = rpcGeneration.get()
            if (state != null) {
                check(bindOrCheckGeneration(state)) { "WebView belongs to expired RPC generation" }
            }
            source = requireNotNull(active) { "No active page request" }
            if (readerStarted.get() && inputEof && webQueue.isEmpty()) {
                error("Reader closed")
            }
            output.println(buildJsonObject {
                put("web", action); put("source", source); put("id", id)
                put("navigationId", effectiveNavId)
                put("value", value); put("ua", ua)
                putJsonObject("headers") { headers?.forEach { (k, v) -> put(k.toString(), v.toString()) } }
            })
            output.flush()
        }
        val deadlineNanos = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(webAckTimeoutMs)
        while (true) {
            val line = if (readerStarted.get()) {
                if (rpcGeneration.get() != expectedGen) {
                    error("RPC generation changed while awaiting WebView response ($action)")
                }
                val remainingNanos = deadlineNanos - System.nanoTime()
                if (remainingNanos <= 0L) {
                    error("Timed out waiting for WebView response ($action)")
                }
                val polled = webQueue.poll(remainingNanos, TimeUnit.NANOSECONDS)
                    ?: error("Timed out waiting for WebView response ($action)")
                if (polled === GEN_CHANGE_SENTINEL) {
                    if (rpcGeneration.get() != expectedGen) {
                        error("RPC generation changed while awaiting WebView response ($action)")
                    }
                    continue
                }
                if (polled === EOF_SENTINEL) {
                    webQueue.offer(EOF_SENTINEL)
                    error("Reader closed")
                }
                polled
            } else {
                input.readLine() ?: error("Reader closed")
            }
            if (rpcGeneration.get() != expectedGen) {
                error("RPC generation changed while awaiting WebView response ($action)")
            }
            val ack = Json.parseToJsonElement(line).jsonObject
            if (ack["jsCall"]?.jsonPrimitive?.booleanOrNull == true) {
                val callId = ack["viewId"]?.jsonPrimitive?.intOrNull
                    ?: ack["id"]?.jsonPrimitive?.intOrNull
                    ?: id
                writeFrame(handleJsCall(callId, ack))
                continue
            }
            if (ack["intercept"]?.jsonPrimitive?.booleanOrNull == true) {
                val callId = ack["viewId"]?.jsonPrimitive?.intOrNull
                    ?: ack["id"]?.jsonPrimitive?.intOrNull
                    ?: id
                writeFrame(handleInterceptRequest(callId, ack))
                continue
            }
            ack["error"]?.let { error(it.jsonPrimitive.content) }
            return WebAck(
                result = ack.getValue("result").jsonPrimitive.content,
                status = ack["status"]?.jsonPrimitive?.intOrNull,
                title = ack["title"]?.jsonPrimitive?.contentOrNull,
            )
        }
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
        if (Looper.getMainLooper() == null) {
            val ready = CountDownLatch(1)
            thread(isDaemon = true, name = "Android-UI") {
                if (Looper.getMainLooper() == null) {
                    Looper.prepareMainLooper()
                }
                ready.countDown()
                Looper.loop()
            }
            check(ready.await(4, TimeUnit.SECONDS)) { "Android Looper failed" }
        }
        val handler = Handler(Looper.getMainLooper())
        SupportLibWebViewChromiumFactory.setUseWebView2(true)
        WebView.setProviderFactory { view ->
            val id = sequence.incrementAndGet()
            val settings = KcefWebSettings()
            val state = WebViewState(
                rpcGeneration = if (active != null) rpcGeneration.get() else 0L,
            )
            views[id] = RegisteredView(view, state)

            fun isMobileUa(ua: String?) = !ua.isNullOrEmpty() && MOBILE_UA_REGEX.containsMatchIn(ua)

            fun flushJsInterfaces() {
                if (active == null) return
                val pending = synchronized(state.lock) {
                    if (state.jsInterfaces.isEmpty()) return
                    state.jsInterfaces.entries
                        .filter { it.key !in state.injectedInterfaces }
                        .map { it.key to it.value }
                }
                for ((name, entry) in pending) {
                    val script = buildInterfaceBridgeScript(name, entry.methodNames)
                    val ok = runCatching { injectScript(script, id) }.isSuccess
                    if (ok) {
                        synchronized(state.lock) {
                            if (state.jsInterfaces[name]?.instance === entry.instance) {
                                state.injectedInterfaces.add(name)
                            }
                        }
                    }
                }
            }

            fun registerJsInterface(name: String, obj: Any) {
                if (!isValidInterfaceName(name)) return
                val entry = collectJsInterfaceEntry(obj)
                val needsInject = synchronized(state.lock) {
                    state.jsInterfaces[name] = entry
                    state.injectedInterfaces.remove(name)
                    active != null
                }
                if (needsInject) {
                    val script = buildInterfaceBridgeScript(name, entry.methodNames)
                    val ok = runCatching { injectScript(script, id) }.isSuccess
                    if (ok) {
                        synchronized(state.lock) {
                            if (state.jsInterfaces[name]?.instance === entry.instance) {
                                state.injectedInterfaces.add(name)
                            }
                        }
                    }
                }
            }

            fun removeInterface(name: String, evaluateLive: Boolean) {
                if (name.isEmpty()) return
                val wasInjected = synchronized(state.lock) {
                    state.jsInterfaces.remove(name)
                    state.injectedInterfaces.remove(name)
                }
                if (active != null && (wasInjected || isValidInterfaceName(name))) {
                    val cleanup = buildInterfaceCleanupScript(name)
                    runCatching { injectScript(cleanup, id) }
                    if (evaluateLive && state.current.isNotEmpty()) {
                        runCatching { invoke(id, "eval", cleanup, "") }
                    }
                }
            }

            fun nextNavigationId(mainDocInterceptUrl: String? = null): Int =
                synchronized(state.lock) {
                    val navId = state.navigationId + 1
                    state.navigationId = navId
                    if (mainDocInterceptUrl != null) {
                        state.mainDocInterceptedNavId = navId
                        state.mainDocInterceptedUrl = normalizeUrlForDedup(mainDocInterceptUrl)
                        state.mainDocDedupConsumed = false
                    } else {
                        state.mainDocInterceptedNavId = -1
                        state.mainDocInterceptedUrl = ""
                        state.mainDocDedupConsumed = false
                    }
                    navId
                }

            fun completeNavigation(
                fallbackUrl: String,
                method: String,
                headers: Map<*, *>?,
                ack: WebAck,
                pushHistory: Boolean,
                commitHistoryIndex: Int? = null,
            ) {
                val resolved = ack.result.ifEmpty { fallbackUrl }
                state.current = resolved
                state.pendingUrl = ""
                if (resolved.isNotEmpty()) {
                    synchronized(state.lock) {
                        if (pushHistory) {
                            val currentAtIndex = state.history.getOrNull(state.historyIndex)
                            if (currentAtIndex != resolved) {
                                while (state.history.lastIndex > state.historyIndex) {
                                    state.history.removeAt(state.history.lastIndex)
                                }
                                state.history.add(resolved)
                                state.historyIndex = state.history.lastIndex
                            }
                        } else if (commitHistoryIndex != null && commitHistoryIndex in state.history.indices) {
                            state.historyIndex = commitHistoryIndex
                            state.history[commitHistoryIndex] = resolved
                        }
                    }
                }
                val status = ack.status
                if (status != null && status >= 400) {
                    val safeStatus = status.coerceIn(400, 599)
                    val req = buildWebResourceRequest(state.current, method, headers, isForMainFrame = true)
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
                existingNavigationId: Int? = null,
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
                val navId = existingNavigationId ?: nextNavigationId()
                flushJsInterfaces()
                state.pendingUrl = targetUrl
                handler.post { if (!state.closed) state.client.onPageStarted(view, targetUrl, null) }
                try {
                    val ack = invokeAck(id, "loadData", payload, settings.userAgentString.orEmpty(), navigationId = navId)
                    completeNavigation(targetUrl, "GET", null, ack, pushHistory = true)
                } catch (e: Exception) {
                    state.pendingUrl = ""
                    handler.post { if (!state.closed) state.client.onReceivedError(view, -1, e.message, targetUrl) }
                }
            }

            fun navigateHistory(direction: Int) {
                if (state.closed) return
                val prevIndex: Int
                val targetIndex: Int
                val target: String
                synchronized(state.lock) {
                    prevIndex = state.historyIndex
                    val candidateIndex = prevIndex + direction
                    if (direction < 0 && prevIndex > 0) {
                        targetIndex = candidateIndex
                        target = state.history[candidateIndex]
                    } else if (direction > 0 && prevIndex >= 0 && prevIndex < state.history.lastIndex) {
                        targetIndex = candidateIndex
                        target = state.history[candidateIndex]
                    } else {
                        targetIndex = prevIndex
                        target = state.history.getOrNull(prevIndex).orEmpty()
                    }
                }
                val action = if (direction < 0) "goBack" else "goForward"
                val navId = nextNavigationId()
                state.pendingUrl = target
                try {
                    val ack = invokeAck(id, action, "", settings.userAgentString.orEmpty(), navigationId = navId)
                    val navigated = ack.result
                    if (navigated.isNotEmpty()) {
                        handler.post { if (!state.closed) state.client.onPageStarted(view, navigated, null) }
                        completeNavigation(
                            navigated,
                            "GET",
                            null,
                            ack,
                            pushHistory = false,
                            commitHistoryIndex = if (targetIndex != prevIndex) targetIndex else null,
                        )
                    } else {
                        state.pendingUrl = ""
                        if (targetIndex != prevIndex && target.isNotEmpty()) {
                            synchronized(state.lock) {
                                if (targetIndex in state.history.indices) {
                                    state.historyIndex = targetIndex
                                }
                            }
                            state.current = target
                        }
                    }
                } catch (e: Exception) {
                    state.pendingUrl = ""
                    handler.post { if (!state.closed) state.client.onReceivedError(view, -1, e.message, target) }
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
                                    if (isValidInterfaceName(name) && v != null) {
                                        state.jsInterfaces[name] = collectJsInterfaceEntry(v)
                                    }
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
                            registerJsInterface(name, obj)
                        }
                        null
                    }
                    "removeJavascriptInterface" -> {
                        val name = args?.getOrNull(0)?.toString().orEmpty()
                        removeInterface(name, evaluateLive = true)
                        null
                    }
                    "canGoBack" -> synchronized(state.lock) { state.historyIndex > 0 }
                    "goBack" -> {
                        navigateHistory(-1)
                        null
                    }
                    "canGoForward" -> synchronized(state.lock) {
                        state.historyIndex >= 0 && state.historyIndex < state.history.lastIndex
                    }
                    "goForward" -> {
                        navigateHistory(1)
                        null
                    }
                    "clearHistory" -> {
                        synchronized(state.lock) {
                            state.history.clear()
                            if (state.current.isNotEmpty()) {
                                state.history.add(state.current)
                                state.historyIndex = 0
                            } else {
                                state.historyIndex = -1
                            }
                        }
                        null
                    }
                    "destroy" -> {
                        val canEmit = isViewGenerationActive(state)
                        val toCleanup = synchronized(state.lock) {
                            state.closed = true
                            state.navigationId += 1
                            val names = (state.jsInterfaces.keys + state.injectedInterfaces).toList()
                            state.jsInterfaces.clear()
                            state.injectedInterfaces.clear()
                            names
                        }
                        state.pendingUrl = ""
                        if (canEmit && toCleanup.isNotEmpty() && state.current.isNotEmpty()) {
                            for (name in toCleanup) {
                                val cleanup = buildInterfaceCleanupScript(name)
                                runCatching { invoke(id, "eval", cleanup, "") }
                            }
                        }
                        views.remove(id)
                        null
                    }
                    "stopLoading" -> {
                        if (state.closed || !isViewGenerationActive(state)) return@newProxyInstance null
                        runCatching { invoke(id, "stop", "", "") }
                        null
                    }
                    "reload" -> {
                        if (state.closed) return@newProxyInstance null
                        val url = state.current
                        val navId = nextNavigationId()
                        state.pendingUrl = url
                        handler.post { if (!state.closed) state.client.onPageStarted(view, url, null) }
                        try {
                            val ack = invokeAck(id, "reload", "", settings.userAgentString.orEmpty(), navigationId = navId)
                            completeNavigation(url, "GET", null, ack, pushHistory = false)
                        } catch (e: Exception) {
                            state.pendingUrl = ""
                            handler.post { if (!state.closed) state.client.onReceivedError(view, -1, e.message, url) }
                        }
                        null
                    }
                    "loadUrl" -> {
                        if (state.closed) return@newProxyInstance null
                        val url = args?.getOrNull(0)?.toString().orEmpty()
                        val headers = args?.getOrNull(1) as? Map<*, *>
                        val req = buildWebResourceRequest(url, "GET", headers, isForMainFrame = true)
                        val overridden = runCatching { state.client.shouldOverrideUrlLoading(view, req) }.getOrDefault(false)
                        if (!overridden) {
                            val navId = nextNavigationId(mainDocInterceptUrl = url)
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
                                            existingNavigationId = navId,
                                        )
                                    }
                                }
                            } else {
                                flushJsInterfaces()
                                state.pendingUrl = url
                                handler.post { if (!state.closed) state.client.onPageStarted(view, url, null) }
                                try {
                                    val ack = invokeAck(id, "load", url, settings.userAgentString.orEmpty(), headers, navigationId = navId)
                                    completeNavigation(url, "GET", headers, ack, pushHistory = true)
                                } catch (e: Exception) {
                                    state.pendingUrl = ""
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
                        val navId = nextNavigationId()
                        flushJsInterfaces()
                        state.pendingUrl = url
                        handler.post { if (!state.closed) state.client.onPageStarted(view, url, null) }
                        try {
                            val ack = invokeAck(id, "postUrl", payload, settings.userAgentString.orEmpty(), navigationId = navId)
                            completeNavigation(url, "POST", null, ack, pushHistory = true)
                        } catch (e: Exception) {
                            state.pendingUrl = ""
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

    internal companion object {
        private val EOF_SENTINEL = String(charArrayOf('\u0000'))
        private val GEN_CHANGE_SENTINEL = String(charArrayOf('\u0001'))
        const val DEFAULT_WEB_ACK_TIMEOUT_MS = 60_000L
        val MOBILE_UA_REGEX = Regex("Mobile|Android|iPhone", RegexOption.IGNORE_CASE)
        val SAFE_JS_IDENTIFIER = Regex("^[A-Za-z_$][A-Za-z0-9_$]*$")
        val EXCLUDED_OBJECT_METHODS = setOf(
            "getClass",
            "wait",
            "notify",
            "notifyAll",
            "hashCode",
            "equals",
            "toString",
        )
        val FORBIDDEN_INTERFACE_NAMES = setOf(
            "__proto__",
            "prototype",
            "constructor",
            "toString",
            "valueOf",
            "hasOwnProperty",
            "window",
            "document",
            "location",
            "navigator",
            "eval",
            "Function",
            "flutter_inappwebview",
        )
        const val MAX_INTERCEPT_BYTES = 16 * 1024 * 1024
        const val MAX_POST_DATA_BYTES = 16 * 1024 * 1024

        fun isValidInterfaceName(name: String): Boolean =
            name.isNotEmpty() &&
                SAFE_JS_IDENTIFIER.matches(name) &&
                name !in FORBIDDEN_INTERFACE_NAMES

        fun collectJsInterfaceEntry(obj: Any): JsInterfaceEntry {
            val allowed = obj.javaClass.methods.filter { method ->
                Modifier.isPublic(method.modifiers) &&
                    !Modifier.isStatic(method.modifiers) &&
                    method.declaringClass != Any::class.java &&
                    method.declaringClass != Object::class.java &&
                    method.name !in EXCLUDED_OBJECT_METHODS &&
                    SAFE_JS_IDENTIFIER.matches(method.name) &&
                    method.isAnnotationPresent(JavascriptInterface::class.java)
            }
            return JsInterfaceEntry(obj, allowed)
        }

        /**
         * Builds a JS proxy object for a registered `@JavascriptInterface`.
         *
         * Note: On WebView2, each bridged method calls
         * `window.flutter_inappwebview.callHandler(...)` and returns a JS `Promise`,
         * unlike Android's synchronous `@JavascriptInterface` call semantics.
         */
        fun buildInterfaceBridgeScript(name: String, methodNames: List<String>): String {
            require(isValidInterfaceName(name)) { "Invalid JS interface name" }
            val encodedName = JsonPrimitive(name).toString()
            val encodedMethods = buildJsonArray {
                methodNames.filter { SAFE_JS_IDENTIFIER.matches(it) && it !in EXCLUDED_OBJECT_METHODS }
                    .forEach { add(it) }
            }.toString()
            return "(function(){" +
                "var n=$encodedName;" +
                "var m=Symbol.for('__yomihimeBridge');" +
                "var methods=$encodedMethods;" +
                "var obj={};" +
                "methods.forEach(function(fn){" +
                "obj[fn]=function(){" +
                "var args=Array.prototype.slice.call(arguments);" +
                "if(window.flutter_inappwebview&&typeof window.flutter_inappwebview.callHandler==='function'){" +
                "return window.flutter_inappwebview.callHandler('yomihimeJsBridge',n,fn,args);" +
                "}" +
                "return undefined;" +
                "};" +
                "});" +
                "Object.defineProperty(obj,m,{value:true,enumerable:false});" +
                "Object.freeze(obj);" +
                "try{if(window[n]&&window[n][m]===true){delete window[n];}}catch(_){}" +
                "try{Object.defineProperty(window,n,{value:obj,configurable:true,writable:false});}catch(_){window[n]=obj;}" +
                "})();"
        }

        fun buildInterfaceCleanupScript(name: String): String {
            val encoded = JsonPrimitive(name).toString()
            return "(function(){var n=$encoded;var m=Symbol.for('__yomihimeBridge');try{if(window[n]&&window[n][m]===true){delete window[n];}}catch(_){}})();"
        }

        fun normalizeUrlForDedup(rawUrl: String?): String {
            val trimmed = rawUrl?.trim().orEmpty()
            if (trimmed.isEmpty()) return ""
            val hashIdx = trimmed.indexOf('#')
            return if (hashIdx >= 0) trimmed.substring(0, hashIdx) else trimmed
        }

        fun extractHttpOrigin(rawUrl: String?): String? {
            if (rawUrl.isNullOrBlank()) return null
            val uri = runCatching { URI(rawUrl.trim()) }.getOrNull() ?: return null
            val scheme = uri.scheme?.lowercase() ?: return null
            if (scheme != "http" && scheme != "https") return null
            val host = uri.host?.lowercase()?.takeIf { it.isNotEmpty() } ?: return null
            val defaultPort = if (scheme == "https") 443 else 80
            val port = when (uri.port) {
                -1 -> defaultPort
                in 1..65535 -> uri.port
                else -> return null
            }
            val formattedHost = if (':' in host && !host.startsWith('[')) "[$host]" else host
            return "$scheme://$formattedHost:$port"
        }

        private fun coerceArguments(args: JsonArray, types: Array<Class<*>>): Array<Any?>? {
            if (args.size != types.size) return null
            val out = arrayOfNulls<Any?>(types.size)
            for (i in types.indices) {
                val (ok, value) = coerceJsonArg(args[i], types[i])
                if (!ok) return null
                out[i] = value
            }
            return out
        }

        private fun coerceJsonArg(element: JsonElement, targetType: Class<*>): Pair<Boolean, Any?> {
            if (element is JsonNull) {
                return if (targetType.isPrimitive) (false to null) else (true to null)
            }
            if (element !is JsonPrimitive) return false to null
            return when (targetType) {
                String::class.java -> {
                    if (element.isString) true to element.content else false to null
                }
                Boolean::class.javaPrimitiveType, java.lang.Boolean::class.java -> {
                    val v = if (!element.isString) element.booleanOrNull else null
                    if (v != null) true to v else false to null
                }
                Int::class.javaPrimitiveType, java.lang.Integer::class.java -> {
                    val v = if (!element.isString) element.longOrNull else null
                    if (v != null && v in Int.MIN_VALUE..Int.MAX_VALUE) true to v.toInt() else false to null
                }
                Long::class.javaPrimitiveType, java.lang.Long::class.java -> {
                    val v = if (!element.isString) element.longOrNull else null
                    if (v != null) true to v else false to null
                }
                Double::class.javaPrimitiveType, java.lang.Double::class.java -> {
                    val v = if (!element.isString) element.doubleOrNull else null
                    if (v != null && v.isFinite()) true to v else false to null
                }
                Float::class.javaPrimitiveType, java.lang.Float::class.java -> {
                    val v = if (!element.isString) element.doubleOrNull else null
                    if (v != null && v.isFinite()) true to v.toFloat() else false to null
                }
                else -> false to null
            }
        }

        private fun toJsonElement(value: Any?): JsonElement = when (value) {
            null, is Unit -> JsonNull
            is Boolean -> JsonPrimitive(value)
            is Byte -> JsonPrimitive(value)
            is Short -> JsonPrimitive(value)
            is Int -> JsonPrimitive(value)
            is Long -> JsonPrimitive(value)
            is Float -> if (value.isFinite()) JsonPrimitive(value) else JsonNull
            is Double -> if (value.isFinite()) JsonPrimitive(value) else JsonNull
            is Char -> JsonPrimitive(value.toString())
            is String -> JsonPrimitive(value)
            else -> JsonPrimitive(value.toString())
        }

        private fun buildWebResourceRequest(
            url: String,
            method: String = "GET",
            headers: Map<*, *>? = null,
            isForMainFrame: Boolean = true,
        ): WebResourceRequest {
            val parsedUri = Uri.parse(url)
            val headerMap = buildMap<String, String> {
                headers?.forEach { (k, v) ->
                    if (k != null && v != null) put(k.toString(), v.toString())
                }
            }
            return object : WebResourceRequest {
                override fun getUrl(): Uri = parsedUri
                override fun isForMainFrame(): Boolean = isForMainFrame
                override fun isRedirect(): Boolean = false
                override fun hasGesture(): Boolean = false
                override fun getMethod(): String = method
                override fun getRequestHeaders(): Map<String, String> = headerMap
            }
        }
    }
}
