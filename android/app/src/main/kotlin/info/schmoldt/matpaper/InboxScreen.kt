package info.schmoldt.matpaper

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Inbox
import androidx.compose.material.icons.rounded.PlaylistPlay
import androidx.compose.material.icons.rounded.RadioButtonUnchecked
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedIconButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import info.schmoldt.matkit.LocalMatColors
import info.schmoldt.matkit.MatEmpty
import info.schmoldt.matkit.MatRow
import info.schmoldt.matkit.MatSection
import info.schmoldt.matkit.isWideLayout
import info.schmoldt.matkit.matReadableWidth
import info.schmoldt.matkit.problemText
import info.schmoldt.matkit.Message
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun InboxTab(go: Go) {
    val store = LocalStore.current
    val waiting = listModel("pending")
    val ignored = listModel("ignored")
    val waitingState by waiting.state.collectAsStateWithLifecycle()
    val ignoredState by ignored.state.collectAsStateWithLifecycle()
    var showIgnored by rememberSaveable(store.id) { mutableStateOf(false) }
    var selected by rememberSaveable(store.id) { mutableStateOf<Long?>(null) }
    val wide = isWideLayout()
    val model = if (showIgnored) ignored else waiting
    val state = if (showIgnored) ignoredState else waitingState
    val open = { document: PaperDocument -> if (wide) selected = document.id else if (document.isPending) go.review(document.id) else go.document(document.id) }
    ListAndDocument(selected, {
        Column {
            TopAppBar({ ConnectionTitle(stringResource(R.string.inbox)) }, actions = {
                waitingState.items.firstOrNull()?.let { first -> IconButton({ go.review(first.id) }, Modifier.testTag("reviewAll")) { Icon(Icons.Rounded.PlaylistPlay, stringResource(R.string.one_by_one)) } }
            })
            SignedOutBanner(go)
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)) {
                SegmentedButton(!showIgnored, { showIgnored = false }, SegmentedButtonDefaults.itemShape(0, 2)) { Text(stringResource(R.string.waiting_count, waitingState.total)) }
                SegmentedButton(showIgnored, { showIgnored = true }, SegmentedButtonDefaults.itemShape(1, 2)) { Text(stringResource(R.string.ignored_count, ignoredState.total)) }
            }
            DocumentsBody(model, state, rememberLazyListState(), if (wide) selected else null, false, {
                if (showIgnored) MatEmpty(Icons.Rounded.VisibilityOff, stringResource(R.string.nothing_ignored)) else MatEmpty(Icons.Rounded.Inbox, stringResource(R.string.inbox_empty), stringResource(R.string.inbox_empty_hint))
            }, open)
        }
    }) { id ->
        val document = (waitingState.items + ignoredState.items).firstOrNull { it.id == id }
        if (document?.isPending == true) ReviewDocument(id, go, null, inPane = true) {
            val rest = waitingState.items
            selected = (rest.getOrNull(rest.indexOfFirst { it.id == id } + 1) ?: rest.firstOrNull { it.id != id })?.id
        } else DocumentPage(id, go, inPane = true) { selected = null }
    }
}

/** Where the review is ("2 of 7") and how it steps. */
class Position(val index: Int, val count: Int, val step: (Int) -> Unit)

