package md.vox.android

import com.android.billingclient.api.Purchase
import org.junit.Assert.assertEquals
import org.junit.Test

class PlayBillingTest {
    @Test fun purchasedOwnershipWinsAndPendingNeverGrantsUnlimited() {
        assertEquals(VoxEntitlement.FREE, entitlementForPurchaseStates(emptyList()))
        assertEquals(
            VoxEntitlement.PENDING,
            entitlementForPurchaseStates(listOf(Purchase.PurchaseState.PENDING)),
        )
        assertEquals(
            VoxEntitlement.UNLIMITED,
            entitlementForPurchaseStates(
                listOf(Purchase.PurchaseState.PENDING, Purchase.PurchaseState.PURCHASED),
            ),
        )
    }

    @Test fun pendingPurchaseNeverErasesPreviouslyVerifiedUnlimitedAccess() {
        val decision = billingEntitlementDecision(
            priorEntitlement = VoxEntitlement.UNLIMITED,
            states = listOf(Purchase.PurchaseState.PENDING),
            authoritativeOwnershipQuery = true,
        )

        assertEquals(VoxEntitlement.UNLIMITED, decision.entitlement)
        assertEquals(true, decision.hasPendingPurchase)
        assertEquals(null, decision.authoritativeOwned)
    }

    @Test fun pendingPurchaseDoesNotGrantAFreeInstallationUnlimitedAccess() {
        val decision = billingEntitlementDecision(
            priorEntitlement = VoxEntitlement.FREE,
            states = listOf(Purchase.PurchaseState.PENDING),
            authoritativeOwnershipQuery = true,
        )

        assertEquals(VoxEntitlement.PENDING, decision.entitlement)
        assertEquals(true, decision.hasPendingPurchase)
        assertEquals(null, decision.authoritativeOwned)
    }

    @Test fun authoritativeEmptyOwnershipRevokesFutureUnlimitedAdmission() {
        val decision = billingEntitlementDecision(
            priorEntitlement = VoxEntitlement.UNLIMITED,
            states = emptyList(),
            authoritativeOwnershipQuery = true,
        )

        assertEquals(VoxEntitlement.FREE, decision.entitlement)
        assertEquals(false, decision.hasPendingPurchase)
        assertEquals(false, decision.authoritativeOwned)
    }

    @Test fun nonAuthoritativeEmptyUpdateCannotRevokeCachedOwnership() {
        val decision = billingEntitlementDecision(
            priorEntitlement = VoxEntitlement.UNLIMITED,
            states = emptyList(),
            authoritativeOwnershipQuery = false,
        )

        assertEquals(VoxEntitlement.UNLIMITED, decision.entitlement)
        assertEquals(false, decision.hasPendingPurchase)
        assertEquals(null, decision.authoritativeOwned)
    }

    @Test fun purchasedStateIsTheOnlyPositiveAuthority() {
        val decision = billingEntitlementDecision(
            priorEntitlement = VoxEntitlement.FREE,
            states = listOf(Purchase.PurchaseState.PENDING, Purchase.PurchaseState.PURCHASED),
            authoritativeOwnershipQuery = true,
        )

        assertEquals(VoxEntitlement.UNLIMITED, decision.entitlement)
        assertEquals(false, decision.hasPendingPurchase)
        assertEquals(true, decision.authoritativeOwned)
    }

    @Test fun staleCachedUnlimitedAccessIsExplainedToTheUser() {
        val message = billingMessage(
            BillingUiState(
                connectionPhase = BillingConnectionPhase.UNAVAILABLE,
                entitlement = VoxEntitlement.UNLIMITED,
                lastOutcome = BillingActionOutcome.UNAVAILABLE,
                isEntitlementStale = true,
            ),
        )

        assertEquals(
            "Unlimited is active from this installation’s last verified Google Play purchase. Connect to Play to refresh its status.",
            message?.source,
        )
    }

    @Test fun pendingPurchaseDoesNotHideExistingUnlimitedAccess() {
        val message = billingMessage(
            BillingUiState(
                entitlement = VoxEntitlement.UNLIMITED,
                hasPendingPurchase = true,
            ),
        )

        assertEquals(
            "Your existing Unlimited access remains active while Google Play processes the pending purchase.",
            message?.source,
        )
    }

    @Test fun productQueryCannotHideEntitlementIntegrityWarnings() {
        assertEquals("acknowledge:2", billingStatusAfterProductQuery("acknowledge:2", null))
        assertEquals(
            "entitlementCacheUnavailable",
            billingStatusAfterProductQuery(
                existingStatus = "entitlementCacheUnavailable",
                productStatus = null,
            ),
        )
        assertEquals(
            "unrecognizedPurchase",
            billingStatusAfterProductQuery(
                existingStatus = "unrecognizedPurchase",
                productStatus = "productNotConfigured",
            ),
        )
        assertEquals(
            "productQuery:2",
            billingStatusAfterProductQuery(
                existingStatus = "billingDisconnected",
                productStatus = "productQuery:2",
            ),
        )
    }

