package info.schmoldt.matpaper

import android.text.format.Formatter
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import info.schmoldt.matkit.MatAbout
import info.schmoldt.matkit.MatAppHeader
import info.schmoldt.matkit.MatConnectionPage
import info.schmoldt.matkit.MatConnections
import info.schmoldt.matkit.MatPage
import info.schmoldt.matkit.MatRow
import info.schmoldt.matkit.MatSection
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
fun SettingsTab(go: Go) {
    val context = LocalContext.current
    val app = context.paper
    var turn by remember { mutableIntStateOf(0) }
    val size by produceState<Long?>(null, turn) { value = withContext(Dispatchers.IO) { app.openedFiles.walk().filter { it.isFile }.sumOf { it.length() } } }
    MatPage(stringResource(R.string.settings)) {
        MatAppHeader(R.drawable.logo, "MatPaper", stringResource(R.string.version, BuildConfig.VERSION_NAME))
        MatConnections(app.connections, { go.connection(it.id) }) { go.connect("") }
        MatSection(stringResource(R.string.on_this_device), stringResource(R.string.cache_hint)) {
            MatRow(stringResource(R.string.opened_documents), value = size?.let { Formatter.formatShortFileSize(context, it) } ?: "…")
            if ((size ?: 0) > 0) MatRow(stringResource(R.string.clear_cache), color = MaterialTheme.colorScheme.primary) {
                app.scope.launch { withContext(Dispatchers.IO) { app.openedFiles.deleteRecursively() }; turn++ }
            }
        }
        MatAbout("MatPaper Android", BuildConfig.VERSION_NAME)
    }
}

@Composable
fun ConnectionPage(id: String, go: Go) {
    val app = LocalContext.current.paper
    val items by app.outbox.items.collectAsStateWithLifecycle()
    val open = items.count { it.connection == id && it.isOpen }
    MatConnectionPage(id, app.connections, go.back, go.connect, if (open > 0) pluralStringResource(R.plurals.unsent, open, open) else null) { go.back(); app.disconnect(id) }
}
