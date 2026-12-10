package com.claudevision.android.ui

import android.content.Context
import com.claudevision.android.core.AppSettings
import kotlinx.serialization.json.Json

/** Settings, kept as one JSON value in private SharedPreferences (iOS: UserDefaults). */
class SettingsStore(context: Context) {
    private val prefs = context.getSharedPreferences("visionclaude", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    fun load(): AppSettings =
        prefs.getString(KEY, null)?.let { runCatching { json.decodeFromString(AppSettings.serializer(), it) }.getOrNull() }
            ?: AppSettings()

    fun save(settings: AppSettings) {
        prefs.edit().putString(KEY, json.encodeToString(AppSettings.serializer(), settings)).apply()
    }

    private companion object {
        const val KEY = "settings"
    }
}
