package app.qingying.qingying

import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Executes the versioned HLS plan produced by the shared Dart manifest model. */
object HlsPlanDownloader {
    private const val MAX_SEGMENT_BYTES = 64 * 1024 * 1024

    fun process(service: DownloadService, id: String) {
        DownloadService.update(service, id) { it.put("state", "downloading") }
        try {
            val task = DownloadService.task(service, id) ?: return
            val plan = JSONObject(task.getString("hlsPlan"))
            val playlist = plan.getJSONObject("playlist")
            require(playlist.optBoolean("endList")) { "仅支持已结束的点播 HLS 缓存" }
            val unsupported = playlist.optJSONArray("unsupportedTags")
            if (unsupported != null && unsupported.length() > 0) {
                throw IOException("暂不支持此 HLS 标签：${unsupported.join(", ")}")
            }
            val segments = playlist.getJSONArray("segments")
            val directory = File(task.getString("directory"))
            directory.mkdirs()
            val headers = task.optJSONObject("headers") ?: JSONObject()
            val digests = task.optJSONObject("segmentDigests") ?: JSONObject()
            val names = ArrayList<String>(segments.length())
            var bytesDone = 0L
            for (index in 0 until segments.length()) {
                check(service, id)
                val segment = segments.getJSONObject(index)
                if (segment.optJSONObject("initSegment") != null) {
                    throw IOException("暂不支持带初始化分片的 HLS 缓存")
                }
                if (segment.optBoolean("gap")) {
                    throw IOException("HLS 清单包含不可下载的 GAP 分片")
                }
                val name = segmentName(index, segment.getString("uri"))
                val target = File(directory, name)
                val expected = digests.optString(index.toString(), "")
                if (!reusable(target, expected, segment.optJSONObject("byteRange"))) {
                    if (target.exists()) target.delete()
                    val data = downloadSegment(segment, headers)
                    val partial = File(directory, "$name.part")
                    FileOutputStream(partial).use { it.write(data); it.fd.sync() }
                    if (target.exists()) target.delete()
                    if (!partial.renameTo(target)) throw IOException("HLS 片段写入失败")
                    digests.put(index.toString(), sha256(data))
                }
                bytesDone += target.length()
                names += name
                DownloadService.update(service, id) {
                    it.put("segmentDigests", digests)
                        .put("segments", index + 1)
                        .put("segmentTotal", segments.length())
                        .put("bytes", bytesDone)
                        .put("updated", System.currentTimeMillis())
                }
            }
            val indexFile = File(directory, "index.m3u8")
            indexFile.writeText(renderPlaylist(playlist, segments, names))
            check(service, id)
            DownloadService.update(service, id) {
                it.put("state", "complete")
                    .put("path", indexFile.absolutePath)
                    .put("total", bytesDone)
                    .put("bytes", bytesDone)
                    .put("error", "")
            }
        } catch (_: InterruptedException) {
            if (DownloadService.task(service, id)?.optString("state") != "removed") {
                DownloadService.update(service, id) { it.put("state", "paused") }
            }
        } catch (error: Exception) {
            if (DownloadService.task(service, id)?.optString("state") != "removed") {
                DownloadService.update(service, id) {
                    it.put("state", "failed").put("error", error.message ?: "缓存失败")
                }
            }
        }
    }

    private fun check(service: DownloadService, id: String) {
        val state = DownloadService.task(service, id)?.optString("state")
        if (state == "paused" || state == "removed" || Thread.currentThread().isInterrupted) {
            throw InterruptedException("任务已暂停")
        }
    }

