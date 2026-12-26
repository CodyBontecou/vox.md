package md.vox.android

import android.app.Activity
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.LocalActivityResultRegistryOwner
import androidx.activity.result.ActivityResultRegistry
import androidx.activity.result.ActivityResultRegistryOwner
import androidx.activity.result.contract.ActivityResultContract
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.core.app.ActivityOptionsCompat
import androidx.test.platform.app.InstrumentationRegistry
import md.vox.android.capturedomain.CustomVocabulary
import md.vox.android.capturedomain.CustomVocabularyEntry
import md.vox.android.platformservices.CustomVocabularyStore
import md.vox.android.ui.VoxTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test

class VocabularySettingsRestorationTest {
    @get:Rule val compose = createComposeRule()
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private val entry = CustomVocabularyEntry(id = "one", term = "vox.md", variants = listOf("Fox MD", "box dot"))

    @Before fun seed() = CustomVocabularyStore.save(context, CustomVocabulary(listOf(entry)))
    @After fun clear() = CustomVocabularyStore.save(context, CustomVocabulary.EMPTY)

    @Test fun recreationKeepsEditingTheSameWord() {
        val restoration = StateRestorationTester(compose)
        restoration.setContent { VoxTheme { VocabularySettingsScreen(navigateBack = {}) } }
        compose.onNodeWithText("vox.md").performClick()
        compose.onNodeWithTag("vocabulary_term").performTextReplacement("Vox")

        restoration.emulateSavedInstanceStateRestore()

        compose.onNodeWithText("Edit Word").assertIsDisplayed()
        compose.onNodeWithText("Delete Word").assertIsDisplayed()
        compose.onNodeWithTag("vocabulary_variants").performTextReplacement("Fox MD")
        compose.onNodeWithText("Save").performClick()
        compose.waitForIdle()
        assertEquals(listOf(entry.copy(term = "Vox", variants = listOf("Fox MD"))), CustomVocabularyStore.load(context).entries)
    }

    @Test fun saveNeedsASpellingThatCanBeReplaced() {
        compose.setContent { VoxTheme { VocabularySettingsScreen(navigateBack = {}) } }
        compose.onNodeWithTag("vocabulary_add").performClick()
        compose.onNodeWithTag("vocabulary_term").performTextInput("Parakeet")
        compose.onNodeWithText("Save").assertIsNotEnabled()
        compose.onNodeWithTag("vocabulary_variants").performTextInput(" , Parakeet")
        compose.onNodeWithText("Save").assertIsNotEnabled()
        compose.onNodeWithTag("vocabulary_variants").performTextReplacement("parrot kit")
        compose.onNodeWithText("Save").assertIsEnabled()
    }

    @Test fun failedExportSaysSoAndSurvivesRecreation() {
        val registry = object : ActivityResultRegistry() {
            override fun <I, O> onLaunch(requestCode: Int, contract: ActivityResultContract<I, O>, input: I, options: ActivityOptionsCompat?) {
                dispatchResult(requestCode, Activity.RESULT_OK, Intent().setData(Uri.parse("content://md.vox.android.missing/export.csv")))
            }
        }
        val owner = object : ActivityResultRegistryOwner { override val activityResultRegistry = registry }
        val restoration = StateRestorationTester(compose)
        restoration.setContent {
            CompositionLocalProvider(LocalActivityResultRegistryOwner provides owner) {
                VoxTheme { VocabularySettingsScreen(navigateBack = {}) }
            }
        }
        compose.onNodeWithText("Export").performClick()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("The export could not be written.").fetchSemanticsNodes().isNotEmpty() }
        restoration.emulateSavedInstanceStateRestore()
        compose.onNodeWithText("The export could not be written.").assertIsDisplayed()
    }
}
