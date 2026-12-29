package info.schmoldt.matpaper

import info.schmoldt.matkit.MatClient
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

// MatPaper's `/api/v1` (MatPaper docs/API.md) as far as the app uses it. Every call acts as the person who allowed the device; a function shows only when
// `features` of `/me` has its flag.

@Serializable
data class Named(val id: Long, val name: String, val color: String? = null)

@Serializable
data class NumberRange(val prefix: String, val name: String? = null, val digits: Int? = null)

@Serializable
data class PaperMe(
    val id: Long = 0, val username: String = "", val displayName: String? = null, val isAdmin: Boolean = false, val canWrite: Boolean = false,
    val features: List<String> = emptyList(), val archiveNumbers: ArchiveNumbers? = null,
) {
    @Serializable
    data class ArchiveNumbers(val enabled: Boolean = false, val prefix: String? = null, val digits: Int? = null, val ranges: List<NumberRange> = emptyList())

    fun has(feature: String) = feature in features
    val canFile get() = canWrite && has("filing")
    val canDelete get() = canWrite && has("delete")
    val canBlock get() = canWrite && has("block")
    val canShare get() = canWrite && has("share")
    val hasInbox get() = has("inbox")
    val hasRecipients get() = has("recipients")
    val managesTasks get() = has("tasks")
    val hasArchiveNumbers get() = archiveNumbers?.enabled == true
    val name get() = displayName?.ifBlank { null } ?: username
    val ranges: List<NumberRange> get() = archiveNumbers?.let { numbers -> numbers.ranges.ifEmpty { listOfNotNull(numbers.prefix?.let { NumberRange(it, null, numbers.digits) }) } } ?: emptyList()
}

@Serializable
data class Invoice(
    val number: String? = null, val net: Double? = null, val tax: Double? = null, val gross: Double? = null, val currency: String? = null,
    val dueDate: String? = null, val fromEInvoice: Boolean = false,
)

@Serializable
data class PaperDocument(
    val id: Long, val title: String = "", val date: String? = null, val added: String? = null, val modified: String? = null,
    val correspondent: Named? = null, val recipient: Named? = null, val documentType: Named? = null, val project: Named? = null, val tags: List<Named> = emptyList(),
    val review: String = "reviewed", val archiveSerialNumber: Long? = null, val archiveNumberPrefix: String? = null, val archiveNumberText: String? = null,
    val fileName: String? = null, val contentType: String? = null, val fileSize: Long? = null, val pageCount: Int? = null, val contentHash: String? = null,
    val invoice: Invoice? = null, val processing: String? = null, val storageLocation: Named? = null, val owner: Named? = null,
    val isCommon: Boolean = false, val isStaged: Boolean? = null, val canEdit: Boolean = true, val isOwner: Boolean = true,
) {
    val isPending get() = review == "pending"
    val isIgnored get() = review == "ignored"

    /** Only a file a storage search found can be ignored, not one that waits in the staging area (MatPaper answers 409). */
    val mayBeIgnored get() = isPending && isStaged == false

    /** Deleting takes its file for good: one that was never filed lies in the staging area only. */
    val losesFile get() = isStaged ?: isPending

    /** MatPaper blocks by the checksum of the content; a found file it has not read yet has none. */
    val canBeBlocked get() = isStaged != false || !contentHash.isNullOrEmpty()
    val isReading get() = processing == "queued" || processing == "running"
    val isUnread get() = processing == "deferred"
    val isPdf get() = contentType == "application/pdf" || fileName?.endsWith(".pdf", ignoreCase = true) == true
    val isImage get() = contentType?.startsWith("image/") == true
    val archiveText get() = archiveNumberText ?: archiveSerialNumber?.let { "${archiveNumberPrefix ?: "ASN"} $it" }

    /** The day of the document, else the day it was added. */
    val day: LocalDate? get() = date?.let { parseDay(it) } ?: added?.let { text -> runCatching { Instant.parse(text).atZone(ZoneId.systemDefault()).toLocalDate() }.getOrNull() }

    /** Of the pictures and the file: a change makes them new. */
    val version get() = contentHash ?: modified ?: "0"
}

