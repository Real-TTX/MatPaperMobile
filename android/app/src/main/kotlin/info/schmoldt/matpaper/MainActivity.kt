package info.schmoldt.matpaper

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.DocumentScanner
import androidx.compose.material.icons.rounded.Inbox
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Sync
import androidx.compose.material3.Badge
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteScaffold
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.IntentCompat
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import info.schmoldt.matkit.MatAccent
import info.schmoldt.matkit.MatMessageHost
import info.schmoldt.matkit.MatSignInScreen
import info.schmoldt.matkit.MatTheme
import info.schmoldt.matkit.SignInModel
import kotlinx.coroutines.flow.MutableStateFlow

/** What came from outside and waits until the page that takes it is there. */
object Arrivals {
    val files = MutableStateFlow<List<Uri>>(emptyList())
    val scan = MutableStateFlow(false)
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) take(intent)
        setContent { MatTheme(MatAccent.Paper) { Root() } }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        take(intent)
    }

    override fun onStart() {
        super.onStart()
        paper.outbox.start()
    }

    private fun take(intent: Intent) {
        when (intent.action) {
            Intent.ACTION_SEND -> IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)?.let { Arrivals.files.value = listOf(it) }
            Intent.ACTION_SEND_MULTIPLE -> IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)?.let { Arrivals.files.value = it }
            "info.schmoldt.matpaper.SCAN" -> Arrivals.scan.value = true
        }
        // only what an app hands over as content: never a path into this app's own files
        Arrivals.files.value = Arrivals.files.value.filter { it.scheme == "content" && it.authority != "$packageName.files" }
    }
}

@OptIn(ExperimentalComposeUiApi::class)
@Composable
private fun Root() {
    val app = LocalContext.current.paper
    val connections by app.connections.connections.collectAsStateWithLifecycle()
    val shown by app.connections.shownId.collectAsStateWithLifecycle()
    Surface(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }, color = MaterialTheme.colorScheme.background) {
        Box {
            val current = connections.firstOrNull { it.id == shown } ?: connections.firstOrNull()
            if (current == null) MatSignInScreen(app.signIn, viewModel<SignInModel>(), app.http, app.connections) {}
            else androidx.compose.runtime.key(current.id) { CompositionLocalProvider(LocalStore provides app.store(current)) { Pages() } }
            MatMessageHost(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().imePadding().padding(bottom = 80.dp))
        }
    }
}

/** Where the app can go. */
class Go(val document: (Long) -> Unit, val review: (Long) -> Unit, val edit: (Long) -> Unit, val viewer: (Long) -> Unit, val text: (Long) -> Unit, val connect: (String) -> Unit,
         val connection: (String) -> Unit, val task: (TaskKind, Long) -> Unit, val run: (Long) -> Unit, val back: () -> Unit)

@Composable
private fun Pages() {
    val app = LocalContext.current.paper
    val nav = rememberNavController()
    val open = { route: String -> nav.navigate(route) { launchSingleTop = true } }
    val go = remember(nav) {
        Go({ open("document/$it") }, { open("review/$it") }, { open("edit/$it") }, { open("viewer/$it") }, { open("text/$it") }, { open("connect?address=${Uri.encode(it)}") },
            { open("connection/$it") }, { kind, id -> open("task/${kind.name}/$id") }, { open("run/$it") }, { if (nav.previousBackStackEntry != null) nav.popBackStack() })
    }
    val id = listOf(navArgument("id") { type = NavType.LongType })
    NavHost(nav, "main") {
        composable("main") { Tabs(go) }
        composable("document/{id}", id) { DocumentPage(it.arguments!!.getLong("id"), go) }
        composable("review/{id}", id) { ReviewPage(it.arguments!!.getLong("id"), go) }
        composable("edit/{id}", id) { EditPage(it.arguments!!.getLong("id"), go) }
        composable("viewer/{id}", id) { ViewerPage(it.arguments!!.getLong("id"), go) }
        composable("text/{id}", id) { TextPage(it.arguments!!.getLong("id"), go) }
        composable("run/{id}", id) { RunPage(it.arguments!!.getLong("id"), go) }
        composable("task/{kind}/{id}", id) { TaskPage(TaskKind.valueOf(it.arguments!!.getString("kind")!!), it.arguments!!.getLong("id"), go) }
        composable("connection/{connection}") { ConnectionPage(it.arguments!!.getString("connection")!!, go) }
        composable("connect?address={address}", listOf(navArgument("address") { defaultValue = "" })) {
            MatSignInScreen(app.signIn, viewModel<SignInModel>(), app.http, app.connections, it.arguments!!.getString("address")!!, go.back) { go.back(); app.outbox.start() }
        }
    }
}

private enum class Tab(val title: Int, val icon: ImageVector) {
    Documents(R.string.documents, Icons.Rounded.Description), Inbox(R.string.inbox, Icons.Rounded.Inbox), Scan(R.string.scan, Icons.Rounded.DocumentScanner),
    Tasks(R.string.tasks, Icons.Rounded.Sync), Settings(R.string.settings, Icons.Rounded.Settings)
}

@Composable
private fun Tabs(go: Go) {
    val store = LocalStore.current
    val me by store.me.collectAsStateWithLifecycle()
    val waiting by store.inboxCount.collectAsStateWithLifecycle()
    val arrived by Arrivals.files.collectAsStateWithLifecycle()
    val scan by Arrivals.scan.collectAsStateWithLifecycle()
    var tab by rememberSaveable { mutableStateOf(Tab.Documents) }
    LifecycleResumeEffect(store.id) {
        store.refresh()
        onPauseOrDispose { }
    }
    LaunchedEffect(arrived, scan) { if (arrived.isNotEmpty() || scan) tab = Tab.Scan }
    val tabs = Tab.entries.filter { (it != Tab.Tasks || me?.managesTasks == true) && (it != Tab.Inbox || me?.hasInbox != false) }
    if (tab !in tabs) tab = Tab.Documents
    val states = rememberSaveableStateHolder()
    NavigationSuiteScaffold(navigationSuiteItems = {
        tabs.forEach { entry ->
            item(
                selected = tab == entry, onClick = { tab = entry }, modifier = Modifier.testTag("tab${entry.name}"), icon = { Icon(entry.icon, null) }, label = { Text(stringResource(entry.title), maxLines = 1, softWrap = false, letterSpacing = 0.sp) },
                badge = if (entry == Tab.Inbox && waiting > 0) ({ Badge { Text("$waiting") } }) else null,
            )
        }
    }, containerColor = MaterialTheme.colorScheme.background) {
        states.SaveableStateProvider(tab.name) {
            when (tab) {
                Tab.Documents -> DocumentsTab(go)
                Tab.Inbox -> InboxTab(go)
                Tab.Scan -> ScanTab(go)
                Tab.Tasks -> TasksTab(go)
                Tab.Settings -> SettingsTab(go)
            }
        }
    }
}
