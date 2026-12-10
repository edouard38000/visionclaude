package com.claudevision.android.ui

import android.Manifest
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.meta.wearable.dat.core.Wearables
import com.meta.wearable.dat.core.types.Permission
import com.meta.wearable.dat.core.types.PermissionStatus
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

class MainActivity : ComponentActivity() {
    private val session: SessionViewModel by viewModels()

    private val androidPermissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {}

    // The glasses camera permission is granted in the Meta AI app (DAT 1.1).
    private val metaPermissionLock = Mutex()
    private var metaPermissionResult: CompletableDeferred<PermissionStatus>? = null
    private val metaPermission = registerForActivityResult(Wearables.RequestPermissionContract()) { result ->
        val status = result.getOrDefault(PermissionStatus.Denied)
        metaPermissionResult?.complete(status)
    }

    private suspend fun requestMetaPermission(permission: Permission): PermissionStatus =
        metaPermissionLock.withLock {
            val deferred = CompletableDeferred<PermissionStatus>()
            metaPermissionResult = deferred
            metaPermission.launch(permission)
            deferred.await()
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        session.attach(this)
        session.meta.requestPermission = ::requestMetaPermission
        androidPermissions.launch(
            buildList {
                add(Manifest.permission.CAMERA)
                add(Manifest.permission.RECORD_AUDIO)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) add(Manifest.permission.BLUETOOTH_CONNECT)
            }.toTypedArray(),
        )
        setContent {
            MaterialTheme(colorScheme = darkColorScheme()) {
                var showSettings by remember { mutableStateOf(!session.settings.value.isComplete) }
                if (showSettings) {
                    SettingsScreen(session, activity = this, onDone = { showSettings = false })
                } else {
                    SessionScreen(session, onSettings = { showSettings = true })
                }
            }
        }
    }
}
