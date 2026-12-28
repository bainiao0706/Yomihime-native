package yomihime

import com.sun.net.httpserver.HttpServer
import eu.kanade.tachiyomi.App
import eu.kanade.tachiyomi.createAppModule
import eu.kanade.tachiyomi.network.NetworkHelper
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.Request
import org.koin.core.context.GlobalContext
import org.koin.core.context.startKoin
import xyz.nulldev.androidcompat.AndroidCompat
import xyz.nulldev.androidcompat.AndroidCompatInitializer
import xyz.nulldev.androidcompat.androidCompatModule
import xyz.nulldev.ts.config.configManagerModule
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.nio.file.Files
import java.util.Base64
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

class WorkerOpsTest {
    private val validPng = Base64.getDecoder().decode(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==",
    )

    private fun ensureApp(): App {
        val existing = GlobalContext.getOrNull()
        if (existing != null) {
            return existing.get<android.app.Application>() as App
        }
        val app = App()
        startKoin { modules(createAppModule(app), androidCompatModule(), configManagerModule()) }
        AndroidCompatInitializer().init()
        AndroidCompat().startApp(app)
        return app
    }

    @Test
    fun extensionClientSupportsNamedInterceptors() {
        val helper = NetworkHelper(App())
        try {
            val builder = helper.client.newBuilder()
            val names = builder.interceptors().map { it.javaClass.simpleName }
            assertEquals("UncaughtExceptionInterceptor", names.first())
            assertTrue("UserAgentInterceptor" in names)
            assertTrue("CloudflareInterceptor" in names)
            val failure = IllegalStateException("extension error")
            val client = builder.addInterceptor { chain ->
                assertTrue(!chain.request().header("User-Agent").isNullOrBlank())
                throw failure
            }.build()
            val request = Request.Builder().url("https://example.invalid/").build()
            assertSame(failure, assertFailsWith<IOException> { client.newCall(request).execute() }.cause)
        } finally {
            helper.closeCache()
        }
    }

    private fun buildFixtureJar(): File {
        val classesDir = File("build/classes/kotlin/test/fixture")
        assertTrue(classesDir.isDirectory, "Missing fixture test classes at ${classesDir.absolutePath}")
        val manifestFile = File("src/test/resources/AndroidManifest.xml")
        assertTrue(manifestFile.isFile, "Missing fixture manifest at ${manifestFile.absolutePath}")
        val jar = Files.createTempFile("yomihime-ops-fixture-", ".jar").toFile()
        ZipOutputStream(FileOutputStream(jar)).use { zos ->
            zos.putNextEntry(ZipEntry("AndroidManifest.xml"))
            zos.write(manifestFile.readBytes())
            zos.closeEntry()
            classesDir.walkTopDown().filter { it.isFile && it.extension == "class" }.forEach { cls ->
                val rel = "fixture/" + cls.relativeTo(classesDir).invariantSeparatorsPath
                zos.putNextEntry(ZipEntry(rel))
                zos.write(cls.readBytes())
                zos.closeEntry()
            }
        }
        return jar
    }

    @Test
    fun reloadAndBatchImagesWorkInsideLiveSession() {
        val app = ensureApp()
        val jar = buildFixtureJar()
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/ok.png") { exchange ->
            exchange.responseHeaders.add("Content-Type", "image/png")
            exchange.sendResponseHeaders(200, validPng.size.toLong())
            exchange.responseBody.use { it.write(validPng) }
        }
        server.createContext("/missing.png") { exchange ->
            exchange.sendResponseHeaders(404, 0)
            exchange.responseBody.close()
        }
        server.start()
        val port = server.address.port

        try {
            Session(app).use { session ->
                runBlocking {
                    val loaded = session.handle(
                        buildJsonObject {
                            put("op", "load")
                            put("jar", jar.absolutePath)
                        },
                    ).jsonArray
                    assertEquals(1, loaded.size)
                    val sourceId = loaded[0].jsonObject["id"]!!.jsonPrimitive.content

                    val reloaded = session.handle(
                        buildJsonObject {
                            put("op", "reload")
                            put("jar", jar.absolutePath)
                        },
                    ).jsonArray
                    assertEquals(1, reloaded.size)
                    assertEquals(sourceId, reloaded[0].jsonObject["id"]!!.jsonPrimitive.content)

                    val batch = session.handle(
                        buildJsonObject {
                            put("op", "images")
                            put("source", sourceId)
                            put(
                                "items",
                                buildJsonArray {
                                    add(buildJsonObject {
                                        put("index", 0)
                                        put("url", "http://127.0.0.1:$port/ok.png")
                                        put("image", "http://127.0.0.1:$port/ok.png")
                                    })
                                    add(buildJsonObject {
                                        put("index", 1)
                                        put("url", "http://127.0.0.1:$port/missing.png")
                                        put("image", "http://127.0.0.1:$port/missing.png")
                                    })
                                },
                            )
                        },
                    ).jsonArray

                    assertEquals(2, batch.size)
                    val okBytes = Base64.getDecoder().decode(
                        batch[0].jsonObject["data"]!!.jsonPrimitive.content,
                    )
                    assertTrue(okBytes.contentEquals(validPng))
                    assertNotNull(batch[1].jsonObject["error"]?.jsonPrimitive?.content)
                }
            }
        } finally {
            server.stop(0)
            jar.delete()
        }
    }
}
