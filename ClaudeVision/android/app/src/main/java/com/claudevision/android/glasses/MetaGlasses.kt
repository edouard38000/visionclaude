package com.claudevision.android.glasses

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import androidx.exifinterface.media.ExifInterface
import com.meta.wearable.dat.camera.Stream
import com.meta.wearable.dat.camera.addCamera
import com.meta.wearable.dat.camera.types.PhotoData
import com.meta.wearable.dat.camera.types.StreamConfiguration
import com.meta.wearable.dat.camera.types.VideoQuality
import com.meta.wearable.dat.core.Wearables
import com.meta.wearable.dat.core.selectors.AutoDeviceSelector
import com.meta.wearable.dat.core.session.DeviceSession
import com.meta.wearable.dat.core.session.DeviceSessionState
import com.meta.wearable.dat.core.types.Permission
import com.meta.wearable.dat.core.types.PermissionStatus
import com.meta.wearable.dat.core.types.RegistrationState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.ByteArrayInputStream

/**
 * Meta Ray-Ban glasses through Meta's Wearables Device Access Toolkit for Android
 * (com.meta.wearable:mwdat-*, Maven Central), as the iOS Meta adapter uses DAT 1.1:
 * register once in the Meta AI app, then a DeviceSession with a camera Stream; a
 * Look is one capturePhoto(). The glasses' mic and speaker are the phone's
 * Bluetooth headset route (GlassesAudioRoute), like the iOS audio route.
 */
class MetaGlasses(private val context: Context) : Glasses {
    override val id = "meta"
    override val name = "Meta Ray-Ban"
    override val channelSource = "rayban"
    override val isWearable = true
    private val _status = MutableStateFlow("Not connected")
    override val status: StateFlow<String> = _status

    /** Set by the activity: asks the Meta AI app for a glasses permission. */
    var requestPermission: (suspend (Permission) -> PermissionStatus)? = null

    private var initialized = false
    private var session: DeviceSession? = null
    private var stream: Stream? = null

    /** Starts the toolkit; needs BLUETOOTH_CONNECT granted first. */
    fun initialize(): Boolean {
        if (initialized) return true
        Wearables.initialize(context.applicationContext)
            .onSuccess { initialized = true }
            .onFailure { error, _ -> _status.value = "Meta toolkit: $error" }
        return initialized
    }

    val registrationState: StateFlow<RegistrationState>? get() = if (initialize()) Wearables.registrationState else null

    /** Opens the Meta AI app to let VisionClaude use the glasses. */
    fun register(activity: Activity) {
        if (initialize()) Wearables.startRegistration(activity)
    }

    fun unregister(activity: Activity) {
        if (initialize()) Wearables.startUnregistration(activity)
    }

    override suspend fun start() {
        if (stream != null) return
        if (!initialize()) throw GlassesException(_status.value)
        if (Wearables.registrationState.value != RegistrationState.REGISTERED) {
            throw GlassesException("Connect the glasses in Settings first (Meta AI app)")
        }
        ensureCameraPermission()

        _status.value = "Connecting…"
        val created = Wearables.createSession(AutoDeviceSelector()).getOrThrow()
        session = created
        created.start()
        val started = withTimeoutOrNull(START_TIMEOUT_MS) {
            created.state.first { it == DeviceSessionState.STARTED || it == DeviceSessionState.STOPPED }
        }
        if (started != DeviceSessionState.STARTED) {
            stop()
            throw GlassesException("The glasses did not answer: are they on and connected to the Meta AI app?")
        }
        val camera = created.addCamera(
            StreamConfiguration(videoQuality = VideoQuality.MEDIUM, frameRate = FRAME_RATE),
        ).getOrThrow()
        camera.stream.start().getOrThrow()
        stream = camera.stream
        _status.value = "Connected"
    }

    private suspend fun ensureCameraPermission() {
        val status = Wearables.checkPermissionStatus(Permission.CAMERA).getOrNull()
        if (status == PermissionStatus.Granted) return
        val asked = requestPermission?.invoke(Permission.CAMERA)
        if (asked != PermissionStatus.Granted) throw GlassesException("Allow the glasses camera in the Meta AI app")
    }

    override fun stop() {
        runCatching { stream?.stop() }
        runCatching { session?.stop() }
        stream = null
        session = null
        _status.value = "Not connected"
    }

    override suspend fun look(): Bitmap {
        if (stream == null) start()
        val active = stream ?: throw GlassesException("Glasses not connected")
        val photo = active.capturePhoto().getOrThrow()
        return withContext(Dispatchers.Default) {
            when (photo) {
                is PhotoData.Bitmap -> photo.bitmap
                is PhotoData.HEIC -> decodeUpright(photo)
            }
        }
    }

    /** The glasses keep orientation in EXIF, which BitmapFactory does not apply. */
    private fun decodeUpright(photo: PhotoData.HEIC): Bitmap {
        val buffer = photo.data.duplicate().apply { rewind() }
        val bytes = ByteArray(buffer.remaining()).also { buffer.get(it) }
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: throw GlassesException("Could not read the glasses photo")
        val degrees = ExifInterface(ByteArrayInputStream(bytes)).rotationDegrees
        if (degrees == 0) return bitmap
        val matrix = Matrix().apply { postRotate(degrees.toFloat()) }
        return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
    }

    private companion object {
        const val START_TIMEOUT_MS = 15_000L
        const val FRAME_RATE = 15
    }
}
