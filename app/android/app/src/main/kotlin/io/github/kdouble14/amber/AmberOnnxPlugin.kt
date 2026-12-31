package io.github.kdouble14.amber

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import ai.onnxruntime.TensorInfo
import android.os.Debug
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import java.io.File
import java.nio.LongBuffer
import java.util.concurrent.Executors

/**
 * M4 离线语义 spike：在手机上跑 Chinese-CLIP 文字塔（ONNX）。
 *
 * 通道 `amber/onnx`：
 *   loadModel {path}                      → {loadMs, sizeBytes, dim}
 *   embedText {inputIds: [int], mask: [int]} → [float × dim]（未归一化）
 *   status                                → {loaded, path, loadMs}
 *   unload
 *
 * 模型由 Dart 侧从 files/models/ 取；推理在单线程池里跑，结果回主线程。
 */
class AmberOnnxPlugin : MethodCallHandler {
    private lateinit var channel: MethodChannel
    private val env: OrtEnvironment = OrtEnvironment.getEnvironment()
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var session: OrtSession? = null
    private var loadedPath: String? = null
    private var loadMs = 0L

    fun attach(flutterEngine: FlutterEngine) {
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "amber/onnx")
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "loadModel" -> executor.execute {
                try {
                    result_main(result) { load(call.argument<String>("path")!!) }
                } catch (e: Exception) {
                    result_main(result) { throw e }
                }
            }
            "embedText" -> executor.execute {
                try {
                    val ids = (call.argument<List<Any?>>("inputIds")!!).map { (it as Number).toLong() }
                    val mask = (call.argument<List<Any?>>("mask")!!).map { (it as Number).toLong() }
                    result_main(result) { embed(ids, mask) }
                } catch (e: Exception) {
                    result_main(result) { throw e }
                }
            }
            "status" -> result.success(mapOf("loaded" to (session != null), "path" to loadedPath, "loadMs" to loadMs))
            "memory" -> result.success(memoryInfo())
            "unload" -> executor.execute { result_main(result) { unload(); null } }
            else -> result.notImplemented()
        }
    }

    /** 进程内存（PSS），给设置页展示"加载模型后多占了多少"。 */
    private fun memoryInfo(): Map<String, Any> {
        val mi = Debug.MemoryInfo()
        Debug.getMemoryInfo(mi)
        return mapOf("totalPssKb" to mi.totalPss, "nativePssKb" to mi.nativePss, "dalvikPssKb" to mi.dalvikPss)
    }

    private fun <T> result_main(result: MethodChannel.Result, block: () -> T) {
        try {
            val v = block()
            main.post { result.success(v) }
        } catch (e: Throwable) {
            main.post { result.error("onnx", e.message ?: e.toString(), null) }
        }
    }

    private fun load(path: String): Map<String, Any> {
        unload()
        val f = File(path)
        require(f.isFile) { "模型文件不存在：$path" }
        val t0 = System.nanoTime()
        val opts = OrtSession.SessionOptions()
        // 查询都很短（< 40 token），单查询不需要多线程；线程多了反而和 YoLO/OCR 抢核
        opts.setIntraOpNumThreads(2)
        opts.setInterOpNumThreads(1)
        // 不用 ALL：LAYOUT 级会把常量 MatMul 权重预打包一份（fp32 部分内存翻倍）；单条查询本来就只要十几毫秒
        opts.setOptimizationLevel(OrtSession.SessionOptions.OptLevel.EXTENDED_OPT)
        session = env.createSession(f.absolutePath, opts)
        loadMs = (System.nanoTime() - t0) / 1_000_000
        loadedPath = f.absolutePath
        val s = session!!
        val outName = s.outputNames.first()
        // 输出形状 [batch, 512]；batch 是动态的（-1），取最后一维
        val info = s.outputInfo[outName]?.info
        val dim = (info as? TensorInfo)?.shape?.lastOrNull() ?: 0L
        return mapOf("loadMs" to loadMs, "sizeBytes" to f.length(), "dim" to dim)
    }

    private fun unload() {
        session?.close()
        session = null
        loadedPath = null
    }

    private fun embed(ids: List<Long>, mask: List<Long>): FloatArray {
        val s = session ?: throw IllegalStateException("模型未加载")
        val shape = longArrayOf(1, ids.size.toLong())
        val inputIds = OnnxTensor.createTensor(env, LongBuffer.wrap(ids.toLongArray()), shape)
        val attentionMask = OnnxTensor.createTensor(env, LongBuffer.wrap(mask.toLongArray()), shape)
        try {
            val out = s.run(mapOf("input_ids" to inputIds, "attention_mask" to attentionMask))
            try {
                val buf = (out.get(0) as OnnxTensor).floatBuffer
                val arr = FloatArray(buf.remaining())
                buf.get(arr)
                return arr
            } finally {
                out.close()
            }
        } finally {
            inputIds.close()
            attentionMask.close()
        }
    }
}
