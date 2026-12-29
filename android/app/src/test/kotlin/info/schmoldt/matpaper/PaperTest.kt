package info.schmoldt.matpaper

import info.schmoldt.matkit.matJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PaperTest {
    private val ranges = listOf(NumberRange("ASN", "Papier", 5), NumberRange("RE"))

    @Test
    fun `a label names its range and number`() {
        assertEquals("ASN" to 17L, parseLabel("ASN00017", ranges))
        assertEquals("RE" to 17L, parseLabel(" re 17 ", ranges))
        assertNull(parseLabel("XY17", ranges))
        assertNull(parseLabel("ASN0", ranges))
        assertNull(parseLabel("https://example.com/17", ranges))
    }

    @Test
    fun `the filter sends ids and only what is set`() {
        assertEquals(listOf("view" to "web", "review" to "archive"), DocumentFilter(text = "  ").query("archive"))
        val filter = DocumentFilter("Strom", correspondents = listOf(Named(3, "Stadtwerke")), tags = listOf(Named(1, "a"), Named(2, "b")), allTags = true, from = "2026-01-01", sort = Sort.AmountDesc)
        assertEquals(listOf("view" to "web", "review" to "pending", "q" to "Strom", "correspondent" to "3", "tag" to "1", "tag" to "2", "tagMatch" to "all", "from" to "2026-01-01", "sort" to "amount_desc"), filter.query("pending"))
        assertEquals(3, filter.count)
        assertFalse(filter.isPlain)
        // one tag alone needs no rule how several match
        assertFalse(filter.copy(tags = listOf(Named(1, "a"))).query("archive").any { it.first == "tagMatch" })
    }

    @Test
    fun `amounts are read as people write them`() {
        mapOf("1.234,56" to 1234.56, "1,234.56" to 1234.56, "12,5" to 12.5, "1.234" to 1234.0, "-3" to -3.0, "49,90 €" to 49.9, "7." to 7.0).forEach { (text, value) -> assertEquals(text, value, parseAmount(text)!!, 0.0001) }
        listOf("", "abc", "12 EUR", "--1").forEach { assertNull(it, parseAmount(it)) }
    }

    @Test
    fun `an edit sends what was changed and nothing else`() {
        val document = PaperDocument(1, "Brief", date = "2026-03-01T00:00:00Z", correspondent = Named(3, "Stadtwerke"), tags = listOf(Named(1, "a"), Named(2, "b")), archiveSerialNumber = 7, archiveNumberPrefix = "ASN", invoice = Invoice(gross = 12.5))
        val from = Filing(document)
        assertTrue(from.changes(from).isEmpty())
        assertEquals("""{"title":"Neu"}""", text(from.copy(title = " Neu ").changes(from)))
        assertEquals("""{"correspondent":5}""", text(from.copy(correspondent = Named(5, "Bank")).changes(from)))
        assertEquals("""{"correspondent":"Neue Bank","createNames":true}""", text(from.copy(correspondent = Named(0, "Neue Bank")).changes(from)))
        assertEquals("""{"correspondent":null}""", text(from.copy(correspondent = null).changes(from)))
        assertEquals("""{"addTags":["c"],"removeTags":["a"],"createNames":true}""", text(from.copy(tags = listOf(Named(2, "b"), Named(0, "c"))).changes(from)))
        assertEquals("""{"archiveSerialNumber":null}""", text(from.copy(number = "").changes(from)))
        assertEquals("""{"archiveSerialNumber":7,"archiveNumberPrefix":"RE"}""", text(from.copy(prefix = "RE").changes(from)))
        assertEquals("""{"clearAmounts":true}""", text(from.copy(amount = "").changes(from)))
        assertEquals("""{"gross":1300.0}""", text(from.copy(amount = "1.300,00").changes(from)))
        assertFalse(from.copy(title = " ").isValid)
        assertFalse(from.copy(amount = "x").isValid)
    }

    @Test
    fun `documents know what may happen to them`() {
        val staged = matJson.decodeFromString<PaperDocument>("""{"id":4,"title":"Scan","review":"pending","isStaged":true,"processing":"queued","unknown":{"a":1},"added":"2026-12-06T09:45:00Z"}""")
        assertTrue(staged.isPending && staged.losesFile && staged.isReading && staged.canBeBlocked)
        assertFalse(staged.mayBeIgnored)
        val found = staged.copy(isStaged = false, contentHash = null)
        assertTrue(found.mayBeIgnored)
        assertFalse(found.losesFile || found.canBeBlocked)
    }

    private fun text(fields: Map<String, kotlinx.serialization.json.JsonElement>) = kotlinx.serialization.json.JsonObject(fields).toString()
}
