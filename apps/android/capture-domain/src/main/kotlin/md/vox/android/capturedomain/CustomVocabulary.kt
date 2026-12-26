package md.vox.android.capturedomain

import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.util.Locale
import java.util.UUID
import java.util.regex.Pattern

/**
 * Port of iOS `CustomVocabulary` (Packages/VoxboardShared). One user-taught word: the spelling the
 * user wants, plus the variants the recognizer tends to produce instead ("Fox MD" -> "vox.md").
 */
data class CustomVocabularyEntry(
    val id: String = UUID.randomUUID().toString(),
    val term: String,
    val variants: List<String>,
) {
    /**
     * Trimmed, de-duplicated variants that can actually be replaced: empty strings and variants
     * identical to the term are dropped. A variant that differs only in case is kept, so
     * "obsidian" can become "Obsidian".
     */
    val normalizedVariants: List<String>
        get() {
            val seen = HashSet<String>()
            val result = ArrayList<String>()
            val trimmedTerm = term.trim { it.isWhitespace() }
            for (variant in variants) {
                val trimmed = CustomVocabulary.collapsingWhitespace(variant)
                if (trimmed.isEmpty() ||
                    trimmed.codePointCount(0, trimmed.length) > CustomVocabulary.MAXIMUM_VARIANT_LENGTH ||
                    trimmed == trimmedTerm ||
                    !seen.add(trimmed.lowercase(Locale.ROOT))
                ) continue
                result += trimmed
            }
            return result
        }
}

/** What [CustomVocabulary.merge] did with each incoming entry. */
data class CustomVocabularyMergeSummary(
    val added: Int = 0,
    val updated: Int = 0,
    val skippedAtLimit: Int = 0,
)

data class CustomVocabularyMergeResult(val vocabulary: CustomVocabulary, val summary: CustomVocabularyMergeSummary)

/**
 * A user-configured word list applied to new transcripts after recognition, independent of the
 * engine. Matching is case-insensitive, whole-word, and tolerant of any whitespace between the
 * words of a multi-word variant. Replacement runs in one pass, longest variant first.
 */
data class CustomVocabulary(val entries: List<CustomVocabularyEntry> = emptyList()) {
    val isEmpty: Boolean get() = replacements().isEmpty()

    /** (variant, term) pairs, longest variant first. */
    internal fun replacements(): List<Pair<String, String>> {
        val pairs = ArrayList<Pair<String, String>>()
        val seenVariants = HashSet<String>()
        for (entry in entries) {
            val term = entry.term.trim { it.isWhitespace() }
            if (term.isEmpty()) continue
            for (variant in entry.normalizedVariants) {
                if (seenVariants.add(variant.lowercase(Locale.ROOT))) pairs += variant to term
            }
        }
        return pairs.sortedByDescending { it.first.codePointCount(0, it.first.length) }
    }

    /** Compiles once; `null` when there is nothing to replace. */
    fun replacer(): CustomVocabularyReplacer? = CustomVocabularyReplacer.create(replacements())

    fun apply(text: String): String = replacer()?.apply(text) ?: text

    /** Adds entries, merging variants into an existing entry with the same term (case-insensitive). */
    fun merge(newEntries: List<CustomVocabularyEntry>): CustomVocabularyMergeResult {
        val list = entries.toMutableList()
        var added = 0
        var updated = 0
        var skipped = 0
        for (newEntry in newEntries) {
            val term = newEntry.term.trim { it.isWhitespace() }
            if (term.isEmpty()) continue
            val index = list.indexOfFirst { it.term.trim { c -> c.isWhitespace() }.equals(term, ignoreCase = true) }
            if (index >= 0) {
                val existing = list[index]
                list[index] = existing.copy(
                    variants = CustomVocabularyEntry(term = existing.term, variants = existing.variants + newEntry.variants)
                        .normalizedVariants,
                )
                updated++
            } else if (list.size < MAXIMUM_ENTRY_COUNT) {
                list += CustomVocabularyEntry(term = term, variants = newEntry.normalizedVariants)
                added++
            } else {
                skipped++
            }
        }
        return CustomVocabularyMergeResult(CustomVocabulary(list), CustomVocabularyMergeSummary(added, updated, skipped))
    }

    /** CSV with one entry per row: the correct spelling, then each variant in its own column. */
    fun exportCSV(): String {
        val lines = ArrayList<String>()
        lines += csvRow(CSV_HEADER)
        for (entry in entries) {
            val term = entry.term.trim { it.isWhitespace() }
            if (term.isEmpty()) continue
            lines += csvRow(listOf(term) + entry.normalizedVariants)
        }
        return lines.joinToString("\n") + "\n"
    }

