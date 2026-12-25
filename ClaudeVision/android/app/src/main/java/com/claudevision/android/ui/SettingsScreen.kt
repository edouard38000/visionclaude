package com.claudevision.android.ui

import android.app.Activity
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.claudevision.android.core.AppSettings
import com.claudevision.android.core.BrainChoice
import com.claudevision.android.core.BrainRouter
import com.claudevision.android.core.ChannelConfig
import com.claudevision.android.core.ChannelConfig.Problem
import kotlinx.coroutines.delay

private const val TYPING_PAUSE_MS = 800L

@Composable
fun SettingsScreen(session: SessionViewModel, activity: Activity, onDone: () -> Unit) {
    val settings by session.settings.collectAsStateWithLifecycle()
    val state by session.state.collectAsStateWithLifecycle()
    val problem = settings.channel.problem
    val badAddress = problem == Problem.ADDRESS && settings.address.isNotEmpty()
    // Once the typing pauses: the question carries the token, and not every half-typed address should get it.
    LaunchedEffect(settings.channel) {
        if (problem != null) return@LaunchedEffect
        delay(TYPING_PAUSE_MS)
        session.refreshBrains()
    }

    Surface(Modifier.fillMaxSize()) {
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("Settings", style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f))
                TextButton(onClick = onDone, enabled = settings.isComplete) { Text("Done") }
            }

            Section("Computer")
            OutlinedTextField(
                settings.address, { v -> session.updateSettings { it.copy(address = v.trim()) } },
                Modifier.fillMaxWidth(), label = { Text("Address") }, isError = badAddress, singleLine = true,
                supportingText = { Text(if (badAddress) Problem.ADDRESS.message else "Tailscale name or IP, or a full https://…ts.net address") },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
            )
            OutlinedTextField(
                settings.port?.toString().orEmpty(), { v -> session.updateSettings { it.withPort(v) } },
                Modifier.fillMaxWidth(), label = { Text("Port") }, isError = problem == Problem.PORT, singleLine = true,
                enabled = settings.channel.usesPort,
                supportingText = {
                    when {
                        problem == Problem.PORT -> Text(Problem.PORT.message)
                        !settings.channel.usesPort -> Text("The address sets the port")
                        settings.port == null -> Text("While this is empty, ${ChannelConfig.DEFAULT_PORT} is used")
                    }
                },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
            )
            OutlinedTextField(
                settings.channelToken, { v -> session.updateSettings { it.copy(channelToken = v.trim()) } },
                Modifier.fillMaxWidth(), label = { Text("Channel Token") }, singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                supportingText = { Text("Printed by the channel when it starts") },
            )

            Section("Brain")
            val choices = listOf(BrainChoice.ClaudeCode) + state.offeredBrains.map { BrainChoice.Gateway(it.name) }
            choices.forEach { choice ->
                Choice(choice.label, settings.brain == choice) { session.updateSettings { it.copy(brain = choice) } }
            }
            if (state.offeredBrains.isEmpty()) {
                Text("Gateway Brains show up here once the gateway at this Address answers.", style = MaterialTheme.typography.bodySmall)
            }
            Text("Phone-only (an on-device model) isn't on Android yet.", style = MaterialTheme.typography.bodySmall)

            Text("Fallback order", style = MaterialTheme.typography.titleSmall)
            val order = BrainRouter.order(settings.brain, settings.brainOrder, state.offeredBrains)
            order.forEachIndexed { index, brain ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("${index + 1}. ${brain.label}", Modifier.weight(1f))
                    TextButton(onClick = { session.updateSettings { it.copy(brainOrder = order.swap(index, index - 1)) } }, enabled = index > 0) { Text("Up") }
                    TextButton(onClick = { session.updateSettings { it.copy(brainOrder = order.swap(index, index + 1)) } }, enabled = index < order.lastIndex) { Text("Down") }
                }
            }

            Section("Glasses")
            Choice("Phone camera and mic", settings.glasses == AppSettings.GLASSES_PHONE) { session.selectGlasses(AppSettings.GLASSES_PHONE) }
            Choice("Meta Ray-Ban (Wearables Device Access Toolkit)", settings.glasses == AppSettings.GLASSES_META) { session.selectGlasses(AppSettings.GLASSES_META) }
            if (settings.glasses == AppSettings.GLASSES_META) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { session.meta.register(activity) }) { Text("Connect in Meta AI") }
                    OutlinedButton(onClick = { session.meta.unregister(activity) }) { Text("Disconnect") }
                }
            }

            Section("Frames")
            Choice("1024 px long edge (default)", settings.frameLongEdge == 1024) { session.updateSettings { it.copy(frameLongEdge = 1024) } }
            Choice("1536 px long edge", settings.frameLongEdge == 1536) { session.updateSettings { it.copy(frameLongEdge = 1536) } }
            Choice("768 px long edge (slow networks)", settings.frameLongEdge == 768) { session.updateSettings { it.copy(frameLongEdge = 768) } }
        }
    }
}

@Composable
private fun Section(title: String) {
    Text(title, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
}

@Composable
private fun Choice(label: String, selected: Boolean, onClick: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        RadioButton(selected = selected, onClick = onClick)
        Text(label)
    }
}

private fun <T> List<T>.swap(a: Int, b: Int): List<T> =
    if (b !in indices) this else toMutableList().also { val t = it[a]; it[a] = it[b]; it[b] = t }