/** One waiting document after the other: a decision shows the next one at once. */
@Composable
fun ReviewPage(start: Long, go: Go) {
    val store = LocalStore.current
    val context = LocalContext.current
    var ids by rememberSaveable { mutableStateOf<LongArray?>(null) }
    var index by rememberSaveable { mutableIntStateOf(0) }
    var forward by remember { mutableStateOf(true) }
    var problem by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) {
        if (ids != null) return@LaunchedEffect
        try {
            val page = store.ask { documents(DocumentFilter(), "pending", pageSize = 200) }
            page.items.forEach { store.known[it.id] = it }
            val all = page.items.map { it.id }
            ids = (if (start in all) all else listOf(start) + all).toLongArray()
            index = ids!!.indexOf(start)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            problem = error.problemText(context)
        }
    }
    val all = ids
    when {
        all == null -> problem?.let { MatEmpty(Icons.Rounded.Inbox, stringResource(R.string.not_available), it, action = stringResource(R.string.back), onAction = go.back) } ?: Loading()
        all.isEmpty() -> MatEmpty(Icons.Rounded.CheckCircle, stringResource(R.string.all_done), stringResource(R.string.inbox_empty), action = stringResource(R.string.show_inbox), onAction = go.back)
        else -> AnimatedContent(all[index.coerceIn(all.indices)], transitionSpec = {
            val side = if (forward) 1 else -1
            (slideInHorizontally { it / 4 * side } + fadeIn()) togetherWith (slideOutHorizontally { -it / 4 * side } + fadeOut())
        }, label = "review") { id ->
            ReviewDocument(id, go, Position(all.indexOf(id).coerceAtLeast(0), all.size) { by -> forward = by > 0; index = (index + by).coerceIn(all.indices) }) {
                forward = true
                val rest = all.filter { it != id }.toLongArray()
                ids = rest
                index = index.coerceIn(0, maxOf(0, rest.size - 1))
            }
        }
    }
}

