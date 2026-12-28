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

    internal data class JsInterfaceEntry(
        val instance: Any,
        val methods: List<Method>,
    ) {
        val methodNames: List<String> = methods.mapTo(LinkedHashSet()) { it.name }.toList()
    }

    private class WebViewState {
        @Volatile var client: WebViewClient = WebViewClient()
        @Volatile var chromeClient: WebChromeClient = WebChromeClient()
        @Volatile var current: String = ""
        @Volatile var pendingUrl: String = ""
        @Volatile var currentTitle: String = ""
        @Volatile var closed: Boolean = false
        val lock = Any()
        val history = mutableListOf<String>()
        var historyIndex: Int = -1
        val jsInterfaces = LinkedHashMap<String, JsInterfaceEntry>()
        val injectedInterfaces = HashSet<String>()
    }

    private class RegisteredView(
        val view: WebView,
        val state: WebViewState,
    )

    private val sequence = AtomicInteger()
    private val views = ConcurrentHashMap<Int, RegisteredView>()
    @Volatile private var active: String? = null

    @Synchronized fun begin(source: String?) { active = source }
    @Synchronized fun answer(result: JsonObject) {
        active = null
        output.println(result)
        output.flush()
    }

    private fun handleJsCall(
        id: Int,
        iface: String,
        methodName: String,
        args: JsonArray,
        callerOrigin: String,
    ): JsonObject {
        if (!isValidInterfaceName(iface)) {
            return buildJsonObject { put("jsError", "Invalid interface name") }
        }
        if (!SAFE_JS_IDENTIFIER.matches(methodName) || methodName in EXCLUDED_OBJECT_METHODS) {
            return buildJsonObject { put("jsError", "Method not allowed: $methodName") }
        }
        val registered = views[id]
            ?: return buildJsonObject { put("jsError", "WebView not found") }
        val state = registered.state
        if (state.closed) {
            return buildJsonObject { put("jsError", "WebView is closed") }
        }
        val activeUrl = state.pendingUrl.ifEmpty { state.current }
        val activeOrigin = extractHttpOrigin(activeUrl)
        val normalizedCallerOrigin = extractHttpOrigin(callerOrigin)
        if (activeOrigin == null || normalizedCallerOrigin == null || activeOrigin != normalizedCallerOrigin) {
            return buildJsonObject {
                put("jsError", "Origin not allowed: $callerOrigin")
            }
        }
        val entry = synchronized(state.lock) {
            if (state.closed) null else state.jsInterfaces[iface]
        } ?: return buildJsonObject { put("jsError", "Interface not found: $iface") }

        val candidates = entry.methods.filter {
            it.name == methodName && it.parameterCount == args.size
        }
        if (candidates.isEmpty()) {
            return buildJsonObject {
                put("jsError", "Annotated method not found: $iface.$methodName(${args.size})")
            }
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
            return buildJsonObject {
                put("jsError", "Invalid argument types for $iface.$methodName")
            }
        }
        return try {
            if (!selectedMethod.canAccess(entry.instance)) {
                selectedMethod.trySetAccessible()
            }
            val result = selectedMethod.invoke(entry.instance, *coercedArgs)
            buildJsonObject { put("jsResult", toJsonElement(result)) }
        } catch (e: InvocationTargetException) {
            val target = e.targetException ?: e
            buildJsonObject { put("jsError", (target.message ?: target.javaClass.simpleName).take(500)) }
        } catch (e: Throwable) {
            if (e is VirtualMachineError || e is ThreadDeath) throw e
            buildJsonObject { put("jsError", (e.message ?: e.javaClass.simpleName).take(500)) }
        }
    }

    private fun handleInterceptRequest(id: Int, msg: JsonObject): JsonObject {
        val nullReply = buildJsonObject { put("interceptResult", JsonNull) }
        val registered = views[id] ?: return nullReply
        val state = registered.state
        if (state.closed) return nullReply
        val url = msg["url"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotEmpty() }
            ?: return nullReply
        val method = msg["method"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotEmpty() } ?: "GET"
        val isForMainFrame = msg["isForMainFrame"]?.jsonPrimitive?.booleanOrNull ?: true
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
    ): WebAck {
        val source = requireNotNull(active) { "No active page request" }
        output.println(buildJsonObject {
            put("web", action); put("source", source); put("id", id)
            put("value", value); put("ua", ua)
            putJsonObject("headers") { headers?.forEach { (k, v) -> put(k.toString(), v.toString()) } }
        })
        output.flush()
        while (true) {
            val line = input.readLine() ?: error("Reader closed")
            val ack = Json.parseToJsonElement(line).jsonObject
            if (ack["jsCall"]?.jsonPrimitive?.booleanOrNull == true) {
                val callId = ack["id"]?.jsonPrimitive?.intOrNull ?: id
                val iface = ack["interface"]?.jsonPrimitive?.contentOrNull.orEmpty()
                val methodName = ack["method"]?.jsonPrimitive?.contentOrNull.orEmpty()
                val callArgs = (ack["args"] as? JsonArray) ?: buildJsonArray {}
                val origin = ack["origin"]?.jsonPrimitive?.contentOrNull.orEmpty()
                output.println(handleJsCall(callId, iface, methodName, callArgs, origin))
                output.flush()
                continue
            }
            if (ack["intercept"]?.jsonPrimitive?.booleanOrNull == true) {
                val callId = ack["id"]?.jsonPrimitive?.intOrNull ?: id
                output.println(handleInterceptRequest(callId, ack))
                output.flush()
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

            fun completeNavigation(
                fallbackUrl: String,
                method: String,
                headers: Map<*, *>?,
                ack: WebAck,
                pushHistory: Boolean,
                historySlot: Int? = null,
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
                        } else if (historySlot != null && historySlot in state.history.indices) {
                            state.history[historySlot] = resolved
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
                flushJsInterfaces()
                state.pendingUrl = targetUrl
                handler.post { if (!state.closed) state.client.onPageStarted(view, targetUrl, null) }
                try {
                    val ack = invokeAck(id, "loadData", payload, settings.userAgentString.orEmpty())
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
                        state.historyIndex = candidateIndex
                        targetIndex = candidateIndex
                        target = state.history[candidateIndex]
                    } else if (direction > 0 && prevIndex >= 0 && prevIndex < state.history.lastIndex) {
                        state.historyIndex = candidateIndex
                        targetIndex = candidateIndex
                        target = state.history[candidateIndex]
                    } else {
                        targetIndex = prevIndex
                        target = state.history.getOrNull(prevIndex).orEmpty()
                    }
                }
                val action = if (direction < 0) "goBack" else "goForward"
                state.pendingUrl = target
                try {
                    val ack = invokeAck(id, action, "", settings.userAgentString.orEmpty())
                    val navigated = ack.result
                    if (navigated.isNotEmpty()) {
                        handler.post { if (!state.closed) state.client.onPageStarted(view, navigated, null) }
                        completeNavigation(
                            navigated,
                            "GET",
                            null,
                            ack,
                            pushHistory = false,
                            historySlot = if (targetIndex != prevIndex) targetIndex else null,
                        )
                    } else {
                        state.pendingUrl = ""
                        if (target.isNotEmpty()) {
                            state.current = target
                        }
                    }
                } catch (e: Exception) {
                    state.pendingUrl = ""
                    synchronized(state.lock) {
                        state.historyIndex = prevIndex
                    }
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
                        val toCleanup = synchronized(state.lock) {
                            state.closed = true
                            val names = (state.jsInterfaces.keys + state.injectedInterfaces).toList()
                            state.jsInterfaces.clear()
                            state.injectedInterfaces.clear()
                            names
                        }
                        state.pendingUrl = ""
                        views.remove(id)
                        if (active != null && toCleanup.isNotEmpty()) {
                            for (name in toCleanup) {
                                val cleanup = buildInterfaceCleanupScript(name)
                                if (state.current.isNotEmpty()) {
                                    runCatching { invoke(id, "eval", cleanup, "") }
                                }
                            }
                        }
                        null
                    }
                    "stopLoading" -> {
                        if (state.closed) return@newProxyInstance null
                        runCatching { invoke(id, "stop", "", "") }
                        null
                    }
                    "reload" -> {
                        if (state.closed) return@newProxyInstance null
                        val url = state.current
                        state.pendingUrl = url
                        handler.post { if (!state.closed) state.client.onPageStarted(view, url, null) }
                        try {
                            val ack = invokeAck(id, "reload", "", settings.userAgentString.orEmpty())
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
                                flushJsInterfaces()
                                state.pendingUrl = url
                                handler.post { if (!state.closed) state.client.onPageStarted(view, url, null) }
                                try {
                                    val ack = invokeAck(id, "load", url, settings.userAgentString.orEmpty(), headers)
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
                        flushJsInterfaces()
                        state.pendingUrl = url
                        handler.post { if (!state.closed) state.client.onPageStarted(view, url, null) }
                        try {
                            val ack = invokeAck(id, "postUrl", payload, settings.userAgentString.orEmpty())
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
