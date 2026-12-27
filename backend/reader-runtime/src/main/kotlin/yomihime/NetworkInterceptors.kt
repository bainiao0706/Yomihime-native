package eu.kanade.tachiyomi.network.interceptor

import okhttp3.Interceptor
import okhttp3.Response
import java.io.IOException

internal class UncaughtExceptionInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response = try {
        chain.proceed(chain.request())
    } catch (e: IOException) {
        throw e
    } catch (e: Exception) {
        throw IOException(e)
    }
}

internal class UserAgentInterceptor(
    private val userAgent: String,
    private val uaForce: Boolean,
) : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val adjusted = if (uaForce || request.header("User-Agent") == null) {
            request.newBuilder().header("User-Agent", userAgent).build()
        } else {
            request
        }
        return chain.proceed(adjusted)
    }
}

internal class CloudflareInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val response = chain.proceed(chain.request())
        if (response.header("cf-mitigated").equals("challenge", ignoreCase = true)) {
            response.close()
            throw IOException("Cloudflare 验证，请在 WebView 中完成验证后重试")
        }
        return response
    }
}
