package com.claudevision.android.glasses

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Matrix
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.ImageProxy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** The phone's own back camera (CameraX). Takes one still per Look; no video leaves the phone. */
class PhoneCamera(private val context: Context, private val lifecycleOwner: () -> LifecycleOwner?) : Glasses {
    override val id = "phone"
    override val name = "Phone camera"
    override val channelSource = "iphone"
    override val isWearable = false
    private val _status = MutableStateFlow("Off")
    override val status: StateFlow<String> = _status

    private var capture: ImageCapture? = null

    override suspend fun start() {
        if (capture != null) return
        val owner = lifecycleOwner() ?: throw GlassesException("No screen to bind the camera to")
        val provider = cameraProvider()
        val useCase = ImageCapture.Builder()
            .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
            .build()
        provider.unbindAll()
        provider.bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, useCase)
        capture = useCase
        _status.value = "Ready"
    }

    override fun stop() {
        capture = null
        runCatching { ProcessCameraProvider.getInstance(context).get().unbindAll() }
        _status.value = "Off"
    }

    override suspend fun look(): Bitmap {
        if (capture == null) start()
        val useCase = capture ?: throw GlassesException("Camera not ready")
        return suspendCancellableCoroutine { cont ->
            useCase.takePicture(ContextCompat.getMainExecutor(context), object : ImageCapture.OnImageCapturedCallback() {
                override fun onCaptureSuccess(image: ImageProxy) {
                    val bitmap = runCatching { upright(image) }
                    image.close()
                    bitmap.fold(cont::resume, cont::resumeWithException)
                }

                override fun onError(exception: ImageCaptureException) = cont.resumeWithException(exception)
            })
        }
    }

    private fun upright(image: ImageProxy): Bitmap {
        val bitmap = image.toBitmap()
        val degrees = image.imageInfo.rotationDegrees
        if (degrees == 0) return bitmap
        val matrix = Matrix().apply { postRotate(degrees.toFloat()) }
        return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
    }

    private suspend fun cameraProvider(): ProcessCameraProvider = suspendCancellableCoroutine { cont ->
        val future = ProcessCameraProvider.getInstance(context)
        future.addListener({ runCatching { future.get() }.fold(cont::resume, cont::resumeWithException) }, ContextCompat.getMainExecutor(context))
    }
}