fun parseDay(text: String): LocalDate? = runCatching { LocalDate.parse(text.take(10)) }.getOrNull()

@Serializable
data class DocumentPage(val items: List<PaperDocument> = emptyList(), val total: Int = 0, val page: Int = 1)

@Serializable
data class StorageLocation(val id: Long, val name: String, val isDefault: Boolean = false)

@Serializable
data class Suggestions(
    val correspondents: List<String> = emptyList(), val existingCorrespondent: Named? = null, val archiveSerialNumber: Long? = null, val archiveNumberPrefix: String? = null,
)

@Serializable
data class NameEntry(val id: Long, val name: String, val color: String? = null, val documentCount: Int = 0) {
    val named get() = Named(id, name, color)
}

enum class NameList(val path: String) { Correspondents("correspondents"), Recipients("recipients"), Tags("tags"), Types("document-types"), Projects("projects") }

@Serializable
data class NextNumber(val number: Long, val text: String = "", val prefix: String? = null)

@Serializable
data class ShareLink(val id: Long, val url: String)

@Serializable
data class UploadAnswer(val documents: List<Entry> = emptyList(), val failed: List<String> = emptyList()) {
    /** `status`: `created`, `duplicate` (`id` is the one that was there), `blocked`, `nostorage`. */
    @Serializable
    data class Entry(val name: String = "", val status: String = "", val id: Long? = null)
}

@Serializable
data class RunInfo(val id: Long? = null, val state: String = "", val startedAt: String? = null, val itemsProcessed: Int? = null)

/** An import rule, a group of them or an export: what the lists have in common. */
@Serializable
data class PaperTask(
    val id: Long, val name: String, val type: String? = null, val enabled: Boolean = true, val cron: String? = null, val group: Named? = null, val busy: Boolean = false,
    val lastRun: RunInfo? = null, val nextRun: String? = null, val documentCount: Int? = null, val storageLocation: Named? = null, val rules: List<Rule> = emptyList(),
) {
    @Serializable
    data class Rule(val id: Long, val name: String)
}

@Serializable
data class TaskRun(
    val id: Long, val kind: String = "", val taskId: Long? = null, val taskName: String? = null, val state: String = "", val startedAt: String? = null,
    val durationSeconds: Double? = null, val itemsProcessed: Int? = null, val log: String? = null,
)

@Serializable
data class RunList(val items: List<TaskRun> = emptyList(), val total: Int = 0)

enum class TaskKind(val path: String, val key: String) { Import("tasks/imports", "import"), Group("tasks/import-groups", "importgroup"), Export("tasks/exports", "export") }

enum class Sort(val key: String) { Added("added"), Newest("newest"), Oldest("oldest"), Title("title"), AmountDesc("amount_desc"), Amount("amount"), Asn("asn") }

/** The filter of `GET /documents`: ids, never names, so a rename changes nothing. */
@Serializable
data class DocumentFilter(
    val text: String = "", val correspondents: List<Named> = emptyList(), val recipients: List<Named> = emptyList(), val type: Named? = null, val tags: List<Named> = emptyList(),
    val allTags: Boolean = false, val project: Named? = null, val from: String? = null, val to: String? = null, val sort: Sort = Sort.Added,
) {
    val count get() = listOf(correspondents.isNotEmpty(), recipients.isNotEmpty(), type != null, tags.isNotEmpty(), project != null, from != null || to != null).count { it }
    val isPlain get() = count == 0 && text.isBlank()

    fun query(review: String): List<Pair<String, String?>> = buildList {
        add("view" to "web")
        add("review" to review)
        text.trim().ifEmpty { null }?.let { add("q" to it) }
        correspondents.forEach { add("correspondent" to "${it.id}") }
        recipients.forEach { add("recipient" to "${it.id}") }
        type?.let { add("type" to "${it.id}") }
        tags.forEach { add("tag" to "${it.id}") }
        if (allTags && tags.size > 1) add("tagMatch" to "all")
        project?.let { add("project" to "${it.id}") }
        from?.let { add("from" to it) }
        to?.let { add("to" to it) }
        if (sort != Sort.Added) add("sort" to sort.key)
    }
}

