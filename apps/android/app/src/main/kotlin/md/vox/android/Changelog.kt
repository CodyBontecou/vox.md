package md.vox.android

import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

// Kotlin port of the iOS `Voxboard/Changelog/Changelog.swift`: a pure Keep a Changelog parser
// for the shared `Voxboard/CHANGELOG.md`, which Gradle packages as an asset. Same rules as iOS.

/** A parsed `CHANGELOG.md`. Pure values, no Android types, so it is unit-testable on the JVM. */
internal data class Changelog(val releases: List<ChangelogRelease>) {
    /** Releases at or below [version], newest first. */
    fun releasesUpTo(version: String): List<ChangelogRelease> =
        releases.filter { ChangelogVersion.compare(it.version, version) <= 0 }

    /**
     * Releases newer than [lastSeen] and at or below [current], newest first.
     * With no [lastSeen], only the current version's release.
     */
    fun releasesAfter(lastSeen: String?, current: String): List<ChangelogRelease> {
        if (lastSeen == null) return releases.filter { ChangelogVersion.compare(it.version, current) == 0 }
        return releasesUpTo(current).filter { ChangelogVersion.compare(it.version, lastSeen) > 0 }
    }
}

internal data class ChangelogRelease(
    val version: String,
    /** The date as written (`2026-11-21`), if any. */
    val date: String?,
    val sections: List<ChangelogSection>,
) {
    val hasMedia: Boolean get() = sections.any { section -> section.entries.any { it.media != null } }

    /** "Nov 21, 2026" for a `YYYY-MM-DD` date, otherwise the raw text. */
    fun displayDate(locale: Locale = Locale.getDefault()): String? {
        val date = date ?: return null
        return runCatching {
            LocalDate.parse(date).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale))
        }.getOrDefault(date)
    }
}

internal data class ChangelogSection(val kind: Kind, val entries: List<ChangelogEntry>) {
    sealed class Kind(val order: Int, val label: String) {
        data object Added : Kind(0, "Added")
        data object Changed : Kind(1, "Changed")
        data object Fixed : Kind(2, "Fixed")
        data object Removed : Kind(3, "Removed")
        data object Security : Kind(4, "Security")
        data object Deprecated : Kind(5, "Deprecated")
        data class Other(val title: String) : Kind(6, title)

        companion object {
            fun fromHeading(heading: String): Kind = when (heading.trim().lowercase(Locale.ROOT)) {
                "added", "new", "new features", "features" -> Added
                "changed", "improved", "improvements" -> Changed
                "fixed", "fixes", "bug fixes" -> Fixed
                "removed" -> Removed
                "security" -> Security
                "deprecated" -> Deprecated
                else -> Other(heading.trim())
            }
        }
    }
}

internal data class ChangelogEntry(val text: String, val media: ChangelogMedia? = null)

internal data class ChangelogMedia(
    val type: Type,
    /** Path as written, relative to the folder that holds `CHANGELOG.md`. */
    val path: String,
    val alt: String,
    /** The author's default: closed behind a "Show video" toggle. */
    val collapsed: Boolean,
    /** Width / height, if given. */
    val aspect: Double? = null,
    val duration: String? = null,
) {
    enum class Type(val badge: String, val noun: String) {
        IMAGE("IMAGE", "image"),
        GIF("GIF", "GIF"),
        VIDEO("VIDEO", "video"),
    }
}

internal object ChangelogVersion {
    /** Numeric dotted-version comparison: "2.10" > "2.8", "3.0" == "3.0.0". */
    fun compare(lhs: String, rhs: String): Int {
        val a = components(lhs)
        val b = components(rhs)
        for (index in 0 until maxOf(a.size, b.size)) {
            val x = a.getOrElse(index) { 0 }
            val y = b.getOrElse(index) { 0 }
            if (x != y) return x.compareTo(y)
        }
        return 0
    }

    private fun components(version: String): List<Int> =
        version.trim().trim('v', 'V').split('.').map { part ->
            part.takeWhile(Char::isDigit).toIntOrNull() ?: 0
        }
}

/** Parses Keep a Changelog markdown. Never throws: unknown or malformed lines are ignored. */
internal object ChangelogParser {
    private class EntryDraft(var text: String, var media: ChangelogMedia? = null)
    private class ReleaseDraft(val version: String, val date: String?)

