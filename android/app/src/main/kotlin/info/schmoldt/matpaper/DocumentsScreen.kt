package info.schmoldt.matpaper

import android.content.Context
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Sort
import androidx.compose.material.icons.rounded.ArrowDropDown
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.CloudOff
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.FilterList
import androidx.compose.material.icons.rounded.Logout
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.InputChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.VerticalDivider
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.google.android.gms.common.api.ApiException
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import info.schmoldt.matkit.MatBanner
import info.schmoldt.matkit.MatEmpty
import info.schmoldt.matkit.MatRow
import info.schmoldt.matkit.MatSection
import info.schmoldt.matkit.MatSwitchRow
import info.schmoldt.matkit.isWideLayout
import info.schmoldt.matkit.problemText
import info.schmoldt.matkit.Message
import info.schmoldt.matkit.messages
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch

data class DocumentList(
    val items: List<PaperDocument> = emptyList(), val total: Int = 0, val page: Int = 0, val loaded: Boolean = false, val refreshing: Boolean = false,
    val more: Boolean = false, val offline: Boolean = false, val problem: Throwable? = null,
    val filter: DocumentFilter = DocumentFilter(),
)

/** A list of documents (the archive, the inbox, the ignored ones): page by page, read anew after every change. */
@OptIn(FlowPreview::class)
class ListModel(private val store: PaperStore, private val review: String) : ViewModel() {
    val filter = MutableStateFlow(DocumentFilter())
    val state = MutableStateFlow(DocumentList())
    private var job: Job? = null

    init {
        viewModelScope.launch {
            // typing waits a moment, everything else does not
            combine(filter.debounce { if (it.text.isBlank() || it.text == asked?.text) 0 else 300 }.distinctUntilChanged(), store.changes) { filter, _ -> filter }.collect { load(it) }
        }
    }

    private var asked: DocumentFilter? = null

    fun refresh() = load(filter.value)

    private fun load(filter: DocumentFilter) {
        val same = asked == filter
        asked = filter
        job?.cancel()
        job = viewModelScope.launch {
            state.value = if (same) state.value.copy(refreshing = true) else DocumentList(refreshing = true, filter = filter)
            state.value = try {
                // as much as was shown, so the list does not jump back after a change
                val size = if (same) (state.value.items.size).coerceIn(PAGE, 200) else PAGE
                val (page, offline) = if (filter == DocumentFilter()) store.list(review) { documents(filter, review, pageSize = size) } else store.ask { documents(filter, review, pageSize = size) } to false
                page.items.forEach { store.known[it.id] = it }
                DocumentList(page.items, page.total, size / PAGE, true, offline = offline, filter = filter)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                state.value.copy(loaded = true, refreshing = false, problem = error)
            }
        }
    }

    fun more() {
        val now = state.value
        if (now.more || now.refreshing || now.offline || now.items.size >= now.total) return
        state.value = now.copy(more = true)
        job = viewModelScope.launch {
            try {
                val next = now.items.size / PAGE + 1
                val page = store.ask { documents(filter.value, review, next) }
                page.items.forEach { store.known[it.id] = it }
                state.value = now.copy(items = (now.items + page.items).distinctBy { it.id }, total = if (page.items.isEmpty()) now.items.size else page.total, page = next, more = false)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                state.value = now.copy(more = false, problem = error)
            }
        }
    }

    private companion object {
        const val PAGE = 50
    }
}

@Composable
fun listModel(review: String): ListModel {
    val store = LocalStore.current
    return viewModel(key = "${store.id}/$review") { ListModel(store, review) }
}