/** The label of a paper original (`ASN00017`, `RE 17`): its letters and its number. Null: another code. */
fun parseLabel(code: String, ranges: List<NumberRange>): Pair<String, Long>? {
    val match = Regex("""^\s*([\p{L}]+)[\s-]*0*(\d{1,12})\s*$""").matchEntire(code) ?: return null
    val range = ranges.firstOrNull { it.prefix.equals(match.groupValues[1], ignoreCase = true) } ?: return null
    return match.groupValues[2].toLongOrNull()?.takeIf { it > 0 }?.let { range.prefix to it }
}

class PaperApi(val client: MatClient) {
    suspend fun me(): PaperMe = client.get("me")

    suspend fun documents(filter: DocumentFilter, review: String = "archive", page: Int = 1, pageSize: Int = 50): DocumentPage =
        client.get("documents", filter.query(review) + listOf("page" to "$page", "pageSize" to "$pageSize"))

    suspend fun document(id: Long): PaperDocument = client.get("documents/$id")

    suspend fun text(id: Long): String = client.text(client.request("documents/$id/text").newBuilder().header("Accept", "text/plain").build())

    fun file(id: Long) = client.request("documents/$id/file").newBuilder().header("Accept", "*/*").build()

    fun thumbnailUrl(id: Long) = client.url("documents/$id/thumbnail").toString()

    /** Moves the file of a filed document, perhaps into a cloud: it may take its time. */
    suspend fun change(id: Long, fields: Map<String, JsonElement>): PaperDocument = client.patient.send("PATCH", "documents/$id", JsonObject(fields))

    suspend fun delete(id: Long, block: Boolean) = client.call("DELETE", "documents/$id", query = if (block) listOf("block" to "true") else emptyList())

    suspend fun restore(id: Long): PaperDocument = client.patient.send("POST", "documents/$id/restore")

    suspend fun analyze(id: Long, overwrite: Boolean): PaperDocument = client.patient.send("POST", "documents/$id/analyze", buildJsonObject { put("overwrite", overwrite) })

    suspend fun process(id: Long): PaperDocument = client.send("POST", "documents/$id/process")

    suspend fun suggestions(id: Long): Suggestions = client.patient.get("documents/$id/suggestions")

    suspend fun storageLocations(): List<StorageLocation> = client.get("storage-locations")

    suspend fun names(list: NameList): List<NameEntry> = client.get(list.path)

    suspend fun nextNumber(prefix: String?): NextNumber = client.get("archive-numbers/next", listOf("prefix" to prefix))

    suspend fun shareLink(id: Long, expires: Instant): ShareLink = client.send("POST", "documents/$id/share-links", buildJsonObject { put("expires", expires.toString()) })

    suspend fun tasks(kind: TaskKind): List<PaperTask> = client.get(kind.path)

    suspend fun runs(kind: TaskKind, id: Long): List<TaskRun> = client.get("${kind.path}/$id/runs", listOf("limit" to "8"))

    suspend fun history(): RunList = client.get("tasks/runs", listOf("pageSize" to "50"))

    suspend fun run(id: Long): TaskRun = client.get("tasks/runs/$id")

    suspend fun runNow(kind: TaskKind, id: Long) = client.call("POST", "${kind.path}/$id/run")

    suspend fun stop(kind: TaskKind, id: Long) = client.call("POST", "tasks/runs/cancel", buildJsonObject { put("kind", kind.key); put("taskId", id) })

    suspend fun setEnabled(kind: TaskKind, id: Long, enabled: Boolean) = client.call("PATCH", "${kind.path}/$id", buildJsonObject { put("enabled", enabled) })
}

fun json(value: String?): JsonElement = value?.trim()?.ifEmpty { null }?.let(::JsonPrimitive) ?: JsonNull
fun json(value: Number?): JsonElement = value?.let(::JsonPrimitive) ?: JsonNull
fun json(values: List<String>): JsonElement = JsonArray(values.map(::JsonPrimitive))
