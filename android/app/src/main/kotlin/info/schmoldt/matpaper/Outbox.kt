package info.schmoldt.matpaper

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.graphics.Rect
import android.graphics.pdf.PdfDocument
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.exifinterface.media.ExifInterface
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import info.schmoldt.matkit.MatApiError
import info.schmoldt.matkit.matJson
import info.schmoldt.matkit.needsSignIn
import info.schmoldt.matkit.problemText
import info.schmoldt.matkit.safeFileName
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.MultipartBody
import okhttp3.RequestBody.Companion.asRequestBody
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit

/** A file on its way into the inbox of a MatPaper. It stays on the device until the server says that it has it. */
@Serializable
data class OutboxItem(
    val id: String, val connection: String, val fileName: String, val title: String? = null, val recipient: Named? = null, val state: State = State.Waiting,
    /** What the server answered or why it did not go. */
    val status: String? = null, val document: Long? = null,
) {
    enum class State { Waiting, Uploading, Done, Refused }

    val isOpen get() = state != State.Done
}

class Outbox(private val context: Context) {
    private val folder = File(context.filesDir, "outbox").apply { mkdirs() }
    private val index = File(folder, "index.json")
    private val list = MutableStateFlow(runCatching { matJson.decodeFromString<List<OutboxItem>>(index.readText()) }.getOrDefault(emptyList())
        .map { if (it.state == OutboxItem.State.Uploading) it.copy(state = OutboxItem.State.Waiting) else it })

    val items: StateFlow<List<OutboxItem>> = list

    fun file(item: OutboxItem) = File(folder, "${item.id}/${item.fileName}")

    /** Takes files into the queue; [prepare] writes each one to its place. */
    suspend fun add(connection: String, fileName: String, title: String?, recipient: Named?, prepare: (File) -> Unit) = withContext(Dispatchers.IO) {
        val item = OutboxItem(UUID.randomUUID().toString(), connection, safeFileName(fileName), title?.trim()?.ifEmpty { null }, recipient)
        val file = file(item)
        file.parentFile?.mkdirs()
        try {
            prepare(file)
            if (file.length() == 0L) throw IOException("empty")
        } catch (error: Exception) {
            file.parentFile?.deleteRecursively()
            throw error
        }
        update { it + item }
        start()
    }

    @Synchronized
    fun update(change: (List<OutboxItem>) -> List<OutboxItem>) {
        val new = change(list.value)
        val part = File(folder, "index.part")
        part.writeText(matJson.encodeToString(new))
        if (!part.renameTo(index)) throw IOException("The queue could not be written")
        list.value = new
    }

    fun set(id: String, change: (OutboxItem) -> OutboxItem) = update { all -> all.map { if (it.id == id) change(it) else it } }

    fun remove(id: String) {
        update { all -> all.filter { it.id != id } }
        File(folder, id).deleteRecursively()
    }

    fun removeAll(connection: String) = list.value.filter { it.connection == connection }.forEach { remove(it.id) }

    fun clearDone() = list.value.filter { !it.isOpen }.forEach { remove(it.id) }

    fun retry(id: String) {
        set(id) { it.copy(state = OutboxItem.State.Waiting, status = null) }
        start()
    }

    fun start() {
        if (list.value.none { it.state == OutboxItem.State.Waiting }) return
        val work = OneTimeWorkRequestBuilder<UploadWorker>()
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS).build()
        // appended: what comes while a run ends is not forgotten
        WorkManager.getInstance(context).enqueueUniqueWork("outbox", ExistingWorkPolicy.APPEND_OR_REPLACE, work)
    }
}

