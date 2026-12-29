package io.github.kdouble14.amber

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Log
import androidx.exifinterface.media.ExifInterface
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.File
import java.io.FileOutputStream
import java.security.DigestInputStream
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors

/**
 * amber/media 平台通道：所有和 content:// URI 打交道的原生操作都在这里。
 *
 * 设计原则（见 docs/plan.md §6.1）：
 *  - 不复制原图、不生成长期工作副本；只产出 App 私有目录里的缩略图，以及 cache 里的一次性临时文件。
 *  - 不申请全量相册权限：Photo Picker（API 33+，每次最多 100 张）或 SAF（ACTION_OPEN_DOCUMENT）。
 *    两种来源返回的 URI 都带 persistable 标志，用 takePersistableUriPermission 持久化，
 *    重启后仍可读。注意系统对每个 App 的持久授权上限是 512 条，超出会静默淘汰最旧的。
 *  - 大图用采样解码；API 28+ 走 ImageDecoder（自动应用 EXIF 方向、支持 HEIF），
 *    更旧系统走 BitmapFactory + 手动 EXIF 旋转。
 */
class AmberMediaPlugin : FlutterPlugin, ActivityAware, PluginRegistry.ActivityResultListener {

    private lateinit var channel: MethodChannel
    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var pendingPick: PendingPick? = null
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private class PendingPick(val result: MethodChannel.Result, val source: String)

    companion object {
        private const val TAG = "AmberMedia"
        private const val CHANNEL = "amber/media"
        private const val REQ_PICK = 0x5A01
        private const val READ_FLAG = Intent.FLAG_GRANT_READ_URI_PERMISSION
    }

