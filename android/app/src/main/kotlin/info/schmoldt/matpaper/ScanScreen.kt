package info.schmoldt.matpaper

import android.app.Activity
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.OpenMultipleDocuments
import androidx.activity.result.contract.ActivityResultContracts.PickMultipleVisualMedia
import androidx.activity.result.contract.ActivityResultContracts.StartIntentSenderForResult
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.DocumentScanner
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.PhotoLibrary
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import info.schmoldt.matkit.MatConfirm
import info.schmoldt.matkit.MatPage
import info.schmoldt.matkit.MatRow
import info.schmoldt.matkit.MatSection
import info.schmoldt.matkit.Message
import info.schmoldt.matkit.messages
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

/** What waits for its title before it goes into the queue: one PDF of several photos, or files as they are. */
private data class Draft(val uris: List<Uri>, val asPhotos: Boolean, val scanned: Boolean = false)

@Composable
fun ScanTab(go: Go) {
    val store = LocalStore.current
    val context = LocalContext.current
    val app = context.paper
    val me by store.me.collectAsStateWithLifecycle()
    val items by app.outbox.items.collectAsStateWithLifecycle()
    val arrived by Arrivals.files.collectAsStateWithLifecycle()
    val asked by Arrivals.scan.collectAsStateWithLifecycle()
    var draft by remember { mutableStateOf<Draft?>(null) }
    var removing by remember { mutableStateOf<OutboxItem?>(null) }

    val scanner = rememberLauncherForActivityResult(StartIntentSenderForResult()) { result ->
        if (result.resultCode == Activity.RESULT_OK) GmsDocumentScanningResult.fromActivityResultIntent(result.data)?.pdf?.let { draft = Draft(listOf(it.uri), false, true) }
    }
    val photos = rememberLauncherForActivityResult(PickMultipleVisualMedia(50)) { if (it.isNotEmpty()) draft = Draft(it, true) }
    val files = rememberLauncherForActivityResult(OpenMultipleDocuments()) { if (it.isNotEmpty()) draft = Draft(it, false) }
    val scan = {
        val options = GmsDocumentScannerOptions.Builder().setGalleryImportAllowed(true).setScannerMode(GmsDocumentScannerOptions.SCANNER_MODE_FULL).setResultFormats(GmsDocumentScannerOptions.RESULT_FORMAT_PDF).build()
        GmsDocumentScanning.getClient(options).getStartScanIntent(context.activity())
            .addOnSuccessListener { scanner.launch(IntentSenderRequest.Builder(it).build()) }
            .addOnFailureListener { messages.tryEmit(Message(context.getString(R.string.scanner_missing))) }
        Unit
    }
    LaunchedEffect(arrived) {
        if (arrived.isEmpty()) return@LaunchedEffect
        draft = Draft(arrived, arrived.all { context.contentResolver.getType(it)?.startsWith("image/") == true })
        Arrivals.files.value = emptyList()
    }
    LaunchedEffect(asked) { if (asked) { Arrivals.scan.value = false; scan() } }

    MatPage(stringResource(R.string.scan)) {
        SignedOutBanner(go)
        if (me?.canWrite == false) MatSection { MatRow(stringResource(R.string.read_only)) }
        else MatSection(footer = stringResource(R.string.scan_hint)) {
            MatRow(stringResource(R.string.scan_document), Modifier.testTag("scanDocument"), icon = Icons.Rounded.DocumentScanner, chevron = true, onClick = scan)
            MatRow(stringResource(R.string.from_photos), icon = Icons.Rounded.PhotoLibrary, chevron = true) { photos.launch(PickVisualMediaRequest(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageOnly)) }
            MatRow(stringResource(R.string.from_files), Modifier.testTag("fromFiles"), icon = Icons.Rounded.Folder, chevron = true) { files.launch(arrayOf("application/pdf", "image/*", "text/xml", "application/xml", "application/zip")) }
        }
        if (me?.hasArchiveNumbers == true) MatSection(stringResource(R.string.find_original)) {
            MatRow(stringResource(R.string.scan_barcode), icon = Icons.Rounded.QrCodeScanner, chevron = true) { scanLabel(context, store, me!!.ranges) { found, _ -> found?.let { go.document(it.id) } } }
        }
        val waiting = items.filter { it.isOpen }
        val done = items.filter { !it.isOpen }
        if (waiting.isNotEmpty()) MatSection(stringResource(R.string.queue)) { waiting.forEach { QueueRow(it, { app.outbox.retry(it.id) }) { removing = it } } }
        if (done.isNotEmpty()) {
            MatSection(stringResource(R.string.uploaded)) {
                done.reversed().take(20).forEach { item ->
                    MatRow(item.title ?: item.fileName, subtitle = stringResource(if (item.status == "duplicate") R.string.was_there else R.string.in_the_inbox), chevron = item.document != null && item.connection == store.id, onClick = item.document?.takeIf { item.connection == store.id }?.let { id -> { if (item.status == "duplicate") go.document(id) else go.review(id) } })
                }
                MatRow(stringResource(R.string.clear_list), color = MaterialTheme.colorScheme.primary) { app.outbox.clearDone() }
            }
        }
    }
    draft?.let { now -> DraftSheet(now, { draft = null }) { title, recipient -> enqueue(app, store.id, now, title, recipient); draft = null } }
    removing?.let { item -> MatConfirm(stringResource(R.string.remove_question, item.title ?: item.fileName), stringResource(R.string.remove_hint), stringResource(R.string.remove), { removing = null }, danger = true) { app.outbox.remove(item.id) } }
}

