package info.schmoldt.matpaper

import android.graphics.Bitmap
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material3.Button
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.AsyncImage
import info.schmoldt.matkit.LocalMatColors
import info.schmoldt.matkit.MatConfirm
import info.schmoldt.matkit.MatEmpty
import info.schmoldt.matkit.MatRow
import info.schmoldt.matkit.MatSection
import info.schmoldt.matkit.matReadableWidth
import info.schmoldt.matkit.problemText
import info.schmoldt.matkit.Message
import info.schmoldt.matkit.messages
import info.schmoldt.matkit.handOver
import info.schmoldt.matkit.shareText
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import me.saket.telephoto.zoomable.rememberZoomableState
import me.saket.telephoto.zoomable.zoomable
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.time.temporal.ChronoUnit
import java.util.Locale

/** A document as the lists knew it, then as it is now; asked again while MatPaper still reads its text. */
@Composable
fun rememberDocument(id: Long): Pair<PaperDocument?, Throwable?> {
    val store = LocalStore.current
    val changes by store.changes.collectAsStateWithLifecycle()
    var problem by remember(id) { mutableStateOf<Throwable?>(null) }
    val document by produceState(store.known[id], id, changes) {
        while (true) {
            try {
                val now = store.ask { document(id) }
                store.known[id] = now
                value = now
                problem = null
                if (!now.isReading) break
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                problem = error
                break
            }
            delay(4000)
        }
    }
    return document to problem
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DocumentPage(id: Long, go: Go, inPane: Boolean = false, onClose: () -> Unit = go.back) {
    val (document, problem) = rememberDocument(id)
    val context = LocalContext.current
    Scaffold(topBar = {
        TopAppBar({ Text(document?.title.orEmpty(), maxLines = 1, overflow = TextOverflow.Ellipsis) }, navigationIcon = {
            if (!inPane) IconButton(onClose) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.back)) }
        }, actions = { if (document != null) DocumentActions(document, go, onClose) })
    }, containerColor = MaterialTheme.colorScheme.background) { padding ->
        Box(Modifier.padding(padding)) {
            if (document == null) {
                if (problem == null) Loading() else MatEmpty(Icons.Rounded.WifiOff, stringResource(R.string.not_available), problem.problemText(context))
            } else Column(Modifier.verticalScroll(rememberScrollState()).fillMaxWidth().padding(16.dp), Arrangement.spacedBy(18.dp), Alignment.CenterHorizontally) {
                FirstPage(document, Modifier.widthIn(max = 340.dp).fillMaxWidth(0.72f)) { go.viewer(document.id) }
                Column(Modifier.matReadableWidth(), verticalArrangement = Arrangement.spacedBy(18.dp)) { DocumentFacts(document, go) }
            }
        }
    }
}

@Composable
fun FirstPage(document: PaperDocument, modifier: Modifier = Modifier, onOpen: () -> Unit) =
    Thumbnail(document, modifier.aspectRatio(0.707f).clickable(onClickLabel = stringResource(R.string.open_document), onClick = onOpen).testTag("firstPage"))

/** The actions of a document: edit, share, analyse, delete – each only where the person may. */
@Composable
fun DocumentActions(document: PaperDocument, go: Go, onGone: () -> Unit) {
    val store = LocalStore.current
    val app = LocalContext.current.paper
    val context = LocalContext.current
    val me by store.me.collectAsStateWithLifecycle()
    val account = me ?: return
    var open by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var analysing by remember { mutableStateOf(false) }
    if (account.canFile && document.canEdit) IconButton({ go.edit(document.id) }, Modifier.testTag("edit")) { Icon(Icons.Rounded.Edit, stringResource(R.string.edit)) }
    Box {
        IconButton({ open = true }, Modifier.testTag("more")) { Icon(Icons.Rounded.MoreVert, stringResource(R.string.more)) }
        DropdownMenu(open, { open = false }) {
            val entry = @Composable { text: Int, color: Color, action: () -> Unit -> DropdownMenuItem({ Text(stringResource(text), color = color) }, { open = false; action() }) }
            val plain = MaterialTheme.colorScheme.onSurface
            entry(R.string.share_original, plain) { app.perform(store) { handOver(context, listOf(store.file(document))) } }
            if (account.canShare && document.isOwner) entry(R.string.share_link, plain) {
                app.perform(store) { shareText(context, shareLink(document.id, Instant.now().plus(30, ChronoUnit.DAYS)).url) }
            }
            entry(R.string.recognised_text, plain) { go.text(document.id) }
            if (account.canWrite && document.canEdit && account.hasInbox && !document.isReading) entry(R.string.analyse_again, plain) { analysing = true }
            if (account.canFile && document.isIgnored) entry(R.string.back_to_inbox, plain) { app.perform(store) { change(document.id, mapOf("review" to JsonPrimitive("pending"))) } }
            if (account.canDelete && document.isOwner) entry(R.string.delete, LocalMatColors.current.error) { deleting = true }
        }
    }
    if (analysing) MatConfirm(stringResource(R.string.analyse_question), stringResource(R.string.analyse_hint), stringResource(R.string.fill_empty), { analysing = false },
        second = stringResource(R.string.read_all), onSecond = { app.perform(store) { analyze(document.id, true) } }) { app.perform(store) { analyze(document.id, false) } }
    if (deleting) DeleteQuestion(document, account, { deleting = false }) { onGone() }
}

