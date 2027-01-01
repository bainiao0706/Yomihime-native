package yomihime

import android.app.Application
import androidx.preference.*
import eu.kanade.tachiyomi.source.ConfigurableSource
import eu.kanade.tachiyomi.source.sourcePreferences
import eu.kanade.tachiyomi.source.model.Filter
import eu.kanade.tachiyomi.source.online.HttpSource
import kotlinx.serialization.json.*
import okhttp3.Cookie
import okhttp3.HttpUrl.Companion.toHttpUrl
import kotlin.math.roundToInt

private const val UNSUPPORTED_BUTTON_REASON = "该按钮依赖原生界面事件，当前内置版暂不支持触发"

private val SENSITIVE_PREF_REGEX = Regex(
    "(password|passwd|pwd|secret|token|cookie|api[_\\-. ]?key|auth|bearer|credential|session)",
    RegexOption.IGNORE_CASE,
)

private fun isSensitiveEditTextPreference(pref: EditTextPreference): Boolean {
    val key = pref.key.orEmpty()
    val title = pref.title?.toString().orEmpty()
    if (SENSITIVE_PREF_REGEX.containsMatchIn(key) || SENSITIVE_PREF_REGEX.containsMatchIn(title)) {
        return true
    }
    val inputType = runCatching {
        val m = pref.javaClass.getMethod("getInputType")
        (m.invoke(pref) as? Number)?.toInt()
    }.getOrNull()
    if (inputType != null) {
        val variation = inputType and 0x0ff0
        // TYPE_TEXT_VARIATION_PASSWORD (0x80), TYPE_TEXT_VARIATION_VISIBLE_PASSWORD (0x90),
        // TYPE_TEXT_VARIATION_WEB_PASSWORD (0xe0), TYPE_NUMBER_VARIATION_PASSWORD (0x10 with TYPE_CLASS_NUMBER 0x02)
        if (variation == 0x80 || variation == 0x90 || variation == 0xe0 || ((inputType and 0x0f) == 0x02 && variation == 0x10)) {
            return true
        }
    }
    return false
}

private fun isSeekBarPreference(pref: Preference): Boolean {
    var cls: Class<*>? = pref.javaClass
    while (cls != null && cls != Preference::class.java) {
        if (cls.name == "androidx.preference.SeekBarPreference") return true
        cls = cls.superclass
    }
    return false
}

private fun isButtonLikePreference(pref: Preference): Boolean {
    if (pref.onClickListener != null) return true
    var cls: Class<*>? = pref.javaClass
    while (cls != null && cls != Any::class.java) {
        if (cls.simpleName.contains("Button", ignoreCase = true)) return true
        cls = cls.superclass
    }
    return false
}

internal fun clampAndSnapNumber(raw: Int, min: Int, max: Int, step: Int): Int {
    val safeMax = if (max < min) min else max
    val safeStep = if (step <= 0) 1 else step
    val clamped = raw.coerceIn(min, safeMax)
    if (safeStep <= 1 || safeMax == min) return clamped
    val offset = (clamped - min).toLong()
    val stepL = safeStep.toLong()
    val snappedOffset = ((offset + stepL / 2L) / stepL) * stepL
    return (min.toLong() + snappedOffset).coerceIn(min.toLong(), safeMax.toLong()).toInt()
}

private fun reflectInt(target: Any, methodName: String): Int? = runCatching {
    (target.javaClass.getMethod(methodName).invoke(target) as? Number)?.toInt()
}.getOrNull()

private fun setReflectInt(target: Any, methodName: String, value: Int) {
    runCatching {
        target.javaClass.getMethod(methodName, Int::class.javaPrimitiveType).invoke(target, value)
    }
}

private fun strings(values: Array<*>?) = buildJsonArray {
    values?.forEach { add(it.toString()) }
}