    fun parse(markdown: String): Changelog {
        val releases = mutableListOf<ChangelogRelease>()
        var current: ReleaseDraft? = null
        var skippingRelease = false
        var sectionKind: ChangelogSection.Kind? = null
        val sections = mutableListOf<Pair<ChangelogSection.Kind, MutableList<ChangelogEntry>>>()
        var entry: EntryDraft? = null
        var inFence = false

        fun flushEntry() {
            val finished = entry ?: return
            entry = null
            val text = displayText(finished.text)
            val kind = sectionKind
            if (text.isEmpty() || kind == null) return
            val cleaned = ChangelogEntry(text, finished.media)
            val existing = sections.firstOrNull { it.first == kind }
            if (existing != null) existing.second += cleaned else sections += kind to mutableListOf(cleaned)
        }

        fun flushRelease() {
            flushEntry()
            current?.let { release ->
                // Stable sort: display order, then the order written.
                val ordered = sections.withIndex()
                    .sortedWith(compareBy({ it.value.first.order }, { it.index }))
                    .map { ChangelogSection(it.value.first, it.value.second.toList()) }
                if (ordered.isNotEmpty()) releases += ChangelogRelease(release.version, release.date, ordered)
            }
            current = null
            sections.clear()
            sectionKind = null
        }

        for (rawLine in markdown.replace("\r\n", "\n").split("\n")) {
            val line = rawLine.replace("\t", "    ")
            val trimmed = line.trim(' ')

            if (trimmed.startsWith("```")) { inFence = !inFence; continue }
            if (inFence) continue

            if (trimmed.startsWith("## ")) {
                flushRelease()
                val header = parseVersionHeader(trimmed.drop(3))
                if (header == null) {
                    skippingRelease = true
                    continue
                }
                // The bundled changelogs have no Unreleased section (scripts/check-changelog-versions.py
                // rejects one); a stray one is still never shown.
                skippingRelease = header.first.lowercase(Locale.ROOT) == "unreleased"
                if (!skippingRelease) current = ReleaseDraft(header.first, header.second)
                continue
            }
            if (trimmed.startsWith("# ")) {
                flushRelease()
                skippingRelease = true
                continue
            }
            if (skippingRelease || current == null) continue

            if (trimmed.startsWith("### ")) {
                flushEntry()
                sectionKind = ChangelogSection.Kind.fromHeading(trimmed.drop(4))
                continue
            }
            if (sectionKind == null) continue

            val isIndented = line.startsWith(" ")
            if (!isIndented && (trimmed.startsWith("- ") || trimmed.startsWith("* ") || trimmed.startsWith("+ "))) {
                flushEntry()
                entry = EntryDraft(trimmed.drop(2))
                continue
            }
            if (trimmed.isEmpty()) continue
            val open = entry ?: continue
            if (trimmed.startsWith("![")) {
                val media = parseMedia(trimmed)
                if (media != null) {
                    if (open.media == null) open.media = media
                    continue
                }
            }
            if (isIndented) {
                // A wrapped continuation line of the same bullet.
                open.text += " $trimmed"
            } else {
                flushEntry()
            }
        }
        flushRelease()
        return Changelog(releases)
    }

    /** `[3.0.4] - 2026-11-21`, `3.0.4 - 2026-11-21`, `[3.0.4]`, `[Unreleased]` → (version, date). */
    fun parseVersionHeader(text: String): Pair<String, String?>? {
        var rest = text.trim()
        var version: String
        if (rest.startsWith("[")) {
            val close = rest.indexOf(']')
            if (close < 0) return null
            version = rest.substring(1, close)
            rest = rest.substring(close + 1)
            // Drop a reference-link target: `[1.0](https://…)`.
            if (rest.startsWith("(")) {
                val end = rest.indexOf(')')
                if (end >= 0) rest = rest.substring(end + 1)
            }
        } else {
            val parts = rest.split(" ", limit = 2)
            version = parts.firstOrNull().orEmpty()
            rest = parts.getOrNull(1).orEmpty()
        }
        version = version.trim()
        if (version.isEmpty()) return null
        if (version.lowercase(Locale.ROOT) != "unreleased") {
            val stripped = version.trim('v', 'V')
            if (stripped.firstOrNull()?.isDigit() != true) return null
            version = stripped
        }
        val date = rest.trim().trim('-', '–', '—', ' ').trim()
        return version to date.ifEmpty { null }
    }