/** Asks, then deletes; what can come back gets its way back at the bottom. */
@Composable
fun DeleteQuestion(document: PaperDocument, me: PaperMe, onDismiss: () -> Unit, onDone: () -> Unit) {
    val store = LocalStore.current
    val app = LocalContext.current.paper
    val delete = { block: Boolean ->
        val text = app.getString(if (block) R.string.blocked_done else R.string.deleted_done, document.title)
        val message = if (document.losesFile || !me.has("trash")) Message(text) else Message(text, app.getString(R.string.undo)) { app.perform(store) { restore(document.id) } }
        app.perform(store, message) { delete(document.id, block) }
        onDone()
    }
    val mayBlock = me.canBlock && document.canBeBlocked
    MatConfirm(
        stringResource(R.string.delete_question, document.title), stringResource(if (document.losesFile) R.string.delete_for_good_hint else R.string.delete_hint) + if (mayBlock) " " + stringResource(R.string.block_hint) else "",
        stringResource(R.string.delete), onDismiss, danger = true, second = if (mayBlock) stringResource(R.string.delete_and_block) else null, onSecond = { delete(true) },
    ) { delete(false) }
}

@Composable
fun DocumentFacts(document: PaperDocument, go: Go) {
    val store = LocalStore.current
    val app = LocalContext.current.paper
    val me by store.me.collectAsStateWithLifecycle()
    if (document.isReading) Text(stringResource(R.string.still_reading), color = MaterialTheme.colorScheme.onSurfaceVariant)
    if (document.isUnread && me?.canWrite == true) MatSection { MatRow(stringResource(R.string.not_read_yet), trailing = { TextButton({ app.perform(store) { process(document.id) } }) { Text(stringResource(R.string.analyse_now)) } }) }
    MatSection(stringResource(R.string.filing)) {
        MatRow(stringResource(R.string.title), value = document.title)
        MatRow(stringResource(R.string.date), value = document.date?.let(::parseDay)?.show() ?: "–")
        MatRow(stringResource(R.string.correspondent), value = document.correspondent?.name ?: "–")
        if (me?.hasRecipients == true) MatRow(stringResource(R.string.recipient), value = document.recipient?.name ?: "–")
        MatRow(stringResource(R.string.document_type), value = document.documentType?.name ?: "–")
        document.project?.let { MatRow(stringResource(R.string.project), value = it.name) }
        if (document.tags.isNotEmpty()) MatRow(stringResource(R.string.tags), trailing = { FlowRow(Modifier.widthIn(max = 230.dp), Arrangement.spacedBy(6.dp, Alignment.End), Arrangement.spacedBy(4.dp)) { document.tags.forEach { TagChip(it) } } })
        document.archiveText?.let { MatRow(stringResource(R.string.archive_number), value = it) }
    }
    document.invoice?.let { invoice ->
        MatSection(stringResource(R.string.invoice), if (invoice.fromEInvoice) stringResource(R.string.from_e_invoice) else null) {
            invoice.gross?.let { MatRow(stringResource(R.string.amount), value = money(it, invoice.currency)) }
            invoice.net?.let { MatRow(stringResource(R.string.net), value = money(it, invoice.currency)) }
            invoice.tax?.let { MatRow(stringResource(R.string.tax), value = money(it, invoice.currency)) }
            invoice.number?.let { MatRow(stringResource(R.string.invoice_number), value = it) }
            invoice.dueDate?.let { MatRow(stringResource(R.string.due), value = parseDay(it)?.show() ?: it) }
        }
    }
    MatSection(stringResource(R.string.details)) {
        document.storageLocation?.let { MatRow(stringResource(if (document.isStaged ?: document.isPending) R.string.will_be_filed else R.string.lies_in), value = it.name) }
        document.owner?.let { MatRow(stringResource(R.string.owner), value = it.name) }
        if (document.isCommon) MatRow(stringResource(R.string.common_area), value = stringResource(R.string.everybody_sees))
        MatRow(stringResource(R.string.added), value = showMoment(document.added) ?: "–")
        MatRow(stringResource(R.string.file), value = listOfNotNull(document.fileName, document.fileSize?.let { android.text.format.Formatter.formatShortFileSize(LocalContext.current, it) }).joinToString("\n"))
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TextPage(id: Long, go: Go) {
    val store = LocalStore.current
    val context = LocalContext.current
    val text by produceState<Result<String>?>(null, id) {
        value = try { Result.success(store.ask { text(id) }) } catch (error: CancellationException) { throw error } catch (error: Exception) { Result.failure(error) }
    }
    Scaffold(topBar = { TopAppBar({ Text(stringResource(R.string.recognised_text)) }, navigationIcon = { BackButton(go) }) }) { padding ->
        Box(Modifier.padding(padding)) {
            when (val now = text) {
                null -> Loading()
                else -> SelectionContainer(Modifier.verticalScroll(rememberScrollState()).padding(20.dp)) {
                    Text(now.fold({ it.ifBlank { stringResource(R.string.no_text) } }, { it.problemText(context) }))
                }
            }
        }
    }
}

@Composable
fun BackButton(go: Go) = IconButton(go.back) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.back)) }