fun filterOptions(filters: List<*>, changes: JsonObject? = null, prefix: String = ""): JsonArray = buildJsonArray {
    filters.forEachIndexed { i, f ->
        if (f !is Filter<*>) return@forEachIndexed
        val id = "$prefix$i"
        val change = changes?.get(id)?.takeUnless { it == JsonNull }
        addJsonObject {
            put("name", f.name)
            put("key", id)
            when (f) {
                is Filter.Select<*> -> {
                    put("type", "choice")
                    put("labels", strings(f.values))
                    if (change != null) f.state = change.jsonPrimitive.int.also { require(it in f.values.indices) }
                    put("value", f.state)
                }
                is Filter.Text -> {
                    put("type", "text")
                    if (change != null) f.state = change.jsonPrimitive.content
                    put("value", f.state)
                }
                is Filter.CheckBox -> {
                    put("type", "bool")
                    if (change != null) f.state = change.jsonPrimitive.boolean
                    put("value", f.state)
                }
                is Filter.TriState -> {
                    put("type", "choice")
                    put("labels", strings(arrayOf("不限", "包含", "排除")))
                    if (change != null) f.state = change.jsonPrimitive.int.also { require(it in 0..2) }
                    put("value", f.state)
                }
                is Filter.Sort -> {
                    put("type", "choice")
                    put("labels", strings(f.values.flatMap { listOf("$it ↑", "$it ↓") }.toTypedArray()))
                    if (change != null) {
                        val n = change.jsonPrimitive.int
                        require(n in 0 until f.values.size * 2)
                        f.state = Filter.Sort.Selection(n / 2, n % 2 == 0)
                    }
                    f.state?.let { put("value", it.index * 2 + if (it.ascending) 0 else 1) }
                }
                is Filter.Header, is Filter.Separator, is Filter.Group<*> -> put("type", "heading")
                else -> {
                    put("type", "unsupported")
                    put("readOnly", true)
                    put("unsupported", true)
                    put("filterClass", f.javaClass.simpleName.ifEmpty { f.javaClass.name })
                }
            }
        }
        if (f is Filter.Group<*>) filterOptions(f.state, changes, "$id.").forEach { add(it) }
    }
}

