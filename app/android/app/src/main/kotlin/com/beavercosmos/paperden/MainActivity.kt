package com.beavercosmos.paperden

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val work = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val words by lazy { WordReader(this) }
    private lateinit var calls: MethodChannel
    private var waiting: Uri? = null
    private var answer: MethodChannel.Result? = null
    private var cardWanted = false
    private var cameraAnswer: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        waiting = pdfIn(intent)
        warmFor(waiting)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        calls = MethodChannel(messenger, "paperden/phone").apply { setMethodCallHandler(::handle) }
        flutterEngine.platformViewsController.registry.registerViewFactory("paperden/camera", ScanCamera.Factory(this, messenger))
        EventChannel(messenger, "paperden/speech").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                ReadAloud.onEvent = { events.success(it) }
            }

            override fun onCancel(arguments: Any?) {
                ReadAloud.onEvent = null
            }
        })
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val uri = pdfIn(intent) ?: return
        warmFor(uri)
        inBackground({ keepCopy(uri) }, { calls.invokeMethod("open", it) }, { calls.invokeMethod("cannotOpen", null) })
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level < TRIM_MEMORY_UI_HIDDEN) return
        Scan.forget()
        words.close()
    }

    override fun onDestroy() {
        if (isFinishing) ReadAloud.stop()
        words.close()
        work.shutdown()
        super.onDestroy()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "firstOpen" -> {
                val uri = waiting
                waiting = null
                if (uri == null) result.success(null) else reply(result) { keepCopy(uri) }
            }
            "folders" -> result.success(mapOf("data" to filesDir.path, "cache" to cacheDir.path))
            "seesAllFiles" -> result.success(Environment.isExternalStorageManager())
            "askAllFiles" -> {
                val page = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:$packageName"))
                if (!open(page)) open(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                result.success(null)
            }
            "findPdfs" -> reply(result) { PdfFinder.find(this) }
            "pickFile" -> ask(result, PICK_FILE, Intent(Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                .putExtra(Intent.EXTRA_MIME_TYPES, call.argument<List<String>>("types")!!.toTypedArray()))
            "wordToPdf" -> words.read(File(call.argument<String>("path")!!), call.argument<Boolean>("urgent")!!) { files, problem ->
                if (files != null) result.success(files.map { it.path }) else result.error("word", problem, null)
            }
            "pickPhotos" -> {
                cardWanted = call.arguments == true
                ask(result, PICK_PHOTOS, photoPicker())
            }
            "publish" -> reply(result) {
                publish(File(call.argument<String>("path")!!), call.argument<String>("name")!!, call.argument<String>("folder"))
            }
            "share" -> {
                val file = File(call.argument<String>("path")!!)
                val name = call.argument<String>("name")!!
                val send = Intent(Intent.ACTION_SEND).setType(typeOf(name))
                    .putExtra(Intent.EXTRA_STREAM, share(file, name))
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                open(Intent.createChooser(send, null))
                result.success(null)
            }
            "openLink" -> result.success(open(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("address")!!))))
            "leave" -> {
                moveTaskToBack(true)
                result.success(null)
            }
            "keepAwake" -> {
                if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                result.success(null)
            }
            "cameraAllowed" -> {
                if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) return result.success(true)
                cameraAnswer = result
                requestPermissions(arrayOf(Manifest.permission.CAMERA), ASK_CAMERA)
            }
            "appSettings" -> result.success(open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))))
            "finishPage" -> reply(result) {
                Scan.finish(this, call.argument<String>("path")!!, call.argument<List<Double>>("corners"),
                    call.argument<Int>("look")!!, call.argument<Int>("turns")!!, call.argument<Int>("longest")!!, call.argument<Boolean>("card")!!)
            }
            "jpeg" -> reply(result) {
                val w = call.argument<Int>("width")!!
                val h = call.argument<Int>("height")!!
                val pixels = java.nio.ByteBuffer.wrap(call.argument<ByteArray>("pixels")!!).order(java.nio.ByteOrder.LITTLE_ENDIAN).asIntBuffer()
                val colors = IntArray(w * h).also { pixels.get(it) }
                for (i in colors.indices) colors[i] = colors[i] or (255 shl 24)
                val out = java.io.ByteArrayOutputStream()
                android.graphics.Bitmap.createBitmap(colors, w, h, android.graphics.Bitmap.Config.ARGB_8888)
                    .compress(android.graphics.Bitmap.CompressFormat.JPEG, call.argument<Int>("quality")!!, out)
                out.toByteArray()
            }
            "rename" -> reply(result) {
                val from = File(call.argument<String>("path")!!)
                val to = File(from.parentFile, call.argument<String>("name")!!)
                if (to.exists()) throw IOException("exists")
                if (!from.renameTo(to)) throw IOException("refused")
                android.media.MediaScannerConnection.scanFile(this, arrayOf(from.path, to.path), null, null)
                PdfFinder.describe(to)
            }
            "moveFile" -> reply(result) {
                val from = File(call.argument<String>("from")!!)
                val to = File(call.argument<String>("to")!!)
                if (to.exists()) throw IOException("exists")
                to.parentFile?.mkdirs()
                if (!from.renameTo(to)) {
                    from.copyTo(to)
                    if (to.length() != from.length()) throw IOException("copy")
                    from.delete()
                }
                android.media.MediaScannerConnection.scanFile(this, arrayOf(from.path, to.path), null, null)
                null
            }
            "opener" -> result.success(openerOf(call.arguments as String))
            "tryOpen" -> {
                askAgain()
                result.success(tryOpen(call.argument<String>("path")!!, call.argument<String>("name")!!))
            }
            "voices" -> ReadAloud.languages(this) { result.success(it) }
            "voiceSettings" -> result.success(open(Intent("com.android.settings.TTS_SETTINGS")))
            "speak" -> {
                if (Build.VERSION.SDK_INT >= 33) requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0)
                ReadAloud.start(this, call.argument<String>("title")!!, sentences(call), call.argument<Double>("rate")!!.toFloat())
                result.success(null)
            }
            "speakMore" -> {
                ReadAloud.append(sentences(call))
                result.success(null)
            }
            "speechRate" -> {
                ReadAloud.setRate((call.arguments as Double).toFloat())
                result.success(null)
            }
            "speechToggle" -> {
                ReadAloud.toggle()
                result.success(null)
            }
            "speechSkip" -> {
                ReadAloud.skip(call.arguments as Int)
                result.success(null)
            }
            "speechStop" -> {
                ReadAloud.stop()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code != ASK_CAMERA) return
        cameraAnswer?.success(results.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        cameraAnswer = null
    }

    /** Which app opens this kind of file now: its name and label, or null when Android asks each time. */
    private fun openerOf(kind: String): Map<String, String>? {
        val look = Intent(Intent.ACTION_VIEW).setDataAndType(Uri.parse("content://$packageName.files/x"), kind)
        val app = packageManager.resolveActivity(look, PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo ?: return null
        if (app.packageName == "android" || app.name.contains("ResolverActivity")) return null
        return mapOf("package" to app.packageName, "label" to app.loadLabel(packageManager).toString())
    }

    /** Makes Android forget which app was chosen for documents. See AskAgain in the manifest. */
    private fun askAgain() {
        val entry = android.content.ComponentName(packageName, "$packageName.AskAgain")
        for (state in listOf(PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.COMPONENT_ENABLED_STATE_ENABLED)) {
            packageManager.setComponentEnabledSetting(entry, state, PackageManager.DONT_KILL_APP)
            // Android looks again only when somebody asks, so it is asked at each step.
            openerOf(WORD)
            openerOf("application/pdf")
        }
    }

    /** Opens a small file the way WhatsApp does, so Android asks which app to use. */
    private fun tryOpen(path: String, name: String): Boolean =
        open(Intent(Intent.ACTION_VIEW).setDataAndType(share(File(path), name), typeOf(name)).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))

    private fun sentences(call: MethodCall) = call.argument<List<Map<String, String>>>("sentences")!!
        .map { Sentence(it["id"]!!, it["text"]!!, it["language"]!!) }

    @Suppress("DEPRECATION")
    private fun pdfIn(intent: Intent?): Uri? = when (intent?.action) {
        // The page that is only sent out so that Android asks who opens it. The panel on Home goes on.
        Intent.ACTION_VIEW -> intent.data?.takeUnless { it.authority == "$packageName.files" && it.lastPathSegment?.startsWith("Paperden.") == true }
        Intent.ACTION_SEND -> intent.getParcelableExtra(Intent.EXTRA_STREAM)
        else -> null
    }

    /** A Word file is coming: its engine starts together with the app, not after it. */
    private fun warmFor(uri: Uri?) {
        if (uri == null) return
        work.execute {
            val word = try {
                endingOf(nameOf(uri), uri) != "pdf"
            } catch (error: Exception) {
                false
            }
            if (word) main.post { words.warm() }
        }
    }

    /** Another app lends the file only for a moment, so Paperden keeps a copy. */
    private fun keepCopy(uri: Uri): Map<String, Any> {
        val name = nameOf(uri)
        val folder = File(filesDir, "opened").apply { mkdirs() }
        val part = File(folder, "${UUID.randomUUID()}.part")
        val input = contentResolver.openInputStream(uri) ?: throw IOException("no data")
        try {
            input.use { from -> part.outputStream().use { from.copyTo(it) } }
            val file = File(folder, "${part.nameWithoutExtension}.${endingOf(name, uri)}")
            if (!part.renameTo(file)) throw IOException("cannot keep the copy")
            return PdfFinder.describe(file, name)
        } finally {
            part.delete()
        }
    }

    private fun typeOf(name: String): String = when (name.substringAfterLast('.').lowercase()) {
        "docx" -> WORD
        "docm" -> "application/vnd.ms-word.document.macroEnabled.12"
        "doc" -> "application/msword"
        "jpg" -> "image/jpeg"
        else -> "application/pdf"
    }

    /** Some apps hand over a file without its ending. Then the type they say decides. */
    private fun endingOf(name: String, uri: Uri): String {
        val ending = name.substringAfterLast('.', "").lowercase()
        if (ending in setOf("pdf", "docx", "docm", "doc")) return ending
        return when (contentResolver.getType(uri)) {
            WORD -> "docx"
            "application/msword" -> "doc"
            else -> "pdf"
        }
    }

    private fun nameOf(uri: Uri): String {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0)?.let { name -> return name }
        }
        return uri.lastPathSegment?.substringAfterLast('/') ?: "Document.pdf"
    }

    /** Moves a finished PDF to Download/Paperden, where every app can find it. An existing file is never replaced. */
    private fun publish(file: File, name: String, folder: String?): Map<String, Any> {
        val row = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, typeOf(name))
            put(MediaStore.Downloads.RELATIVE_PATH, listOfNotNull(Environment.DIRECTORY_DOWNLOADS, "Paperden", folder).joinToString("/"))
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, row)
            ?: throw IOException("cannot create the file")
        try {
            contentResolver.openOutputStream(uri)!!.use { out -> file.inputStream().use { it.copyTo(out) } }
            contentResolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
        } catch (error: Exception) {
            contentResolver.delete(uri, null, null)
            throw error
        }
        file.delete()
        @Suppress("DEPRECATION")
        val path = contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)!!.use {
            it.moveToFirst()
            it.getString(0)
        }
        return PdfFinder.describe(File(path))
    }

    private fun photoPicker(): Intent =
        if (Build.VERSION.SDK_INT >= 33) {
            Intent(MediaStore.ACTION_PICK_IMAGES)
                .putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, minOf(50, MediaStore.getPickImagesMaxLimit()))
        } else {
            Intent(Intent.ACTION_GET_CONTENT).setType("image/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }

    @Suppress("DEPRECATION")
    private fun ask(result: MethodChannel.Result, code: Int, intent: Intent) {
        answer?.success(null)
        answer = result
        try {
            startActivityForResult(intent, code)
        } catch (error: ActivityNotFoundException) {
            answer = null
            result.error("noApp", "No app on this phone can do this", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        val result = answer ?: return
        if (requestCode !in listOf(PICK_FILE, PICK_PHOTOS)) return
        answer = null
        if (resultCode != Activity.RESULT_OK) return result.success(null)
        when (requestCode) {
            PICK_FILE -> reply(result) { keepCopy(data!!.data!!) }
            PICK_PHOTOS -> reply(result) { chosen(data!!).map { Scan.take(this, it, cardWanted) } }
        }
    }

    private fun chosen(data: Intent): List<Uri> {
        val clip = data.clipData ?: return listOfNotNull(data.data)
        return List(clip.itemCount) { clip.getItemAt(it).uri }
    }

    private fun share(file: File, name: String = file.name): Uri =
        FileProvider.getUriForFile(this, "$packageName.files", file, name)

    private fun open(intent: Intent): Boolean = try {
        startActivity(intent)
        true
    } catch (error: ActivityNotFoundException) {
        false
    }

    private fun reply(result: MethodChannel.Result, job: () -> Any?) =
        inBackground(job, { result.success(it) }, { result.error("failed", it.message, null) })

    private fun inBackground(job: () -> Any?, done: (Any?) -> Unit, failed: (Exception) -> Unit) {
        work.execute {
            try {
                val value = job()
                main.post { done(value) }
            } catch (error: Exception) {
                main.post { failed(error) }
            }
        }
    }

    private companion object {
        const val PICK_FILE = 1
        const val PICK_PHOTOS = 2
        const val WORD = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        const val ASK_CAMERA = 3
    }
}