/** The rows of a list with everything around them: offline, empty, loading, the next page. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DocumentsBody(model: ListModel, state: DocumentList, listState: LazyListState, selected: Long?, showInbox: Boolean, empty: @Composable () -> Unit, onOpen: (PaperDocument) -> Unit) {
    val context = LocalContext.current
    val near by remember { derivedStateOf { (listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0) > listState.layoutInfo.totalItemsCount - 12 } }
    LaunchedEffect(near, state.items.size, state.refreshing) { if (near) model.more() }
    Column {
        if (state.offline) MatBanner(stringResource(R.string.offline), Icons.Rounded.CloudOff)
        PullToRefreshBox(state.refreshing && state.loaded, model::refresh, Modifier.fillMaxSize()) {
            when {
                state.items.isEmpty() && state.problem != null -> MatEmpty(Icons.Rounded.WifiOff, stringResource(R.string.not_available), state.problem.problemText(context), action = stringResource(R.string.try_again), onAction = { model.refresh() })
                state.items.isEmpty() && !state.loaded -> Loading()
                state.items.isEmpty() -> empty()
                else -> LazyColumn(Modifier.fillMaxSize().testTag("documents"), listState) {
                    items(state.items, key = { it.id }) { document -> DocumentRow(document, document.id == selected, showInbox) { onOpen(document) } }
                    if (state.more) item { Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() } }
                }
            }
        }
    }
}

/** Phone: the list alone. Tablet: the list and the document chosen beside it. */
@Composable
fun ListAndDocument(selected: Long?, list: @Composable () -> Unit, document: @Composable (Long) -> Unit) {
    if (!isWideLayout()) return list()
    Row {
        Box(Modifier.width(400.dp).fillMaxHeight()) { list() }
        VerticalDivider()
        Box(Modifier.weight(1f).fillMaxHeight()) {
            if (selected == null) MatEmpty(Icons.Rounded.Description, stringResource(R.string.no_document_chosen), stringResource(R.string.choose_document)) else androidx.compose.runtime.key(selected) { document(selected) }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConnectionTitle(title: String) {
    val app = LocalContext.current.paper
    val connections by app.connections.connections.collectAsStateWithLifecycle()
    val store = LocalStore.current
    var open by remember { mutableStateOf(false) }
    if (connections.size < 2) return Text(title)
    Box {
        TextButton({ open = true }) {
            Text(connections.firstOrNull { it.id == store.id }?.name ?: title, style = MaterialTheme.typography.titleLarge, maxLines = 1)
            Icon(Icons.Rounded.ArrowDropDown, stringResource(R.string.connections))
        }
        DropdownMenu(open, { open = false }) {
            connections.forEach { connection ->
                DropdownMenuItem({ Text(connection.name) }, { open = false; app.connections.show(connection.id) }, trailingIcon = { if (connection.id == store.id) Icon(Icons.Rounded.Check, null) })
            }
        }
    }
}

@Composable
fun SignedOutBanner(go: Go) {
    val app = LocalContext.current.paper
    val store = LocalStore.current
    val signedOut by app.connections.signedOut.collectAsStateWithLifecycle()
    if (store.id in signedOut) MatBanner(stringResource(R.string.signed_out), Icons.Rounded.Logout, stringResource(R.string.connect_again)) { go.connect(app.connections.find(store.id)?.server.orEmpty()) }
}

private val sortTitles = mapOf(
    Sort.Added to R.string.sort_added, Sort.Newest to R.string.sort_newest, Sort.Oldest to R.string.sort_oldest, Sort.Title to R.string.title,
    Sort.AmountDesc to R.string.sort_amount_desc, Sort.Amount to R.string.sort_amount, Sort.Asn to R.string.archive_number,
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DocumentsTab(go: Go) {
    val store = LocalStore.current
    val context = LocalContext.current
    val model = listModel("archive")
    val state by model.state.collectAsStateWithLifecycle()
    val filter by model.filter.collectAsStateWithLifecycle()
    val me by store.me.collectAsStateWithLifecycle()
    val wide = isWideLayout()
    var selected by rememberSaveable(store.id) { mutableStateOf<Long?>(null) }
    var sorting by remember { mutableStateOf(false) }
    var filtering by remember { mutableStateOf(false) }
    val listState = rememberLazyListState()
    // another search starts at its top; coming back to the page does not
    var seen by remember { mutableStateOf(state.filter) }
    LaunchedEffect(state.filter, state.loaded) {
        if (state.loaded && state.filter != seen) {
            seen = state.filter
            listState.scrollToItem(0)
        }
    }
    val open = { id: Long -> if (wide) selected = id else go.document(id) }
    ListAndDocument(selected, {
        Column {
            TopAppBar({ ConnectionTitle(stringResource(R.string.documents)) }, actions = {
                if (me?.hasArchiveNumbers == true) IconButton({ scanLabel(context, store, me!!.ranges) { found, _ -> found?.let { open(it.id) } } }) { Icon(Icons.Rounded.QrCodeScanner, stringResource(R.string.scan_barcode)) }
                Box {
                    IconButton({ sorting = true }) { Icon(Icons.AutoMirrored.Rounded.Sort, stringResource(R.string.order)) }
                    DropdownMenu(sorting, { sorting = false }) {
                        Sort.entries.filter { it != Sort.Asn || me?.hasArchiveNumbers == true }.forEach { sort ->
                            DropdownMenuItem({ Text(stringResource(sortTitles.getValue(sort))) }, { sorting = false; model.filter.value = filter.copy(sort = sort) }, trailingIcon = { if (filter.sort == sort) Icon(Icons.Rounded.Check, null) })
                        }
                    }
                }
                IconButton({ filtering = true }, Modifier.testTag("filter")) {
                    BadgedBox({ if (filter.count > 0) Badge { Text("${filter.count}") } }) { Icon(Icons.Rounded.FilterList, stringResource(R.string.filter)) }
                }
            })
            SignedOutBanner(go)
            OutlinedTextField(
                filter.text, { model.filter.value = filter.copy(text = it) }, Modifier.fillMaxWidth().padding(horizontal = 16.dp).testTag("search"), singleLine = true, shape = CircleShape,
                placeholder = { Text(stringResource(if (me?.hasArchiveNumbers == true) R.string.search_documents_number else R.string.search_documents), maxLines = 1) }, leadingIcon = { Icon(Icons.Rounded.Search, null) },
                trailingIcon = { if (filter.text.isNotEmpty()) IconButton({ model.filter.value = filter.copy(text = "") }) { Icon(Icons.Rounded.Close, stringResource(R.string.clear)) } },
            )
            FilterChips(filter) { model.filter.value = it }
            DocumentsBody(model, state, listState, if (wide) selected else null, true, {
                if (filter.isPlain) MatEmpty(Icons.Rounded.Description, stringResource(R.string.no_documents), stringResource(R.string.no_documents_hint))
                else MatEmpty(Icons.Rounded.Search, stringResource(R.string.nothing_found), action = stringResource(R.string.reset_filters)) { model.filter.value = DocumentFilter(sort = filter.sort) }
            }) { open(it.id) }
        }
    }) { DocumentPage(it, go, inPane = true, onClose = { selected = null }) }
    if (filtering) FilterSheet(filter, me, { filtering = false }) { model.filter.value = it }
}

/** What is filtered by, each with its way out. */
@Composable
private fun FilterChips(filter: DocumentFilter, onChange: (DocumentFilter) -> Unit) {
    if (filter.count == 0) return
    Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        val chip = @Composable { text: String, without: DocumentFilter ->
            InputChip(true, { onChange(without) }, { Text(text) }, trailingIcon = { Icon(Icons.Rounded.Close, stringResource(R.string.remove_filter)) })
        }
        filter.tags.forEach { chip(it.name, filter.copy(tags = filter.tags - it)) }
        filter.correspondents.forEach { chip(it.name, filter.copy(correspondents = filter.correspondents - it)) }
        filter.recipients.forEach { chip(it.name, filter.copy(recipients = filter.recipients - it)) }
        filter.type?.let { chip(it.name, filter.copy(type = null)) }
        filter.project?.let { chip(it.name, filter.copy(project = null)) }
        if (filter.from != null || filter.to != null) chip(listOf(filter.from, filter.to).joinToString(" – ") { day -> day?.let(::parseDay)?.show() ?: "…" }, filter.copy(from = null, to = null))
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FilterSheet(start: DocumentFilter, me: PaperMe?, onDismiss: () -> Unit, onDone: (DocumentFilter) -> Unit) {
    var filter by remember { mutableStateOf(start) }
    var picking by remember { mutableStateOf<NameList?>(null) }
    ModalBottomSheet({ onDone(filter); onDismiss() }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.filter), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                if (filter.count > 0) TextButton({ filter = DocumentFilter(text = filter.text, sort = filter.sort) }) { Text(stringResource(R.string.reset)) }
                Button({ onDone(filter); onDismiss() }, Modifier.testTag("filterDone")) { Text(stringResource(R.string.show)) }
            }
            MatSection {
                MatRow(stringResource(R.string.tags), value = filter.tags.names(), chevron = true) { picking = NameList.Tags }
                if (filter.tags.size > 1) MatSwitchRow(stringResource(R.string.all_tags), filter.allTags) { filter = filter.copy(allTags = it) }
                MatRow(stringResource(R.string.correspondents), value = filter.correspondents.names(), chevron = true) { picking = NameList.Correspondents }
                if (me?.hasRecipients == true) MatRow(stringResource(R.string.recipients), value = filter.recipients.names(), chevron = true) { picking = NameList.Recipients }
                MatRow(stringResource(R.string.document_type), value = filter.type?.name ?: "–", chevron = true) { picking = NameList.Types }
                MatRow(stringResource(R.string.project), value = filter.project?.name ?: "–", chevron = true) { picking = NameList.Projects }
            }
            MatSection(footer = stringResource(R.string.filter_date_hint)) {
                DayRow(stringResource(R.string.from), filter.from) { filter = filter.copy(from = it) }
                DayRow(stringResource(R.string.until), filter.to) { filter = filter.copy(to = it) }
            }
        }
    }
    picking?.let { list ->
        val (title, chosen) = when (list) {
            NameList.Tags -> R.string.tags to filter.tags
            NameList.Correspondents -> R.string.correspondents to filter.correspondents
            NameList.Recipients -> R.string.recipients to filter.recipients
            NameList.Types -> R.string.document_type to listOfNotNull(filter.type)
            NameList.Projects -> R.string.project to listOfNotNull(filter.project)
        }
        NamePicker(stringResource(title), list, chosen, list != NameList.Types && list != NameList.Projects, false, { picking = null }) {
            filter = when (list) {
                NameList.Tags -> filter.copy(tags = it)
                NameList.Correspondents -> filter.copy(correspondents = it)
                NameList.Recipients -> filter.copy(recipients = it)
                NameList.Types -> filter.copy(type = it.firstOrNull())
                NameList.Projects -> filter.copy(project = it.firstOrNull())
            }
            picking = null
        }
    }
}

private fun List<Named>.names() = if (isEmpty()) "–" else joinToString { it.name }

/** Reads the label of a paper original with the camera and finds its document; [taken] gets the document (or none) and the number. */
fun scanLabel(context: Context, store: PaperStore, ranges: List<NumberRange>, taken: (PaperDocument?, Pair<String, Long>) -> Unit) {
    val app = context.paper
    val options = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE, Barcode.FORMAT_CODE_128, Barcode.FORMAT_CODE_39, Barcode.FORMAT_DATA_MATRIX).enableAutoZoom().build()
    GmsBarcodeScanning.getClient(context, options).startScan()
        .addOnSuccessListener { code ->
            val label = parseLabel(code.rawValue.orEmpty(), ranges)
            if (label == null) {
                messages.tryEmit(Message(app.getString(R.string.no_label)))
                return@addOnSuccessListener
            }
            app.scope.launch {
                try {
                    val found = store.ask { documents(DocumentFilter("${label.first} ${label.second}"), "any").items }
                        .firstOrNull { it.archiveSerialNumber == label.second && (it.archiveNumberPrefix ?: label.first).equals(label.first, true) }
                    if (found == null) messages.emit(Message(app.getString(R.string.label_free, "${label.first} ${label.second}")))
                    found?.let { store.known[it.id] = it }
                    taken(found, label)
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    messages.emit(Message(error.problemText(app)))
                }
            }
        }
        .addOnFailureListener { messages.tryEmit(Message(app.getString(if (it is ApiException || it.message.orEmpty().isNotEmpty()) R.string.scanner_missing else R.string.no_camera))) }
}
