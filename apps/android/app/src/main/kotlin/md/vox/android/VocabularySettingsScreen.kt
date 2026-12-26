package md.vox.android

import android.content.Context
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import md.vox.android.capturedomain.CustomVocabulary
import md.vox.android.capturedomain.CustomVocabularyEntry
import md.vox.android.platformservices.CustomVocabularyStore
import md.vox.android.ui.Signal
import md.vox.android.ui.SignalMetrics
import md.vox.android.ui.SignalRowDivider
import md.vox.android.ui.SignalType

/** Settings › Transcription › Vocabulary: words the recognizer gets wrong, and what it hears instead. */
@Composable
internal fun VocabularySettingsScreen(navigateBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val c = Signal.colors
    var vocabulary by remember { mutableStateOf(CustomVocabularyStore.load(context)) }
    // The ID, not the entry, so a recreated activity restores the word being edited.
    var editingID by rememberSaveable { mutableStateOf<String?>(null) }
    var showsEditor by rememberSaveable { mutableStateOf(false) }
    var message by rememberSaveable { mutableStateOf<VoxUiText?>(null) }

    fun update(next: CustomVocabulary) {
        vocabulary = next
        CustomVocabularyStore.save(context, next)
    }

    val importPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val text = withContext(Dispatchers.IO) { readVocabularyText(context, uri) }
            val parsed = text?.let(CustomVocabulary::parse)
            message = when {
                text == null -> voxUiText("That file could not be read.")
                parsed.isNullOrEmpty() -> voxUiText("No words found in that file.")
                else -> {
                    val result = vocabulary.merge(parsed)
                    update(result.vocabulary)
                    importSummary(result.summary)
                }
            }
        }
    }
    val exportPicker = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/csv")) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        val csv = vocabulary.exportCSV()
        scope.launch {
            val written = withContext(Dispatchers.IO) {
                runCatching {
                    context.contentResolver.openOutputStream(uri, "w")?.use { it.write(csv.toByteArray(Charsets.UTF_8)) } != null
                }.getOrDefault(false)
            }
            message = if (written) voxUiText("Vocabulary exported") else voxUiText("The export could not be written.")
        }
    }

    Scaffold(
        containerColor = c.bg,
        topBar = { VoxTopBar(voxUiText("Vocabulary"), navigateBack, subtitle = voxUiText("Teach Vox.md the words it gets wrong")) },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = SignalMetrics.PageGutter)
                .padding(bottom = 32.dp),
        ) {
            if (vocabulary.entries.isEmpty()) {
                Text(voxString("No words yet"), style = SignalType.rowTitle, color = c.text, modifier = Modifier.padding(top = 8.dp))
                Text(
                    voxString("Add a word with the spellings it comes out as. For example, “Fox MD” and “box dot” become “vox.md”."),
                    style = MaterialTheme.typography.bodyMedium,
                    color = c.muted,
                    modifier = Modifier.padding(vertical = 8.dp),
                )
            }
            SettingsActionRow(voxUiText("Add Word"), Modifier.testTag("vocabulary_add")) {
                editingID = null
                showsEditor = true
            }
            SignalRowDivider()
            SettingsActionRow(voxUiText("Import")) {
                runCatching { importPicker.launch(arrayOf("text/*", "text/csv", "application/csv", "application/octet-stream")) }
            }
            if (vocabulary.entries.isNotEmpty()) {
                SignalRowDivider()
                SettingsActionRow(voxUiText("Export")) { runCatching { exportPicker.launch("Vox.md Vocabulary.csv") } }
            }
            vocabulary.entries.forEach { entry ->
                SignalRowDivider()
                Column(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(min = 56.dp)
                        .clickable {
                            editingID = entry.id
                            showsEditor = true
                        }
                        .padding(horizontal = 4.dp, vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(entry.term, style = SignalType.rowTitle, color = c.text)
                    val variants = entry.normalizedVariants
                    Text(
                        if (variants.isEmpty()) voxString("No variants")
                        else voxFormat("Heard as %@", variants.joinToString(" · ")),
                        style = SignalType.monoCaption,
                        color = c.muted,
                    )
                }
            }
            Text(
                voxString("Applies to new transcripts from every model. Import a CSV or text file with one word per line: the correct spelling, then what it is heard as, separated by commas."),
                style = MaterialTheme.typography.bodySmall,
                color = c.muted,
                modifier = Modifier.padding(start = 4.dp, end = 4.dp, top = 16.dp),
            )
        }
    }

    if (showsEditor) {
        val editing = vocabulary.entries.firstOrNull { it.id == editingID }
        VocabularyEntryDialog(
            entry = editing,
            onDismiss = { showsEditor = false },
            onSave = { saved ->
                showsEditor = false
                update(
                    if (editing == null) vocabulary.merge(listOf(saved)).vocabulary
                    else CustomVocabulary(vocabulary.entries.map { if (it.id == saved.id) saved else it }),
                )
            },
            onDelete = editing?.let { current ->
                {
                    showsEditor = false
                    update(CustomVocabulary(vocabulary.entries.filterNot { it.id == current.id }))
                }
            },
        )
    }
    message?.let { text ->
        AlertDialog(
            onDismissRequest = { message = null },
            text = { Text(text.localized()) },
            confirmButton = { TextButton(onClick = { message = null }) { Text(voxString("OK")) } },
        )
    }
}