class UploadWorker(context: Context, parameters: WorkerParameters) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val app = applicationContext as PaperApp
        var again = false
        while (true) {
            val item = app.outbox.items.value.firstOrNull { it.state == OutboxItem.State.Waiting && it.connection !in app.connections.signedOut.value } ?: break
            val connection = app.connections.find(item.connection)
            if (connection == null) {
                app.outbox.set(item.id) { it.copy(state = OutboxItem.State.Refused, status = app.getString(R.string.queue_disconnected)) }
                continue
            }
            val store = app.store(connection)
            app.outbox.set(item.id) { it.copy(state = OutboxItem.State.Uploading, status = null) }
            try {
                val answer = store.ask { upload(item, app.outbox.file(item)) }
                val entry = answer.documents.firstOrNull()
                when (entry?.status) {
                    "created", "duplicate" -> {
                        app.outbox.set(item.id) { it.copy(state = OutboxItem.State.Done, status = entry.status, document = entry.id) }
                        app.outbox.file(item).delete()
                        store.changed()
                    }
                    else -> app.outbox.set(item.id) { it.copy(state = OutboxItem.State.Refused, status = entry?.status ?: answer.failed.firstOrNull() ?: app.getString(R.string.queue_refused)) }
                }
            } catch (error: CancellationException) {
                app.outbox.set(item.id) { it.copy(state = OutboxItem.State.Waiting) }
                throw error
            } catch (error: Exception) {
                val refused = error is MatApiError && error.status in 400..499 && !error.needsSignIn && error.status !in listOf(408, 429)
                app.outbox.set(item.id) { it.copy(state = if (refused) OutboxItem.State.Refused else OutboxItem.State.Waiting, status = error.problemText(app)) }
                if (!refused && !error.needsSignIn) {
                    again = true
                    break
                }
            }
        }
        if (again) Result.retry() else Result.success()
    }
}

suspend fun PaperApi.upload(item: OutboxItem, file: File): UploadAnswer {
    val type = MimeTypeMap.getSingleton()?.getMimeTypeFromExtension(file.extension.lowercase()) ?: "application/octet-stream"
    val body = MultipartBody.Builder().setType(MultipartBody.FORM)
        .addFormDataPart("file", item.fileName, file.asRequestBody(type.toMediaTypeOrNull()))
        .apply {
            item.title?.let { addFormDataPart("title", it) }
            item.recipient?.let { addFormDataPart("recipient", "${it.id}") }
        }.build()
    return matJson.decodeFromString(client.patient.text(client.request("documents", "POST", body = body)))
}

/** What another app or the pickers hand over: the name and the bytes of a content address. */
object Incoming {
    fun name(context: Context, uri: Uri): String {
        val name = runCatching {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
        }.getOrNull() ?: uri.lastPathSegment?.substringAfterLast('/') ?: "document"
        if ('.' in name) return name
        val extension = context.contentResolver.getType(uri)?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
        return if (extension == null) name else "$name.$extension"
    }

    fun copy(context: Context, uri: Uri, to: File) {
        val input = context.contentResolver.openInputStream(uri) ?: throw IOException("not readable")
        input.use { from -> to.outputStream().use { from.copyTo(it) } }
    }

    /** Photos of a letter as one PDF, a page (A4 wide) for each. */
    fun photosToPdf(context: Context, photos: List<Uri>, to: File) {
        val pdf = PdfDocument()
        try {
            photos.forEachIndexed { index, uri ->
                val bitmap = upright(context, uri)
                val width = if (bitmap.width <= bitmap.height) 595 else 842
                val height = width * bitmap.height / bitmap.width
                val page = pdf.startPage(PdfDocument.PageInfo.Builder(width, height, index + 1).create())
                page.canvas.drawBitmap(bitmap, null, Rect(0, 0, width, height), null)
                pdf.finishPage(page)
                bitmap.recycle()
            }
            to.outputStream().use(pdf::writeTo)
        } finally {
            pdf.close()
        }
    }

    private fun upright(context: Context, uri: Uri): Bitmap {
        val resolver = context.contentResolver
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= 2400) sample *= 2
        val bitmap = resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample }) } ?: throw IOException("no picture")
        val degrees = resolver.openInputStream(uri)?.use { runCatching { ExifInterface(it).rotationDegrees }.getOrDefault(0) } ?: 0
        if (degrees == 0) return bitmap
        return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, Matrix().apply { postRotate(degrees.toFloat()) }, true).also { if (it != bitmap) bitmap.recycle() }
    }
}