/** A waiting document with what MatPaper suggests and the decisions at the bottom. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ReviewDocument(id: Long, go: Go, position: Position?, inPane: Boolean = false, onDecided: () -> Unit) {
    val store = LocalStore.current
    val context = LocalContext.current
    val app = context.paper
    val me by store.me.collectAsStateWithLifecycle()
    val (document, problem) = rememberDocument(id)
    var suggestions by remember(id) { mutableStateOf<Suggestions?>(null) }
    var correspondent by remember(id) { mutableStateOf<Named?>(null) }
    var takeNumber by remember(id) { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    LaunchedEffect(id, document?.isReading) { if (document?.isReading == false && me?.hasInbox == true) runCatching { suggestions = store.ask { suggestions(id) } } }

    fun confirm(document: PaperDocument) {
        val fields = buildMap<String, JsonElement> {
            put("review", JsonPrimitive("reviewed"))
            correspondent?.let {
                put("correspondent", if (it.id > 0) json(it.id) else json(it.name))
                if (it.id == 0L) put("createNames", JsonPrimitive(true))
            }
            // MatPaper confirms the recipient only when the request names it; it is on the page, so the person saw it
            if (me?.hasRecipients == true) document.recipient?.let { put("recipient", json(it.id)) }
            suggestions?.takeIf { takeNumber }?.let { found -> put("archiveSerialNumber", json(found.archiveSerialNumber)); found.archiveNumberPrefix?.let { put("archiveNumberPrefix", json(it)) } }
        }
        app.perform(store, Message(context.getString(R.string.confirmed_done, document.title))) { change(document.id, fields) }
        onDecided()
    }

    fun ignore(document: PaperDocument) {
        app.perform(store, Message(context.getString(R.string.ignored_done, document.title), context.getString(R.string.undo)) { app.perform(store) { change(document.id, mapOf("review" to JsonPrimitive("pending"))) } }) {
            change(document.id, mapOf("review" to JsonPrimitive("ignored")))
        }
        onDecided()
    }

    Scaffold(topBar = {
        TopAppBar({
            Column {
                Text(document?.title.orEmpty(), maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleMedium)
                if (position != null) Text(stringResource(R.string.of, position.index + 1, position.count), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }, navigationIcon = { if (!inPane) BackButton(go) }, actions = {
            if (position != null && position.count > 1) {
                IconButton({ position.step(-1) }, enabled = position.index > 0) { Icon(Icons.AutoMirrored.Rounded.KeyboardArrowLeft, stringResource(R.string.previous)) }
                IconButton({ position.step(1) }, enabled = position.index < position.count - 1) { Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, stringResource(R.string.next)) }
            }
            if (document != null) DocumentActions(document, go, onDecided)
        })
    }, bottomBar = {
        if (document != null && me?.canFile == true && document.canEdit) Surface(color = MaterialTheme.colorScheme.surfaceContainerLow, shadowElevation = 6.dp) {
            Row(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 10.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                if (me?.canDelete == true && document.isOwner) OutlinedIconButton({ deleting = true }, Modifier.testTag("delete")) { Icon(Icons.Rounded.DeleteOutline, stringResource(R.string.delete), tint = LocalMatColors.current.error) }
                if (document.mayBeIgnored) OutlinedButton({ ignore(document) }) { Text(stringResource(R.string.ignore)) }
                Spacer(Modifier.weight(1f))
                Button({ confirm(document) }, Modifier.heightIn(min = 48.dp).testTag("confirm"), enabled = !document.isReading) {
                    Icon(Icons.Rounded.Check, null, Modifier.padding(end = 8.dp))
                    Text(stringResource(R.string.confirm))
                }
            }
        }
    }, containerColor = MaterialTheme.colorScheme.background) { padding ->
        Box(Modifier.padding(padding).fillMaxSize()) {
            if (document == null) return@Box if (problem == null) Loading() else MatEmpty(Icons.Rounded.Inbox, stringResource(R.string.not_available), problem.problemText(context))
            val facts = @Composable {
                Suggested(document, suggestions, correspondent, takeNumber, { correspondent = it }) { takeNumber = it }
                DocumentFacts(document, go)
            }
            if (isWideLayout() && !inPane) Row(Modifier.padding(16.dp), Arrangement.spacedBy(24.dp)) {
                Box(Modifier.weight(1.1f).fillMaxHeight(), contentAlignment = Alignment.TopCenter) { FirstPage(document, Modifier.fillMaxHeight()) { go.viewer(document.id) } }
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(18.dp)) { facts() }
            } else Column(Modifier.verticalScroll(rememberScrollState()).fillMaxWidth().padding(16.dp), Arrangement.spacedBy(18.dp), Alignment.CenterHorizontally) {
                FirstPage(document, Modifier.widthIn(max = 380.dp).fillMaxWidth(0.82f)) { go.viewer(document.id) }
                Column(Modifier.matReadableWidth(), verticalArrangement = Arrangement.spacedBy(18.dp)) { facts() }
            }
        }
    }
    if (deleting && document != null) DeleteQuestion(document, me!!, { deleting = false }, onDecided)
}

/** What MatPaper found beyond the filing: a tap takes it, a second tap puts it back. */
@Composable
private fun Suggested(document: PaperDocument, found: Suggestions?, correspondent: Named?, takeNumber: Boolean, onCorrespondent: (Named?) -> Unit, onNumber: (Boolean) -> Unit) {
    val existing = found?.existingCorrespondent?.takeIf { it.id != document.correspondent?.id }
    val new = found?.correspondents.orEmpty().filter { name -> document.correspondent == null && !name.equals(existing?.name, true) }.take(3)
    val number = found?.archiveSerialNumber?.takeIf { document.archiveSerialNumber == null }
    if (existing == null && new.isEmpty() && number == null) return
    val mark = @Composable { taken: Boolean -> Icon(if (taken) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked, if (taken) stringResource(R.string.taken) else null, tint = if (taken) LocalMatColors.current.ok else MaterialTheme.colorScheme.outline) }
    MatSection(stringResource(R.string.suggested), stringResource(R.string.suggested_hint)) {
        existing?.let { name -> val taken = correspondent?.id == name.id; MatRow(name.name, Modifier.testTag("suggestion"), subtitle = stringResource(R.string.correspondent), trailing = { mark(taken) }) { onCorrespondent(if (taken) null else name) } }
        new.forEach { name -> val taken = correspondent?.id == 0L && correspondent.name == name; MatRow(name, Modifier.testTag("suggestion"), subtitle = stringResource(R.string.new_correspondent), trailing = { mark(taken) }) { onCorrespondent(if (taken) null else Named(0, name)) } }
        number?.let { MatRow("${found.archiveNumberPrefix ?: "ASN"} $it", subtitle = stringResource(R.string.number_from_label), trailing = { mark(takeNumber) }) { onNumber(!takeNumber) } }
    }
}
