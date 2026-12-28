package com.beavercosmos.paperden

import android.content.Context
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureRequest
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.View
import androidx.camera.camera2.Camera2Config
import androidx.camera.core.AspectRatio
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraXConfig
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** The camera picture inside the scan screen. It looks for paper in the running picture and takes the photo. */
class ScanCamera(private val context: Context, private val owner: LifecycleOwner, messenger: BinaryMessenger, id: Int) : PlatformView {
    private val picture = PreviewView(context).apply {
        implementationMode = PreviewView.ImplementationMode.COMPATIBLE
        scaleType = PreviewView.ScaleType.FILL_CENTER
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    private val calls = MethodChannel(messenger, "paperden/camera$id").apply { setMethodCallHandler(::handle) }
    private val main = Handler(Looper.getMainLooper())
    private val work = Executors.newSingleThreadExecutor()
    private var camera: Camera? = null
    private var provider: ProcessCameraProvider? = null
    private var gone = false

    /** While a photo is taken the running picture is not searched, so the photo gets the whole phone. */
    @Volatile private var taking = false

    /** Only a card is wanted. */
    @Volatile private var card = false

    /** Where the card should lie: the frame on the screen, upright, as parts of width and height. */
    @Volatile private var frame: List<Double>? = null
    private val photo = calm(ImageCapture.Builder())
        .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY) // the finger or the scanner has waited for a still picture already
        .setJpegQuality(95)
        .setResolutionSelector(shape(android.util.Size(4000, 3000))) // 12 megapixels. Some cameras would make 50, and that takes seconds
        .build()

    init {
        onlyBackCamera()
        val ready = ProcessCameraProvider.getInstance(context)
        ready.addListener({ if (!gone) start(ready.get()) }, ContextCompat.getMainExecutor(context))
    }

    /** The scanner needs one camera. Without this the library first looks at all of them, which takes time. */
    @androidx.annotation.OptIn(androidx.camera.lifecycle.ExperimentalCameraProviderConfiguration::class)
    private fun onlyBackCamera() {
        if (set) return
        set = true
        ProcessCameraProvider.configureInstance(
            CameraXConfig.Builder.fromConfig(Camera2Config.defaultConfig())
                .setAvailableCamerasLimiter(CameraSelector.DEFAULT_BACK_CAMERA)
                .build(),
        )
    }

    private companion object {
        var set = false

        /** How much the frame on the screen counts, and how much the outline that was just seen. */
        const val FRAME = 0.7f
        const val SEEN = 0.5f
    }

    private fun shape(size: android.util.Size): ResolutionSelector = ResolutionSelector.Builder()
        .setAspectRatioStrategy(AspectRatioStrategy(AspectRatio.RATIO_4_3, AspectRatioStrategy.FALLBACK_RULE_AUTO))
        .apply {
            setResolutionStrategy(
                ResolutionStrategy(
                    size,
                    if (size.width > 2000) ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER
                    else ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER,
                ),
            )
        }
        .build()

