package eu.kanade.tachiyomi.network

import android.app.Application
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor
import eu.kanade.tachiyomi.network.interceptor.UncaughtExceptionInterceptor
import eu.kanade.tachiyomi.network.interceptor.UserAgentInterceptor
import okhttp3.Cache
import okhttp3.CompressionInterceptor
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.Dispatcher
import okhttp3.Gzip
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.brotli.Brotli
import okhttp3.zstd.Zstd
import xyz.nulldev.androidcompat.webkit.CookieManagerImpl
import java.io.EOFException
import java.io.File
import java.io.IOException
import java.io.InterruptedIOException
import java.net.HttpCookie
import java.net.InetSocketAddress
import java.net.Proxy
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import javax.net.ssl.SSLHandshakeException

private val proxyHostRegex =
    Regex("^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*\\.?$")
private val proxyIpv6Regex = Regex("^[0-9a-fA-F:.]+$")

internal fun parseProxy(raw: String?): Proxy? {
    val trimmed = raw?.trim() ?: return null
    if (trimmed.isEmpty()) return null
    val schemeSep = trimmed.indexOf("://")
    val proxyType: Proxy.Type
    val authority: String
    if (schemeSep >= 0) {
        val scheme = trimmed.substring(0, schemeSep).lowercase()
        proxyType = when (scheme) {
            "http" -> Proxy.Type.HTTP
            "socks", "socks5" -> Proxy.Type.SOCKS
            else -> return null
        }
        authority = trimmed.substring(schemeSep + 3).removeSuffix("/")
    } else {
        proxyType = Proxy.Type.HTTP
        authority = trimmed.removeSuffix("/")
    }
    if (authority.isEmpty() || '/' in authority || '@' in authority) return null
    val host: String
    val portText: String
    if (authority.startsWith("[")) {
        val close = authority.indexOf("]:")
        if (close <= 1) return null
        host = authority.substring(1, close)
        if (!host.contains(':') || !proxyIpv6Regex.matches(host)) return null
        portText = authority.substring(close + 2)
    } else {
        val colon = authority.indexOf(':')
        if (colon <= 0 || colon != authority.lastIndexOf(':')) return null
        host = authority.substring(0, colon)
        if (!proxyHostRegex.matches(host)) return null
        portText = authority.substring(colon + 1)
    }
    if (portText.isEmpty() || !portText.all { it in '0'..'9' }) return null
    val port = portText.toIntOrNull() ?: return null
    if (port !in 1..65535) return null
    return runCatching {
        Proxy(proxyType, InetSocketAddress.createUnresolved(host, port))
    }.getOrNull()
}