// ---- the file itself ----

/** The pages of a PDF, drawn when they are shown; a renderer opens one page at a time. */
class PdfPages(file: File) {
    private val renderer = PdfRenderer(ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY))
    private val lock = Mutex()
    private var closed = false
    val count = renderer.pageCount

    suspend fun draw(index: Int, width: Int): Bitmap? = withContext(Dispatchers.IO) {
        lock.withLock {
            if (closed) return@withLock null
            renderer.openPage(index).use { page ->
                val scale = minOf(width.toFloat() / page.width, 3200f / maxOf(page.width, page.height))
                Bitmap.createBitmap((page.width * scale).toInt().coerceAtLeast(1), (page.height * scale).toInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888).also {
                    it.eraseColor(android.graphics.Color.WHITE)
                    page.render(it, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                }
            }
        }
    }

    suspend fun close() = lock.withLock { if (!closed) { closed = true; renderer.close() } }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ViewerPage(id: Long, go: Go) {
    val store = LocalStore.current
    val context = LocalContext.current
    val app = context.paper
    val (document, problem) = rememberDocument(id)
    var file by remember { mutableStateOf<File?>(null) }
    var pages by remember { mutableStateOf<PdfPages?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(document?.version) {
        if (document == null || file != null) return@LaunchedEffect
        try {
            val loaded = store.file(document)
            file = loaded
            if (document.isPdf) pages = withContext(Dispatchers.IO) { PdfPages(loaded) }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            // a PDF with a password, or one that is broken: another app may open it
            failure = if (file != null) context.getString(R.string.cannot_show) else error.problemText(context)
        }
    }
    DisposableEffect(Unit) { onDispose { pages?.let { app.scope.launch { it.close() } } } }
    val pager = rememberPagerState { pages?.count ?: 1 }
    Scaffold(topBar = {
        TopAppBar({
            Column {
                Text(document?.title.orEmpty(), maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleMedium)
                pages?.let { if (it.count > 1) Text(stringResource(R.string.page_of, pager.currentPage + 1, it.count), style = MaterialTheme.typography.bodySmall) }
            }
        }, navigationIcon = { BackButton(go) }, actions = {
            file?.let { loaded ->
                IconButton({ handOver(context, listOf(loaded), view = true) }) { Icon(Icons.AutoMirrored.Rounded.OpenInNew, stringResource(R.string.open_with)) }
                IconButton({ handOver(context, listOf(loaded)) }) { Icon(Icons.Rounded.Share, stringResource(R.string.share_original)) }
            }
        })
    }, containerColor = MaterialTheme.colorScheme.surfaceContainerHighest) { padding ->
        Box(Modifier.padding(padding).fillMaxSize().testTag("viewer"), contentAlignment = Alignment.Center) {
            val loaded = file
            val drawn = pages
            when {
                failure != null || (document == null && problem != null) -> MatEmpty(Icons.Rounded.Description, stringResource(R.string.not_available), failure ?: problem?.problemText(context), action = loaded?.let { stringResource(R.string.open_with) }) { loaded?.let { handOver(context, listOf(it), view = true) } }
                drawn != null -> HorizontalPager(pager, Modifier.fillMaxSize(), beyondViewportPageCount = 1) { index ->
                    val bitmap by produceState<Bitmap?>(null, drawn, index) { value = drawn.draw(index, 2000) }
                    Box(Modifier.fillMaxSize().zoomable(rememberZoomableState()), contentAlignment = Alignment.Center) {
                        bitmap?.let { Image(it.asImageBitmap(), stringResource(R.string.page_of, index + 1, drawn.count), Modifier.fillMaxSize().padding(8.dp), contentScale = ContentScale.Fit) } ?: Loading()
                    }
                }
                loaded != null && document?.isImage == true -> AsyncImage(loaded, document.title, Modifier.fillMaxSize().zoomable(rememberZoomableState()), contentScale = ContentScale.Fit)
                loaded != null && document?.isPdf == false -> MatEmpty(Icons.Rounded.Description, document.fileName ?: document.title, stringResource(R.string.cannot_show), action = stringResource(R.string.open_with)) { handOver(context, listOf(loaded), view = true) }
                else -> Loading()
            }
        }
    }
}

// ---- editing ----

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DayRow(title: String, day: String?, onChange: (String?) -> Unit) {
    var picking by remember { mutableStateOf(false) }
    MatRow(title, value = day?.let(::parseDay)?.show() ?: "–", trailing = { if (day != null) IconButton({ onChange(null) }) { Icon(Icons.Rounded.Close, stringResource(R.string.remove)) } }) { picking = true }
    if (picking) {
        val state = rememberDatePickerState((day?.let(::parseDay) ?: LocalDate.now()).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli())
        DatePickerDialog({ picking = false }, {
            TextButton({ picking = false; state.selectedDateMillis?.let { onChange(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate().toString()) } }) { Text(stringResource(R.string.done)) }
        }, dismissButton = { TextButton({ picking = false }) { Text(stringResource(R.string.cancel)) } }) { DatePicker(state) }
    }
}

/** What a person changed about the filing: only that is sent, so nothing else becomes "theirs" (MatPaper docs/API.md, "What a person decided stays"). */
data class Filing(
    val title: String, val date: String?, val correspondent: Named?, val recipient: Named?, val type: Named?, val project: Named?, val tags: List<Named>,
    val number: String, val prefix: String?, val amount: String, val invoiceNumber: String, val due: String?, val location: Named?,
) {
    constructor(document: PaperDocument) : this(
        document.title, document.date?.take(10), document.correspondent, document.recipient, document.documentType, document.project, document.tags,
        document.archiveSerialNumber?.toString().orEmpty(), document.archiveNumberPrefix, document.invoice?.gross?.let { String.format(Locale.ROOT, "%.2f", it) }.orEmpty(),
        document.invoice?.number.orEmpty(), document.invoice?.dueDate?.take(10), document.storageLocation,
    )

    fun changes(from: Filing): Map<String, JsonElement> = buildMap {
        fun name(field: String, new: Named?, old: Named?) {
            if (new != old) put(field, if (new == null || new.id > 0) json(new?.id) else json(new.name))
        }
        if (title.trim() != from.title) put("title", json(title))
        if (date != from.date) put("date", json(date))
        name("correspondent", correspondent, from.correspondent)
        name("recipient", recipient, from.recipient)
        name("type", type, from.type)
        name("project", project, from.project)
        // by name, as MatPaper reads them: a name wins over an id
        (tags - from.tags.toSet()).ifEmpty { null }?.let { put("addTags", json(it.map(Named::name))) }
        (from.tags - tags.toSet()).ifEmpty { null }?.let { put("removeTags", json(it.map(Named::name))) }
        if ((tags + listOfNotNull(correspondent, type)).any { it.id == 0L }) put("createNames", JsonPrimitive(true))
        if (number.trim() != from.number || (number.isNotBlank() && prefix != from.prefix)) {
            put("archiveSerialNumber", json(number.trim().toLongOrNull()))
            if (number.isNotBlank() && prefix != null) put("archiveNumberPrefix", json(prefix))
        }
        if (amount.trim() != from.amount) if (amount.isBlank()) put("clearAmounts", JsonPrimitive(true)) else put("gross", json(parseAmount(amount)))
        if (invoiceNumber.trim() != from.invoiceNumber) put("invoiceNumber", json(invoiceNumber))
        if (due != from.due && amount.isNotBlank()) put("dueDate", json(due))
        if (location != from.location) put("storageLocation", json(location?.id))
    }

    val isValid get() = title.isNotBlank() && (number.isBlank() || (number.trim().toLongOrNull() ?: 0) > 0) && (amount.isBlank() || parseAmount(amount) != null)
}

/** "1.234,56", "1,234.56", "12,5" and "-3": the last separator with one or two digits behind it is the decimal one. */
fun parseAmount(text: String): Double? {
    val value = text.trim().replace(" ", "").replace("\u00a0", "").removeSuffix("€")
    if (!Regex("""-?\d[\d.,]*""").matches(value)) return null
    val last = value.lastIndexOfAny(charArrayOf('.', ','))
    if (last < 0 || value.length - last - 1 !in 1..2) return value.replace(".", "").replace(",", "").toDoubleOrNull()
    return (value.take(last).replace(".", "").replace(",", "") + "." + value.substring(last + 1)).toDoubleOrNull()
}

@Composable
fun EditPage(id: Long, go: Go) {
    val (document, problem) = rememberDocument(id)
    if (document == null) return if (problem == null) Loading() else MatEmpty(Icons.Rounded.WifiOff, stringResource(R.string.not_available), problem.problemText(LocalContext.current))
    // as it was when the page opened: an answer of the server that comes later never overwrites what is being typed
    val original = remember(id) { document }
    EditForm(original, go)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun EditForm(document: PaperDocument, go: Go) {
    val store = LocalStore.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val me by store.me.collectAsStateWithLifecycle()
    val from = remember { Filing(document) }
    var filing by remember { mutableStateOf(from) }
    var picking by remember { mutableStateOf<NameList?>(null) }
    var saving by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    var locations by remember { mutableStateOf<List<StorageLocation>>(emptyList()) }
    val staged = document.isStaged == true
    LaunchedEffect(Unit) { if (staged) runCatching { locations = store.ask { storageLocations() } } }
    val changes = filing.changes(from)
    fun save() {
        saving = true
        problem = null
        scope.launch {
            try {
                store.known[document.id] = store.ask { change(document.id, changes) }
                store.changed()
                go.back()
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                problem = error.problemText(context)
            } finally {
                saving = false
            }
        }
    }
    Scaffold(topBar = {
        TopAppBar({ Text(stringResource(R.string.edit)) }, navigationIcon = { IconButton(go.back) { Icon(Icons.Rounded.Close, stringResource(R.string.cancel)) } }, actions = {
            Button({ save() }, Modifier.padding(end = 12.dp).testTag("save"), enabled = changes.isNotEmpty() && filing.isValid && !saving) { Text(stringResource(R.string.save)) }
        })
    }) { padding ->
        Column(Modifier.padding(padding).imePadding().verticalScroll(rememberScrollState()).fillMaxWidth().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Column(Modifier.matReadableWidth().navigationBarsPadding(), verticalArrangement = Arrangement.spacedBy(18.dp)) {
                problem?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                OutlinedTextField(filing.title, { filing = filing.copy(title = it) }, Modifier.fillMaxWidth().testTag("title"), label = { Text(stringResource(R.string.title)) }, isError = filing.title.isBlank())
                MatSection {
                    DayRow(stringResource(R.string.date), filing.date) { filing = filing.copy(date = it) }
                    MatRow(stringResource(R.string.correspondent), Modifier.testTag("correspondent"), value = filing.correspondent?.name ?: "–", chevron = true) { picking = NameList.Correspondents }
                    if (me?.hasRecipients == true) MatRow(stringResource(R.string.recipient), value = filing.recipient?.name ?: "–", chevron = true) { picking = NameList.Recipients }
                    MatRow(stringResource(R.string.document_type), value = filing.type?.name ?: "–", chevron = true) { picking = NameList.Types }
                    MatRow(stringResource(R.string.project), value = filing.project?.name ?: "–", chevron = true) { picking = NameList.Projects }
                    MatRow(stringResource(R.string.tags), Modifier.testTag("tags"), value = filing.tags.joinToString { it.name }.ifEmpty { "–" }, chevron = true) { picking = NameList.Tags }
                }
                if (me?.hasArchiveNumbers == true) MatSection(stringResource(R.string.archive_number), stringResource(R.string.archive_number_hint)) {
                    val ranges = me!!.ranges
                    val prefix = filing.prefix ?: ranges.firstOrNull()?.prefix
                    Row(Modifier.padding(horizontal = 16.dp, vertical = 10.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                        if (ranges.size > 1) Choice(prefix.orEmpty(), ranges.map { it.prefix to listOfNotNull(it.prefix, it.name?.ifBlank { null }).joinToString(" · ") }) { filing = filing.copy(prefix = it) } else Text(prefix.orEmpty())
                        OutlinedTextField(filing.number, { text -> filing = filing.copy(number = text.filter(Char::isDigit)) }, Modifier.weight(1f), singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
                        IconButton({ scanLabel(context, store, ranges) { found, label -> if (found == null || found.id == document.id) filing = filing.copy(number = "${label.second}", prefix = label.first) else messages.tryEmit(Message(context.getString(R.string.number_taken, found.title))) } }) { Icon(Icons.Rounded.QrCodeScanner, stringResource(R.string.scan_barcode)) }
                    }
                    if (filing.number.isBlank()) TextButton({
                        scope.launch { try { val next = store.ask { nextNumber(prefix) }; filing = filing.copy(number = "${next.number}", prefix = next.prefix ?: prefix) } catch (error: CancellationException) { throw error } catch (error: Exception) { problem = error.problemText(context) } }
                    }, Modifier.padding(horizontal = 8.dp)) { Text(stringResource(R.string.next_free)) }
                }
                if (document.invoice?.fromEInvoice != true) MatSection(stringResource(R.string.invoice)) {
                    val currency = document.invoice?.currency ?: "EUR"
                    OutlinedTextField(filing.amount, { filing = filing.copy(amount = it) }, Modifier.fillMaxWidth().padding(16.dp, 10.dp, 16.dp, 4.dp), singleLine = true, label = { Text(stringResource(R.string.amount)) }, suffix = { Text(currency) }, isError = filing.amount.isNotBlank() && parseAmount(filing.amount) == null, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                    OutlinedTextField(filing.invoiceNumber, { filing = filing.copy(invoiceNumber = it) }, Modifier.fillMaxWidth().padding(16.dp, 4.dp, 16.dp, 10.dp), singleLine = true, label = { Text(stringResource(R.string.invoice_number)) })
                    if (filing.amount.isNotBlank()) DayRow(stringResource(R.string.due), filing.due) { filing = filing.copy(due = it) }
                }
                if (staged && locations.size > 1) MatSection(stringResource(R.string.storage_location)) {
                    Box(Modifier.padding(16.dp, 8.dp)) { Choice(filing.location?.name ?: locations.first { it.isDefault || it == locations.last() }.name, locations.map { "${it.id}" to it.name }) { id -> filing = filing.copy(location = locations.first { "${it.id}" == id }.let { Named(it.id, it.name) }) } }
                }
            }
        }
    }
    picking?.let { list ->
        val (title, chosen) = when (list) {
            NameList.Tags -> R.string.tags to filing.tags
            NameList.Correspondents -> R.string.correspondent to listOfNotNull(filing.correspondent)
            NameList.Recipients -> R.string.recipient to listOfNotNull(filing.recipient)
            NameList.Types -> R.string.document_type to listOfNotNull(filing.type)
            NameList.Projects -> R.string.project to listOfNotNull(filing.project)
        }
        val mayCreate = list == NameList.Tags || list == NameList.Correspondents || (list == NameList.Types && me?.isAdmin == true)
        NamePicker(stringResource(title), list, chosen, list == NameList.Tags, mayCreate, { picking = null }) { names ->
            filing = when (list) {
                NameList.Tags -> filing.copy(tags = names)
                NameList.Correspondents -> filing.copy(correspondent = names.firstOrNull())
                NameList.Recipients -> filing.copy(recipient = names.firstOrNull())
                NameList.Types -> filing.copy(type = names.firstOrNull())
                NameList.Projects -> filing.copy(project = names.firstOrNull())
            }
            picking = null
        }
    }
}

/** A button that opens a short list to choose from. */
@Composable
fun Choice(shown: String, options: List<Pair<String, String>>, onChoose: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box(Modifier.heightIn(min = 48.dp), contentAlignment = Alignment.CenterStart) {
        androidx.compose.material3.OutlinedButton({ open = true }) { Text(shown) }
        DropdownMenu(open, { open = false }) { options.forEach { (key, text) -> DropdownMenuItem({ Text(text) }, { open = false; onChoose(key) }) } }
    }
}