    // ------------------------------------------------------------ lifecycle
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(::onMethodCall)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        executor.shutdown()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        activity = binding.activity
        binding.addActivityResultListener(this)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activityBinding = binding
        activity = binding.activity
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
        activity = null
    }

    override fun onDetachedFromActivity() {
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
        activity = null
        pendingPick?.result?.error("cancelled", "activity detached while picking", null)
        pendingPick = null
    }

    // ------------------------------------------------------------ dispatch
    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickImages" -> pick(
                call.argument<String>("mode") ?: "photo_picker",
                call.argument<Int>("max") ?: 100,
                result,
            )
            "probe" -> bgMap(result) { probe(Uri.parse(call.argument<String>("uri")!!)) }
            "makeThumbnail" -> decode(call, result, defaultEdge = 640)
            "decodeSampled" -> decode(call, result, defaultEdge = 2048)
            "sha256" -> bgValue(result) { sha256(Uri.parse(call.argument<String>("uri")!!)) }
            "isReadable" -> bgValue(result) { isReadable(Uri.parse(call.argument<String>("uri")!!)) }
            "releasePermission" -> {
                releasePermission(Uri.parse(call.argument<String>("uri")!!))
                result.success(null)
            }
            "persistedCount" -> result.success(persistedCount())
            else -> result.notImplemented()
        }
    }

    /** 在单线程后台执行，结果回主线程。block 抛出的异常变成 {"error": message}。 */
    private fun bgMap(result: MethodChannel.Result, block: () -> Map<String, Any?>) {
        executor.execute {
            val r = try {
                block()
            } catch (e: Exception) {
                mapOf("error" to (e.message ?: e.javaClass.simpleName))
            }
            main.post { result.success(r) }
        }
    }

    private fun bgValue(result: MethodChannel.Result, block: () -> Any?) {
        executor.execute {
            val r = try {
                block()
            } catch (e: Exception) {
                main.post { result.error("native_error", e.message, null) }
                return@execute
            }
            main.post { result.success(r) }
        }
    }

    // ------------------------------------------------------------ picking
    private fun pick(mode: String, max: Int, result: MethodChannel.Result) {
        val act = activity ?: run {
            result.error("no_activity", "not attached to an activity", null)
            return
        }
        if (pendingPick != null) {
            result.error("busy", "a picker is already open", null)
            return
        }
        val usePhotoPicker = mode == "photo_picker" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
        val intent = if (usePhotoPicker) {
            // 系统 Photo Picker：无需任何权限，不需要 Google 服务；Android 13/14 每次最多 100 张
            Intent(MediaStore.ACTION_PICK_IMAGES).apply {
                type = "image/*"
                val limit = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    MediaStore.getPickImagesMaxLimit()
                } else {
                    100
                }
                putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, max.coerceIn(2, limit))
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    // 保持用户选择的顺序
                    putExtra(MediaStore.EXTRA_PICK_IMAGES_IN_ORDER, true)
                    putExtra(MediaStore.EXTRA_PICK_IMAGES_LAUNCH_TAB, MediaStore.PICK_IMAGES_TAB_IMAGES)
                }
            }
        } else {
            // SAF：DocumentsUI / 文件选择器，同样可以持久化读权限
            Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "image/*"
                putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*"))
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                addFlags(READ_FLAG or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
            }
        }
        pendingPick = PendingPick(result, if (usePhotoPicker) "photo_picker" else "saf")
        try {
            act.startActivityForResult(intent, REQ_PICK)
        } catch (e: Exception) {
            pendingPick = null
            result.error("picker_failed", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ_PICK) return false
        val state = pendingPick ?: return true
        pendingPick = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            state.result.success(emptyList<Map<String, Any?>>())
            return true
        }
        // 单选时 data.data 有值；多选时只在 clipData 里。两者都要看，去重保序
        val uris = LinkedHashSet<Uri>()
        data.data?.let { uris.add(it) }
        data.clipData?.let { cd -> for (i in 0 until cd.itemCount) uris.add(cd.getItemAt(i).uri) }
        val cr = activity?.contentResolver
        val out = ArrayList<Map<String, Any?>>(uris.size)
        for (u in uris) {
            // Photo Picker 与 SAF 的结果 Intent 都带 persistable 标志，这里统一持久化
            val persistable = try {
                cr?.takePersistableUriPermission(u, READ_FLAG)
                true
            } catch (e: SecurityException) {
                Log.w(TAG, "not persistable: $u")
                false
            }
            val meta = cr?.let { queryMeta(it, u) }
            out.add(
                mapOf(
                    "uri" to u.toString(),
                    "source" to state.source,
                    "name" to meta?.first,
                    "mime" to cr?.getType(u),
                    "size" to meta?.second,
                    "persistable" to persistable,
                ),
            )
        }
        state.result.success(out)
        return true
    }

    private fun queryMeta(cr: ContentResolver, uri: Uri): Pair<String?, Int?>? {
        return try {
            cr.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
                if (!c.moveToFirst()) return null
                val name = c.getColumnIndex(OpenableColumns.DISPLAY_NAME).takeIf { it >= 0 }?.let { c.getString(it) }
                val size = c.getColumnIndex(OpenableColumns.SIZE).takeIf { it >= 0 }?.let { if (c.isNull(it)) null else c.getLong(it).toInt() }
                name to size
            }
        } catch (e: Exception) {
            null
        }
    }

    /** picker URI 支持的列里有 datetaken；SAF 文档没有，会抛异常 → null。 */
    private fun queryDateTaken(cr: ContentResolver, uri: Uri): Long? {
        return try {
            cr.query(uri, arrayOf(MediaStore.MediaColumns.DATE_TAKEN), null, null, null)?.use { c ->
                if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else null
            }
        } catch (e: Exception) {
            null
        }
    }

    private fun releasePermission(uri: Uri) {
        val cr = activity?.contentResolver ?: return
        try {
            cr.releasePersistableUriPermission(uri, READ_FLAG)
        } catch (e: SecurityException) {
            // 没有对应的持久权限，忽略
        }
    }

    private fun persistedCount(): Int = activity?.contentResolver?.persistedUriPermissions?.size ?: 0

    // ------------------------------------------------------------ probing
    private fun err(msg: String): Map<String, Any?> = mapOf("error" to msg)

    private fun probe(uri: Uri): Map<String, Any?> {
        val cr = activity?.contentResolver ?: return err("no activity")
        try {
            var width: Int? = null
            var height: Int? = null
            var mime: String? = cr.getType(uri)
            val opened = cr.openInputStream(uri) ?: return err("cannot open uri")
            opened.use { ins ->
                val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeStream(ins, null, opts)
                if (opts.outWidth > 0 && opts.outHeight > 0) {
                    width = opts.outWidth
                    height = opts.outHeight
                }
                mime = opts.outMimeType ?: mime
            }
            if (width == null || height == null) {
                return err("unsupported or corrupt image")
            }
            // 拍摄时间：优先 MediaStore 的 datetaken（picker URI 可查），其次 EXIF DateTimeOriginal
            val exif = readExif(uri)
            val taken = queryDateTaken(cr, uri)?.takeIf { it > 0 } ?: exif?.let { parseExifTime(it) }
            val size = queryMeta(cr, uri)?.second ?: try {
                cr.openAssetFileDescriptor(uri, "r")?.use { it.length.toInt() }
            } catch (e: Exception) {
                null
            }
            return mapOf(
                "width" to width,
                "height" to height,
                "mime" to mime,
                "size" to size,
                "takenAtMs" to taken,
                "orientation" to (exif?.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL) ?: 1),
                "error" to null,
            )
        } catch (e: SecurityException) {
            return err("permission revoked for this uri")
        } catch (e: Exception) {
            return err(e.message ?: "probe failed")
        }
    }

    /** 优先 FileDescriptor（JPEG/PNG/WebP/HEIC…），失败再用 InputStream。 */
    private fun readExif(uri: Uri): ExifInterface? {
        val cr = activity?.contentResolver ?: return null
        return try {
            cr.openFileDescriptor(uri, "r")?.use { pfd -> ExifInterface(pfd.fileDescriptor) }
        } catch (e: Exception) {
            try {
                cr.openInputStream(uri)?.use { ExifInterface(it) }
            } catch (e2: Exception) {
                null
            }
        }
    }

    private fun parseExifTime(exif: ExifInterface): Long? {
        val s = exif.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL)
            ?: exif.getAttribute(ExifInterface.TAG_DATETIME)
            ?: return null
        return try {
            val fmt = SimpleDateFormat("yyyy:MM:dd HH:mm:ss", Locale.US)
            fmt.timeZone = java.util.TimeZone.getDefault()
            fmt.parse(s)?.time
        } catch (e: Exception) {
            null
        }
    }

    // ------------------------------------------------------------ decoding
    private fun decode(call: MethodCall, result: MethodChannel.Result, defaultEdge: Int) {
        val uri = Uri.parse(call.argument<String>("uri")!!)
        val outPath = call.argument<String>("outPath")!!
        val maxEdge = (call.argument<Int>("maxEdge") ?: defaultEdge).coerceIn(64, 4096)
        val quality = (call.argument<Int>("quality") ?: 85).coerceIn(40, 100)
        bgMap(result) { decodeTo(uri, File(outPath), maxEdge, quality) }
    }

    private fun decodeTo(uri: Uri, out: File, maxEdge: Int, quality: Int): Map<String, Any?> {
        val cr = activity?.contentResolver ?: return err("no activity")
        var decoded: Bitmap? = null
        var scaled: Bitmap? = null
        try {
            val bitmap: Bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                // ImageDecoder：自动应用 EXIF 方向，支持 HEIF / WebP / PNG / GIF（取首帧）
                val source = ImageDecoder.createSource(cr, uri)
                ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                    val longest = maxOf(info.size.width, info.size.height)
                    if (longest > maxEdge) {
                        val scale = maxEdge.toFloat() / longest
                        decoder.setTargetSize(
                            (info.size.width * scale).toInt().coerceAtLeast(1),
                            (info.size.height * scale).toInt().coerceAtLeast(1),
                        )
                    }
                    // decodeBitmap 默认返回软件位图（ImageDecoder.Allocator 在 API 36 已移除，不要再引用）
                }
            } else {
                val raw = decodeSampledBitmap(cr, uri, maxEdge) ?: return err("unsupported image format (HEIC needs Android 9+)")
                val orientation = readExif(uri)?.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
                    ?: ExifInterface.ORIENTATION_NORMAL
                applyOrientation(raw, orientation)
            }
            decoded = bitmap
            val s = scaleDown(bitmap, maxEdge)
            scaled = s
            out.parentFile?.mkdirs()
            FileOutputStream(out).use { fos -> s.compress(Bitmap.CompressFormat.JPEG, quality, fos) }
            return mapOf("width" to s.width, "height" to s.height, "error" to null)
        } catch (e: SecurityException) {
            return err("permission revoked for this uri")
        } catch (e: ImageDecoder.DecodeException) {
            return err(e.message ?: "cannot decode image")
        } catch (e: Exception) {
            return err(e.message ?: "decode failed")
        } finally {
            if (scaled !== decoded) scaled?.recycle()
            decoded?.recycle()
        }
    }

    /** API < 28：BitmapFactory 采样到刚好 ≥ maxEdge（不处理 EXIF）。 */
    private fun decodeSampledBitmap(cr: ContentResolver, uri: Uri, maxEdge: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        cr.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) } ?: return null
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= maxEdge) sample *= 2
        val opts = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        return cr.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, opts) }
    }

    private fun applyOrientation(src: Bitmap, orientation: Int): Bitmap {
        val m = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> m.setRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> m.setRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> m.setRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> m.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> m.setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                m.setRotate(90f)
                m.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                m.setRotate(-90f)
                m.postScale(-1f, 1f)
            }
            else -> return src
        }
        val out = Bitmap.createBitmap(src, 0, 0, src.width, src.height, m, true)
        if (out !== src) src.recycle()
        return out
    }

    private fun scaleDown(src: Bitmap, maxEdge: Int): Bitmap {
        val longest = maxOf(src.width, src.height)
        if (longest <= maxEdge) return src
        val scale = maxEdge.toFloat() / longest
        return Bitmap.createScaledBitmap(
            src,
            (src.width * scale).toInt().coerceAtLeast(1),
            (src.height * scale).toInt().coerceAtLeast(1),
            true,
        )
    }

    // ------------------------------------------------------------ hashing
    private fun sha256(uri: Uri): String? {
        val cr = activity?.contentResolver ?: return null
        return try {
            val md = MessageDigest.getInstance("SHA-256")
            val opened = cr.openInputStream(uri) ?: return null
            opened.use { ins ->
                val dis = DigestInputStream(ins, md)
                val buf = ByteArray(1 shl 20)
                while (dis.read(buf) != -1) {
                    // DigestInputStream.read 内部更新摘要
                }
            }
            md.digest().joinToString("") { "%02x".format(it) }
        } catch (e: Exception) {
            null
        }
    }

    private fun isReadable(uri: Uri): Boolean {
        val cr = activity?.contentResolver ?: return false
        return try {
            cr.openInputStream(uri)?.use { it.read() } != null
        } catch (e: Exception) {
            false
        }
    }
}
