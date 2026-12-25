package com.claudevision.android.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle

@Composable
fun SessionScreen(session: SessionViewModel, onSettings: () -> Unit) {
    val state by session.state.collectAsStateWithLifecycle()
    val settings by session.settings.collectAsStateWithLifecycle()
    val glassesStatus by session.glasses.status.collectAsStateWithLifecycle()
    var typed by remember { mutableStateOf("") }
    val list = rememberLazyListState()
    LaunchedEffect(state.transcript.size) {
        if (state.transcript.isNotEmpty()) list.animateScrollToItem(state.transcript.size - 1)
    }

    Surface(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("VisionClaude", style = MaterialTheme.typography.titleLarge)
                    Text(
                        "${state.activeBrain?.label ?: settings.brain.label} · ${session.glasses.name}: $glassesStatus",
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
                TextButton(onClick = onSettings) { Text("Settings") }
            }

            state.error?.let { error ->
                Surface(color = MaterialTheme.colorScheme.errorContainer, shape = MaterialTheme.shapes.medium) {
                    Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(error, Modifier.weight(1f), color = MaterialTheme.colorScheme.onErrorContainer)
                        TextButton(onClick = session::dismissError) { Text("OK") }
                    }
                }
            }

            LazyColumn(Modifier.weight(1f).fillMaxWidth(), state = list, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(state.transcript) { line ->
                    Text(
                        (if (line.fromUser) "You: " else "Claude: ") + line.text,
                        color = if (line.fromUser) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                    )
                }
                if (state.partial.isNotEmpty()) item { Text("… ${state.partial}", style = MaterialTheme.typography.bodySmall) }
            }

            Text(
                when (state.phase) {
                    Phase.IDLE -> if (state.connection == Connection.CONNECTED) "Ready" else state.connection.name.lowercase()
                    Phase.LISTENING -> "Listening…"
                    Phase.THINKING -> "Thinking…"
                    Phase.SPEAKING -> "Speaking…"
                },
                style = MaterialTheme.typography.labelLarge,
            )

            if (state.connection == Connection.CONNECTED) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(typed, { typed = it }, Modifier.weight(1f), placeholder = { Text("Type instead") }, singleLine = true)
                    Button(onClick = { if (session.sendText(typed)) typed = "" }, enabled = typed.isNotBlank() && state.canSend) { Text("Send") }
                }
            }

            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                when (state.connection) {
                    Connection.DISCONNECTED -> Button(onClick = session::connect, Modifier.weight(1f)) { Text("Connect") }
                    else -> {
                        if (state.phase == Phase.LISTENING) {
                            OutlinedButton(onClick = session::stopListening, Modifier.weight(1f)) { Text("Mute") }
                        } else {
                            OutlinedButton(
                                onClick = session::startListening,
                                Modifier.weight(1f),
                                enabled = state.connection == Connection.CONNECTED && state.phase == Phase.IDLE,
                            ) { Text("Listen") }
                        }
                        Button(onClick = session::disconnect, Modifier.weight(1f)) { Text("Disconnect") }
                    }
                }
            }
        }
    }
}
