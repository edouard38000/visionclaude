package com.claudevision.android.glasses

import android.graphics.Bitmap
import kotlinx.coroutines.flow.StateFlow

/** Glasses (GLOSSARY): a camera wearable, or the phone's own camera, behind one interface. */
interface Glasses {
    val id: String
    val name: String
    /** The channel server's `source` for this camera's Frames: "iphone" (the phone) or "rayban". */
    val channelSource: String
    val isWearable: Boolean
    val status: StateFlow<String>

    suspend fun start()
    fun stop()

    /** One picture, upright, for a Look. */
    suspend fun look(): Bitmap
}

class GlassesException(message: String) : Exception(message)
