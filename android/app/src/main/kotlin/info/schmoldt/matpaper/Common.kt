package info.schmoldt.matpaper

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.graphics.toColorInt
import coil3.compose.SubcomposeAsyncImage
import coil3.network.NetworkHeaders
import coil3.network.httpHeaders
import coil3.request.ImageRequest
import info.schmoldt.matkit.MatRow
import info.schmoldt.matkit.problemText
import info.schmoldt.matkit.Message
import info.schmoldt.matkit.messages
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Currency

val Context.paper get() = applicationContext as PaperApp
val LocalStore = staticCompositionLocalOf<PaperStore> { error("no connection") }

/** Changes something in MatPaper. It goes on when the page is left; what went wrong is said at the bottom of the app. */
fun PaperApp.perform(store: PaperStore, done: Message? = null, after: () -> Unit = {}, work: suspend PaperApi.() -> Unit) = scope.launch {
    try {
        store.ask(work)
        store.changed()
        done?.let { messages.emit(it) }
        after()
    } catch (error: CancellationException) {
        throw error
    } catch (error: Exception) {
        store.changed()
        messages.emit(Message(error.problemText(this@perform)))
    }
}

fun LocalDate.show(): String = format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))

fun showMoment(text: String?): String? = text?.let { runCatching { Instant.parse(it).atZone(ZoneId.systemDefault()).format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)) }.getOrNull() }

fun money(amount: Double, currency: String?): String = NumberFormat.getCurrencyInstance().apply { runCatching { this.currency = Currency.getInstance(currency ?: "EUR") } }.format(amount)

fun tagColor(tag: Named): Color = runCatching { Color(tag.color!!.toColorInt()) }.getOrDefault(Color.Gray)

@Composable
fun Thumbnail(document: PaperDocument, modifier: Modifier = Modifier) {
    val store = LocalStore.current
    val context = LocalContext.current
    val request = remember(document.id, document.version, document.processing, store.id) {
        val key = "${store.id}/${document.id}/${document.version}"
        runCatching {
            ImageRequest.Builder(context).data(store.api.thumbnailUrl(document.id)).memoryCacheKey(key).diskCacheKey(key)
                .httpHeaders(NetworkHeaders.Builder().set("Authorization", "Bearer ${store.token}").build()).build()
        }.getOrNull()
    }
    val shape = RoundedCornerShape(8.dp)
    // paper is white, also at night
    Box(modifier.clip(shape).background(Color.White).border(0.5.dp, MaterialTheme.colorScheme.outlineVariant, shape), contentAlignment = Alignment.Center) {
        val empty = @Composable { Icon(Icons.Rounded.Description, null, tint = Color(0xFFB4B8BC)) }
        SubcomposeAsyncImage(request, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, alignment = Alignment.TopCenter, error = { Box(contentAlignment = Alignment.Center) { empty() } })
    }
}

@Composable
fun TagChip(tag: Named, onClick: (() -> Unit)? = null) {
    val color = tagColor(tag)
    Row(
        Modifier.clip(CircleShape).background(color.copy(alpha = 0.16f)).then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).padding(horizontal = 8.dp, vertical = 3.dp),
        horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(7.dp).background(color, CircleShape))
        Text(tag.name, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
fun DocumentRow(document: PaperDocument, selected: Boolean = false, showInbox: Boolean = true, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().background(if (selected) MaterialTheme.colorScheme.primaryContainer else Color.Transparent).clickable(onClick = onClick).testTag("document").padding(horizontal = 16.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Thumbnail(document, Modifier.width(52.dp).height(72.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(document.title.ifBlank { document.fileName ?: "–" }, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                document.invoice?.gross?.let { Text(money(it, document.invoice.currency), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            }
            Text(listOfNotNull(document.correspondent?.name, document.day?.show()).joinToString(" · "), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (showInbox && document.isPending) Text(stringResource(R.string.in_the_inbox), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
            if (document.isReading) Text(stringResource(R.string.reading_text), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (document.tags.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) { document.tags.take(4).forEach { TagChip(it) } }
        }
    }
}

@Composable
fun Loading() = Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }

/** Chooses correspondents, tags, types …: a search field over the list, the most used first. A new name (id 0) is made by MatPaper when it is saved. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NamePicker(title: String, list: NameList, chosen: List<Named>, multiple: Boolean, mayCreate: Boolean, onDismiss: () -> Unit, onDone: (List<Named>) -> Unit) {
    val store = LocalStore.current
    val context = LocalContext.current
    var entries by remember { mutableStateOf<List<NameEntry>?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    var text by remember { mutableStateOf("") }
    val picked = remember { mutableStateListOf<Named>().apply { addAll(chosen) } }
    LaunchedEffect(list) {
        try {
            entries = store.ask { names(list) }.sortedWith(compareByDescending<NameEntry> { it.documentCount }.thenBy { it.name.lowercase() })
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            problem = error.problemText(context)
        }
    }
    fun pick(name: Named) {
        if (!multiple) return onDone(listOf(name))
        if (!picked.removeAll { it.id == name.id && it.name == name.name }) picked.add(name)
    }
    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                if (multiple) Button({ onDone(picked.toList()) }) { Text(stringResource(R.string.done)) }
            }
            OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth().padding(vertical = 10.dp).testTag("pickerSearch"), singleLine = true, leadingIcon = { Icon(Icons.Rounded.Search, null) }, placeholder = { Text(stringResource(R.string.search)) })
            LazyColumn(Modifier.heightIn(min = 280.dp, max = 520.dp)) {
                val word = text.trim()
                if (mayCreate && word.isNotEmpty() && entries?.none { it.name.equals(word, ignoreCase = true) } == true) item {
                    MatRow(stringResource(R.string.create_name, word), icon = Icons.Rounded.Add) { pick(Named(0, word)); text = "" }
                }
                if (!multiple && chosen.isNotEmpty() && word.isEmpty()) item { MatRow(stringResource(R.string.no_entry)) { onDone(emptyList()) } }
                items(picked.filter { it.id == 0L && multiple }, key = { "new ${it.name}" }) { name -> MatRow(name.name, trailing = { Icon(Icons.Rounded.Check, null, tint = MaterialTheme.colorScheme.primary) }) { pick(name) } }
                items(entries.orEmpty().filter { it.name.contains(word, ignoreCase = true) }, key = { it.id }) { entry ->
                    MatRow(entry.name, value = "${entry.documentCount}", trailing = {
                        if (picked.any { it.id == entry.id }) Icon(Icons.Rounded.Check, null, tint = MaterialTheme.colorScheme.primary) else Spacer(Modifier.width(24.dp))
                    }) { pick(entry.named) }
                }
                item {
                    if (entries == null && problem == null) Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                    problem?.let { Text(it, Modifier.padding(16.dp), color = MaterialTheme.colorScheme.error) }
                }
            }
        }
    }
}