    private fun start(cameras: ProcessCameraProvider) {
        provider = cameras
        val preview = Preview.Builder().setResolutionSelector(shape(android.util.Size(1440, 1080))).build()
        preview.surfaceProvider = picture.surfaceProvider
        val looking = ImageAnalysis.Builder()
            .setResolutionSelector(shape(android.util.Size(960, 720)))
            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
            .build()
        looking.setAnalyzer(work, ::look)
        try {
            cameras.unbindAll()
            camera = cameras.bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, preview, looking, photo)
            calls.invokeMethod("ready", mapOf("torch" to (camera?.cameraInfo?.hasFlashUnit() ?: false)))
        } catch (error: Exception) {
            calls.invokeMethod("noCamera", null)
        }
    }

    private fun look(frame: ImageProxy) {
        if (taking) return frame.close()
        val found = frame.use {
            val (y, u, v) = it.planes
            val corners = try {
                Scan.findInFrame(y.buffer, u.buffer, v.buffer, it.width, it.height, y.rowStride, u.rowStride, u.pixelStride, card, this.frame?.let { f -> onItsSide(f, it.width, it.height, it.imageInfo.rotationDegrees) }, FRAME)
            } catch (error: IllegalStateException) {
                null
            }
            val bright = brightness(y, it.width, it.height)
            corners?.let { c -> upright(c, it.width, it.height, it.imageInfo.rotationDegrees) + bright } ?: listOf(bright)
        }
        main.post { if (!gone) calls.invokeMethod("paper", found) }
    }

    /** The fast shutter alone gives grain in a dim room. The phone is asked to remove it, which takes only a moment more. */
    @androidx.annotation.OptIn(androidx.camera.camera2.interop.ExperimentalCamera2Interop::class)
    private fun calm(builder: ImageCapture.Builder): ImageCapture.Builder {
        androidx.camera.camera2.interop.Camera2Interop.Extender(builder)
            .setCaptureRequestOption(CaptureRequest.NOISE_REDUCTION_MODE, CameraMetadata.NOISE_REDUCTION_MODE_HIGH_QUALITY)
            .setCaptureRequestOption(CaptureRequest.EDGE_MODE, CameraMetadata.EDGE_MODE_HIGH_QUALITY)
        return builder
    }

    /** The mean brightness of the picture, 0 to 255. */
    private fun brightness(plane: ImageProxy.PlaneProxy, w: Int, h: Int): Double {
        var sum = 0L
        var count = 0
        for (y in 0 until h step 24) for (x in 0 until w step 24) {
            sum += plane.buffer.get(y * plane.rowStride + x * plane.pixelStride).toInt() and 255
            count++
        }
        return sum.toDouble() / count
    }

    /** Upright corners as the camera sees them, in its own dots. The opposite of [upright]. */
    private fun onItsSide(c: List<Double>, w: Int, h: Int, turned: Int) = FloatArray(8).also {
        for (i in 0 until 4) {
            val x = c[2 * i]
            val y = c[2 * i + 1]
            val (a, b) = when (turned) {
                90 -> y to 1 - x
                180 -> 1 - x to 1 - y
                270 -> 1 - y to x
                else -> x to y
            }
            it[2 * i] = (a * w).toFloat()
            it[2 * i + 1] = (b * h).toFloat()
        }
    }

    /** The camera sees the world lying on its side. Turns the corners upright, as parts of width and height. */
    private fun upright(c: FloatArray, w: Int, h: Int, turned: Int): List<Double> {
        val points = List(4) { i ->
            val x = c[2 * i].toDouble() / w
            val y = c[2 * i + 1].toDouble() / h
            when (turned) {
                90 -> 1 - y to x
                180 -> 1 - x to 1 - y
                270 -> y to 1 - x
                else -> x to y
            }
        }
        val first = points.indices.minBy { points[it].first + points[it].second }
        return List(4) { points[(first + it) % 4] }.flatMap { listOf(it.first, it.second) } + c[8].toDouble() + c[9].toDouble()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "take" -> take(result, call.arguments<List<Double>?>())
            "card" -> {
                frame = call.arguments<List<Double>?>()
                card = frame != null
                result.success(null)
            }
            "torch" -> {
                camera?.cameraControl?.enableTorch(call.arguments == true)
                result.success(null)
            }
            "focus" -> {
                val point = picture.meteringPointFactory.createPoint(
                    (call.argument<Double>("x")!! * picture.width).toFloat(), (call.argument<Double>("y")!! * picture.height).toFloat(),
                )
                camera?.cameraControl?.startFocusAndMetering(FocusMeteringAction.Builder(point).build())
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun take(result: MethodChannel.Result, seen: List<Double>?) {
        val clock = Clock("camera")
        taking = true
        val file = File(File(context.cacheDir, "scan").apply { mkdirs() }, "${UUID.randomUUID()}.raw.jpg")
        photo.takePicture(ImageCapture.OutputFileOptions.Builder(file).build(), work, object : ImageCapture.OnImageSavedCallback {
            override fun onImageSaved(saved: ImageCapture.OutputFileResults) {
                clock.step("photo")
                try {
                    val page = Scan.take(context, Uri.fromFile(file), card, seen ?: frame, if (seen != null) SEEN else FRAME)
                    main.post { result.success(page) }
                } catch (error: Exception) {
                    main.post { result.error("photo", error.message, null) }
                } finally {
                    taking = false
                    file.delete()
                }
            }

            override fun onError(error: ImageCaptureException) {
                taking = false
                main.post { result.error("photo", error.message, null) }
            }
        })
    }

    override fun getView(): View = picture

    override fun dispose() {
        gone = true
        calls.setMethodCallHandler(null)
        provider?.unbindAll()
        work.shutdown()
    }

    class Factory(private val owner: LifecycleOwner, private val messenger: BinaryMessenger) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
        override fun create(context: Context, viewId: Int, args: Any?): PlatformView = ScanCamera(context, owner, messenger, viewId)
    }
}
