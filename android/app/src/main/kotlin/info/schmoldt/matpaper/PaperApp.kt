package info.schmoldt.matpaper

import android.app.Application
import coil3.ImageLoader
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import coil3.request.crossfade
import info.schmoldt.matkit.ConnectionStore
import info.schmoldt.matkit.MatClient
import info.schmoldt.matkit.MatConnection
import info.schmoldt.matkit.MatHttp
import info.schmoldt.matkit.SignInApp
import info.schmoldt.matkit.isOffline
import info.schmoldt.matkit.matJson
import info.schmoldt.matkit.needsSignIn
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Path.Companion.toOkioPath
import java.io.File
import java.io.IOException

class PaperApp : Application(), SingletonImageLoader.Factory {
    /** Files of documents that were opened; the system may take them away. */
    val openedFiles get() = File(cacheDir, "documents")
    val http by lazy { MatHttp.client("MatPaper/${BuildConfig.VERSION_NAME} (android)") }
    val connections by lazy { ConnectionStore(this) }
    val outbox by lazy { Outbox(this) }
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val stores = mutableMapOf<String, PaperStore>()

    val signIn get() = SignInApp("MatPaper", R.drawable.logo, getString(R.string.claim), "paper.example.com", API, "matpaper-android")

    @Synchronized
    fun store(connection: MatConnection): PaperStore = stores.getOrPut(connection.id) { PaperStore(this, connection.id) }

    @Synchronized
    fun disconnect(id: String) {
        stores.remove(id)?.forget() ?: PaperStore(this, id).forget()
        outbox.removeAll(id)
        connections.remove(id)
    }

    override fun newImageLoader(context: coil3.PlatformContext): ImageLoader = ImageLoader.Builder(context)
        .components { add(OkHttpNetworkFetcherFactory(callFactory = { http })) }
        .diskCache { DiskCache.Builder().directory(cacheDir.resolve("thumbnails").toOkioPath()).maxSizeBytes(150L * 1024 * 1024).build() }
        .crossfade(true).build()

    companion object {
        const val API = "api/v1"
    }
}

/** One MatPaper: its API, who is signed in, and what the device keeps of it for the time without a connection. */
class PaperStore(private val app: PaperApp, val id: String) {
    private val kept = File(app.filesDir, "kept/$id")
    private val files = File(app.cacheDir, "documents/$id")
    /** What the lists brought last: a page shows it at once and asks for the newest. */
    val known = java.util.concurrent.ConcurrentHashMap<Long, PaperDocument>()
    private val account = MutableStateFlow(read<PaperMe>("me"))
    private val waiting = MutableStateFlow(read<Int>("waiting") ?: 0)
    private val revision = MutableStateFlow(0)

    val me: StateFlow<PaperMe?> = account
    val inboxCount: StateFlow<Int> = waiting

    /** Counts up with every change made here: the lists read anew. */
    val changes: StateFlow<Int> = revision

    val token: String? get() = app.connections.token(id)
    val api: PaperApi
        get() {
            val connection = app.connections.find(id) ?: throw IOException("disconnected")
            return PaperApi(MatClient(connection.server.toHttpUrl().newBuilder().addPathSegments(PaperApp.API).build(), token, app.http))
        }

    /** Every call goes through here: a key the server no longer accepts shows in the app. */
    suspend fun <T> ask(work: suspend PaperApi.() -> T): T = try {
        api.work()
    } catch (error: Exception) {
        if (error.needsSignIn) app.connections.markSignedOut(id)
        throw error
    }

    fun refresh() = app.scope.launch {
        runCatching { ask { me() } }.onSuccess { account.value = it; write("me", it) }
        countInbox()
    }

    suspend fun countInbox() {
        if (account.value?.hasInbox == false) return
        runCatching { ask { documents(DocumentFilter(), "pending", pageSize = 1).total } }.onSuccess { waiting.value = it; write("waiting", it) }
    }

    fun changed() {
        revision.value++
        app.scope.launch { countInbox() }
    }

    /** A list: from the server, or as it was kept when there is no connection. The second value says that it is the kept one. */
    suspend fun list(name: String, load: suspend PaperApi.() -> DocumentPage): Pair<DocumentPage, Boolean> = try {
        val page = ask(load)
        withContext(Dispatchers.IO) { write(name, page) }
        page to false
    } catch (error: IOException) {
        val old = if (error.isOffline) withContext(Dispatchers.IO) { read<DocumentPage>(name) } else null
        (old ?: throw error) to true
    }

    /** The file of a document, fetched once per version. */
    suspend fun file(document: PaperDocument): File = withContext(Dispatchers.IO) {
        val folder = File(files, "${document.id}-${document.version.take(24).filter(Char::isLetterOrDigit)}")
        val name = (document.fileName ?: "${document.id}").substringAfterLast('/').replace(Regex("""[\\/:*?"<>|\u0000-\u001f]"""), "_").takeLast(120).ifBlank { "document" }
        val file = File(folder, if (name.startsWith(".")) "_$name" else name)
        if (file.exists()) return@withContext file
        files.listFiles { other -> other.name.startsWith("${document.id}-") && other != folder }?.forEach(File::deleteRecursively)
        folder.mkdirs()
        val part = File.createTempFile("part", null, folder)
        try {
            ask {
                client.patient.open(file(document.id)).use { response ->
                    if (!response.isSuccessful) throw info.schmoldt.matkit.MatApiError.from(response.code, response.body.string())
                    part.outputStream().use { response.body.byteStream().copyTo(it) }
                }
            }
            if (!part.renameTo(file) && !file.exists()) throw IOException("rename")
        } finally {
            part.delete()
        }
        file
    }

    fun forget() {
        kept.deleteRecursively()
        files.deleteRecursively()
    }

    private inline fun <reified T> read(name: String): T? = runCatching { matJson.decodeFromString<T>(File(kept, "$name.json").readText()) }.getOrNull()

    private inline fun <reified T> write(name: String, value: T) {
        kept.mkdirs()
        // whole or not at all
        val part = File(kept, "$name.part")
        part.writeText(matJson.encodeToString(value))
        part.renameTo(File(kept, "$name.json"))
    }
}