    private fun downloadSegment(segment: JSONObject, headers: JSONObject): ByteArray {
        val range = segment.optJSONObject("byteRange")
        val connection = connect(segment.getString("uri"), headers, range)
        var data: ByteArray
        try {
            val status = connection.responseCode
            if (status !in 200..299) throw IOException("HLS 分片返回 HTTP $status")
            if (range != null && status != HttpURLConnection.HTTP_PARTIAL) {
                throw IOException("HLS 字节范围响应不是 206")
            }
            data = readAll(connection, MAX_SEGMENT_BYTES)
            if (range != null && data.size != range.getInt("length")) {
                throw IOException("HLS 字节范围响应不完整")
            }
        } finally {
            connection.disconnect()
        }
        val key = segment.optJSONObject("key")
        if (key == null || key.optString("method", "NONE") == "NONE") return data
        if (key.optString("method") != "AES-128") throw IOException("不支持此 HLS 加密类型")
        val keyUri = key.optString("uri")
        if (keyUri.isEmpty()) throw IOException("缺少 HLS 密钥地址")
        val keyConnection = connect(keyUri, headers, null)
        val keyBytes = try {
            if (keyConnection.responseCode !in 200..299) {
                throw IOException("HLS 密钥返回 HTTP ${keyConnection.responseCode}")
            }
            readAll(keyConnection, 1024)
        } finally {
            keyConnection.disconnect()
        }
        if (keyBytes.size != 16) throw IOException("HLS AES-128 密钥长度错误")
        val ivText = if (key.isNull("iv")) "" else key.optString("iv", "")
        val iv = if (ivText.isEmpty()) {
            implicitIv(segment.getLong("sequence"))
        } else {
            Base64.decode(ivText, Base64.DEFAULT)
        }
        val cipher = Cipher.getInstance("AES/CBC/PKCS5Padding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(keyBytes, "AES"), IvParameterSpec(iv))
        return cipher.doFinal(data)
    }

    private fun connect(url: String, headers: JSONObject, range: JSONObject?): HttpURLConnection {
        var current = url
        repeat(6) {
            val connection = URL(current).openConnection() as HttpURLConnection
            connection.connectTimeout = 15_000
            connection.readTimeout = 15_000
            connection.instanceFollowRedirects = false
            headers.keys().forEach { key -> connection.setRequestProperty(key, headers.getString(key)) }
            if (range != null) {
                val start = range.getInt("start")
                val end = start + range.getInt("length") - 1
                connection.setRequestProperty("Range", "bytes=$start-$end")
            }
            val status = connection.responseCode
            if (status in 300..399) {
                val location = connection.getHeaderField("Location") ?: throw IOException("重定向缺少地址")
                current = URL(URL(current), location).toString()
                connection.disconnect()
            } else {
                return connection
            }
        }
        throw IOException("重定向次数过多")
    }

    private fun readAll(connection: HttpURLConnection, maxBytes: Int): ByteArray {
        if (connection.contentLengthLong > maxBytes) throw IOException("响应超过缓存上限")
        return connection.inputStream.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                if (output.size() + count > maxBytes) throw IOException("响应超过缓存上限")
                output.write(buffer, 0, count)
            }
            output.toByteArray()
        }
    }

    private fun reusable(file: File, expected: String, range: JSONObject?): Boolean {
        if (!file.isFile || file.length() == 0L) return false
        if (expected.isEmpty()) return true
        return sha256(file.readBytes()) == expected
    }

    private fun renderPlaylist(playlist: JSONObject, segments: JSONArray, names: List<String>): String {
        val lines = mutableListOf(
            "#EXTM3U",
            "#EXT-X-VERSION:${playlist.optInt("version", 3)}",
            "#EXT-X-TARGETDURATION:${kotlin.math.ceil(playlist.optInt("targetDurationMs", 0) / 1000.0).toInt()}",
            "#EXT-X-MEDIA-SEQUENCE:${playlist.optInt("mediaSequence", 0)}",
        )
        var keyWritten = false
        for (index in 0 until segments.length()) {
            val segment = segments.getJSONObject(index)
            if (segment.optBoolean("discontinuity")) lines += "#EXT-X-DISCONTINUITY"
            val key = segment.optJSONObject("key")
            if (key != null && key.optString("method") != "NONE" && !keyWritten) {
                lines += "#EXT-X-KEY:METHOD=NONE"
                keyWritten = true
            }
            lines += "#EXTINF:${segment.optInt("durationMs", 0) / 1000.0},"
            lines += names[index]
        }
        if (playlist.optBoolean("endList")) lines += "#EXT-X-ENDLIST"
        return lines.joinToString("\n") + "\n"
    }

    private fun segmentName(index: Int, uri: String): String =
        if (uri.substringBefore('?').lowercase().endsWith(".m4s")) "$index.m4s" else "$index.ts"

    private fun implicitIv(sequence: Long): ByteArray {
        val result = ByteArray(16)
        var value = sequence
        for (index in 15 downTo 0) {
            result[index] = (value and 0xff).toByte()
            value = value shr 8
        }
        return result
    }

    private fun sha256(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
}