    companion object {
        const val MAXIMUM_ENTRY_COUNT = 500
        const val MAXIMUM_VARIANT_LENGTH = 120
        val EMPTY = CustomVocabulary()
        internal val CSV_HEADER = listOf("term", "heard as")

        internal fun matchKey(text: String): String = collapsingWhitespace(text).lowercase(Locale.ROOT)

        internal fun collapsingWhitespace(text: String): String =
            text.split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString(" ")

        // Swift `CharacterSet.whitespaces`: spaces and tabs, not newlines.
        private fun isInlineSpace(c: Char): Boolean = c == '\t' || Character.getType(c) == Character.SPACE_SEPARATOR.toInt()
        private fun String.trimInline(): String = trim(::isInlineSpace)

        /** Text of an imported file: UTF-8, or Latin-1 when the bytes are not valid UTF-8, as on iOS. */
        fun decode(bytes: ByteArray): String = try {
            Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString()
        } catch (_: CharacterCodingException) {
            bytes.toString(Charsets.ISO_8859_1)
        }

        /**
         * Parses an exported CSV or a hand-written plain text list. Each line is
         * `term, variant, variant…`; `term: variant, variant` and `variant -> term` also work.
         * Blank lines and `#` comments are skipped, as is the header row.
         */
        fun parse(text: String): List<CustomVocabularyEntry> {
            val entries = ArrayList<CustomVocabularyEntry>()
            val lines = text.replace("\r\n", "\n").replace("\r", "\n").split("\n").filter { it.isNotEmpty() }
            lines.forEachIndexed { index, rawLine ->
                var line = rawLine
                if (index == 0 && line.startsWith("\uFEFF")) line = line.substring(1)
                val trimmed = line.trimInline()
                if (trimmed.isEmpty() || trimmed.startsWith("#")) return@forEachIndexed

                val arrowIndex = trimmed.indexOf("->").takeIf { it >= 0 }?.let { it to 2 }
                    ?: trimmed.indexOf("→").takeIf { it >= 0 }?.let { it to 1 }
                val colon = trimmed.indexOf(':')
                val fields: List<String> = when {
                    trimmed.contains('"') -> splitFields(trimmed)
                    arrowIndex != null -> {
                        val variants = splitFields(trimmed.substring(0, arrowIndex.first))
                        val term = trimmed.substring(arrowIndex.first + arrowIndex.second)
                        listOf(term) + variants
                    }
                    colon >= 0 && !trimmed.substring(0, colon).contains(',') &&
                        (trimmed.getOrNull(colon + 1)?.isWhitespace() ?: true) ->
                        // A colon followed directly by text ("https://…") is part of the term.
                        listOf(trimmed.substring(0, colon)) + splitFields(trimmed.substring(colon + 1))
                    else -> splitFields(trimmed)
                }
                val cleaned = fields.map { it.trimInline() }
                val term = cleaned.firstOrNull()
                if (term.isNullOrEmpty()) return@forEachIndexed
                if (index == 0 && cleaned.map { it.lowercase(Locale.ROOT) } == CSV_HEADER) return@forEachIndexed
                entries += CustomVocabularyEntry(term = term, variants = cleaned.drop(1))
            }
            return entries
        }

        private fun csvRow(fields: List<String>): String = fields.joinToString(",") { field ->
            // Quote anything `parse` would otherwise read as a separator.
            val needsQuotes = field.any { it == ',' || it == '"' || it == '\n' || it == ':' || it == '→' } ||
                field.contains("->") ||
                field.firstOrNull()?.isWhitespace() == true ||
                field.lastOrNull()?.isWhitespace() == true
            if (!needsQuotes) field else "\"" + field.replace("\"", "\"\"") + "\""
        }

        /** Splits one CSV line, honoring double-quoted fields. */
        private fun splitFields(line: String): List<String> {
            val fields = ArrayList<String>()
            val current = StringBuilder()
            var inQuotes = false
            var index = 0
            while (index < line.length) {
                val c = line[index]
                if (inQuotes) {
                    if (c == '"') {
                        if (index + 1 < line.length && line[index + 1] == '"') {
                            current.append('"')
                            index++
                        } else inQuotes = false
                    } else current.append(c)
                } else if (c == '"' && current.toString().trimInline().isEmpty()) {
                    current.clear()
                    inQuotes = true
                } else if (c == ',') {
                    fields += current.toString()
                    current.clear()
                } else current.append(c)
                index++
            }
            fields += current.toString()
            return fields
        }
    }
}

/** A compiled [CustomVocabulary]: one regex and lookup table, reused for every text it corrects. */
class CustomVocabularyReplacer private constructor(
    private val pattern: Pattern,
    private val termByVariant: Map<String, String>,
) {
    fun apply(text: String): String {
        if (text.isEmpty()) return text
        val matcher = pattern.matcher(text)
        if (!matcher.find()) return text
        val result = StringBuilder()
        var cursor = 0
        do {
            result.append(text, cursor, matcher.start())
            val matched = matcher.group()
            result.append(termByVariant[CustomVocabulary.matchKey(matched)] ?: matched)
            cursor = matcher.end()
        } while (matcher.find())
        result.append(text, cursor, text.length)
        return result.toString()
    }

    companion object {
        internal fun create(pairs: List<Pair<String, String>>): CustomVocabularyReplacer? {
            if (pairs.isEmpty()) return null
            val alternatives = pairs.joinToString("|") { (variant, _) ->
                variant.split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString("\\s+") { Pattern.quote(it) }
            }
            // Letters, digits and apostrophes on either side mean the variant is only part of a
            // longer word ("Foxes", "isn't"), so leave it alone.
            val source = "(?<![\\p{L}\\p{N}'’])(?:$alternatives)(?![\\p{L}\\p{N}'’])"
            val pattern = runCatching {
                Pattern.compile(source, Pattern.CASE_INSENSITIVE or Pattern.UNICODE_CASE)
            }.getOrNull() ?: return null
            val termByVariant = HashMap<String, String>()
            for ((variant, term) in pairs) termByVariant[CustomVocabulary.matchKey(variant)] = term
            return CustomVocabularyReplacer(pattern, termByVariant)
        }
    }
}
