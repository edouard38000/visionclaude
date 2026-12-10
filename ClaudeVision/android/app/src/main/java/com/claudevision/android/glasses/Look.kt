package com.claudevision.android.glasses

import android.graphics.Bitmap
import com.claudevision.android.core.FramePrep
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream

/** A picture ready for Claude: a JPEG after Frame prep, and its channel source. */
class Frame(val jpeg: ByteArray, val source: String)

/** Look: one picture from the active glasses through Frame prep, whatever the brand. */
object Look {
    suspend fun frame(glasses: Glasses, longEdge: Int, jpegQuality: Double): Frame {
        val picture = glasses.look()
        val jpeg = withContext(Dispatchers.Default) { encode(picture, longEdge, jpegQuality) }
        return Frame(jpeg, glasses.channelSource)
    }

    /** Resizes to the long edge (aspect kept, never upscaled, filtered) and encodes as JPEG. */
    fun encode(picture: Bitmap, longEdge: Int, jpegQuality: Double): ByteArray {
        val size = FramePrep.targetSize(picture.width, picture.height, longEdge)
        val scaled = if (size.width == picture.width && size.height == picture.height) picture
        else Bitmap.createScaledBitmap(picture, size.width, size.height, true)
        return ByteArrayOutputStream().use { out ->
            scaled.compress(Bitmap.CompressFormat.JPEG, FramePrep.jpegQuality(jpegQuality), out)
            out.toByteArray()
        }
    }
}
