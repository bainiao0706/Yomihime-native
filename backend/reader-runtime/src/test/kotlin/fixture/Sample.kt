package fixture
import android.app.Application
import android.os.Handler
import android.os.Looper
import android.webkit.WebView
import android.webkit.WebViewClient
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import kotlinx.serialization.json.*
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get

import eu.kanade.tachiyomi.source.online.HttpSource
import eu.kanade.tachiyomi.source.model.*

class Sample : HttpSource() {
    override val name = "Test source"
    override val lang = "zh"
    override val supportsLatest = false
    override val baseUrl = "http://127.0.0.1"
    override fun getFilterList() = FilterList(object : Filter.Group<Filter<*>>("分类", listOf(
        object : Filter.TriState("题材") {},
        object : Filter.Text("作者") {},
    )) {})
    override suspend fun getSearchManga(page: Int, query: String, filters: FilterList) =
        MangasPage(listOf(SManga.create().apply {
            val group = (filters.first() as Filter.Group<*>).state
            title = if ((group.first() as Filter.TriState).isIncluded()) (group.last() as Filter.Text).state else "漫画"
            url = query
        }), false)
    override suspend fun getMangaUpdate(manga: SManga, chapters: List<SChapter>, fetchDetails: Boolean, fetchChapters: Boolean) =
        SMangaUpdate(manga, if (manga.url.endsWith("/multi/fixture")) {
            (1..2).map { n ->
                SChapter.create().apply {
                    name = "第 $n 章"
                    url = manga.url.removeSuffix("/fixture") + "/$n/fixture"
                }
            }
        } else {
            listOf(SChapter.create().apply { name = "第 1 章"; url = manga.url })
        })
    override suspend fun getPageList(chapter: SChapter): List<Page> {
        if (!chapter.url.endsWith("/fixture")) return listOf(Page(0, chapter.url, chapter.url))
        val response = CompletableFuture<String>()
        Handler(Looper.getMainLooper()).post {
            val view = WebView(Injekt.get<Application>())
            view.settings.javaScriptEnabled = true
            view.webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView, url: String) {
                    view.evaluateJavascript("document.getElementById('page').href") {
                        response.complete(it)
                        view.destroy()
                    }
                }
            }
            view.loadUrl(chapter.url)
        }
        val image = Json.parseToJsonElement(response.get(25, TimeUnit.SECONDS)).jsonPrimitive.content
        if (chapter.url.contains("/multi/")) {
            return (0..2).map { i -> Page(i, chapter.url, "$image?page=$i") }
        }
        return listOf(Page(0, chapter.url, image))
    }
}