fun preferences(app: Application, source: HttpSource, edit: JsonObject?): JsonElement {
    if (source !is ConfigurableSource) return JsonArray(emptyList())
    val screen = PreferenceScreen(app)
    screen.sharedPreferences = source.sourcePreferences()
    source.setupPreferenceScreen(screen)
    if (edit != null) {
        val key = edit.getValue("key").jsonPrimitive.content
        val cls = edit.getValue("class").jsonPrimitive.content
        val p = screen.preferences.firstOrNull { it.key == key && it.javaClass.name == cls }
            ?: throw IllegalArgumentException("Preference not found: key='$key', class='$cls'")
        require(p.isEnabled) { "Preference '$key' is disabled" }
        val raw = edit.getValue("value")
        val value: Any = when (p) {
            is TwoStatePreference -> raw.jsonPrimitive.boolean
            is MultiSelectListPreference -> raw.jsonArray.map { it.jsonPrimitive.content }.toSet().also { set ->
                require(p.entryValues.orEmpty().map { it.toString() }.containsAll(set))
            }
            is ListPreference -> raw.jsonPrimitive.content.also { v -> require(p.entryValues.orEmpty().any { it.toString() == v }) }
            is EditTextPreference -> {
                val text = raw.jsonPrimitive.content
                if (isSensitiveEditTextPreference(p) && text.isEmpty()) {
                    return JsonPrimitive(true)
                }
                text
            }
            else -> if (isSeekBarPreference(p)) {
                val rawMin = reflectInt(p, "getMin") ?: 0
                val rawMax = reflectInt(p, "getMax") ?: 100
                val max = if (rawMax < rawMin) rawMin else rawMax
                val rawStep = reflectInt(p, "getSeekBarIncrement") ?: 1
                val step = if (rawStep <= 0) 1 else rawStep
                val rawInt = raw.jsonPrimitive.intOrNull
                    ?: raw.jsonPrimitive.doubleOrNull?.roundToInt()
                    ?: error("Invalid number preference value")
                clampAndSnapNumber(rawInt, rawMin, max, step)
            } else {
                error("Unsupported preference")
            }
        }
        require(p.callChangeListener(value)) { "图源没有接受该值，请重新打开设置检查" }
        // The caller restarts the worker immediately to rebuild cached source clients.
        // Android's asynchronous apply() can be lost before the new worker starts.
        val editor = requireNotNull(p.sharedPreferences).edit()
        when (value) {
            is Boolean -> editor.putBoolean(p.key, value)
            is Int -> {
                editor.putInt(p.key, value)
                if (isSeekBarPreference(p)) setReflectInt(p, "setValue", value)
            }
            is String -> editor.putString(p.key, value)
            is Set<*> -> editor.putStringSet(p.key, value.filterIsInstance<String>().toSet())
            else -> error("Invalid preference type")
        }
        check(editor.commit()) { "无法保存图源选项" }
        return JsonPrimitive(true)
    }
    return buildJsonArray {
        screen.preferences.forEach { pref ->
            addJsonObject {
                val displayTitle = (pref.title ?: pref.key ?: "").toString()
                put("name", displayTitle)
                put("title", displayTitle)
                put("class", pref.javaClass.name)
                put("key", pref.key.orEmpty())
                put("enabled", pref.isEnabled && !pref.key.isNullOrEmpty())
                pref.summary?.toString()?.takeIf { it.isNotEmpty() }?.let { put("summary", it) }
                val value = pref.currentValue
                when (pref) {
                    is TwoStatePreference -> { put("type", "bool"); put("value", value == true) }
                    is MultiSelectListPreference -> {
                        put("type", "multi")
                        put("labels", strings(pref.entries))
                        put("values", strings(pref.entryValues))
                        put("value", buildJsonArray { (value as? Set<*>)?.forEach { add(it.toString()) } })
                    }
                    is ListPreference -> {
                        put("type", "choice")
                        put("labels", strings(pref.entries))
                        put("values", strings(pref.entryValues))
                        put("value", value?.toString().orEmpty())
                    }
                    is EditTextPreference -> {
                        put("type", "text")
                        val rawStr = value?.toString().orEmpty()
                        if (isSensitiveEditTextPreference(pref)) {
                            put("sensitive", true)
                            put("hasValue", rawStr.isNotEmpty())
                            put("value", "")
                        } else {
                            put("value", rawStr)
                        }
                    }
                    else -> {
                        if (isSeekBarPreference(pref)) {
                            val rawMin = reflectInt(pref, "getMin") ?: 0
                            val rawMax = reflectInt(pref, "getMax") ?: 100
                            val max = if (rawMax < rawMin) rawMin else rawMax
                            val rawStep = reflectInt(pref, "getSeekBarIncrement") ?: 1
                            val step = if (rawStep <= 0) 1 else rawStep
                            val rawDefault = (pref.defaultValue as? Number)?.toInt() ?: rawMin
                            val defaultVal = clampAndSnapNumber(rawDefault, rawMin, max, step)
                            val persisted = runCatching {
                                val prefs = pref.sharedPreferences
                                val k = pref.key
                                if (prefs != null && !k.isNullOrEmpty() && prefs.contains(k)) {
                                    prefs.getInt(k, defaultVal)
                                } else {
                                    null
                                }
                            }.getOrNull() ?: (value as? Number)?.toInt()
                            val reflectedVal = reflectInt(pref, "getValue")
                            val current = clampAndSnapNumber(persisted ?: reflectedVal ?: defaultVal, rawMin, max, step)
                            put("type", "number")
                            put("min", rawMin)
                            put("max", max)
                            put("step", step)
                            put("default", defaultVal)
                            put("value", current)
                        } else if (pref.javaClass.name == "androidx.preference.PreferenceCategory") {
                            put("type", "heading")
                        } else if (isButtonLikePreference(pref)) {
                            val prefClass = pref.javaClass.simpleName.ifEmpty { pref.javaClass.name }
                            put("type", "readonly")
                            put("readOnly", true)
                            put("unsupported", true)
                            put("clickable", false)
                            put("preferenceClass", prefClass)
                            put("reason", UNSUPPORTED_BUTTON_REASON)
                        } else {
                            val prefClass = pref.javaClass.simpleName.ifEmpty { pref.javaClass.name }
                            put("type", "readonly")
                            put("readOnly", true)
                            put("unsupported", true)
                            put("preferenceClass", prefClass)
                            put("reason", "当前内置版暂不支持编辑此设置项类型（$prefClass）")
                        }
                    }
                }
            }
        }
    }
}

