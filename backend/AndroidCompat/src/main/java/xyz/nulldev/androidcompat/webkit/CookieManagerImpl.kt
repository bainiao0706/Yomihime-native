package xyz.nulldev.androidcompat.webkit

import android.webkit.CookieManager
import android.webkit.ValueCallback
import android.webkit.WebView
import java.net.CookieHandler
import java.net.CookiePolicy
import java.net.HttpCookie
import java.net.URI

@Suppress("DEPRECATION")
class CookieManagerImpl : CookieManager() {
    companion object {
        val storeLock = Any()

        fun sharedCookieManager(): java.net.CookieManager =
            synchronized(storeLock) {
                val current = CookieHandler.getDefault()
                if (current is java.net.CookieManager) {
                    current
                } else {
                    java.net.CookieManager(null, CookiePolicy.ACCEPT_ALL).also {
                        CookieHandler.setDefault(it)
                    }
                }
            }
    }

    private val cookieHandler: java.net.CookieManager
        get() = sharedCookieManager()
    private var acceptCookie = true
    private var acceptThirdPartyCookies = true
    private var allowFileSchemeCookies = false

    private fun parseUrl(url: String?): URI? {
        val trimmed = url?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        val candidate =
            if (trimmed.startsWith("http://", ignoreCase = true) ||
                trimmed.startsWith("https://", ignoreCase = true)
            ) {
                trimmed
            } else {
                "http://$trimmed"
            }
        return runCatching { URI(candidate) }.getOrNull()?.takeIf { !it.host.isNullOrBlank() }
    }

    private fun setCookieInternal(
        url: String,
        value: String?,
    ): Boolean {
        if (value.isNullOrBlank()) return false
        val uri = parseUrl(url) ?: return false
        val parsed = runCatching { HttpCookie.parse(value) }.getOrNull()?.takeIf { it.isNotEmpty() } ?: return false
        synchronized(storeLock) {
            val store = cookieHandler.cookieStore
            parsed.forEach { cookie ->
                if (cookie.hasExpired()) {
                    store.remove(uri, cookie)
                } else {
                    store.add(uri, cookie)
                }
            }
        }
        return true
    }

    private fun removeSessionCookiesInternal(): Boolean =
        synchronized(storeLock) {
            val store = cookieHandler.cookieStore
            val sessionCookies = store.cookies.filter { it.maxAge < 0L }
            if (sessionCookies.isEmpty()) return false
            var removed = false
            val uris = store.getURIs().toList()
            for (cookie in sessionCookies) {
                if (store.remove(null, cookie)) removed = true
                for (uri in uris) {
                    if (store.remove(uri, cookie)) removed = true
                }
            }
            removed
        }

    override fun setAcceptCookie(accept: Boolean) {
        acceptCookie = accept
    }

    override fun acceptCookie(): Boolean = acceptCookie

    override fun setAcceptThirdPartyCookies(
        webview: WebView?,
        accept: Boolean,
    ) {
        acceptThirdPartyCookies = accept
    }

    override fun acceptThirdPartyCookies(webview: WebView?): Boolean = acceptThirdPartyCookies

    override fun setCookie(
        url: String,
        value: String?,
    ) {
        setCookieInternal(url, value)
    }

    override fun setCookie(
        url: String,
        value: String?,
        callback: ValueCallback<Boolean>?,
    ) {
        val applied = setCookieInternal(url, value)
        callback?.onReceiveValue(applied)
    }

    override fun getCookie(url: String): String {
        val uri = parseUrl(url) ?: return ""
        return synchronized(storeLock) {
            cookieHandler.cookieStore
                .get(uri)
                .filterNot { it.hasExpired() }
                .joinToString("; ") { "${it.name}=${it.value}" }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun removeSessionCookie() {
        removeSessionCookiesInternal()
    }

    override fun removeSessionCookies(callback: ValueCallback<Boolean>?) {
        val removed = removeSessionCookiesInternal()
        callback?.onReceiveValue(removed)
    }

    @Deprecated("Deprecated in Java")
    override fun removeExpiredCookie() {
        synchronized(storeLock) {
            val store = cookieHandler.cookieStore
            val expired = store.cookies.filter { it.hasExpired() }
            if (expired.isEmpty()) return
            val uris = store.getURIs().toList()
            for (cookie in expired) {
                store.remove(null, cookie)
                for (uri in uris) {
                    store.remove(uri, cookie)
                }
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun removeAllCookie() {
        synchronized(storeLock) {
            cookieHandler.cookieStore.removeAll()
        }
    }

    override fun removeAllCookies(callback: ValueCallback<Boolean>?) {
        val removedCookies =
            synchronized(storeLock) {
                cookieHandler.cookieStore.removeAll()
            }
        callback?.onReceiveValue(removedCookies)
    }

    override fun hasCookies(): Boolean =
        synchronized(storeLock) {
            cookieHandler.cookieStore.cookies.isNotEmpty()
        }

    override fun flush() {}

    override fun allowFileSchemeCookiesImpl(): Boolean = allowFileSchemeCookies

    override fun setAcceptFileSchemeCookiesImpl(accept: Boolean) {
        allowFileSchemeCookies = accept
    }
}