private const val DEFAULT_USER_AGENT =
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36"
internal const val DEFAULT_CONSERVATIVE_HOST_INTERVAL_MS = 800L
internal const val MIN_CONSERVATIVE_HOST_INTERVAL_MS = 100L
internal const val MAX_CONSERVATIVE_HOST_INTERVAL_MS = 10000L
private const val RETRY_DELAY_MS = 250L
private const val HTTP_CACHE_SIZE_BYTES = 5L * 1024L * 1024L
private val IMAGE_PATH_EXTENSIONS = arrayOf(
    ".jpg", ".jpeg", ".png", ".webp", ".gif", ".avif", ".bmp", ".jxl",
)
private val NON_IMAGE_FETCH_DESTS = setOf(
    "document", "iframe", "script", "style", "fetch", "empty", "xhr",
)
private val NON_IMAGE_ACCEPT_MIME_TYPES = arrayOf(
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

internal fun resolveConservativeIntervalMs(
    raw: String? = System.getProperty("yomihime.conservativeIntervalMs"),
): Long = raw?.trim()?.toLongOrNull()
    ?.coerceIn(MIN_CONSERVATIVE_HOST_INTERVAL_MS, MAX_CONSERVATIVE_HOST_INTERVAL_MS)
    ?: DEFAULT_CONSERVATIVE_HOST_INTERVAL_MS

internal fun resolveConservativeThrottleImages(
    raw: String? = System.getProperty("yomihime.conservativeThrottleImages"),
): Boolean = raw == "true"

/**
 * Classifies whether [request] represents a pure image fetch for conservative pacing.
 *
 * Priority order:
 * 1. Explicit `Sec-Fetch-Dest` metadata (`image` -> true; document/script/fetch/etc. -> false).
 * 2. Explicit URL `encodedPath` image extension.
 * 3. `Accept` header(s): true only if at least one contains `image/` and none contain
 *    document/data MIME types (so mixed browser navigation headers stay throttled).
 * 4. Otherwise false (throttle conservatively).
 */
internal fun isImageRequest(request: Request): Boolean {
    val fetchDest = request.header("Sec-Fetch-Dest")?.trim()?.lowercase()
    if (fetchDest == "image") return true
    if (fetchDest != null && fetchDest in NON_IMAGE_FETCH_DESTS) return false

    val path = request.url.encodedPath.lowercase()
    if (IMAGE_PATH_EXTENSIONS.any { path.endsWith(it) }) return true

    val acceptHeaders = request.headers("Accept")
    if (acceptHeaders.isEmpty()) return false
    val acceptsImage = acceptHeaders.any { it.contains("image/", ignoreCase = true) }
    if (!acceptsImage) return false
    val acceptsNonImage = acceptHeaders.any { header ->
        NON_IMAGE_ACCEPT_MIME_TYPES.any { mime -> header.contains(mime, ignoreCase = true) }
    }
    return !acceptsNonImage
}

internal fun shouldThrottleRequest(
    request: Request,
    conservative: Boolean = System.getProperty("yomihime.conservative") == "true",
    throttleImages: Boolean = resolveConservativeThrottleImages(),
): Boolean {
    if (!conservative) return false
    if (isImageRequest(request) && !throttleImages) return false
    return true
}

private val staleWorkerCachePruned = java.util.concurrent.atomic.AtomicBoolean(false)
private val workerCacheDirRegex = Regex("^worker-(\\d+)-.+$")

internal fun pruneStaleWorkerCacheDirs(httpCacheRoot: File) {
    val currentPid = ProcessHandle.current().pid()
    val children = httpCacheRoot.listFiles() ?: return
    for (dir in children) {
        if (!dir.isDirectory || Files.isSymbolicLink(dir.toPath())) continue
        val match = workerCacheDirRegex.matchEntire(dir.name) ?: continue
        val pid = match.groupValues[1].toLongOrNull() ?: continue
        if (pid == currentPid) continue
        val alive = runCatching { ProcessHandle.of(pid).map { it.isAlive }.orElse(false) }.getOrDefault(false)
        if (!alive) {
            runCatching { dir.deleteRecursively() }
        }
    }
}

private fun resolveHttpCacheDir(): File {
    val rootDir = System.getProperty("suwayomi.tachidesk.config.server.rootDir")
        ?.trim()
        ?.takeIf { it.isNotEmpty() }
    val suffix = "${ProcessHandle.current().pid()}-${UUID.randomUUID().toString().take(8)}"
    if (rootDir != null) {
        val httpCacheRoot = File(rootDir, "http-cache")
        if (staleWorkerCachePruned.compareAndSet(false, true)) {
            runCatching { pruneStaleWorkerCacheDirs(httpCacheRoot) }
        }
        val dir = File(httpCacheRoot, "worker-$suffix")
        runCatching { dir.mkdirs() }
        return dir
    }
    return Files.createTempDirectory("yomihime-http-cache-").toFile()
}

/**
 * Shared OkHttp networking configuration for extensions and runtime HTTP calls.
 *
 * Conservative per-host request pacing applies specifically to this OkHttp client path
 * ([client] / [cloudflareClient]). Requests routed outside these client instances are not
 * paced by [awaitHostSlotForRequest].
 */
class SharedCookieJar : CookieJar {
    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        if (cookies.isEmpty()) return
        val uri = url.toUri()
        val nowMs = System.currentTimeMillis()
        val topPrivate = url.topPrivateDomain()?.lowercase()
        val requestHost = url.host.lowercase()
        synchronized(CookieManagerImpl.storeLock) {
            val store = CookieManagerImpl.sharedCookieManager().cookieStore
            for (cookie in cookies) {
                val cleanDomain = cookie.domain.removePrefix(".").lowercase()
                if (!cookie.hostOnly) {
                    val hostMatches = requestHost == cleanDomain || requestHost.endsWith(".$cleanDomain")
                    val pslAllowed = if (topPrivate != null) {
                        cleanDomain == topPrivate || cleanDomain.endsWith(".$topPrivate")
                    } else {
                        cleanDomain == requestHost
                    }
                    if (!hostMatches || !pslAllowed) continue
                }
                val httpCookie = HttpCookie(cookie.name, cookie.value).apply {
                    domain = if (cookie.hostOnly) url.host else ".$cleanDomain"
                    path = cookie.path
                    secure = cookie.secure
                    isHttpOnly = cookie.httpOnly
                    version = 0
                }
                if (cookie.persistent && cookie.expiresAt <= nowMs) {
                    httpCookie.maxAge = 0L
                    store.remove(uri, httpCookie)
                    store.remove(null, httpCookie)
                } else {
                    httpCookie.maxAge = if (!cookie.persistent) {
                        -1L
                    } else {
                        ((cookie.expiresAt - nowMs) / 1000L).coerceAtLeast(1L)
                    }
                    store.add(uri, httpCookie)
                }
            }
        }
    }

    override fun loadForRequest(url: HttpUrl): List<Cookie> {
        val uri = url.toUri()
        val nowMs = System.currentTimeMillis()
        return synchronized(CookieManagerImpl.storeLock) {
            val store = CookieManagerImpl.sharedCookieManager().cookieStore
            store.get(uri).mapNotNull { hc ->
                if (hc.hasExpired()) return@mapNotNull null
                val rawDomain = hc.domain?.trim()?.takeIf { it.isNotEmpty() }
                val isSubdomain = rawDomain != null && rawDomain.startsWith(".")
                val cleanDomain = rawDomain?.removePrefix(".")?.lowercase() ?: url.host
                val path = hc.path?.takeIf { it.startsWith("/") } ?: "/"
                val builder = Cookie.Builder()
                    .name(hc.name)
                    .value(hc.value.orEmpty())
                    .path(path)
                if (isSubdomain) {
                    runCatching { builder.domain(cleanDomain) }.onFailure { builder.hostOnlyDomain(url.host) }
                } else {
                    runCatching { builder.hostOnlyDomain(cleanDomain) }.onFailure { builder.hostOnlyDomain(url.host) }
                }
                if (hc.secure) builder.secure()
                if (hc.isHttpOnly) builder.httpOnly()
                if (hc.maxAge >= 0L) {
                    builder.expiresAt(nowMs + hc.maxAge * 1000L)
                }
                runCatching { builder.build() }.getOrNull()?.takeIf { it.matches(url) }
            }
        }
    }

    fun clear() {
        synchronized(CookieManagerImpl.storeLock) {
            CookieManagerImpl.sharedCookieManager().cookieStore.removeAll()
        }
    }
}