internal fun cookieDomainMatches(requestHost: String, cookieDomain: String?): Boolean {
    val host = requestHost.lowercase().trim()
    if (host.isEmpty()) return false
    if (cookieDomain.isNullOrBlank()) return true
    val trimmed = cookieDomain.lowercase().trim()
    if (trimmed.contains("..") || trimmed.any { it.isWhitespace() || it == '/' || it == ':' }) return false
    val normalized = trimmed.removePrefix(".")
    if (normalized.isEmpty()) return false
    val isIp = host.all { it.isDigit() || it == '.' } || host.contains(':')
    return if (isIp) host == normalized else host == normalized || host.endsWith(".$normalized")
}

fun importSession(source: HttpSource, session: JsonObject): Int {
    val url = source.baseUrl.toHttpUrl()
    val sessionUrl = session.getValue("url").jsonPrimitive.content
    require(url.isHttps) { "仅允许 HTTPS 图源导入会话" }
    require(url.toString() == sessionUrl) { "会话地址与当前图源不匹配" }
    val now = System.currentTimeMillis()
    val cookies = session.getValue("cookies").jsonArray.mapNotNull {
        val c = it.jsonObject
        val domain = c["domain"]?.jsonPrimitive?.contentOrNull
        if (!cookieDomainMatches(url.host, domain)) return@mapNotNull null
        val expiry = c["expires"]?.jsonPrimitive?.longOrNull
        if (expiry != null && expiry <= now) return@mapNotNull null
        val name = c["name"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
        val value = c["value"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
        val path = c["path"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
        if (name.isEmpty() || !path.startsWith('/')) return@mapNotNull null
        val normalizedDomain = domain
            ?.lowercase()
            ?.trim()
            ?.removePrefix(".")
            ?.takeIf { it.isNotEmpty() }
        if (normalizedDomain != null) {
            val topPrivate = url.topPrivateDomain()?.lowercase()
            if (topPrivate != null) {
                if (normalizedDomain != topPrivate && !normalizedDomain.endsWith(".$topPrivate")) {
                    return@mapNotNull null
                }
            } else if (normalizedDomain != url.host.lowercase()) {
                return@mapNotNull null
            }
        }
        val builder = Cookie.Builder()
        if (normalizedDomain != null) {
            try {
                builder.domain(normalizedDomain)
            } catch (_: IllegalArgumentException) {
                return@mapNotNull null
            }
        } else {
            builder.hostOnlyDomain(url.host)
        }
        try {
            builder.secure()
                .name(name)
                .value(value)
                .path(path)
                .apply {
                    if (expiry != null) expiresAt(expiry)
                    if (c["httpOnly"]?.jsonPrimitive?.booleanOrNull == true) httpOnly()
                }.build()
        } catch (_: IllegalArgumentException) {
            // Never propagate cookie names or values in error messages.
            throw IllegalArgumentException("会话包含无效的 Cookie 字段")
        }
    }
    source.client.cookieJar.saveFromResponse(url, cookies)
    return cookies.size
}
