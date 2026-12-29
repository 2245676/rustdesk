package com.carriez.flutter_hbb

import android.graphics.ImageFormat
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo.CodecCapabilities
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import android.util.Log
import androidx.annotation.Keep
import ffi.FFI
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer

internal class AndroidVideoDecoder private constructor(
    private var codec: MediaCodec?,
    private val mime: String,
    private val width: Int,
    private val height: Int
) {
    companion object {
        private const val TAG = "XNVideoDecoder"

        fun create(hevc: Boolean, width: Int, height: Int): AndroidVideoDecoder? {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
            val mime = if (hevc) MediaFormat.MIMETYPE_VIDEO_HEVC else MediaFormat.MIMETYPE_VIDEO_AVC
            try {
                val candidates = MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.filter {
                    if (it.isEncoder || !it.isHardwareAccelerated || mime !in it.supportedTypes ||
                        it.name.contains("secure", ignoreCase = true)) return@filter false
                    val caps = it.getCapabilitiesForType(mime)
                    caps.isFeatureSupported(CodecCapabilities.FEATURE_LowLatency) &&
                        !caps.isFeatureRequired(CodecCapabilities.FEATURE_SecurePlayback) &&
                        !caps.isFeatureRequired(CodecCapabilities.FEATURE_TunneledPlayback) &&
                        CodecCapabilities.COLOR_FormatYUV420Flexible in caps.colorFormats &&
                        caps.videoCapabilities?.isSizeSupported(width, height) == true
                }
                val selected = candidates.firstOrNull { it.name.contains("low_latency", true) }
                    ?: candidates.firstOrNull()
                if (selected != null) {
                    val codec = MediaCodec.createByCodecName(selected.name)
                    return AndroidVideoDecoder(codec, mime, width, height)
                }
                Log.i(TAG, "No compatible low-latency decoder for $mime")
            } catch (e: Exception) {
                Log.w(TAG, "Decoder creation failed for $mime: ${e.javaClass.simpleName}")
            }
            return null
        }
    }

    private val info = MediaCodec.BufferInfo()
    private var ptsUs = 0L

    // The first Annex B key frame also carries the parameter sets. MediaCodec
    // submits csd-* at start, so only queue the remaining access unit afterward.
    private fun configure(codec: MediaCodec, data: ByteArray): Int {
        val hevc = mime == MediaFormat.MIMETYPE_VIDEO_HEVC
        val format = MediaFormat.createVideoFormat(mime, width, height)
        format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
        format.setInteger(MediaFormat.KEY_COLOR_FORMAT, CodecCapabilities.COLOR_FormatYUV420Flexible)
        val csd = ByteArrayOutputStream()
        var expected = if (hevc) 32 else 7
        val last = if (hevc) 34 else 8
        var start = -1
        for (i in 2 until minOf(data.size - 1, 65536)) {
            if (data[i].toInt() != 1 || data[i - 1].toInt() != 0 || data[i - 2].toInt() != 0) continue
            val prefix = if (i >= 3 && data[i - 3].toInt() == 0) i - 3 else i - 2
            if (start >= 0) {
                val header = data[start].toInt()
                val type = if (hevc) (header ushr 1) and 63 else header and 31
                if (type == expected) {
                    csd.write(byteArrayOf(0, 0, 0, 1))
                    csd.write(data, start, prefix - start)
                    if (!hevc || type == last) {
                        val key = if (hevc || type == 7) "csd-0" else "csd-1"
                        format.setByteBuffer(key, ByteBuffer.wrap(csd.toByteArray()))
                        csd.reset()
                    }
                    if (expected == last) {
                        codec.configure(format, null, null, 0)
                        codec.start()
                        return prefix
                    }
                    expected++
                }
            }
            start = i + 1
        }
        throw DecodeFailure("missing parameter sets")
    }

    @Keep
    fun decode(data: ByteArray, output: ByteBuffer?): Boolean {
        val decoder = codec ?: return false
        val warmup = ptsUs == 0L
        try {
            if (warmup != (output == null)) throw DecodeFailure("invalid warmup")
            val deadline = System.nanoTime() + if (warmup) 150_000_000L else 55_000_000L
            fun remainingUs(): Long {
                val us = (deadline - System.nanoTime()) / 1000L
                if (us <= 0) throw DecodeFailure("deadline")
                return us
            }
            val offset = if (warmup) configure(decoder, data) else 0
            val index = decoder.dequeueInputBuffer(remainingUs())
            if (index < 0) throw DecodeFailure("input timeout")
            val input = decoder.getInputBuffer(index) ?: throw DecodeFailure("missing input")
            input.put(data, offset, data.size - offset)
            ptsUs += 33_333L
            decoder.queueInputBuffer(index, 0, data.size - offset, ptsUs, 0)
            while (true) {
                val out = decoder.dequeueOutputBuffer(info, remainingUs())
                if (out == MediaCodec.INFO_TRY_AGAIN_LATER) throw DecodeFailure("output timeout")
                if (out < 0) continue
                try {
                    if (info.presentationTimeUs != ptsUs) throw DecodeFailure("out-of-order frame")
                    val image = decoder.getOutputImage(out) ?: throw DecodeFailure("missing output")
                    image.use { convert(it, output) }
                } finally {
                    decoder.releaseOutputBuffer(out, false)
                }
                if (warmup) Log.i(TAG, "Low-latency decoder ready: ${decoder.name} $mime ${width}x$height")
                return true
            }
        } catch (e: Exception) {
            val reason = (e as? DecodeFailure)?.reason ?: e.javaClass.simpleName
            Log.w(TAG, "Decoder fallback for $mime: $reason (warmup=$warmup)")
            close()
            return false
        }
    }

    private fun convert(image: Image, output: ByteBuffer?) {
        val crop = image.cropRect
        if (image.format != ImageFormat.YUV_420_888 || crop.width() != width ||
            crop.height() != height || crop.left < 0 || crop.top < 0 ||
            crop.left % 2 != 0 || crop.top % 2 != 0 || crop.right > image.width ||
            crop.bottom > image.height) throw DecodeFailure("unsupported size or crop")
        val (y, u, v) = image.planes
        if (y.pixelStride != 1 || u.pixelStride !in 1..2 || v.pixelStride != u.pixelStride) {
            throw DecodeFailure("unsupported pixel layout")
        }
        fun plane(p: Image.Plane, scale: Int): ByteBuffer {
            val buf = p.buffer
            val row = p.rowStride.toLong()
            val pixel = p.pixelStride.toLong()
            val offset = crop.top / scale * row + crop.left / scale * pixel
            val last = (crop.bottom - 1) / scale * row + (crop.right - 1) / scale * pixel
            if (!buf.isDirect || row <= 0 || last >= buf.remaining()) throw DecodeFailure("invalid plane")
            buf.position(buf.position() + offset.toInt())
            return buf.slice()
        }
        val luma = plane(y, 1)
        val cb = plane(u, 2)
        val cr = plane(v, 2)
        if (output != null && !FFI.android420ToArgb(
                luma, cb, cr, output, y.rowStride, u.rowStride, v.rowStride,
                u.pixelStride, width, height
            )) throw DecodeFailure("conversion failed")
    }

    @Keep
    fun close() {
        val decoder = codec ?: return
        codec = null
        try {
            decoder.release()
        } catch (e: Exception) {
            Log.w(TAG, "Decoder release failed: ${e.javaClass.simpleName}")
        }
    }

    private class DecodeFailure(val reason: String) : Exception()
}