    private fun snap(productID: String, autoRenewing: Boolean, suspended: Boolean = false) =
        PlayPurchaseSnapshot(listOf(productID), Purchase.PurchaseState.PURCHASED, true, suspended, autoRenewing)

    private val lifetimeOwnerRenewing = BillingUiState(
        entitlement = VoxEntitlement.UNLIMITED,
        ownsLifetime = true,
        hasActiveSubscription = true,
        activeSubscriptionProductID = PlayBillingManager.YEARLY_PRODUCT_ID,
        renewingSubscriptionProductID = PlayBillingManager.YEARLY_PRODUCT_ID,
    )

    @Test fun renewingSubscriptionIsFoundOnlyWhenAutoRenewing() {
        assertEquals(
            PlayBillingManager.YEARLY_PRODUCT_ID,
            renewingSubscriptionProductID(listOf(snap(PlayBillingManager.LIFETIME_PRODUCT_ID, true), snap(PlayBillingManager.YEARLY_PRODUCT_ID, true))),
        )
        assertEquals(null, renewingSubscriptionProductID(listOf(snap(PlayBillingManager.YEARLY_PRODUCT_ID, false))))
    }

    @Test fun lifetimeWithRenewingSubscriptionShowsTheNoticeOnceOnLaunch() {
        assertEquals(true, lifetimeCancelNoticeVisible(lifetimeOwnerRenewing, noticeSeen = false))
        assertEquals(false, lifetimeCancelNoticeVisible(lifetimeOwnerRenewing, noticeSeen = true))
        // Right after a purchase or restore it shows even when launch already showed it.
        assertEquals(true, lifetimeCancelNoticeVisible(lifetimeOwnerRenewing.copy(lifetimeCancelPromptPending = true), noticeSeen = true))
    }

    @Test fun noNoticeWithoutLifetimeOrWithACancelledSubscription() {
        assertEquals(false, lifetimeCancelNoticeVisible(lifetimeOwnerRenewing.copy(ownsLifetime = false), noticeSeen = false))
        assertEquals(false, lifetimeCancelNoticeVisible(lifetimeOwnerRenewing.copy(renewingSubscriptionProductID = null), noticeSeen = false))
    }

    @Test fun cancelButtonOpensTheRenewingSubscriptionsPlayPage() {
        assertEquals(PlayBillingManager.YEARLY_PRODUCT_ID, lifetimeOwnerRenewing.subscriptionToCancelProductID())
        assertEquals(
            "https://play.google.com/store/account/subscriptions?sku=${PlayBillingManager.YEARLY_PRODUCT_ID}&package=md.vox.android",
            VoxPlayCatalog.manageSubscriptionsUrl("md.vox.android", lifetimeOwnerRenewing.subscriptionToCancelProductID()),
        )
    }

    @Test fun noticeWaitsWhileTheServerIsStoppingRenewal() {
        val pending = lifetimeOwnerRenewing.copy(lifetimeCancelPromptPending = true, lifetimeAutoCancelInFlight = true)
        assertEquals(false, lifetimeCancelNoticeVisible(pending, noticeSeen = false))
    }

    @Test fun successfulAutoCancelClearsThePromptAndFailureKeepsItAsFallback() {
        val pending = lifetimeOwnerRenewing.copy(lifetimeCancelPromptPending = true, lifetimeAutoCancelInFlight = true)
        val ok = pending.afterLifetimeAutoCancel(succeeded = true)
        assertEquals(false, lifetimeCancelNoticeVisible(ok, noticeSeen = false))
        assertEquals(false, ok.lifetimeAutoCancelInFlight)
        val failed = pending.afterLifetimeAutoCancel(succeeded = false)
        assertEquals(true, lifetimeCancelNoticeVisible(failed, noticeSeen = true))
        assertEquals(PlayBillingManager.YEARLY_PRODUCT_ID, failed.subscriptionToCancelProductID())
    }

    @Test fun autoCancelRequestCarriesOnlyTheThreeFieldsAndOnly200IsSuccess() {
        val body = LifetimeAutoCancelNetwork.requestBody("md.vox.android", "sub-token", "life-token")
        assertEquals("""{"packageName":"md.vox.android","subscriptionToken":"sub-token","lifetimeToken":"life-token"}""", body)
        assertEquals(true, LifetimeAutoCancelNetwork.succeeded(200))
        assertEquals(false, LifetimeAutoCancelNetwork.succeeded(502))
        assertEquals(false, LifetimeAutoCancelNetwork.succeeded(null))
    }
}