private fun android.content.Context.activity(): Activity {
    var context = this
    while (context is android.content.ContextWrapper) { if (context is Activity) return context; context = context.baseContext }
    error("no activity")
}

@Composable
private fun QueueRow(item: OutboxItem, onRetry: () -> Unit, onRemove: () -> Unit) {
    val text = when (item.state) {
        OutboxItem.State.Uploading -> stringResource(R.string.uploading)
        OutboxItem.State.Refused -> when (item.status) {
            "blocked" -> stringResource(R.string.is_blocked)
            "nostorage" -> stringResource(R.string.no_storage)
            else -> item.status ?: stringResource(R.string.queue_refused)
        }
        else -> item.status?.let { stringResource(R.string.waits_because, it) } ?: stringResource(R.string.waits_for_connection)
    }
    MatRow(item.title ?: item.fileName, subtitle = text, trailing = {
        if (item.state == OutboxItem.State.Uploading) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp) else Row {
            IconButton(onRetry) { Icon(Icons.Rounded.Refresh, stringResource(R.string.try_again)) }
            IconButton(onRemove) { Icon(Icons.Rounded.Close, stringResource(R.string.remove)) }
        }
    })
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DraftSheet(draft: Draft, onDismiss: () -> Unit, onSend: (String, Named?) -> Unit) {
    val store = LocalStore.current
    val context = LocalContext.current
    val me by store.me.collectAsStateWithLifecycle()
    val single = draft.asPhotos || draft.uris.size == 1
    var title by rememberSaveable { mutableStateOf(if (draft.scanned || draft.asPhotos) context.getString(R.string.scan_of, LocalDate.now().show()) else Incoming.name(context, draft.uris.first()).substringBeforeLast('.')) }
    var recipient by remember { mutableStateOf<Named?>(null) }
    var picking by remember { mutableStateOf(false) }
    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.padding(horizontal = 16.dp).padding(bottom = 16.dp).navigationBarsPadding(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(stringResource(R.string.into_inbox), style = MaterialTheme.typography.titleLarge)
            if (draft.asPhotos) Text(pluralStringResource(R.plurals.photos_as_pdf, draft.uris.size, draft.uris.size), color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (single) OutlinedTextField(title, { title = it }, Modifier.fillMaxWidth().testTag("draftTitle"), label = { Text(stringResource(R.string.title)) })
            else Text(pluralStringResource(R.plurals.files, draft.uris.size, draft.uris.size))
            if (me?.hasRecipients == true) MatSection { MatRow(stringResource(R.string.recipient), value = recipient?.name ?: stringResource(R.string.automatic), chevron = true) { picking = true } }
            Button({ onSend(if (single) title else "", recipient) }, Modifier.fillMaxWidth().heightIn(min = 52.dp).testTag("upload")) { Text(stringResource(R.string.upload)) }
            TextButton(onDismiss, Modifier.fillMaxWidth()) { Text(stringResource(R.string.cancel)) }
        }
    }
    if (picking) NamePicker(stringResource(R.string.recipient), NameList.Recipients, listOfNotNull(recipient), false, false, { picking = false }) { recipient = it.firstOrNull(); picking = false }
}

private fun enqueue(app: PaperApp, connection: String, draft: Draft, title: String, recipient: Named?) = app.scope.launch {
    val stamp = LocalDateTime.now().format(DateTimeFormatter.ofPattern("yyyy-MM-dd HH-mm-ss"))
    suspend fun one(name: String, title: String?, prepare: (java.io.File) -> Unit) = try {
        app.outbox.add(connection, name, title, recipient, prepare)
    } catch (error: CancellationException) {
        throw error
    } catch (_: Exception) {
        messages.emit(Message(app.getString(R.string.not_readable, name)))
    }
    if (draft.asPhotos) one("Scan $stamp.pdf", title) { Incoming.photosToPdf(app, draft.uris, it) }
    else draft.uris.forEach { uri -> one(if (draft.scanned) "Scan $stamp.pdf" else Incoming.name(app, uri), title.takeIf { draft.uris.size == 1 }) { Incoming.copy(app, uri, it) } }
}
