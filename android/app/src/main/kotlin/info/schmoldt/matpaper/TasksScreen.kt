package info.schmoldt.matpaper

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Block
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Error
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.Sync
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.PrimaryTabRow
import androidx.compose.material3.Tab
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import info.schmoldt.matkit.LocalMatColors
import info.schmoldt.matkit.MatEmpty
import info.schmoldt.matkit.MatPage
import info.schmoldt.matkit.MatRow
import info.schmoldt.matkit.MatSection
import info.schmoldt.matkit.MatSwitchRow
import info.schmoldt.matkit.problemText
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlin.math.roundToInt

private data class Board(val imports: List<PaperTask>, val groups: List<PaperTask>, val exports: List<PaperTask>, val history: List<TaskRun>) {
    val busy get() = (imports + groups + exports).any { it.busy }
}

/** Loads anew after every change, on request ([turn]) and every few seconds while [again] says so. */
@Composable
private fun <T> rememberLoaded(key: Any?, turn: Int = 0, again: (T) -> Boolean, load: suspend PaperApi.() -> T): Pair<T?, Throwable?> {
    val store = LocalStore.current
    val changes by store.changes.collectAsStateWithLifecycle()
    var value by remember(key) { mutableStateOf<T?>(null) }
    var problem by remember(key) { mutableStateOf<Throwable?>(null) }
    LaunchedEffect(key, changes, turn) {
        while (true) {
            try {
                val now = store.ask(load)
                value = now
                problem = null
                if (!again(now)) break
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                problem = error
                break
            }
            delay(3000)
        }
    }
    return value to problem
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TasksTab(go: Go) {
    var part by rememberSaveable { mutableIntStateOf(0) }
    var turn by remember { mutableIntStateOf(0) }
    val context = LocalContext.current
    val (board, problem) = rememberLoaded(Unit, turn, { it.busy }) { Board(tasks(TaskKind.Import), tasks(TaskKind.Group), tasks(TaskKind.Export), history().items) }
    Column {
        TopAppBar({ ConnectionTitle(stringResource(R.string.tasks)) })
        SignedOutBanner(go)
        PrimaryTabRow(part, containerColor = MaterialTheme.colorScheme.background) {
            listOf(R.string.imports, R.string.exports, R.string.history).forEachIndexed { index, title -> Tab(part == index, { part = index }, text = { Text(stringResource(title)) }) }
        }
        PullToRefreshBox(false, { turn++ }, Modifier.fillMaxSize()) {
            if (board == null) return@PullToRefreshBox if (problem == null) Loading() else MatEmpty(Icons.Rounded.WifiOff, stringResource(R.string.not_available), problem.problemText(context), action = stringResource(R.string.try_again)) { turn++ }
            val empty = when (part) { 0 -> board.imports.isEmpty() && board.groups.isEmpty(); 1 -> board.exports.isEmpty(); else -> board.history.isEmpty() }
            if (empty) return@PullToRefreshBox MatEmpty(if (part == 2) Icons.Rounded.History else Icons.Rounded.Sync, stringResource(listOf(R.string.no_imports, R.string.no_exports, R.string.no_runs)[part]), if (part == 2) null else stringResource(R.string.tasks_in_browser))
            LazyColumn(Modifier.fillMaxSize()) {
                when (part) {
                    0 -> {
                        items(board.groups, key = { "g${it.id}" }) { TaskRow(TaskKind.Group, it, go) }
                        items(board.imports, key = { it.id }) { TaskRow(TaskKind.Import, it, go) }
                    }
                    1 -> items(board.exports, key = { it.id }) { TaskRow(TaskKind.Export, it, go) }
                    else -> items(board.history, key = { it.id }) { RunRow(it, true, go) }
                }
            }
        }
    }
}

@Composable
private fun TaskRow(kind: TaskKind, task: PaperTask, go: Go) {
    val store = LocalStore.current
    val app = LocalContext.current.paper
    val name = if (kind == TaskKind.Group) stringResource(R.string.group_name, task.name) else task.name
    val state = when {
        task.busy -> stringResource(R.string.running)
        !task.enabled -> stringResource(R.string.switched_off)
        task.lastRun == null -> stringResource(R.string.never_ran)
        else -> listOfNotNull(stateText(task.lastRun.state), showMoment(task.lastRun.startedAt)).joinToString(" · ")
    }
    MatRow(name, Modifier.testTag("task"), subtitle = state, trailing = {
        if (task.busy) IconButton({ app.perform(store) { stop(kind, task.id) } }) { Icon(Icons.Rounded.Stop, stringResource(R.string.stop)) }
        else IconButton({ app.perform(store) { runNow(kind, task.id) } }) { Icon(Icons.Rounded.PlayArrow, stringResource(R.string.run_now)) }
    }, chevron = true) { go.task(kind, task.id) }
}

@Composable
private fun stateText(state: String) = when (state) {
    "running" -> stringResource(R.string.running)
    "success" -> stringResource(R.string.succeeded)
    "failed" -> stringResource(R.string.failed)
    "cancelled" -> stringResource(R.string.cancelled)
    else -> state
}

@Composable
private fun RunRow(run: TaskRun, withName: Boolean, go: Go) {
    val moment = showMoment(run.startedAt)
    val colors = LocalMatColors.current
    MatRow(if (withName) run.taskName ?: moment.orEmpty() else moment.orEmpty(), subtitle = listOfNotNull(stateText(run.state), moment.takeIf { withName && run.taskName != null }).joinToString(" · "), value = run.itemsProcessed?.toString(), trailing = {
        when (run.state) {
            "running" -> CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            "success" -> Icon(Icons.Rounded.CheckCircle, null, tint = colors.ok)
            "failed" -> Icon(Icons.Rounded.Error, null, tint = colors.error)
            else -> Icon(Icons.Rounded.Block, null, tint = MaterialTheme.colorScheme.outline)
        }
    }) { go.run(run.id) }
}

@Composable
fun TaskPage(kind: TaskKind, id: Long, go: Go) {
    val store = LocalStore.current
    val context = LocalContext.current
    val app = context.paper
    val (loaded, problem) = rememberLoaded(kind to id, 0, { it.first?.busy == true }) { tasks(kind).firstOrNull { it.id == id } to runs(kind, id) }
    val task = loaded?.first
    MatPage(task?.name.orEmpty(), go.back) {
        when {
            task != null -> {
                MatSection {
                    MatSwitchRow(stringResource(R.string.switched_on), task.enabled) { on -> app.perform(store) { setEnabled(kind, id, on) } }
                    task.group?.let { MatRow(stringResource(R.string.schedule), value = stringResource(R.string.with_group, it.name)) } ?: MatRow(stringResource(R.string.schedule), value = scheduleText(task.cron))
                    showMoment(task.nextRun)?.let { MatRow(stringResource(R.string.next_run), value = it) }
                    task.storageLocation?.let { MatRow(stringResource(R.string.storage_location), value = it.name) }
                    if (task.busy) MatRow(stringResource(R.string.stop), icon = Icons.Rounded.Stop, color = LocalMatColors.current.error) { app.perform(store) { stop(kind, id) } }
                    else MatRow(stringResource(R.string.run_now), Modifier.testTag("runNow"), icon = Icons.Rounded.PlayArrow, color = MaterialTheme.colorScheme.primary) { app.perform(store) { runNow(kind, id) } }
                }
                if (task.rules.isNotEmpty()) MatSection(stringResource(R.string.rules_in_order)) { task.rules.forEach { rule -> MatRow(rule.name, chevron = true) { go.task(TaskKind.Import, rule.id) } } }
                if (loaded.second.isNotEmpty()) MatSection(stringResource(R.string.last_runs)) { loaded.second.forEach { RunRow(it, false, go) } }
            }
            loaded != null -> Text(stringResource(R.string.not_available))
            problem != null -> Text(problem.problemText(context), color = MaterialTheme.colorScheme.error)
            else -> CircularProgressIndicator()
        }
    }
}

/** The five fields of a schedule in words, for those the browser offers; any other as it is. */
@Composable
fun scheduleText(cron: String?): String {
    val fields = cron?.trim()?.split(Regex("\\s+"))?.takeIf { it.size == 5 } ?: return stringResource(R.string.by_hand)
    val (minute, hour, day, month, week) = fields
    val at = minute.toIntOrNull()
    val time = hour.toIntOrNull()?.let { h -> at?.let { String.format(java.util.Locale.ROOT, "%d:%02d", h, it) } }
    val every = Regex("""\*/(\d+)""").matchEntire(minute)?.groupValues?.get(1)?.toInt()
    val rest = month == "*" && week == "*"
    return when {
        rest && day == "*" && hour == "*" && every != null -> stringResource(R.string.every_minutes, every)
        rest && day == "*" && hour == "*" && at != null -> stringResource(R.string.hourly_at, at)
        rest && day == "*" && time != null -> stringResource(R.string.daily_at, time)
        month == "*" && day == "*" && time != null && week.toIntOrNull() in 0..7 -> stringResource(R.string.weekly_at, java.time.DayOfWeek.of((week.toInt() + 6) % 7 + 1).getDisplayName(java.time.format.TextStyle.FULL, androidx.compose.ui.platform.LocalConfiguration.current.locales[0]), time)
        rest && day.toIntOrNull() != null && time != null -> stringResource(R.string.monthly_at, day.toInt(), time)
        else -> cron
    }
}

@Composable
fun RunPage(id: Long, go: Go) {
    val context = LocalContext.current
    val (run, problem) = rememberLoaded(id, 0, { it.state == "running" }) { run(id) }
    MatPage(run?.taskName ?: stringResource(R.string.run), go.back) {
        if (run != null) {
            MatSection {
                MatRow(stringResource(R.string.status), value = stateText(run.state))
                MatRow(stringResource(R.string.started), value = showMoment(run.startedAt) ?: "–")
                run.durationSeconds?.let { MatRow(stringResource(R.string.duration), value = it.roundToInt().let { seconds -> if (seconds < 60) "$seconds s" else "${seconds / 60} min ${seconds % 60} s" }) }
                run.itemsProcessed?.let { MatRow(stringResource(R.string.processed), value = "$it") }
            }
            MatSection(stringResource(R.string.log)) {
                Box(Modifier.padding(16.dp)) { SelectionContainer { Text(run.log?.trim()?.ifEmpty { null } ?: stringResource(R.string.no_log), style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace) } }
            }
        } else if (problem != null) Text(problem.problemText(context), color = MaterialTheme.colorScheme.error) else CircularProgressIndicator()
    }
}
