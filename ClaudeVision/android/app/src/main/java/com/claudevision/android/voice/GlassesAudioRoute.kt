package com.claudevision.android.voice

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build

/**
 * The glasses' mic and speaker: Meta glasses are a Bluetooth headset to the phone,
 * so speech recognition and the Reply voice go through the headset (HFP/SCO)
 * route while they are the active Glasses, as on iOS (the "iOS audio route").
 */
class GlassesAudioRoute(context: Context) {
    private val audio = context.getSystemService(AudioManager::class.java)
    var active = false
        private set

    /** Routes voice to a connected Bluetooth headset; false when there is none. */
    fun useHeadset(): Boolean {
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        active = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val headset = audio.availableCommunicationDevices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO }
            headset != null && audio.setCommunicationDevice(headset)
        } else {
            @Suppress("DEPRECATION")
            audio.startBluetoothSco()
            @Suppress("DEPRECATION")
            audio.isBluetoothScoOn = true
            true
        }
        if (!active) audio.mode = AudioManager.MODE_NORMAL
        return active
    }

    fun usePhone() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            audio.clearCommunicationDevice()
        } else {
            @Suppress("DEPRECATION")
            audio.isBluetoothScoOn = false
            @Suppress("DEPRECATION")
            audio.stopBluetoothSco()
        }
        audio.mode = AudioManager.MODE_NORMAL
        active = false
    }
}