class NetworkHelper(app: Application) {
    init {
        CookieManagerImpl.sharedCookieManager()
        registerInstance(this)
    }

    private var cacheDir: File? = null
    private var httpCache: Cache? = null

    private val customUa: String = System.getProperty("yomihime.ua")
        ?.filter { ch -> ch == '\t' || ch in ' '..'~' }
        ?.trim()
        .orEmpty()
    private val uaForce: Boolean = System.getProperty("yomihime.uaForce") == "true"
    private val hostScheduleLock = Any()
    private val hostNextAllowedNanos = HashMap<String, Long>()

    /**
     * Enforces conservative per-host pacing for requests flowing through this [NetworkHelper]'s
     * OkHttp client path ([client] / [cloudflareClient]).
     */
    internal fun awaitHostSlotForRequest(
        request: Request,
        conservative: Boolean = System.getProperty("yomihime.conservative") == "true",
        intervalMs: Long = resolveConservativeIntervalMs(),
        throttleImages: Boolean = resolveConservativeThrottleImages(),
    ) {
        if (!shouldThrottleRequest(request, conservative, throttleImages)) return
        awaitHostSlot(request.url.host, intervalMs)
    }

    internal fun awaitHostSlot(
        host: String,
        intervalMs: Long = resolveConservativeIntervalMs(),
    ) {
        val minIntervalNanos = TimeUnit.MILLISECONDS.toNanos(
            intervalMs.coerceIn(MIN_CONSERVATIVE_HOST_INTERVAL_MS, MAX_CONSERVATIVE_HOST_INTERVAL_MS),
        )
        val key = host.lowercase()
        val waitNanos = synchronized(hostScheduleLock) {
            val now = System.nanoTime()
            if (hostNextAllowedNanos.size > 512) {
                hostNextAllowedNanos.entries.removeIf { it.value - now <= 0L }
            }
            val nextAllowed = hostNextAllowedNanos[key]
            val scheduled = if (nextAllowed == null || nextAllowed - now <= 0L) now else nextAllowed
            hostNextAllowedNanos[key] = scheduled + minIntervalNanos
            scheduled - now
        }
        if (waitNanos > 0L) {
            try {
                TimeUnit.NANOSECONDS.sleep(waitNanos)
            } catch (ie: InterruptedException) {
                Thread.currentThread().interrupt()
                throw InterruptedIOException("Interrupted while pacing request to $key").apply {
                    initCause(ie)
                }
            }
        }
    }

