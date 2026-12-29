package md.vox.android.platformservices

import android.content.Context
import md.vox.android.capturedomain.CustomVocabulary
import md.vox.android.capturedomain.CustomVocabularyEntry
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray
import org.json.JSONObject

/** Persists the vocabulary so every transcription path (final, live preview, keyboard, Wear) shares it. */
object CustomVocabularyStore {
    private const val PREFERENCES = "custom_vocabulary"
    private const val KEY = "customVocabulary.v1"
    private const val PENDING_KEY = "pendingSessions"

    private val mutableRevision = MutableStateFlow(0)

    /** Bumps on every save so settings summaries can refresh. */
    val revision: StateFlow<Int> = mutableRevision.asStateFlow()

    fun load(context: Context): CustomVocabulary = decode(
        context.applicationContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).getString(KEY, null),
    )

    fun save(context: Context, vocabulary: CustomVocabulary) {
        val editor = context.applicationContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).edit()
        if (vocabulary.entries.isEmpty()) editor.remove(KEY) else editor.putString(KEY, encode(vocabulary))
        editor.apply()
        mutableRevision.value += 1
    }

    internal fun pendingSessions(context: Context): PendingVocabularyStore = object : PendingVocabularyStore {
        private val preferences = context.applicationContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
        override fun load(): Set<String> = preferences.getStringSet(PENDING_KEY, null).orEmpty().toSet()
        override fun save(sessionIDs: Set<String>) = preferences.edit().putStringSet(PENDING_KEY, sessionIDs).apply()
    }

    internal fun encode(vocabulary: CustomVocabulary): String = JSONObject().put(
        "entries",
        JSONArray().apply {
            vocabulary.entries.forEach { entry ->
                put(JSONObject().put("id", entry.id).put("term", entry.term).put("variants", JSONArray(entry.variants)))
            }
        },
    ).toString()

    internal fun decode(json: String?): CustomVocabulary = runCatching {
        val array = JSONObject(json ?: return CustomVocabulary.EMPTY).getJSONArray("entries")
        CustomVocabulary(
            (0 until array.length()).map { index ->
                val item = array.getJSONObject(index)
                val variants = item.getJSONArray("variants")
                CustomVocabularyEntry(
                    id = item.getString("id"),
                    term = item.getString("term"),
                    variants = (0 until variants.length()).map(variants::getString),
                )
            },
        )
    }.getOrDefault(CustomVocabulary.EMPTY)
}