    /** `![alt](path "flags")` → media; null for anything else. */
    fun parseMedia(line: String): ChangelogMedia? {
        if (!line.startsWith("![") || !line.endsWith(")")) return null
        val altEnd = line.indexOf("](")
        if (altEnd < 0) return null
        val alt = line.substring(2, altEnd)
        var inner = line.substring(altEnd + 2, line.length - 1).trim()
        var flags = emptyList<String>()
        val quote = inner.indexOf('"')
        if (quote >= 0) {
            val title = inner.substring(quote + 1).replace("\"", "")
            flags = title.split(" ").filter(String::isNotEmpty).map { it.lowercase(Locale.ROOT) }
            inner = inner.substring(0, quote).trim()
        }
        val path = inner.trim('<', '>', ' ')
        if (path.isEmpty()) return null

        var type: ChangelogMedia.Type? = null
        var collapsed = false
        var aspect: Double? = null
        var duration: String? = null
        for (flag in flags) {
            when {
                flag == "image" -> type = ChangelogMedia.Type.IMAGE
                flag == "gif" -> type = ChangelogMedia.Type.GIF
                flag == "video" -> type = ChangelogMedia.Type.VIDEO
                flag == "collapsed" -> collapsed = true
                flag.startsWith("aspect=") -> aspect = parseAspect(flag.removePrefix("aspect="))
                flag.startsWith("duration=") -> duration = flag.removePrefix("duration=").ifEmpty { null }
            }
        }
        if (type == null) {
            type = when (path.substringAfterLast('.', "").lowercase(Locale.ROOT)) {
                "gif" -> ChangelogMedia.Type.GIF
                "mp4", "mov", "m4v" -> ChangelogMedia.Type.VIDEO
                else -> ChangelogMedia.Type.IMAGE
            }
        }
        return ChangelogMedia(type, path, displayText(alt), collapsed, aspect, duration)
    }

    private fun parseAspect(text: String): Double? {
        val parts = text.split(':', '/', 'x')
        if (parts.size == 2) {
            val w = parts[0].toDoubleOrNull()
            val h = parts[1].toDoubleOrNull()
            if (w != null && h != null && w > 0 && h > 0) return w / h
        }
        return text.toDoubleOrNull()?.takeIf { it > 0 }
    }

    private val linkPattern = Regex("""(?<!!)\[([^\]]*)\]\([^)]*\)""")
    private val referencePattern = Regex("""\s*\(\s*\[?#\d+\]?(\s*,\s*\[?#\d+\]?)*\s*\)""")
    private val boldPattern = Regex("""\*\*(.+?)\*\*""")
    private val underlinePattern = Regex("""__(.+?)__""")
    private val whitespacePattern = Regex("""\s+""")

    /** Plain display text: drops PR/issue refs, link URLs, inline-code backticks and emphasis. */
    fun displayText(text: String): String = text
        .replace(linkPattern, "$1")
        .replace(referencePattern, "")
        .replace("`", "")
        .replace(boldPattern, "$1")
        .replace(underlinePattern, "$1")
        .replace(whitespacePattern, " ")
        .trim()
}

internal object ChangelogFiles {
    /** e.g. [pt-BR, de] → [CHANGELOG.pt-BR, CHANGELOG.pt, CHANGELOG.de, CHANGELOG]; English stops the search. */
    fun resourceNames(preferredLanguages: List<String>): List<String> {
        val names = mutableListOf<String>()
        for (language in preferredLanguages) {
            val parts = language.replace('_', '-').split('-').filter(String::isNotEmpty)
            val code = parts.firstOrNull()?.lowercase(Locale.ROOT) ?: continue
            if (code == "en") break
            val candidates = buildList {
                if (parts.size > 1) add("CHANGELOG.$code-${parts.drop(1).joinToString("-")}")
                if (parts.size > 2) add("CHANGELOG.$code-${parts[1]}")
                add("CHANGELOG.$code")
            }
            candidates.filterNot(names::contains).forEach(names::add)
        }
        names += "CHANGELOG"
        return names
    }
}
