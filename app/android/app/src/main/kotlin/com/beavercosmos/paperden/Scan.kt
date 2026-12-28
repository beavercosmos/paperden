package com.beavercosmos.paperden

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.net.Uri
import java.io.File
import java.nio.ByteBuffer
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.Future
import kotlin.math.max
import kotlin.math.roundToInt

/** The scanner: finds the paper in a photo, straightens and cleans it. The work is done by scan.cpp. */
object Scan {
    init {
        System.loadLibrary("paperden_scan")
    }

    /** Eight coordinates, how sure it is and 1 for a card, or null. [card] looks for nothing else. */
    external fun find(photo: Bitmap, exact: Boolean, card: Boolean, expected: FloatArray?, weight: Float): FloatArray?
    external fun findInFrame(y: ByteBuffer, u: ByteBuffer, v: ByteBuffer, w: Int, h: Int, yRow: Int, uvRow: Int, uvStep: Int, card: Boolean, expected: FloatArray?, weight: Float): FloatArray?
    private external fun make(photo: Bitmap, corners: FloatArray?, look: Int, card: Boolean): Bitmap?

    /** 300 dots for an inch on A4. */
    private const val LONGEST = 3600

    /** The last photo stays in memory, so its page is made without reading the file again. */
    private var last: Pair<String, Bitmap>? = null
    private val writer = Executors.newSingleThreadExecutor()
    private val writing = ConcurrentHashMap<String, Future<*>>()

    @Synchronized fun forget() {
        last = null
    }

    @Synchronized private fun keep(path: String, photo: Bitmap) {
        last = path to photo
    }

    @Synchronized private fun kept(path: String): Bitmap? = last?.takeIf { it.first == path }?.second

    private fun open(context: Context, source: Uri, longest: Int = LONGEST): Bitmap =
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, source)) { image, info, _ ->
            image.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val side = max(info.size.width, info.size.height)
            if (side > longest) {
                val k = longest.toDouble() / side
                image.setTargetSize((info.size.width * k).roundToInt(), (info.size.height * k).roundToInt())
            }
        }

    private fun folder(context: Context) = File(context.cacheDir, "scan").apply { mkdirs() }

    /** Keeps an upright copy of a photo and tells where the paper is, as parts of its width and height. */
    fun take(context: Context, source: Uri, card: Boolean = false, expected: List<Double>? = null, weight: Float = 0f): Map<String, Any?> {
        val clock = Clock("scan")
        val photo = open(context, source)
        clock.step("open")
        val file = File(folder(context), "${UUID.randomUUID()}.jpg")
        keep(file.path, photo)
        writing[file.path] = writer.submit {
            file.outputStream().use { photo.compress(Bitmap.CompressFormat.JPEG, 94, it) }
            writing.remove(file.path)
        }
        val places = expected?.let { FloatArray(8) { i -> (it[i] * if (i % 2 == 0) photo.width else photo.height).toFloat() } }
        val found = find(photo, true, card, places, weight)
        clock.step("find")
        return mapOf(
            "path" to file.path, "width" to photo.width, "height" to photo.height,
            "corners" to found?.let { List(8) { i -> (it[i] / if (i % 2 == 0) photo.width else photo.height).toDouble() } },
            "sure" to (found?.get(8) ?: 0f).toDouble(), "card" to (card || (found?.get(9) ?: 0f) > 0f),
        )
    }

    /** Makes the finished page. [turns] are quarter turns to the right. */
    fun finish(context: Context, path: String, corners: List<Double>?, look: Int, turns: Int, longest: Int, card: Boolean): Map<String, Any> {
        val clock = Clock("page")
        val photo = kept(path) ?: run {
            writing[path]?.get()
            open(context, Uri.fromFile(File(path)), longest).also { keep(path, it) }
        }
        clock.step("open")
        val places = corners?.let { FloatArray(8) { i -> (it[i] * if (i % 2 == 0) photo.width else photo.height).toFloat() } }
        var page = make(photo, places, look, card) ?: throw IllegalStateException("the page cannot be made")
        clock.step("make")
        if (turns % 4 != 0) {
            page = Bitmap.createBitmap(page, 0, 0, page.width, page.height, Matrix().apply { postRotate(90f * turns) }, true)
        }
        val file = File(folder(context), "${UUID.randomUUID()}.jpg")
        file.outputStream().use { page.compress(Bitmap.CompressFormat.JPEG, if (card) 92 else 84, it) }
        clock.step("write")
        return mapOf("path" to file.path, "width" to page.width, "height" to page.height)
    }
}
