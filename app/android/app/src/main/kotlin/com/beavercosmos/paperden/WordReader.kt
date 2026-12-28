package com.beavercosmos.paperden

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.print.PdfPrinter
import android.print.PrintAttributes
import android.view.View
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.File
import java.util.UUID
import kotlin.math.roundToInt

/**
 * Turns a Word file into PDFs, one for every run of sheets with the same size.
 *
 * The file is laid out by a web page that lives inside the app. Every address
 * the page asks for is answered from the app itself; nothing else is answered.
 */
class WordReader(private val context: Context) {
    private class Job(val source: File, val urgent: Boolean, val done: (List<File>?, String?) -> Unit) {
        val made = ArrayList<File>()
    }

    private val main = Handler(Looper.getMainLooper())
    private val waiting = ArrayDeque<Job>()
    private var now: Job? = null
    private var clock = Clock("word")
    private var web: WebView? = null

    /** The page is loaded and has no document in it. */
    private var ready = false
    private val tooLong = Runnable {
        // A stuck engine cannot be used again.
        web?.destroy()
        web = null
        finish("it took too long")
    }
    private val rest = Runnable { close() }

    /** An urgent file is one that somebody waits for. It goes before the files that are only prepared. */
    fun read(source: File, urgent: Boolean, done: (List<File>?, String?) -> Unit) {
        val job = Job(source, urgent, done)
        if (urgent) waiting.addFirst(job) else waiting.addLast(job)
        warm()
        next()
    }

    /** Starts the engine before a file comes, because its start takes longer than most files. */
    fun warm() {
        main.removeCallbacks(rest)
        if (web == null) open()
        if (now == null) main.postDelayed(rest, REST)
    }

    /** Gives the memory back. */
    fun close() {
        main.removeCallbacks(rest)
        if (now != null) return
        web?.destroy()
        web = null
        ready = false
    }

    private fun next() {
        if (!ready || now != null) return
        val job = waiting.removeFirstOrNull() ?: return
        now = job
        clock = Clock("word")
        main.removeCallbacks(rest)
        main.postDelayed(tooLong, 90_000)
        web!!.evaluateJavascript("window.start('$HOME/doc').then((made) => phone.laidOut(made))", null)
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun open() {
        val view = WebView(context)
        web = view
        view.settings.apply {
            javaScriptEnabled = true
            blockNetworkLoads = true
            allowFileAccess = false
            allowContentAccess = false
        }
        view.addJavascriptInterface(Answers(), "phone")
        view.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest) = answer(request.url.path ?: "")

            override fun onPageFinished(view: WebView, url: String) {
                if (view != web) return
                ready = true
                next()
            }

            /** Android may stop the engine when memory is short. The app itself goes on. */
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (view != web) return true
                web = null
                ready = false
                view.destroy()
                if (now != null) finish("the engine stopped") else if (waiting.isNotEmpty()) open()
                return true
            }
        }
        view.measure(
            View.MeasureSpec.makeMeasureSpec(1240, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(1754, View.MeasureSpec.EXACTLY),
        )
        view.layout(0, 0, 1240, 1754)
        view.loadUrl("$HOME/page.html")
    }

    private fun answer(path: String): WebResourceResponse {
        if (path == "/doc") {
            val source = now?.source ?: return missing()
            return try {
                WebResourceResponse("application/octet-stream", null, source.inputStream())
            } catch (error: java.io.IOException) {
                missing()
            }
        }
        val type = when (path.substringAfterLast('.')) {
            "html" -> "text/html"
            "js" -> "text/javascript"
            "ttf" -> "font/ttf"
            else -> return missing()
        }
        return try {
            WebResourceResponse(type, "utf-8", context.assets.open("flutter_assets/assets/word$path"))
        } catch (error: java.io.IOException) {
            missing()
        }
    }

    private fun missing() = WebResourceResponse("text/plain", "utf-8", 404, "Not here", emptyMap(), ByteArrayInputStream(ByteArray(0)))

    private inner class Answers {
        @JavascriptInterface
        fun laidOut(text: String) {
            main.post {
                if (now == null) return@post
                clock.step("layout")
                val answer = JSONObject(text)
                if (answer.has("error")) return@post finish(answer.getString("error"))
                val groups = answer.getJSONArray("groups")
                if (groups.length() == 0) return@post finish("no pages")
                print(List(groups.length()) { groups.getJSONObject(it) }, 0)
            }
        }
    }

    private fun print(groups: List<JSONObject>, index: Int) {
        val job = now ?: return
        if (index == groups.size) return finish(null)
        val group = groups[index]
        val view = web ?: return
        view.evaluateJavascript("showOnly(${group.getInt("first")}, ${group.getInt("last")})") {
            // 96 CSS pixels are an inch, and Android measures paper in thousandths of an inch.
            val width = (group.getDouble("width") * 1000 / 96).roundToInt()
            val height = (group.getDouble("height") * 1000 / 96).roundToInt()
            val paper = PrintAttributes.Builder()
                .setMediaSize(PrintAttributes.MediaSize("word", "word", width, height))
                .setResolution(PrintAttributes.Resolution("word", "word", 300, 300))
                .setMinMargins(PrintAttributes.Margins.NO_MARGINS)
                .setColorMode(PrintAttributes.COLOR_MODE_COLOR)
                .build()
            val folder = File(context.cacheDir, "word").apply { mkdirs() }
            val file = File(folder, "${UUID.randomUUID()}.pdf")
            val out = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_CREATE or ParcelFileDescriptor.MODE_READ_WRITE)
            PdfPrinter.print(view.createPrintDocumentAdapter("word"), paper, out) { problem ->
                out.close()
                if (now != job) return@print
                if (problem != null) return@print finish(problem)
                clock.step("print")
                job.made.add(file)
                print(groups, index + 1)
            }
        }
    }

    private fun finish(problem: String?) {
        val job = now ?: return
        now = null
        main.removeCallbacks(tooLong)
        if (problem == null) {
            job.done(job.made, null)
        } else {
            job.made.forEach { it.delete() }
            job.done(null, problem)
        }
        // The next file gets a fresh engine, so nothing of this document is left for it.
        val used = web
        web = null
        ready = false
        if (waiting.isNotEmpty()) open()
        used?.destroy()
        main.postDelayed(rest, REST)
    }

    private companion object {
        const val REST = 180_000L

        /** Not a real address. The app answers it itself. */
        const val HOME = "https://word.paperden.invalid"
    }
}
