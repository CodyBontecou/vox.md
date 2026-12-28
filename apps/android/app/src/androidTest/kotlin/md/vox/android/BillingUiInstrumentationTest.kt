package md.vox.android

import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createComposeRule
import md.vox.android.capturedomain.FreeAllowance
import md.vox.android.platformservices.TranscriptionUsageState
import md.vox.android.ui.VoxTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

/** Exercises checkout affordances without launching a store flow or charging an account. */
class BillingUiInstrumentationTest {
    @get:Rule val compose = createComposeRule()
    private val available = BillingUiState(connectionPhase=BillingConnectionPhase.READY,productAvailable=true,formattedPrice="$4.99")

    @Test fun checkoutAndRestoreStayDisabledWhilePurchaseFlowIsOpen() {
        var state by mutableStateOf(available)
        var launches = 0
        compose.setContent { VoxTheme { UpgradeScreen(state,0,{},
            purchase={ launches++;state=state.copy(isPurchasing=true) },restore={}) } }
        compose.onNodeWithText("Unlock for $4.99").performScrollTo().performClick()
        compose.onNodeWithText("Waiting for Google Play…").assertIsNotEnabled()
        compose.onNodeWithText("Restore Purchase").assertIsNotEnabled()
        compose.runOnIdle { assertEquals(1,launches) }
        compose.runOnIdle { state=state.copy(isPurchasing=false,lastOutcome=BillingActionOutcome.CANCELLED) }
        compose.onNodeWithText("Unlock for $4.99").assertIsEnabled()
    }
    @Test fun restoreHasExplicitBusyAndNoPurchaseFoundStates() {
        var state by mutableStateOf(available)
        var restores = 0
        compose.setContent { VoxTheme { UpgradeScreen(state,0,{},
            purchase={},restore={ restores++;state=state.copy(isRestoring=true) }) } }
        compose.onNodeWithText("Restore Purchase").performScrollTo().performClick()
        compose.onNodeWithText("Restoring purchase…").assertIsNotEnabled()
        compose.onNodeWithText("Unlock for $4.99").assertIsNotEnabled()
        compose.runOnIdle { assertEquals(1,restores);state=state.copy(isRestoring=false,lastOutcome=BillingActionOutcome.NOT_FOUND) }
        compose.onNodeWithText("No Vox.md Unlimited purchase was found for this Google Play account.").assertExists()
        compose.onNodeWithText("Restore Purchase").assertIsEnabled()
    }
    @Test fun unacknowledgedPurchaseKeepsAccessAndExposesRestoreRecovery() {
        val state=available.copy(entitlement=VoxEntitlement.UNLIMITED,lastOutcome=BillingActionOutcome.PURCHASED,statusCode="acknowledge:2")
        compose.setContent { VoxTheme { UpgradeScreen(state,0,{},purchase={},restore={}) } }
        compose.onNodeWithText("Your purchase is active, but Google Play has not acknowledged it yet. Restore while connected to retry confirmation.").assertExists()
        compose.onNodeWithText("Restore Purchase").performScrollTo().assertIsEnabled()
        compose.onNodeWithText("Unlimited Active").assertIsNotEnabled()
    }
    @Test fun pendingAndOwnedStatesPreventRepurchaseAndPreserveRestore() {
        var state by mutableStateOf(available.copy(entitlement=VoxEntitlement.PENDING,hasPendingPurchase=true))
        compose.setContent { VoxTheme { UpgradeScreen(state,0,{},purchase={},restore={}) } }
        compose.onNodeWithText("Purchase Pending").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithText("Restore Purchase").assertIsEnabled()
        compose.runOnIdle { state=available.copy(entitlement=VoxEntitlement.UNLIMITED,isEntitlementStale=true) }
        compose.onNodeWithText("Unlimited Active").assertIsNotEnabled()
        compose.onNodeWithText("Unlimited is active from this installation’s last verified Google Play purchase. Connect to Play to refresh its status.").assertExists()
    }
    @Test fun savedFreeNotesAreNamedAboveThePlansAndTheScreenCloses() {
        var used by mutableStateOf<Int?>(1)
        var closed = 0
        compose.setContent { VoxTheme { UpgradeScreen(available,used,{ closed++ },purchase={},restore={},allowance=THREE) } }
        compose.onNodeWithText("Your first note is saved.").assertExists()
        compose.onNodeWithText("2 free notes left. Start the trial to keep capturing without a limit.").assertExists()
        compose.onNodeWithTag("paywall.library").assertDoesNotExist()
        compose.runOnIdle { used=2 }
        compose.onNodeWithText("Your 2 free notes are saved.").assertExists()
        compose.onNodeWithText("1 free note left. Start the trial to keep capturing without a limit.").assertExists()
        compose.runOnIdle { used=0 }
        compose.onNodeWithTag("paywall.freeNotesSaved").assertDoesNotExist()
        compose.onNodeWithContentDescription("Back").performClick()
        compose.runOnIdle { assertEquals(1,closed) }
    }
    @Test fun theGateHasNoWayBackButOpensTheLibraryAndRestores() {
        var library = 0
        var restores = 0
        compose.setContent { VoxTheme { UpgradeScreen(available,10,navigateBack=null,purchase={},restore={ restores++ },
            openLibrary={ library++ },allowance=THREE) } }
        compose.onNodeWithText("Your 3 free notes are saved.").assertExists()
        compose.onNodeWithText("That was the last free note. Start the trial to keep capturing.").assertExists()
        compose.onNodeWithContentDescription("Back").assertDoesNotExist()
        compose.onNodeWithTag("paywall.library").performClick()
        compose.onNodeWithText("Restore Purchase").performScrollTo().performClick()
        compose.runOnIdle { assertEquals(1,library);assertEquals(1,restores) }
    }
    @Test fun formerlyPaidInstallsSeeNoFreeNotes() {
        compose.setContent { VoxTheme { UpgradeScreen(available.copy(hasHadPaidAccess=true),1,{},purchase={},restore={},allowance=THREE) } }
        compose.onNodeWithTag("paywall.freeNotesSaved").assertDoesNotExist()
        compose.onNodeWithText("Your first 3 notes are free. No account needed.").assertDoesNotExist()
    }
    /** An install from before the free notes: the old allowance, both meters, no free notes. */
    @Test fun existingInstallsSeeTenCapturesAndFifteenMinutes() {
        compose.setContent { VoxTheme { UpgradeScreen(available,3,{},purchase={},restore={},initialPage=1,
            legacyUsage=LegacyFreeUsage(captures=3,transcription=TranscriptionUsageState(6 * 60_000L)),allowance=FreeAllowance.TEN_CAPTURES) } }
        compose.onNodeWithText("3 of 10 used").performScrollTo().assertExists()
        compose.onNodeWithText("6 min of 15 min used").performScrollTo().assertExists()
        compose.onNodeWithTag("paywall.freeNotesSaved").assertDoesNotExist()
        compose.onNodeWithText("Your first 3 notes are free. No account needed.").assertDoesNotExist()
    }
    private companion object { val THREE = FreeAllowance.THREE_NOTES }
}
