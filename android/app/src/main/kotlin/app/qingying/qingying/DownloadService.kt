package app.qingying.qingying

import android.app.*
import android.content.*
import android.os.*
import org.json.*
import java.io.*
import java.net.*
import java.util.*
import java.util.concurrent.*
import java.util.concurrent.atomic.AtomicInteger
import javax.crypto.Cipher
import javax.crypto.spec.*

class DownloadService : Service() {
    companion object {
        private const val CHANNEL = "qingying.downloads"
        private val CONTENT_RANGE_PATTERN = Regex("^bytes\\s+(\\d+)-(\\d+)/(\\d+)$", RegexOption.IGNORE_CASE)
        private val INTERNAL_KEYS = setOf("headers", "hlsPlan", "segmentDigests", "validator", "expectedTotal")
        @Volatile private var alive = false

        private fun prefs(c: Context) = c.getSharedPreferences("downloads", Context.MODE_PRIVATE)

        @Synchronized
        fun all(c: Context): JSONArray = JSONArray(prefs(c).getString("tasks", "[]"))

        @Synchronized
        private fun save(c: Context, list: JSONArray) {
            prefs(c).edit().putString("tasks", list.toString()).commit()
        }

        @Synchronized
        fun update(c: Context, id: String, action: (JSONObject) -> Unit) {
            val list = all(c)
            for (i in 0 until list.length()) {
                val item = list.getJSONObject(i)
                if (item.getString("id") == id) {
                    action(item)
                    save(c, list)
                    return
                }
            }
        }

        fun task(c: Context, id: String): JSONObject? {
            val list = all(c)
            for (i in 0 until list.length()) {
                val item = list.getJSONObject(i)
                if (item.getString("id") == id) return item
            }
            return null
        }

        fun tasks(c: Context): List<Map<String, Any>> {
            val snapshot = all(c)
            if (!alive) {
                for (i in 0 until snapshot.length()) {
                    val t = snapshot.getJSONObject(i)
                    if (t.optString("state") in listOf("queued", "downloading") &&
                        System.currentTimeMillis() - t.optLong("updated", t.optLong("created")) > 10000
                    ) {
                        update(c, t.getString("id")) { it.put("state", "paused") }
                    }
                }
            }
            val list = all(c)
            return (0 until list.length()).reversed().map { idx ->
                val j = list.getJSONObject(idx)
                j.keys().asSequence()
                    .filter { it !in INTERNAL_KEYS }
                    .associateWith { key -> j.get(key) }
            }
        }

        @Synchronized
        fun enqueue(
            c: Context,
            title: String,
            url: String,
            headers: JSONObject,
            playlist: String? = null,
            hlsPlan: String? = null,
        ) {
            val uri = URI(url)
            require(uri.scheme == "http" || uri.scheme == "https") { "仅能下载 HTTP(S) 视频地址" }
            val id = UUID.randomUUID().toString()
            val dir = File(c.getExternalFilesDir(null), "downloads/$id")
            dir.mkdirs()
            if (playlist != null) {
                require(playlist.startsWith("#EXTM3U") && playlist.trimEnd().endsWith("#EXT-X-ENDLIST"))
                File(dir, "filtered.m3u8").writeText(playlist)
            }
            val list = all(c)
            val item = JSONObject()
                .put("id", id)
                .put("title", title)
                .put("url", url)
                .put("headers", headers)
                .put("state", "queued")
                .put("bytes", 0)
                .put("total", 0)
                .put("segments", 0)
                .put("error", "")
                .put("directory", dir.absolutePath)
                .put("path", "")
                .put("created", System.currentTimeMillis())
            if (hlsPlan != null) item.put("hlsPlan", hlsPlan)
            list.put(item)
            save(c, list)
            command(c, "resume", id)
        }

        fun command(c: Context, action: String, id: String) {
            if (action == "pause") {
                update(c, id) { it.put("state", "paused") }
                return
            }
            if (action == "remove") {
                update(c, id) { it.put("state", "removed") }
                val dir = task(c, id)?.optString("directory")
                if (!dir.isNullOrEmpty()) File(dir).deleteRecursively()
                return
            }
            if (action == "resume") {
                require(task(c, id)?.optString("state") != "complete") { "任务已经完成" }
                update(c, id) {
                    it.put("state", "queued")
                        .put("error", "")
                        .put("updated", System.currentTimeMillis())
                }
                val intent = Intent(c, DownloadService::class.java).putExtra("id", id)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    c.startForegroundService(intent)
                } else {
                    c.startService(intent)
                }
            }
        }