@Composable
private fun VocabularyEntryDialog(
    entry: CustomVocabularyEntry?,
    onDismiss: () -> Unit,
    onSave: (CustomVocabularyEntry) -> Unit,
    onDelete: (() -> Unit)?,
) {
    var term by rememberSaveable(entry?.id) { mutableStateOf(entry?.term.orEmpty()) }
    var variants by rememberSaveable(entry?.id) { mutableStateOf(entry?.normalizedVariants?.joinToString(", ").orEmpty()) }
    val usableVariants = CustomVocabularyEntry(term = term, variants = variants.split(',', '\n')).normalizedVariants
    AlertDialog(
        modifier = Modifier.semantics { testTagsAsResourceId = true },
        onDismissRequest = onDismiss,
        title = { Text(voxString(if (entry == null) "Add Word" else "Edit Word")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(
                    value = term,
                    onValueChange = { term = it },
                    label = { Text(voxString("Correct spelling")) },
                    placeholder = { Text(voxString("vox.md")) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth().testTag("vocabulary_term"),
                )
                OutlinedTextField(
                    value = variants,
                    onValueChange = { variants = it },
                    label = { Text(voxString("Heard as")) },
                    placeholder = { Text(voxString("Fox MD, box dot")) },
                    supportingText = { Text(voxString("Separate spellings with commas. Matching ignores capitalization and only replaces whole words.")) },
                    modifier = Modifier.fillMaxWidth().testTag("vocabulary_variants"),
                )
            }
        },
        confirmButton = {
            // As on iOS, a word needs at least one spelling that can be replaced.
            TextButton(
                onClick = {
                    val saved = entry ?: CustomVocabularyEntry(term = "", variants = emptyList())
                    onSave(saved.copy(term = term.trim(), variants = usableVariants))
                },
                enabled = term.isNotBlank() && usableVariants.isNotEmpty(),
            ) { Text(voxString("Save")) }
        },
        dismissButton = {
            // With the buttons, not the fields, so a short landscape dialog still shows it.
            if (onDelete != null) {
                TextButton(onClick = onDelete) { Text(voxString("Delete Word"), color = MaterialTheme.colorScheme.error) }
            }
            TextButton(onClick = onDismiss) { Text(voxString("Cancel")) }
        },
    )
}

private fun readVocabularyText(context: Context, uri: Uri): String? = runCatching {
    context.contentResolver.openInputStream(uri)?.use { CustomVocabulary.decode(it.readBytes()) }
}.getOrNull()

private fun importSummary(summary: md.vox.android.capturedomain.CustomVocabularyMergeSummary): VoxUiText {
    // "Added 2 new words · Updated 1 word · 3 skipped: the list is full (500 words)", as on iOS.
    val parts = mutableListOf<VoxUiText>()
    if (summary.added > 0) parts += if (summary.added == 1) voxUiText("Added 1 new word") else voxUiText("Added %lld new words", summary.added)
    if (summary.updated > 0) parts += if (summary.updated == 1) voxUiText("Updated 1 word") else voxUiText("Updated %lld words", summary.updated)
    if (summary.skippedAtLimit > 0) {
        parts += voxUiText("%lld skipped: the list is full (%lld words)", summary.skippedAtLimit, CustomVocabulary.MAXIMUM_ENTRY_COUNT)
    }
    return VoxUiText(parts.joinToString(" · ") { "%@" }, parts)
}
