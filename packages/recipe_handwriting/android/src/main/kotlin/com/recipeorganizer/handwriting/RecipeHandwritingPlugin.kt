package com.recipeorganizer.handwriting

import android.content.Context
import android.graphics.BitmapFactory
import com.paddle.ocr.EngineConfig
import com.paddle.ocr.PaddleOCR
import com.paddle.ocr.PaddleOCRConfig
import com.paddle.ocr.util.OpenCVUtils
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

class RecipeHandwritingPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private var scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val access = Mutex()
    private var engine: PaddleOCR? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
        channel = MethodChannel(binding.binaryMessenger, "com.recipeorganizer/handwriting")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        scope.cancel()
        CoroutineScope(Dispatchers.IO).launch {
            access.withLock {
                engine?.release()
                engine = null
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "readPage") {
            result.notImplemented()
            return
        }
        if (android.os.Build.VERSION.SDK_INT < 26) {
            result.error("offline_reader", "The offline handwriting reader requires Android 8 or newer.", null)
            return
        }
        val bytes = call.arguments as? ByteArray
        if (bytes == null || bytes.isEmpty() || bytes.size > 32 * 1024 * 1024) {
            result.error("image_size", "Choose a smaller, readable scan.", null)
            return
        }
        scope.launch {
            try {
                val lines = withContext(Dispatchers.IO) {
                    access.withLock { readPage(bytes) }
                }
                result.success(lines)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                result.error("offline_reader", "The offline handwriting reader could not read this page.", null)
            } catch (_: LinkageError) {
                result.error("offline_reader", "The offline handwriting reader is unavailable on this device.", null)
            }
        }
    }

    private suspend fun readPage(bytes: ByteArray): List<Map<String, Any>> {
        if (!OpenCVUtils.init(context)) error("OpenCV not available")
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
        require(opts.outWidth in 1..16000 && opts.outHeight in 1..16000)
        var sample = 1
        while (maxOf(opts.outWidth, opts.outHeight) / sample > 2600) sample *= 2
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size,
            BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = android.graphics.Bitmap.Config.ARGB_8888
            }) ?: error("Unreadable page")
        try {
            val reader = engine ?: PaddleOCR.create(
                context = context,
                config = PaddleOCRConfig(detLimitType = "resize_long", detLimitSideLen = 1280,
                    detMaxSideLimit = 1280, detThresh = 0.2f, detBoxThresh = 0.4f,
                    detUnclipRatio = 1.4f, detMaxCandidates = 500, recBatchSize = 1),
                engineConfig = EngineConfig(numThreads = 2),
                detModelAssetPath = "recipe_handwriting/models/det/inference.onnx",
                recModelAssetPath = "recipe_handwriting/models/rec/inference.onnx",
                recConfigAssetPath = "recipe_handwriting/models/rec/inference.yml",
            ).also { engine = it }
            return reader.recognize(bitmap).results.filter { it.text.isNotBlank() }.map { line ->
                val points = line.box.points
                mapOf<String, Any>(
                    "text" to line.text, "score" to line.confidence.toDouble(),
                    "left" to points.minOf { it.x }.toDouble(), "top" to points.minOf { it.y }.toDouble(),
                    "right" to points.maxOf { it.x }.toDouble(), "bottom" to points.maxOf { it.y }.toDouble(),
                )
            }
        } finally {
            bitmap.recycle()
        }
    }
}