    fun defaultUserAgentProvider() = customUa.ifEmpty { DEFAULT_USER_AGENT }
    val cookieJar = SharedCookieJar()
    val client = OkHttpClient.Builder()
        .cookieJar(cookieJar)
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .writeTimeout(30, TimeUnit.SECONDS)
        .apply {
            runCatching {
                val dir = resolveHttpCacheDir()
                cacheDir = dir
                Cache(dir, HTTP_CACHE_SIZE_BYTES)
            }.getOrNull()?.let {
                httpCache = it
                cache(it)
            }
            val rawProxy = System.getProperty("yomihime.proxy")?.trim()
            if (!rawProxy.isNullOrEmpty()) {
                val parsed = parseProxy(rawProxy)
                if (parsed == null) {
                    System.err.println("Invalid yomihime.proxy configuration: '$rawProxy'")
                    throw IllegalArgumentException("Invalid yomihime.proxy configuration: '$rawProxy'")
                }
                proxy(parsed)
            }
        }
        // Extensions inspect these class names and may reorder them on newBuilder().
        .addInterceptor(UncaughtExceptionInterceptor())
        .addInterceptor(UserAgentInterceptor(defaultUserAgentProvider(), uaForce && customUa.isNotEmpty()))
        .addInterceptor(CompressionInterceptor(Zstd, Brotli, Gzip))
        .addInterceptor { chain ->
            val request = chain.request()
            awaitHostSlotForRequest(request)
            chain.proceed(request)
        }
        .addInterceptor { chain ->
            val request = chain.request()
            try {
                chain.proceed(request)
            } catch (ex: IOException) {
                val retryable = !chain.call().isCanceled() &&
                    (ex is SSLHandshakeException || ex is EOFException) &&
                    request.method == "GET"
                if (!retryable) throw ex
                try {
                    Thread.sleep(RETRY_DELAY_MS)
                } catch (ie: InterruptedException) {
                    Thread.currentThread().interrupt()
                    throw ex
                }
                if (chain.call().isCanceled()) throw ex
                chain.proceed(request)
            }
        }
        .addInterceptor(CloudflareInterceptor())
        .build()
    val cloudflareClient get() = client

    private val downloadThreadCounter = AtomicInteger(1)
    internal val downloadExecutor: ThreadPoolExecutor = ThreadPoolExecutor(
        128,
        128,
        30L,
        TimeUnit.SECONDS,
        LinkedBlockingQueue(),
    ) { runnable ->
        Thread(runnable, "yomihime-dl-${downloadThreadCounter.getAndIncrement()}").apply {
            isDaemon = true
        }
    }.apply {
        allowCoreThreadTimeOut(true)
    }

    internal val downloadDispatcher = Dispatcher(downloadExecutor).apply {
        val conservative = System.getProperty("yomihime.conservative") == "true"
        maxRequests = if (conservative) 1 else 128
        maxRequestsPerHost = if (conservative) 1 else 64
    }

    fun updateDownloadLimits(maxGlobalImages: Int, conservative: Boolean) {
        val effectiveGlobal = if (conservative) 1 else maxGlobalImages.coerceIn(1, 128)
        val effectivePerHost = if (conservative) 1 else minOf(effectiveGlobal, 64)
        downloadDispatcher.maxRequests = effectiveGlobal
        downloadDispatcher.maxRequestsPerHost = effectivePerHost
    }

    fun downloadClientFor(
        baseClient: OkHttpClient,
        maxRequests: Int = 128,
        maxPerHost: Int = 64,
    ): OkHttpClient {
        val conservative = System.getProperty("yomihime.conservative") == "true"
        val effectiveGlobal = if (conservative) 1 else maxRequests.coerceIn(1, 128)
        val effectivePerHost = if (conservative) 1 else maxPerHost.coerceIn(1, effectiveGlobal)
        downloadDispatcher.maxRequests = effectiveGlobal
        downloadDispatcher.maxRequestsPerHost = effectivePerHost
        return baseClient.newBuilder()
            .dispatcher(downloadDispatcher)
            .cache(null)
            .build()
    }

    fun clearCookies() {
        cookieJar.clear()
        runCatching { client.cache?.evictAll() }
    }

    fun closeCache() {
        runCatching { downloadDispatcher.cancelAll() }
        runCatching { downloadExecutor.shutdownNow() }
        runCatching { client.dispatcher.cancelAll() }
        runCatching { client.dispatcher.executorService.shutdownNow() }
        runCatching { client.connectionPool.evictAll() }
        runCatching { httpCache?.close() }
        httpCache = null
        cacheDir?.let { dir ->
            runCatching { dir.deleteRecursively() }
        }
        cacheDir = null
    }

    companion object {
        private val instances = CopyOnWriteArrayList<NetworkHelper>()
        private val shutdownHookRegistered = java.util.concurrent.atomic.AtomicBoolean(false)

        private fun registerInstance(helper: NetworkHelper) {
            instances.add(helper)
            if (shutdownHookRegistered.compareAndSet(false, true)) {
                runCatching {
                    Runtime.getRuntime().addShutdownHook(Thread({ closeAllCaches() }, "yomihime-http-cache-cleanup"))
                }
            }
        }

        fun closeAllCaches() {
            for (helper in instances) {
                helper.closeCache()
            }
            instances.clear()
        }
    }
}