        internal data class ContentRange(val start: Long, val end: Long, val total: Long) {
            val length: Long get() = end - start + 1
        }

        internal fun parseContentRange(header: String?): ContentRange? {
            if (header.isNullOrBlank()) return null
            val match = CONTENT_RANGE_PATTERN.matchEntire(header.trim()) ?: return null
            val start = match.groupValues[1].toLongOrNull() ?: return null
            val end = match.groupValues[2].toLongOrNull() ?: return null
            val total = match.groupValues[3].toLongOrNull() ?: return null
            if (start < 0 || end < start || total <= end) return null
            return ContentRange(start, end, total)
        }
    }

    private data class FetchedResource(val finalUrl: String, val bytes: ByteArray)

    private val executor = Executors.newSingleThreadExecutor()
    private val queued = ConcurrentHashMap.newKeySet<String>()
    private val activeFutures = ConcurrentHashMap<String, Future<*>>()
    private val pending = AtomicInteger(0)

    override fun onBind(intent: Intent?) = null

    override fun onCreate() {
        super.onCreate()
        alive = true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).createNotificationChannel(
                NotificationChannel(CHANNEL, "视频缓存", NotificationManager.IMPORTANCE_LOW),
            )
        }
        startForeground(1001, notification("正在准备缓存"))
    }

    private fun notification(text: String): Notification {
        val open = Intent(this, MainActivity::class.java)
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL)
        } else {
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("清影 · 离线缓存")
            .setContentText(text)
            .setContentIntent(pendingIntent)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .build()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val id = intent?.getStringExtra("id") ?: return START_NOT_STICKY
        if (!queued.add(id)) return START_NOT_STICKY
        pending.incrementAndGet()
        val future = executor.submit {
            try {
                process(id)
            } finally {
                activeFutures.remove(id)
                queued.remove(id)
                if (pending.decrementAndGet() <= 0) {
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    stopSelf()
                }
            }
        }
        activeFutures[id] = future
        if (future.isDone) activeFutures.remove(id)
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        val now = System.currentTimeMillis()
        val snapshot = all(this)
        for (i in 0 until snapshot.length()) {
            val item = snapshot.getJSONObject(i)
            val state = item.optString("state")
            if (state == "queued" || state == "downloading") {
                update(this, item.getString("id")) {
                    it.put("state", "paused").put("updated", now)
                }
            }
        }
        activeFutures.values.forEach { it.cancel(true) }
        activeFutures.clear()
        queued.clear()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(startId)
        stopSelf()
    }

    private fun check(id: String) {
        val s = task(this, id)?.optString("state")
        if (s == "paused" || s == "removed" || Thread.currentThread().isInterrupted) {
            throw InterruptedException("任务已暂停")
        }
    }

    private fun connect(
        url: String,
        headers: JSONObject,
        offset: Long = 0,
        ifRange: String? = null,
        allow416: Boolean = false,
    ): HttpURLConnection {
        var current = url
        repeat(6) {
            val c = URL(current).openConnection() as HttpURLConnection
            c.connectTimeout = 15000
            c.readTimeout = 15000
            c.instanceFollowRedirects = false
            headers.keys().forEach { c.setRequestProperty(it, headers.getString(it)) }
            if (offset > 0) {
                c.setRequestProperty("Range", "bytes=$offset-")
                if (!ifRange.isNullOrBlank()) {
                    c.setRequestProperty("If-Range", ifRange)
                }
            }
            val code = c.responseCode
            if (code in 300..399) {
                val next = c.getHeaderField("Location") ?: throw IOException("重定向缺少地址")
                current = URL(URL(current), next).toString()
                c.disconnect()
            } else {
                if (code !in 200..299 && !(allow416 && code == 416)) {
                    c.disconnect()
                    throw IOException("服务器返回 HTTP $code")
                }
                return c
            }
        }
        throw IOException("重定向次数过多")
    }

    private fun fetch(url: String, headers: JSONObject, max: Int): FetchedResource {
        val c = connect(url, headers)
        try {
            val finalUrl = c.url.toString()
            if (c.contentLengthLong > max) throw IOException("响应超过缓存解析上限")
            val data = c.inputStream.use { input ->
                val out = ByteArrayOutputStream()
                val b = ByteArray(8192)
                while (true) {
                    val n = input.read(b)
                    if (n < 0) break
                    if (out.size() + n > max) throw IOException("响应超过缓存解析上限")
                    out.write(b, 0, n)
                }
                out.toByteArray()
            }
            return FetchedResource(finalUrl, data)
        } finally {
            c.disconnect()
        }
    }

    private fun bytes(url: String, headers: JSONObject, max: Int): ByteArray =
        fetch(url, headers, max).bytes

    private fun responseValidator(c: HttpURLConnection): String {
        val etag = c.getHeaderField("ETag")?.trim().orEmpty()
        if (etag.isNotEmpty() && !etag.startsWith("W/", ignoreCase = true)) return etag
        return c.getHeaderField("Last-Modified")?.trim().orEmpty()
    }

    private fun process(id: String) {
        val j = task(this, id) ?: return
        if (j.optString("state") != "queued") return
        if (j.optString("hlsPlan").isNotEmpty()) {
            HlsPlanDownloader.process(this, id)
            return
        }
        update(this, id) { it.put("state", "downloading").put("updated", System.currentTimeMillis()) }
        try {
            val url = j.getString("url")
            val headers = j.getJSONObject("headers")
            val dir = File(j.getString("directory"))
            dir.mkdirs()
            val filtered = File(dir, "filtered.m3u8")
            val probe = if (filtered.exists()) null else connect(url, headers)
            val resolvedUrl = probe?.url?.toString() ?: url
            val hls = filtered.exists() ||
                URL(resolvedUrl).path.lowercase().endsWith(".m3u8") ||
                (probe?.contentType ?: "").lowercase().contains("mpegurl")
            probe?.disconnect()
            val file = if (hls) hls(id, resolvedUrl, headers, dir) else direct(id, resolvedUrl, headers, dir)
            check(id)
            update(this, id) {
                it.put("state", "complete")
                    .put("path", file.absolutePath)
                    .put("error", "")
                    .put("updated", System.currentTimeMillis())
            }
            if (filtered.exists()) filtered.delete()
        } catch (e: InterruptedException) {
            if (task(this, id)?.optString("state") != "removed") {
                update(this, id) { it.put("state", "paused").put("updated", System.currentTimeMillis()) }
            }
        } catch (e: Exception) {
            if (task(this, id)?.optString("state") != "removed") {
                update(this, id) {
                    it.put("state", "failed")
                        .put("error", e.message ?: "缓存失败")
                        .put("updated", System.currentTimeMillis())
                }
            }
        }
    }

    private fun progress(id: String, done: Long, total: Long) {
        update(this, id) {
            it.put("bytes", done)
                .put("total", total)
                .put("updated", System.currentTimeMillis())
        }
        val title = task(this, id)?.optString("title") ?: "视频"
        (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).notify(
            1001,
            notification("$title · ${done / 1024 / 1024} MB"),
        )
    }

    private fun direct(id: String, url: String, headers: JSONObject, dir: File): File {
        val partial = File(dir, "video.part")
        val savedTask = task(this, id)
        val savedValidator = savedTask?.optString("validator", "").orEmpty()
        val savedTotal = savedTask?.optLong("expectedTotal", -1L) ?: -1L
        var offset = if (partial.isFile) partial.length() else 0L
        var c = connect(
            url,
            headers,
            offset = offset,
            ifRange = savedValidator.ifBlank { null },
            allow416 = offset > 0,
        )
        try {
            var append = false
            var expectedTransferLength = -1L
            var expectedTotal = -1L

            if (offset > 0) {
                val code = c.responseCode
                var resumeValid = false
                if (code == HttpURLConnection.HTTP_PARTIAL) {
                    val range = parseContentRange(c.getHeaderField("Content-Range"))
                    val contentLength = c.contentLengthLong
                    val respValidator = responseValidator(c)
                    val validatorMatches = savedValidator.isEmpty() ||
                        respValidator.isEmpty() ||
                        respValidator == savedValidator
                    val lengthMatches = contentLength < 0 || (range != null && contentLength == range.length)
                    val totalMatches = savedTotal <= 0 || (range != null && range.total == savedTotal)
                    if (range != null && range.start == offset && lengthMatches && totalMatches && validatorMatches) {
                        resumeValid = true
                        append = true
                        expectedTransferLength = range.length
                        expectedTotal = range.total
                    }
                } else if (code == HttpURLConnection.HTTP_OK) {
                    // Server ignored Range and returned the full resource from byte 0.
                    resumeValid = true
                    append = false
                    offset = 0L
                    expectedTransferLength = c.contentLengthLong
                    expectedTotal = if (expectedTransferLength > 0) expectedTransferLength else -1L
                }
                if (!resumeValid) {
                    c.disconnect()
                    if (partial.exists()) partial.delete()
                    offset = 0L
                    update(this, id) { it.remove("validator"); it.remove("expectedTotal") }
                    c = connect(url, headers, offset = 0L)
                    expectedTransferLength = c.contentLengthLong
                    expectedTotal = if (expectedTransferLength > 0) expectedTransferLength else -1L
                }
            } else {
                expectedTransferLength = c.contentLengthLong
                expectedTotal = if (expectedTransferLength > 0) expectedTransferLength else -1L
            }

            if ((c.contentType ?: "").contains("text/html", ignoreCase = true)) {
                throw IOException("地址返回网页，无法作为视频缓存")
            }

            val validator = responseValidator(c)
            if (validator.isNotEmpty() || expectedTotal > 0) {
                update(this, id) {
                    if (validator.isNotEmpty()) it.put("validator", validator)
                    if (expectedTotal > 0) it.put("expectedTotal", expectedTotal)
                }
            }

            var done = if (append) offset else 0L
            var received = 0L
            val totalForProgress = if (expectedTotal > 0) {
                expectedTotal
            } else if (expectedTransferLength > 0) {
                done + expectedTransferLength
            } else {
                0L
            }
            var last = 0L
            c.inputStream.use { input ->
                FileOutputStream(partial, append).use { output ->
                    val b = ByteArray(65536)
                    while (true) {
                        check(id)
                        val n = input.read(b)
                        if (n < 0) break
                        output.write(b, 0, n)
                        received += n
                        done += n
                        if (System.currentTimeMillis() - last > 1000) {
                            progress(id, done, totalForProgress)
                            last = System.currentTimeMillis()
                        }
                    }
                    output.fd.sync()
                }
            }
            if (expectedTransferLength >= 0 && received != expectedTransferLength) {
                throw IOException("下载响应不完整，请重试继续缓存")
            }
            if (expectedTotal > 0 && done != expectedTotal) {
                throw IOException("缓存文件长度与服务器声明不一致，请重试")
            }
            progress(id, done, done)
            val result = File(dir, "video.mp4")
            if (result.exists()) result.delete()
            if (!partial.renameTo(result)) throw IOException("缓存文件写入失败")
            return result
        } finally {
            c.disconnect()
        }
    }

    private fun hls(id: String, initial: String, headers: JSONObject, dir: File): File {
        var playlistUrl = initial
        val filtered = File(dir, "filtered.m3u8")
        var text = if (filtered.exists()) {
            filtered.readText()
        } else {
            val fetched = fetch(playlistUrl, headers, 2 * 1024 * 1024)
            playlistUrl = fetched.finalUrl
            String(fetched.bytes, Charsets.UTF_8)
        }
        repeat(4) {
            if (text.contains("#EXT-X-STREAM-INF")) {
                val rows = text.lines()
                val variants = rows.withIndex()
                    .filter { it.value.startsWith("#EXT-X-STREAM-INF") }
                    .mapNotNull { v ->
                        val next = rows.drop(v.index + 1).firstOrNull { it.isNotBlank() && !it.startsWith("#") }
                        if (next == null) {
                            null
                        } else {
                            Pair(
                                Regex("BANDWIDTH=(\\d+)").find(v.value)?.groupValues?.get(1)?.toLongOrNull() ?: 0L,
                                URL(URL(playlistUrl), next.trim()).toString(),
                            )
                        }
                    }
                if (variants.isEmpty()) throw IOException("HLS 主列表没有播放地址")
                val targetVariant = variants.maxByOrNull { it.first }!!.second
                val fetched = fetch(targetVariant, headers, 2 * 1024 * 1024)
                playlistUrl = fetched.finalUrl
                text = String(fetched.bytes, Charsets.UTF_8)
            }
        }
        if (!text.startsWith("#EXTM3U")) throw IOException("无效 HLS 列表")
        if (!text.contains("#EXT-X-ENDLIST")) throw IOException("直播流无法缓存为完整影片")
        if (text.contains("#EXT-X-BYTERANGE")) throw IOException("暂不支持字节范围 HLS 缓存，请在线播放")
        val rows = text.lines()
        val total = rows.count { it.isNotBlank() && !it.startsWith("#") }
        var index = 0
        var sequence = Regex("#EXT-X-MEDIA-SEQUENCE:(\\d+)").find(text)?.groupValues?.get(1)?.toLong() ?: 0L
        var key: ByteArray? = null
        var iv: ByteArray? = null
        var downloaded = dir.listFiles()?.filter { it.extension == "ts" }?.sumOf { it.length() } ?: 0L
        val output = mutableListOf<String>()
        for (row in rows) {
            check(id)
            val line = row.trim()
            when {
                line.startsWith("#EXT-X-KEY") -> {
                    val method = Regex("METHOD=([^,]+)").find(line)?.groupValues?.get(1)
                    if (method == "NONE") {
                        key = null
                        iv = null
                    } else {
                        if (method != "AES-128") throw IOException("该 HLS 加密类型不支持离线缓存")
                        val keyUrl = Regex("URI=\"([^\"]+)\"").find(line)?.groupValues?.get(1)
                            ?: throw IOException("缺少 HLS 密钥地址")
                        key = bytes(URL(URL(playlistUrl), keyUrl).toString(), headers, 1024)
                        if (key!!.size != 16) throw IOException("HLS AES 密钥长度错误")
                        iv = Regex("IV=0x([0-9a-fA-F]+)").find(line)?.groupValues?.get(1)
                            ?.padStart(32, '0')
                            ?.chunked(2)
                            ?.map { it.toInt(16).toByte() }
                            ?.toByteArray()
                    }
                    output.add("#EXT-X-KEY:METHOD=NONE")
                }
                line.startsWith("#EXT-X-MAP") -> {
                    val init = Regex("URI=\"([^\"]+)\"").find(line)?.groupValues?.get(1)
                        ?: throw IOException("缺少 HLS 初始化片段")
                    if (key != null) throw IOException("暂不支持加密 fMP4 缓存")
                    val name = "init-$index.mp4"
                    File(dir, name).writeBytes(bytes(URL(URL(playlistUrl), init).toString(), headers, 32 * 1024 * 1024))
                    output.add("#EXT-X-MAP:URI=\"$name\"")
                }
                line.isBlank() || line.startsWith("#") -> output.add(line)
                else -> {
                    val name = "segment-${index.toString().padStart(6, '0')}.ts"
                    val target = File(dir, name)
                    if (!target.exists()) {
                        var data = bytes(URL(URL(playlistUrl), line).toString(), headers, 64 * 1024 * 1024)
                        check(id)
                        if (key != null) {
                            val vector = iv ?: ByteArray(16).apply {
                                var n = sequence
                                for (i in 15 downTo 0) {
                                    this[i] = (n and 255).toByte()
                                    n = n shr 8
                                }
                            }
                            val cipher = Cipher.getInstance("AES/CBC/PKCS5Padding")
                            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), IvParameterSpec(vector))
                            data = cipher.doFinal(data)
                        }
                        val partial = File(dir, "$name.part")
                        partial.writeBytes(data)
                        check(id)
                        if (!partial.renameTo(target)) throw IOException("HLS 片段写入失败")
                        downloaded += target.length()
                    }
                    index++
                    sequence++
                    update(this, id) { it.put("segments", index).put("segmentTotal", total) }
                    progress(id, downloaded, 0)
                    output.add(name)
                }
            }
        }
        val result = File(dir, "index.m3u8")
        result.writeText(output.joinToString("\n"))
        progress(id, downloaded, downloaded)
        return result
    }

    override fun onDestroy() {
        alive = false
        executor.shutdownNow()
        super.onDestroy()
    }
}
