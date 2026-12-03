package dev.hexa.hexa

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtLoggingLevel
import ai.onnxruntime.OrtSession
import android.content.res.AssetManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import java.nio.FloatBuffer
import java.nio.LongBuffer
import java.util.concurrent.Executors

internal class OfflineStructureChannel(
    messenger: BinaryMessenger,
    private val assets: AssetManager,
) : AutoCloseable {
    private val channel = MethodChannel(messenger, "hexa/offline_structure")
    private val main = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private val supported = assets.list("ocsr")?.toSet()?.containsAll(
        listOf("encoder.onnx", "decoder.onnx", "tokens.json"),
    ) == true
    private var active: Request? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(supported)
                "cancel" -> {
                    active?.takeIf { it.id == call.argument<String>("id") }?.cancel()
                    result.success(null)
                }
                "recognize" -> {
                    val id = call.argument<String>("id")
                    val image = call.argument<ByteArray>("image")
                    when {
                        !supported -> result.error("unavailable", null, null)
                        id == null || image == null || image.size !in 1..20 * 1024 * 1024 ->
                            result.error("image", null, null)
                        active != null -> result.error("busy", null, null)
                        else -> start(Request(id), image, result)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun start(request: Request, image: ByteArray, result: MethodChannel.Result) {
        active = request
        executor.execute {
            val outcome = try {
                recognize(request, image) to null
            } catch (error: RecognitionFailure) {
                null to error.code
            } catch (_: Exception) {
                null to "inference"
            } catch (_: LinkageError) {
                null to "unavailable"
            }
            main.post {
                if (active === request) {
                    active = null
                    if (request.cancelled || outcome.second != null) {
                        result.error(if (request.cancelled) "cancelled" else outcome.second!!, null, null)
                    } else {
                        result.success(outcome.first)
                    }
                }
            }
        }
    }

    private fun recognize(request: Request, image: ByteArray): String {
        request.check()
        val pixels = imageTensor(image)
        val tokens = assets.open("ocsr/tokens.json").bufferedReader().use { JSONArray(it.readText()) }
        request.check()
        val environment = OrtEnvironment.getEnvironment(OrtLoggingLevel.ORT_LOGGING_LEVEL_ERROR)
        return OrtSession.SessionOptions().use { options ->
            options.setIntraOpNumThreads(2)
            options.setInterOpNumThreads(1)
            options.setSessionLogLevel(OrtLoggingLevel.ORT_LOGGING_LEVEL_ERROR)
            OrtSession.RunOptions().use { run ->
                request.attach(run)
                try {
                    val encoderModel = assets.open("ocsr/encoder.onnx").use { it.readBytes() }
                    environment.createSession(encoderModel, options).use { encoder ->
                        request.check()
                        OnnxTensor.createTensor(environment, FloatBuffer.wrap(pixels), longArrayOf(1, 3, 384, 384)).use { input ->
                            encoder.run(mapOf("image" to input), run).use { cross ->
                                request.check()
                                val decoderModel = assets.open("ocsr/decoder.onnx").use { it.readBytes() }
                                environment.createSession(decoderModel, options).use { decoder ->
                                    decode(request, environment, run, decoder, cross[0] as OnnxTensor, tokens)
                                }
                            }
                        }
                    }
                } finally {
                    request.detach()
                }
            }
        }
    }

    private fun decode(
        request: Request,
        environment: OrtEnvironment,
        run: OrtSession.RunOptions,
        decoder: OrtSession,
        cross: OnnxTensor,
        tokens: JSONArray,
    ): String {
        val candidate = StringBuilder()
        var token = 0
        var previous: OrtSession.Result? = null
        try {
            OnnxTensor.createTensor(environment, FloatBuffer.allocate(0), longArrayOf(12, 1, 4, 0, 48)).use { empty ->
                repeat(383) {
                    request.check()
                    val past = previous?.get(1) as? OnnxTensor ?: empty
                    val next = OnnxTensor.createTensor(
                        environment, LongBuffer.wrap(longArrayOf(token.toLong())), longArrayOf(1, 1),
                    ).use { input -> decoder.run(mapOf("token" to input, "past" to past, "cross" to cross), run) }
                    previous?.close()
                    previous = next
                    val logits = (next[0] as OnnxTensor).floatBuffer
                    if (logits.remaining() != tokens.length()) throw RecognitionFailure("inference")
                    token = (0 until logits.remaining()).maxBy { logits.get(it) }
                    if (token == 2) {
                        // <sep> separates SMILES from E-SMILES metadata. Only an empty suffix is supported.
                        val smiles = candidate.toString().removeSuffix("<sep>")
                        if (!PLAIN_SMILES.matches(smiles)) throw RecognitionFailure("unsupported")
                        return smiles
                    }
                    if (token < 4) throw RecognitionFailure("incomplete")
                    candidate.append(tokens.getString(token))
                    if (candidate.length > 405) throw RecognitionFailure("incomplete")
                }
            }
        } finally {
            previous?.close()
        }
        throw RecognitionFailure("incomplete")
    }

    private fun imageTensor(image: ByteArray): FloatArray {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(image, 0, image.size, bounds)
        if (bounds.outWidth !in 12..4096 || bounds.outHeight !in 12..4096) throw RecognitionFailure("image")
        val source = BitmapFactory.decodeByteArray(image, 0, image.size) ?: throw RecognitionFailure("image")
        val resized = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
        val pixels = IntArray(SIZE * SIZE)
        try {
            val canvas = Canvas(resized)
            canvas.drawColor(Color.WHITE)
            canvas.scale(SIZE.toFloat() / source.width, SIZE.toFloat() / source.height)
            canvas.drawBitmap(source, 0f, 0f, Paint(Paint.FILTER_BITMAP_FLAG))
            resized.getPixels(pixels, 0, SIZE, 0, 0, SIZE, SIZE)
        } finally {
            source.recycle()
            resized.recycle()
        }
        var minimum = 255
        var maximum = 0
        val output = FloatArray(pixels.size * 3)
        for ((index, pixel) in pixels.withIndex()) {
            val red = Color.red(pixel)
            val green = Color.green(pixel)
            val blue = Color.blue(pixel)
            val luminance = (red * 54 + green * 183 + blue * 19) / 256
            minimum = minOf(minimum, luminance)
            maximum = maxOf(maximum, luminance)
            output[index] = (red / 255f - 0.485f) / 0.229f
            output[index + pixels.size] = (green / 255f - 0.456f) / 0.224f
            output[index + 2 * pixels.size] = (blue / 255f - 0.406f) / 0.225f
        }
        if (maximum - minimum < 25) throw RecognitionFailure("image")
        return output
    }

    override fun close() {
        channel.setMethodCallHandler(null)
        active?.cancel()
        active = null
        executor.shutdown()
    }

    private class Request(val id: String) {
        @Volatile var cancelled = false
            private set
        private var options: OrtSession.RunOptions? = null

        @Synchronized fun cancel() {
            cancelled = true
            try {
                options?.setTerminate(true)
            } catch (_: ai.onnxruntime.OrtException) {
                // The worker checks cancellation between calls as well.
            }
        }

        @Synchronized fun attach(run: OrtSession.RunOptions) {
            check()
            options = run
        }

        @Synchronized fun detach() {
            options = null
        }

        fun check() {
            if (cancelled) throw RecognitionFailure("cancelled")
        }
    }

    private class RecognitionFailure(val code: String) : Exception()

    private companion object {
        const val SIZE = 384
        val PLAIN_SMILES = Regex("[A-Za-z0-9@+\\-\\[\\]()=#$%./\\\\:]{1,400}")
    }
}
