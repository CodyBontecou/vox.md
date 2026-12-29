package md.vox.android

import android.app.Activity
import android.content.Context
import com.android.billingclient.api.AcknowledgePurchaseParams
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import md.vox.android.platformservices.UnlimitedAccessRegistry

enum class BillingConnectionPhase { CONNECTING, READY, UNAVAILABLE }

enum class VoxEntitlement { FREE, PENDING, UNLIMITED }

enum class BillingActionOutcome { PURCHASED, PENDING, CANCELLED, RESTORED, NOT_FOUND, UNAVAILABLE, ERROR }

/**
 * Privacy-safe Play evidence retained for restore support. The type cannot hold an account ID,
 * order ID, purchase token, signature, original purchase JSON, price, or purchase timestamp.
 */
data class BillingEntitlementObservation(
    val productID: String,
    val purchaseState: String,
    val isRecognized: Boolean,
    val isAcknowledged: Boolean,
)

data class BillingRestoreDiagnostics(
    val platform: String,
    val syncSucceeded: Boolean,
    val syncError: String?,
    val requestedProductIDs: List<String>,
    val loadedProductIDs: List<String>,
    val observations: List<BillingEntitlementObservation>,
) {
    val summary: String
        get() = buildList {
            add("platform=$platform")
            add("sync=${if (syncSucceeded) "success" else "failure"}")
            syncError?.let { add("syncError=$it") }
            add("storefront=unknown")
            add("requested=[${requestedProductIDs.joinToString(",")}]")
            add("loaded=[${loadedProductIDs.joinToString(",")}]")
            add(
                "entitlements=[${observations.joinToString(";") { observation ->
                    listOf(
                        observation.productID,
                        observation.purchaseState,
                        if (observation.isRecognized) "recognized" else "unknown",
                        if (observation.isAcknowledged) "acknowledged" else "unacknowledged",
                    ).joinToString(",")
                }}]",
            )
        }.joinToString(" ")
}

internal fun billingRestoreDiagnosticsFromPurchases(
    responseCode: Int,
    requestedProductIDs: Collection<String>,
    loadedProductIDs: Collection<String>,
    purchases: Collection<Purchase>,
): BillingRestoreDiagnostics {
    val requested = requestedProductIDs.distinct().sorted()
    val loaded = loadedProductIDs.filter { it in requested }.distinct().sorted()
    val observations = purchases
        .flatMap { purchase ->
            purchase.products.map { productID ->
                BillingEntitlementObservation(
                    productID = productID,
                    purchaseState = purchaseStateCode(purchase.purchaseState),
                    isRecognized = productID in requested,
                    isAcknowledged = purchase.isAcknowledged,
                )
            }
        }
        .sortedWith(compareBy(BillingEntitlementObservation::productID, BillingEntitlementObservation::purchaseState))
    val succeeded = responseCode == BillingClient.BillingResponseCode.OK
    return BillingRestoreDiagnostics(
        platform = "Android",
        syncSucceeded = succeeded,
        syncError = if (succeeded) null else billingResponseCode(responseCode),
        requestedProductIDs = requested,
        loadedProductIDs = loaded,
        observations = observations,
    )
}

private fun purchaseStateCode(state: Int): String = when (state) {
    Purchase.PurchaseState.PURCHASED -> "purchased"
    Purchase.PurchaseState.PENDING -> "pending"
    Purchase.PurchaseState.UNSPECIFIED_STATE -> "unspecified"
    else -> "unknown"
}

@Suppress("DEPRECATION")
private fun billingResponseCode(code: Int): String = when (code) {
    BillingClient.BillingResponseCode.OK -> "ok"
    BillingClient.BillingResponseCode.USER_CANCELED -> "userCanceled"
    BillingClient.BillingResponseCode.SERVICE_UNAVAILABLE -> "serviceUnavailable"
    BillingClient.BillingResponseCode.BILLING_UNAVAILABLE -> "billingUnavailable"
    BillingClient.BillingResponseCode.ITEM_UNAVAILABLE -> "itemUnavailable"
    BillingClient.BillingResponseCode.DEVELOPER_ERROR -> "developerError"
    BillingClient.BillingResponseCode.ERROR -> "error"
    BillingClient.BillingResponseCode.ITEM_ALREADY_OWNED -> "itemAlreadyOwned"
    BillingClient.BillingResponseCode.ITEM_NOT_OWNED -> "itemNotOwned"
    BillingClient.BillingResponseCode.SERVICE_DISCONNECTED -> "serviceDisconnected"
    BillingClient.BillingResponseCode.SERVICE_TIMEOUT -> "serviceTimeout"
    BillingClient.BillingResponseCode.FEATURE_NOT_SUPPORTED -> "featureNotSupported"
    BillingClient.BillingResponseCode.NETWORK_ERROR -> "networkError"
    else -> "unknown"
}

internal fun recordBillingRestoreDiagnostics(context: Context, diagnostics: BillingRestoreDiagnostics) {
    PrivacySafeDebugLog.record(
        context,
        PrivacySafeDebugLog.Event.BILLING_RESTORE_CHECKED,
        mapOf(
            "sync" to if (diagnostics.syncSucceeded) "success" else "failure",
            "code" to (diagnostics.syncError ?: "ok"),
            "requested" to diagnostics.requestedProductIDs.joinToString(","),
            "loaded" to diagnostics.loadedProductIDs.joinToString(",").ifBlank { "none" },
            "states" to diagnostics.observations.joinToString(",") { it.purchaseState }.ifBlank { "none" },
        ),
    )
}

data class BillingUiState(
    val connectionPhase: BillingConnectionPhase = BillingConnectionPhase.CONNECTING,
    val entitlement: VoxEntitlement = VoxEntitlement.FREE,
    val formattedPrice: String? = null,
    val productAvailable: Boolean = false,
    val lastCheckedAtEpochMillis: Long? = null,
    val lastOutcome: BillingActionOutcome? = null,
    val statusCode: String? = null,
    val lastRestoreDiagnostics: BillingRestoreDiagnostics? = null,
    val isEntitlementStale: Boolean = false,
    val hasPendingPurchase: Boolean = false,
    val isPurchasing: Boolean = false,
    val isRestoring: Boolean = false,
    /** Plans priced from Play's offers; empty until product details load. */
    val plans: List<VoxPlanOption> = emptyList(),
    val ownsLifetime: Boolean = false,
    val hasActiveSubscription: Boolean = false,
    /** Product ID (not a token) of the active Weekly or Yearly subscription, if any. */
    val activeSubscriptionProductID: String? = null,
    /**
     * Subscription product this person switched to with a deferred replacement (Yearly to
     * Weekly); it starts at the next renewal. Recorded from our own completed Play flow,
     * because Play's client API does not report scheduled plan changes.
     */
    val scheduledSubscriptionProductID: String? = null,
    /** Set once when a free-trial purchase succeeds so the UI can ask for notification permission. */
    val trialReminderPromptPending: Boolean = false,
    val hasSubscriptionAccessEnded: Boolean = false,
    /** This install has, or once had, paid access. Recorded for good: it never gets free notes. */
    val hasHadPaidAccess: Boolean = false,
    /** Weekly or Yearly product whose access ended, from signed evidence; null when unknown. */
    val endedSubscriptionProductID: String? = null,
    /**
     * The tagged in-app Weekly -> Yearly offer exactly as Play returned it; eligibility is
     * decided by [eligibleYearlySwitchOffer]. Null when Play returned no such offer.
     */
    val yearlySwitchOffer: VoxYearlySwitchOffer? = null,
    /** Subscription product Play still reports as auto-renewing (`isAutoRenewing`), if any. */
    val renewingSubscriptionProductID: String? = null,
    /** Set when Lifetime was bought or restored this session while a subscription still renews. */
    val lifetimeCancelPromptPending: Boolean = false,
    /** True while the server is asked to stop the subscription renewing; the prompt waits for the answer. */
    val lifetimeAutoCancelInFlight: Boolean = false,
) {
    val hasUnlimitedAccess: Boolean get() = entitlement == VoxEntitlement.UNLIMITED

    /** Paid access is over (a lapsed subscription or a refunded Lifetime): the app is read-only. */
    val hasAccessEnded: Boolean get() = !hasUnlimitedAccess && (hasSubscriptionAccessEnded || hasHadPaidAccess)

    /** Plans to offer; a hand-built state with only a Lifetime price still shows Lifetime. */
    val purchasablePlans: List<VoxPlanOption>
        get() = plans.ifEmpty {
            listOfNotNull(
                formattedPrice?.takeIf { productAvailable }?.let {
                    VoxPlanOption(VoxPlan.LIFETIME, it, 0L, "", null, null, "")
                },
            )
        }.filter { !ownsLifetime || it.plan == VoxPlan.LIFETIME } // Lifetime owners never see subscription offers.
}

/** Lifetime is owned but a subscription will still renew: the person is paying twice. */
internal fun BillingUiState.lifetimeOwnerStillPaying(): Boolean = ownsLifetime && renewingSubscriptionProductID != null

/** The subscription page to open for the "Cancel subscription" button. */
internal fun BillingUiState.subscriptionToCancelProductID(): String? =
    renewingSubscriptionProductID ?: activeSubscriptionProductID

/**
 * Whether to show the cancel notice: right after a Lifetime purchase or restore, or once per
 * install on launch ([noticeSeen]) when Lifetime is owned and a subscription still renews.
 */
internal fun lifetimeCancelNoticeVisible(state: BillingUiState, noticeSeen: Boolean): Boolean =
    state.lifetimeOwnerStillPaying() && !state.lifetimeAutoCancelInFlight && (state.lifetimeCancelPromptPending || !noticeSeen)

/**
 * Buying Lifetime while a subscription is active leaves that subscription renewing, so the
 * person must be told plainly, before Play opens, that it will need cancelling.
 */
internal fun BillingUiState.lifetimePurchaseNeedsCancelWarning(plan: VoxPlan): Boolean =
    plan == VoxPlan.LIFETIME && !ownsLifetime && hasActiveSubscription

internal fun entitlementForPurchaseStates(states: Collection<Int>): VoxEntitlement = when {
    Purchase.PurchaseState.PURCHASED in states -> VoxEntitlement.UNLIMITED
    Purchase.PurchaseState.PENDING in states -> VoxEntitlement.PENDING
    else -> VoxEntitlement.FREE
}

/**
 * Privacy-safe projection of a Play purchase used for entitlement decisions: product IDs and
 * transaction state only. No token, order ID, account ID, or capture data.
 */
internal data class PlayPurchaseSnapshot(
    val productIDs: List<String>,
    val purchaseState: Int,
    val isAcknowledged: Boolean,
    val isSuspended: Boolean = false,
    val isAutoRenewing: Boolean = false,
)

internal fun Purchase.snapshot(): PlayPurchaseSnapshot = PlayPurchaseSnapshot(
    productIDs = products,
    purchaseState = purchaseState,
    isAcknowledged = isAcknowledged,
    isSuspended = isSuspended,
    isAutoRenewing = isAutoRenewing,
)

internal data class UnlimitedEntitlementDecision(
    val decision: BillingEntitlementDecision,
    /** Recognized product currently granting Unlimited (lifetime preferred), when any. */
    val grantingProductID: String?,
    val hasRecognizedPurchase: Boolean,
)

/**
 * Lifetime purchases grant Unlimited once PURCHASED. Subscriptions grant only while Play
 * reports them PURCHASED, acknowledged, and not suspended (payment hold). Expired or revoked
 * subscriptions are absent from Play's query, so an authoritative query without them drops
 * access. A purchased-but-unacknowledged subscription counts as pending until acknowledged.
 */
internal fun unlimitedEntitlementDecision(
    priorEntitlement: VoxEntitlement,
    purchases: Collection<PlayPurchaseSnapshot>,
    authoritativeOwnershipQuery: Boolean,
): UnlimitedEntitlementDecision {
    val recognizedIDs = PlayBillingManager.ALL_PRODUCT_IDS
    val relevant = purchases.filter { purchase -> purchase.productIDs.any { it in recognizedIDs } }
    val effective = relevant.mapNotNull { purchase ->
        val isLifetime = PlayBillingManager.LIFETIME_PRODUCT_ID in purchase.productIDs
        val state = when {
            isLifetime -> purchase.purchaseState
            purchase.purchaseState != Purchase.PurchaseState.PURCHASED -> purchase.purchaseState
            purchase.isSuspended -> return@mapNotNull null
            !purchase.isAcknowledged -> Purchase.PurchaseState.PENDING
            else -> Purchase.PurchaseState.PURCHASED
        }
        purchase to state
    }
    val decision = billingEntitlementDecision(
        priorEntitlement = priorEntitlement,
        states = effective.map { it.second },
        authoritativeOwnershipQuery = authoritativeOwnershipQuery,
    )
    val grantingIDs = effective
        .filter { it.second == Purchase.PurchaseState.PURCHASED }
        .flatMap { it.first.productIDs }
        .filter { it in recognizedIDs }
    val granting = grantingIDs.firstOrNull { it == PlayBillingManager.LIFETIME_PRODUCT_ID } ?: grantingIDs.firstOrNull()
    return UnlimitedEntitlementDecision(decision, granting, relevant.isNotEmpty())
}

/** Whether a known subscription is still set to renew, so the trial reminder remains useful. */
internal fun hasRenewingSubscription(purchases: Collection<PlayPurchaseSnapshot>): Boolean = purchases.any { purchase ->
    purchase.purchaseState == Purchase.PurchaseState.PURCHASED &&
        purchase.isAutoRenewing &&
        purchase.productIDs.any { it in PlayBillingManager.SUBSCRIPTION_PRODUCT_IDS }
}

/** Remembers on this install that the Lifetime "cancel your subscription" launch notice was dismissed. */
internal class LifetimeCancelNoticeStore(context: Context) {
    private val preferences = context.applicationContext.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
    private val mutableSeen = MutableStateFlow(preferences.getBoolean(KEY_SEEN, false))
    val seen: StateFlow<Boolean> = mutableSeen.asStateFlow()

    fun markSeen() {
        preferences.edit().putBoolean(KEY_SEEN, true).apply()
        mutableSeen.value = true
    }

    /** Debug stories only: show the launch notice again. */
    fun reset() {
        preferences.edit().remove(KEY_SEEN).apply()
        mutableSeen.value = false
    }

    private companion object {
        const val PREFERENCES = "vox-play-plan-change-v1"
        const val KEY_SEEN = "lifetime-cancel-notice-seen"
    }
}

/** The subscription product Play reports as still auto-renewing, if any. */
internal fun renewingSubscriptionProductID(purchases: Collection<PlayPurchaseSnapshot>): String? = purchases.firstNotNullOfOrNull { purchase ->
    purchase.takeIf { it.purchaseState == Purchase.PurchaseState.PURCHASED && it.isAutoRenewing }
        ?.productIDs?.firstOrNull { it in PlayBillingManager.SUBSCRIPTION_PRODUCT_IDS }
}

/**
 * Merges the two ProductDetails queries (one-time + subscriptions) into the status shown to
 * users. Missing products are only an error when nothing at all could be sold.
 */
internal fun productStatusAfterQueries(
    loadedPlanCount: Int,
    failedResponseCodes: List<Int>,
): String? = when {
    loadedPlanCount > 0 -> null
    failedResponseCodes.isNotEmpty() -> "productQuery:${failedResponseCodes.first()}"
    else -> "productNotConfigured"
}

/**
 * A deferred switch stays scheduled until Play shows the new product active, or until no
 * subscription remains (for example after cancellation).
 */
internal fun scheduledPlanAfterQuery(scheduledProductID: String?, activeSubscriptionProductID: String?): String? = when {
    scheduledProductID == null -> null
    activeSubscriptionProductID == null -> null
    activeSubscriptionProductID == scheduledProductID -> null
    else -> scheduledProductID
}

internal fun isVoxPurchase(purchase: Purchase): Boolean =
    PlayBillingManager.PRODUCT_ID in purchase.products ||
        purchase.products.any { it in PlayBillingManager.SUBSCRIPTION_PRODUCT_IDS }

internal data class VoxOwnership(
    val ownsLifetime: Boolean,
    val activeSubscriptionToken: String?,
    /** Which subscription product (Weekly or Yearly) is active, for plan switching and the manage link. */
    val activeSubscriptionProductID: String? = null,
)

/**
 * Unlimited = an active subscription OR Lifetime. Play's purchase query returns only
 * subscriptions that are currently entitled (active, grace period, or canceled but unexpired).
 */
internal fun voxOwnership(purchases: Collection<Purchase>): VoxOwnership = voxOwnershipFrom(
    purchases.map { purchase -> Triple(purchase.products, purchase.purchaseState, purchase.purchaseToken) },
)

internal fun voxOwnershipFrom(purchases: Collection<Triple<List<String>, Int, String>>): VoxOwnership {
    val purchased = purchases.filter { it.second == Purchase.PurchaseState.PURCHASED }
    val subscription = purchased.firstOrNull { purchase -> purchase.first.any { it in PlayBillingManager.SUBSCRIPTION_PRODUCT_IDS } }
    return VoxOwnership(
        ownsLifetime = purchased.any { PlayBillingManager.PRODUCT_ID in it.first },
        activeSubscriptionToken = subscription?.third,
        activeSubscriptionProductID = subscription?.first?.firstOrNull { it in PlayBillingManager.SUBSCRIPTION_PRODUCT_IDS },
    )
}

internal data class BillingEntitlementDecision(
    val entitlement: VoxEntitlement,
    val hasPendingPurchase: Boolean,
    /** Non-null only when the observation is authoritative enough to replace cached ownership. */
    val authoritativeOwned: Boolean?,
)

internal fun billingEntitlementDecision(
    priorEntitlement: VoxEntitlement,
    states: Collection<Int>,
    authoritativeOwnershipQuery: Boolean,
): BillingEntitlementDecision {
    val purchased = Purchase.PurchaseState.PURCHASED in states
    val pending = Purchase.PurchaseState.PENDING in states
    return when {
        purchased -> BillingEntitlementDecision(
            entitlement = VoxEntitlement.UNLIMITED,
            hasPendingPurchase = false,
            authoritativeOwned = true,
        )
        pending -> BillingEntitlementDecision(
            entitlement = if (priorEntitlement == VoxEntitlement.UNLIMITED) {
                VoxEntitlement.UNLIMITED
            } else {
                VoxEntitlement.PENDING
            },
            hasPendingPurchase = true,
            authoritativeOwned = null,
        )
        authoritativeOwnershipQuery -> BillingEntitlementDecision(
            entitlement = VoxEntitlement.FREE,
            hasPendingPurchase = false,
            authoritativeOwned = false,
        )
        else -> BillingEntitlementDecision(
            entitlement = priorEntitlement,
            hasPendingPurchase = false,
            authoritativeOwned = null,
        )
    }
}

internal fun billingStatusAfterProductQuery(
    existingStatus: String?,
    productStatus: String?,
): String? = existingStatus?.takeIf {
    it == "entitlementCacheUnavailable" || it == "unrecognizedPurchase" || it.startsWith("acknowledge:")
} ?: productStatus

/**
 * Opens Google Play's subscription center in one step: scoped to [subscriptionProductID]
 * (`?sku=…&package=…`) when it is a Vox.md subscription, otherwise to the app's package.
 */
internal fun openPlaySubscriptionCenter(activity: Activity, subscriptionProductID: String?) {
    runCatching {
        activity.startActivity(
            android.content.Intent(
                android.content.Intent.ACTION_VIEW,
                android.net.Uri.parse(VoxPlayCatalog.manageSubscriptionsUrl(activity.packageName, subscriptionProductID)),
            ),
        )
    }
}

/** Phone-only Play Billing owner; no purchase data enters capture packages or the Wear app. */
class PlayBillingManager private constructor(context: Context) {
    private val appContext = context.applicationContext
    private val entitlementCache = PlayEntitlementCache(appContext, PRODUCT_ID, ALL_PRODUCT_IDS)
    private val planChangePreferences = appContext.getSharedPreferences(PLAN_CHANGE_PREFERENCES, Context.MODE_PRIVATE)
    private val cachedEvidence = entitlementCache.read()
    private val cachedEntitlement = if (cachedEvidence?.isOwned == true) {
        VoxEntitlement.UNLIMITED
    } else {
        VoxEntitlement.FREE
    }
    private val cachedLapse = subscriptionLapseFromEvidence(cachedEvidence)
    private val mutableState = MutableStateFlow(
        BillingUiState(
            entitlement = cachedEntitlement,
            hasSubscriptionAccessEnded = cachedLapse.hasEnded,
            hasHadPaidAccess = planChangePreferences.getBoolean(KEY_HAD_PAID_ACCESS, false) ||
                cachedEntitlement == VoxEntitlement.UNLIMITED || cachedLapse.hasEnded,
            endedSubscriptionProductID = cachedLapse.endedProductID,
            ownsLifetime = cachedEvidence?.takeIf { it.isOwned }?.productID == LIFETIME_PRODUCT_ID,
            activeSubscriptionProductID = cachedEvidence?.takeIf { it.isOwned }?.productID?.takeIf { it in SUBSCRIPTION_PRODUCT_IDS },
            scheduledSubscriptionProductID = planChangePreferences.getString(KEY_SCHEDULED_PRODUCT, null)
                ?.takeIf { it in SUBSCRIPTION_PRODUCT_IDS },
            lastCheckedAtEpochMillis = cachedEvidence?.checkedAtEpochMillis,
            isEntitlementStale = cachedEvidence?.isOwned == true,
        ),
    )
    val state: StateFlow<BillingUiState> = mutableState.asStateFlow()

    private val operations = BillingOperations()
    private val acknowledging = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
    @Volatile private var productDetails: ProductDetails? = null
    /** Weekly and Yearly subscription products, keyed by product ID. */
    @Volatile private var subscriptionDetails: Map<String, ProductDetails> = emptyMap()
    /** Held only in memory to switch plans; never logged, cached or put in UI state. */
    @Volatile private var activeSubscriptionToken: String? = null
    /** Asks the server to stop renewal after a Lifetime purchase; replaced in tests. */
    @Volatile internal var lifetimeCanceller: LifetimeSubscriptionCanceller = LifetimeAutoCancelNetwork
    /** The free-trial plan whose billing flow is open, so a success can schedule the reminder. */
    @Volatile private var trialLaunch: VoxPlanOption? = null
    /** Product a deferred replacement flow is switching to while that flow is open. */
    @Volatile private var deferredLaunchProductID: String? = null
    @Volatile private var connectionStarted = false
    @Volatile private var restoreRequested = false

    private val billingClient = BillingClient.newBuilder(appContext)
        .setListener { result, purchases -> onPurchasesUpdated(result, purchases.orEmpty()) }
        .enablePendingPurchases(
            PendingPurchasesParams.newBuilder()
                .enableOneTimeProducts()
                .build(),
        )
        .enableAutoServiceReconnection()
        .build()

    init {
        publishAccess(cachedEntitlement, hadPaidAccess = state.value.hasHadPaidAccess)
    }

    fun start() {
        if (billingClient.isReady) {
            queryProduct()
            queryOwnership(restored = consumeRestoreRequest())
            return
        }
        synchronized(this) {
            if (connectionStarted) return
            connectionStarted = true
        }
        mutableState.update { it.copy(connectionPhase = BillingConnectionPhase.CONNECTING, statusCode = null) }
        billingClient.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(result: BillingResult) {
                connectionStarted = false
                if (result.responseCode == BillingClient.BillingResponseCode.OK) {
                    mutableState.update { it.copy(connectionPhase = BillingConnectionPhase.READY, statusCode = null) }
                    queryProduct()
                    queryOwnership(restored = consumeRestoreRequest())
                } else {
                    publishUnavailable("billingSetup:${result.responseCode}")
                    recordPendingRestoreIfNeeded(result.responseCode)
                }
            }

            override fun onBillingServiceDisconnected() {
                connectionStarted = false
                synchronized(this@PlayBillingManager) {
                    restoreRequested = operations.disconnected() || restoreRequested
                }
                productDetails = null
                subscriptionDetails = emptyMap()
                mutableState.update {
                    it.copy(
                        plans = emptyList(),
                        yearlySwitchOffer = null,
                        connectionPhase = BillingConnectionPhase.UNAVAILABLE,
                        lastOutcome = BillingActionOutcome.UNAVAILABLE,
                        statusCode = "billingDisconnected",
                        productAvailable = false,
                        formattedPrice = null,
                        isPurchasing = false,
                        isRestoring = false,
                        isEntitlementStale = it.entitlement == VoxEntitlement.UNLIMITED,
                    )
                }
            }
        })
    }

    fun refresh(restored: Boolean = false) {
        if (restored) {
            synchronized(this) { restoreRequested = true }
            mutableState.update { it.copy(isRestoring = true) }
        }
        mutableState.update { it.copy(lastOutcome = null, statusCode = null) }
        if (!billingClient.isReady) {
            start()
            return
        }
        queryProduct()
        queryOwnership(restored = consumeRestoreRequest())
    }

    fun restore() = refresh(restored = true)

    /**
     * Opens Play's subscription center for the active Vox.md subscription, or for the one that
     * lapsed, where Play shows its own resubscribe and win-back options.
     */
    fun manageSubscriptions(activity: Activity) {
        val state = mutableState.value
        openPlaySubscriptionCenter(activity, state.subscriptionToCancelProductID() ?: state.endedSubscriptionProductID)
    }

    fun launchPurchase(activity: Activity, plan: VoxPlan = VoxPlan.LIFETIME) = launchPurchase(activity, plan, offerTokenOverride = null)

    /**
     * Takes the in-app `switch-yearly-1y` offer through the same Weekly -> Yearly replacement as
     * the plans page (WITH_TIME_PRORATION). Does nothing unless the offer is eligible right now.
     */
    fun launchYearlySwitchOffer(activity: Activity) {
        val offer = mutableState.value.eligibleYearlySwitchOffer() ?: return
        launchPurchase(activity, VoxPlan.YEARLY, offerTokenOverride = offer.offerToken)
    }

    private fun launchPurchase(activity: Activity, plan: VoxPlan, offerTokenOverride: String?) {
        // Anonymous setup counts: the purchase button was tapped for this plan (labels only).
        AppMilestones.recordAndFlush(AppMilestoneName.PAYWALL_TAP, AppMilestoneLabels.plan(plan))
        val current = mutableState.value
        if (!current.canPurchase() || !operations.beginPurchase(
                current.entitlement,
                current.hasPendingPurchase,
                upgradeAllowed = current.hasActiveSubscription && !current.ownsLifetime,
            )
        ) return
        val option = current.plans.firstOrNull { it.plan == plan }?.let { base ->
            offerTokenOverride?.let { base.copy(offerToken = it, freeTrialPeriod = null) } ?: base
        }
        val details = if (plan == VoxPlan.LIFETIME) productDetails else subscriptionDetails[plan.productID]
        if (current.hasActiveSubscription && activeSubscriptionToken == null && plan.isSubscription) {
            // Cached access without this session's Play answer: refresh before replacing anything.
            operations.finishPurchase()
            refresh()
            return
        }
        val request = voxPurchaseRequest(
            option,
            current.ownsLifetime,
            activeSubscriptionToken,
            current.hasPendingPurchase,
            current.activeSubscriptionProductID,
            current.scheduledSubscriptionProductID,
        )
        val offerToken = when (request) {
            is VoxPurchaseRequest.Lifetime -> request.offerToken
            is VoxPurchaseRequest.NewSubscription -> request.offerToken
            is VoxPurchaseRequest.ReplaceSubscription -> request.offerToken
            is VoxPurchaseRequest.Blocked -> null
        }
        if (!billingClient.isReady || details == null || offerToken.isNullOrBlank()) {
            operations.finishPurchase()
            mutableState.update { it.copy(lastOutcome = BillingActionOutcome.UNAVAILABLE, statusCode = "productUnavailable", isPurchasing = false) }
            refresh()
            return
        }
        trialLaunch = option?.takeIf { it.hasFreeTrial && request is VoxPurchaseRequest.NewSubscription }
        deferredLaunchProductID = (request as? VoxPurchaseRequest.ReplaceSubscription)
            ?.takeIf { it.mode == VoxReplacementMode.DEFERRED }
            ?.let { plan.productID }
        mutableState.update { it.copy(isPurchasing = true, lastOutcome = null) }
        val result = runCatching {
            val builder = BillingFlowParams.newBuilder()
                .setProductDetailsParamsList(listOf(BillingFlowParams.ProductDetailsParams.newBuilder()
                    .setProductDetails(details).setOfferToken(offerToken).build()))
            if (request is VoxPurchaseRequest.ReplaceSubscription) {
                builder.setSubscriptionUpdateParams(
                    BillingFlowParams.SubscriptionUpdateParams.newBuilder()
                        .setOldPurchaseToken(request.oldPurchaseToken)
                        .setSubscriptionReplacementMode(
                            when (request.mode) {
                                VoxReplacementMode.WITH_TIME_PRORATION ->
                                    BillingFlowParams.SubscriptionUpdateParams.ReplacementMode.WITH_TIME_PRORATION
                                VoxReplacementMode.DEFERRED ->
                                    BillingFlowParams.SubscriptionUpdateParams.ReplacementMode.DEFERRED
                            },
                        )
                        .build(),
                )
            }
            billingClient.launchBillingFlow(activity, builder.build())
        }.getOrElse {
            operations.finishPurchase()
            mutableState.update { it.copy(lastOutcome = BillingActionOutcome.ERROR, statusCode = "billingLaunchFailed", isPurchasing = false) }
            return
        }
        if (result.responseCode != BillingClient.BillingResponseCode.OK) {
            onPurchasesUpdated(result,emptyList())
        }
    }

    /** Clears the one-shot request to ask for notification permission after a trial starts. */
    fun consumeTrialReminderPrompt() {
        mutableState.update { it.copy(trialReminderPromptPending = false) }
    }

    /** Dismisses the Lifetime "cancel your subscription" notice; it is not shown again on launch. */
    fun dismissLifetimeCancelNotice() {
        noticeStore.markSeen()
        mutableState.update { it.copy(lifetimeCancelPromptPending = false) }
    }

    /** True once the launch notice has been shown and dismissed on this install. */
    val lifetimeCancelNoticeSeen: StateFlow<Boolean> get() = noticeStore.seen
    private val noticeStore = LifetimeCancelNoticeStore(appContext)

    fun consumeOutcome() {
        mutableState.update { it.copy(lastOutcome = null, statusCode = null) }
    }

    private fun queryProduct() {
        val generation = synchronized(operations) {
            productDetails = null
            subscriptionDetails = emptyMap()
            mutableState.update { it.copy(productAvailable = false, formattedPrice = null, plans = emptyList(), yearlySwitchOffer = null) }
            operations.beginProductQuery()
        }
        val lifetime = QueryProductDetailsParams.Product.newBuilder()
            .setProductId(PRODUCT_ID)
            .setProductType(BillingClient.ProductType.INAPP)
            .build()
        val params = QueryProductDetailsParams.newBuilder().setProductList(listOf(lifetime)).build()
        billingClient.queryProductDetailsAsync(params) { result, detailsResult ->
            synchronized(operations) {
                if (!operations.isCurrentProductQuery(generation)) return@queryProductDetailsAsync
                if (result.responseCode != BillingClient.BillingResponseCode.OK) {
                    productDetails = null
                    mutableState.update {
                        it.copy(
                            productAvailable = false,
                            formattedPrice = null,
                            statusCode = billingStatusAfterProductQuery(
                                existingStatus = it.statusCode,
                                productStatus = "productQuery:${result.responseCode}",
                            ),
                        )
                    }
                } else {
                    productDetails = detailsResult.productDetailsList.firstOrNull {
                        it.productId == PRODUCT_ID && it.oneTimePurchaseOfferDetails?.let { offer ->
                            offer.rentalDetails == null && offer.preorderDetails == null && !offer.offerToken.isNullOrBlank()
                        } == true
                    }
                    publishPlans()
                }
            }
            querySubscriptionProduct(generation)
        }
    }

    /** Weekly and Yearly are separate subscription products; their offers carry prices and trials. */
    private fun querySubscriptionProduct(generation: Long) {
        val subscriptions = SUBSCRIPTION_PRODUCT_IDS.map { productID ->
            QueryProductDetailsParams.Product.newBuilder()
                .setProductId(productID)
                .setProductType(BillingClient.ProductType.SUBS)
                .build()
        }
        val params = QueryProductDetailsParams.newBuilder().setProductList(subscriptions).build()
        billingClient.queryProductDetailsAsync(params) { result, detailsResult ->
            synchronized(operations) {
                if (!operations.isCurrentProductQuery(generation)) return@queryProductDetailsAsync
                subscriptionDetails = if (result.responseCode == BillingClient.BillingResponseCode.OK) {
                    detailsResult.productDetailsList
                        .filter { it.productId in SUBSCRIPTION_PRODUCT_IDS }
                        .associateBy { it.productId }
                } else emptyMap()
                publishPlans()
            }
        }
    }

    private fun publishPlans() {
        val lifetime = productDetails?.oneTimePurchaseOfferDetails?.let { offer ->
            VoxPlanOption(
                plan = VoxPlan.LIFETIME,
                formattedPrice = offer.formattedPrice,
                priceAmountMicros = offer.priceAmountMicros,
                currencyCode = offer.priceCurrencyCode,
                billingPeriod = null,
                freeTrialPeriod = null,
                offerToken = offer.offerToken.orEmpty(),
            )
        }
        val offers = subscriptionDetails.values.flatMap { details ->
            details.subscriptionOfferDetails.orEmpty().map { offer -> details.productId to offer }
        }.map { (productID, offer) ->
            PlaySubscriptionOffer(
                productID = productID,
                basePlanID = offer.basePlanId,
                offerID = offer.offerId,
                offerToken = offer.offerToken,
                phases = offer.pricingPhases.pricingPhaseList.map { phase ->
                    PlayPricingPhase(
                        formattedPrice = phase.formattedPrice,
                        priceAmountMicros = phase.priceAmountMicros,
                        currencyCode = phase.priceCurrencyCode,
                        billingPeriod = phase.billingPeriod,
                        billingCycleCount = phase.billingCycleCount,
                        isInfiniteRecurring = phase.recurrenceMode == ProductDetails.RecurrenceMode.INFINITE_RECURRING,
                    )
                },
                offerTags = offer.offerTags,
            )
        }
        val subscriptions = subscriptionPlanOptions(offers)
        val plans = subscriptions + listOfNotNull(lifetime)
        mutableState.update {
            it.copy(
                plans = plans,
                yearlySwitchOffer = yearlySwitchOffer(offers),
                productAvailable = plans.isNotEmpty(),
                formattedPrice = lifetime?.formattedPrice,
                statusCode = billingStatusAfterProductQuery(
                    existingStatus = it.statusCode,
                    productStatus = productStatusAfterQueries(plans.size, emptyList()),
                ),
            )
        }
    }

    private fun queryOwnership(restored: Boolean) {
        val generation = operations.beginOwnershipQuery(restored)
        mutableState.update { it.copy(isRestoring = operations.isRestoring()) }
        val lifetimeParams = QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.INAPP).build()
        billingClient.queryPurchasesAsync(lifetimeParams) { lifetimeResult, lifetimePurchases ->
            val subscriptionParams = QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.SUBS).build()
            billingClient.queryPurchasesAsync(subscriptionParams) { subscriptionResult, subscriptionPurchases ->
                finishOwnershipQuery(generation, lifetimeResult, lifetimePurchases, subscriptionResult, subscriptionPurchases)
            }
        }
    }

    /** Ownership is authoritative only when both the one-time and the subscription queries succeed. */
    private fun finishOwnershipQuery(
        generation: Long,
        lifetimeResult: BillingResult,
        lifetimePurchases: List<Purchase>,
        subscriptionResult: BillingResult,
        subscriptionPurchases: List<Purchase>,
    ) = synchronized(operations) {
        val wasRestoring = operations.finishOwnershipQuery(generation) ?: return@synchronized
        mutableState.update { it.copy(isRestoring = false) }
        val failed = listOf(lifetimeResult, subscriptionResult).firstOrNull { it.responseCode != BillingClient.BillingResponseCode.OK }
        val purchasesResult = lifetimePurchases + subscriptionPurchases
        if (failed != null) {
            publishUnavailable("purchaseQuery:${failed.responseCode}")
            if (wasRestoring) recordRestoreDiagnostics(failed.responseCode, purchasesResult)
            return@synchronized
        }
        val relevant = purchasesResult.filter(::isVoxPurchase)
        val snapshots = relevant.map { it.snapshot() }
        val evaluation = unlimitedEntitlementDecision(
            priorEntitlement = mutableState.value.entitlement,
            purchases = snapshots,
            authoritativeOwnershipQuery = true,
        )
        val decision = evaluation.decision
        val ownership = voxOwnership(relevant.filter { !it.isSuspended })
        activeSubscriptionToken = ownership.activeSubscriptionToken
        val renewingProductID = renewingSubscriptionProductID(snapshots.filter { !it.isSuspended })
        if (!hasRenewingSubscription(snapshots)) TrialReminderScheduler.cancel(appContext)
        val scheduled = scheduledPlanAfterQuery(
            mutableState.value.scheduledSubscriptionProductID,
            ownership.activeSubscriptionProductID,
        )
        persistScheduledPlan(scheduled)
        val checkedAt = System.currentTimeMillis()
        // Preserve the previously verified subscription identity in signed negative evidence.
        // An offline/error/partial response has no authority to create or clear this state.
        val prior = mutableState.value
        val lapse = subscriptionLapseAfterOwnershipQuery(
            prior = SubscriptionLapse(prior.hasSubscriptionAccessEnded, prior.endedSubscriptionProductID),
            priorActiveSubscriptionProductID = prior.activeSubscriptionProductID,
            authoritativeOwned = decision.authoritativeOwned,
        )
        val evidenceProductID = evaluation.grantingProductID
            ?: prior.activeSubscriptionProductID
            ?: entitlementCache.read()?.productID
            ?: PRODUCT_ID
        val cachePersisted = decision.authoritativeOwned?.let { owned ->
            entitlementCache.write(owned, checkedAt, evidenceProductID)
        } ?: true
        val hadPaidAccess = publishAccess(decision.entitlement, prior.hasHadPaidAccess)
        mutableState.update {
            it.copy(
                connectionPhase = BillingConnectionPhase.READY,
                entitlement = decision.entitlement,
                hasHadPaidAccess = hadPaidAccess,
                hasSubscriptionAccessEnded = lapse.hasEnded,
                endedSubscriptionProductID = lapse.endedProductID,
                ownsLifetime = ownership.ownsLifetime,
                hasActiveSubscription = ownership.activeSubscriptionToken != null,
                activeSubscriptionProductID = ownership.activeSubscriptionProductID,
                renewingSubscriptionProductID = renewingProductID,
                lifetimeCancelPromptPending = it.lifetimeCancelPromptPending && ownership.ownsLifetime && renewingProductID != null ||
                    (wasRestoring && ownership.ownsLifetime && renewingProductID != null),
                scheduledSubscriptionProductID = scheduled,
                lastCheckedAtEpochMillis = if (decision.authoritativeOwned != null) checkedAt else it.lastCheckedAtEpochMillis,
                lastOutcome = when {
                    decision.hasPendingPurchase -> BillingActionOutcome.PENDING
                    wasRestoring && decision.authoritativeOwned == true -> BillingActionOutcome.RESTORED
                    wasRestoring -> BillingActionOutcome.NOT_FOUND
                    else -> it.lastOutcome
                },
                statusCode = if (cachePersisted) retainedProductStatus(it.statusCode) else "entitlementCacheUnavailable",
                isEntitlementStale = if (decision.authoritativeOwned != null) {
                    false
                } else {
                    it.isEntitlementStale
                },
                hasPendingPurchase = decision.hasPendingPurchase,
            )
        }
        relevant.filter { it.purchaseState == Purchase.PurchaseState.PURCHASED && !it.isAcknowledged }
            .forEach(::acknowledge)
        if (wasRestoring && decision.authoritativeOwned == true) {
            AppMilestones.recordAndFlush(AppMilestoneName.PURCHASE_DONE, "restored")
        }
        if (wasRestoring) recordRestoreDiagnostics(BillingClient.BillingResponseCode.OK, purchasesResult)
    }

    private fun consumeRestoreRequest(): Boolean = synchronized(this) {
        val pending = restoreRequested
        restoreRequested = false
        pending
    }

    private fun recordPendingRestoreIfNeeded(responseCode: Int) {
        if (!consumeRestoreRequest()) return
        mutableState.update { it.copy(isRestoring = false) }
        recordRestoreDiagnostics(responseCode, emptyList())
    }

    private fun recordRestoreDiagnostics(responseCode: Int, purchases: Collection<Purchase>) {
        val diagnostics = billingRestoreDiagnosticsFromPurchases(
            responseCode = responseCode,
            requestedProductIDs = listOf(PRODUCT_ID) + SUBSCRIPTION_PRODUCT_IDS.sorted(),
            loadedProductIDs = listOfNotNull(productDetails?.productId) + subscriptionDetails.keys,
            purchases = purchases,
        )
        mutableState.update { it.copy(lastRestoreDiagnostics = diagnostics) }
        recordBillingRestoreDiagnostics(appContext, diagnostics)
    }

    private fun onPurchasesUpdated(result: BillingResult, purchases: List<Purchase>) = synchronized(operations) {
        operations.finishPurchase()
        operations.invalidateOwnershipQueries()
        mutableState.update { it.copy(isPurchasing = false) }
        when (result.responseCode) {
            BillingClient.BillingResponseCode.OK -> {
                val relevant = purchases.filter(::isVoxPurchase)
                val evaluation = unlimitedEntitlementDecision(
                    priorEntitlement = mutableState.value.entitlement,
                    purchases = relevant.map { it.snapshot() },
                    authoritativeOwnershipQuery = false,
                )
                val decision = evaluation.decision
                val ownership = voxOwnership(relevant.filter { !it.isSuspended })
                val subscriptionTokenBeforePurchase = activeSubscriptionToken
                ownership.activeSubscriptionToken?.let { activeSubscriptionToken = it }
                val freeTrialStarted = trialLaunch?.let { plan ->
                    relevant.any { plan.plan.productID in it.products && it.purchaseState == Purchase.PurchaseState.PURCHASED }
                } == true
                val trialStarted = scheduleTrialReminderIfStarted(relevant)
                val scheduled = deferredLaunchProductID?.also { persistScheduledPlan(it) }
                deferredLaunchProductID = null
                val boughtLifetimeWhileSubscribed = ownership.ownsLifetime && mutableState.value.hasActiveSubscription &&
                    !mutableState.value.ownsLifetime
                val autoCancelTokens = if (boughtLifetimeWhileSubscribed) {
                    val lifetimeToken = relevant.firstOrNull {
                        it.purchaseState == Purchase.PurchaseState.PURCHASED && LIFETIME_PRODUCT_ID in it.products
                    }?.purchaseToken
                    if (subscriptionTokenBeforePurchase != null && lifetimeToken != null) {
                        subscriptionTokenBeforePurchase to lifetimeToken
                    } else {
                        null
                    }
                } else {
                    null
                }
                val checkedAt = System.currentTimeMillis()
                val cachePersisted = decision.authoritativeOwned?.let { owned ->
                    entitlementCache.write(owned, checkedAt, evaluation.grantingProductID ?: PRODUCT_ID)
                } ?: true
                val hadPaidAccess = publishAccess(decision.entitlement, mutableState.value.hasHadPaidAccess)
                mutableState.update {
                    it.copy(
                        connectionPhase = BillingConnectionPhase.READY,
                        entitlement = decision.entitlement,
                        hasHadPaidAccess = hadPaidAccess,
                        hasSubscriptionAccessEnded = if (decision.authoritativeOwned == true) false else it.hasSubscriptionAccessEnded,
                        endedSubscriptionProductID = if (decision.authoritativeOwned == true) null else it.endedSubscriptionProductID,
                        ownsLifetime = it.ownsLifetime || ownership.ownsLifetime,
                        hasActiveSubscription = it.hasActiveSubscription || ownership.activeSubscriptionToken != null,
                        activeSubscriptionProductID = if (scheduled != null) {
                            it.activeSubscriptionProductID
                        } else {
                            ownership.activeSubscriptionProductID ?: it.activeSubscriptionProductID
                        },
                        scheduledSubscriptionProductID = scheduled ?: it.scheduledSubscriptionProductID,
                        // The prompt is the fallback: with a token to cancel by, wait for the server first.
                        lifetimeCancelPromptPending = it.lifetimeCancelPromptPending || boughtLifetimeWhileSubscribed,
                        lifetimeAutoCancelInFlight = it.lifetimeAutoCancelInFlight || autoCancelTokens != null,
                        renewingSubscriptionProductID = if (ownership.ownsLifetime) {
                            it.renewingSubscriptionProductID ?: if (boughtLifetimeWhileSubscribed) it.activeSubscriptionProductID else null
                        } else {
                            it.renewingSubscriptionProductID
                        },
                        trialReminderPromptPending = it.trialReminderPromptPending || trialStarted,
                        lastCheckedAtEpochMillis = if (decision.authoritativeOwned != null) checkedAt else it.lastCheckedAtEpochMillis,
                        lastOutcome = when {
                            scheduled != null -> BillingActionOutcome.PURCHASED
                            decision.authoritativeOwned == true -> BillingActionOutcome.PURCHASED
                            decision.hasPendingPurchase -> BillingActionOutcome.PENDING
                            else -> it.lastOutcome
                        },
                        statusCode = when {
                            !cachePersisted -> "entitlementCacheUnavailable"
                            purchases.isNotEmpty() && relevant.isEmpty() -> "unrecognizedPurchase"
                            else -> retainedProductStatus(it.statusCode)
                        },
                        isEntitlementStale = if (decision.authoritativeOwned == true) false else it.isEntitlementStale,
                        hasPendingPurchase = decision.hasPendingPurchase,
                    )
                }
                relevant.filter { it.purchaseState == Purchase.PurchaseState.PURCHASED && !it.isAcknowledged }
                    .forEach(::acknowledge)
                // Anonymous setup counts: the plan Play granted, and whether it started a free trial.
                if (decision.authoritativeOwned == true) {
                    val granted = scheduled ?: evaluation.grantingProductID
                        ?: relevant.firstOrNull { it.purchaseState == Purchase.PurchaseState.PURCHASED }?.products?.firstOrNull()
                    AppMilestoneLabels.planForProduct(granted)?.let { AppMilestones.record(AppMilestoneName.PURCHASE_DONE, it) }
                    if (freeTrialStarted) AppMilestones.record(AppMilestoneName.TRIAL_START)
                    AppMilestones.flush()
                }
                if (autoCancelTokens != null) {
                    startLifetimeAutoCancel(autoCancelTokens.first, autoCancelTokens.second)
                } else if (scheduled != null || ownership.activeSubscriptionToken != null || boughtLifetimeWhileSubscribed) {
                    // A replacement changes which purchase token is live; confirm with Play.
                    queryOwnership(restored = false)
                }
            }
            BillingClient.BillingResponseCode.ITEM_ALREADY_OWNED -> queryOwnership(restored = true)
            BillingClient.BillingResponseCode.USER_CANCELED -> mutableState.update {
                it.copy(lastOutcome = BillingActionOutcome.CANCELLED, statusCode = null)
            }
            else -> mutableState.update {
                it.copy(lastOutcome = BillingActionOutcome.ERROR, statusCode = "purchaseUpdate:${result.responseCode}")
            }
        }
        if (result.responseCode != BillingClient.BillingResponseCode.OK) {
            trialLaunch = null
            deferredLaunchProductID = null
        }
        // A callback invalidates older ownership queries; finish any outstanding restore
        // with a new authoritative query instead of losing its diagnostics or busy state.
        if (operations.isRestoring() && result.responseCode != BillingClient.BillingResponseCode.ITEM_ALREADY_OWNED) queryOwnership(restored = false)
    }

    /**
     * Owner decision: after Lifetime is bought over a renewing subscription, the server stops that
     * subscription renewing. On any failure the in-app cancel prompt (already pending) is the fallback.
     */
    private fun startLifetimeAutoCancel(subscriptionToken: String, lifetimeToken: String) {
        Thread({
            val succeeded = runCatching {
                lifetimeCanceller.cancelRenewal(appContext.packageName, subscriptionToken, lifetimeToken)
            }.getOrDefault(false)
            mutableState.update { it.afterLifetimeAutoCancel(succeeded) }
            queryOwnership(restored = false)
        }, "vox-lifetime-auto-cancel").start()
    }

    private fun acknowledge(purchase: Purchase) {
        if (!acknowledging.add(purchase.purchaseToken)) return
        val params = AcknowledgePurchaseParams.newBuilder().setPurchaseToken(purchase.purchaseToken).build()
        try {
            billingClient.acknowledgePurchase(params) { result ->
                acknowledging.remove(purchase.purchaseToken)
                mutableState.update {
                    if (result.responseCode == BillingClient.BillingResponseCode.OK) {
                        it.copy(statusCode = it.statusCode?.takeUnless { code -> code.startsWith("acknowledge:") })
                    } else it.copy(statusCode = "acknowledge:${result.responseCode}")
                }
                // Subscriptions grant only once acknowledged; re-check ownership so access lands.
                if (result.responseCode == BillingClient.BillingResponseCode.OK &&
                    purchase.products.any { it in SUBSCRIPTION_PRODUCT_IDS }
                ) {
                    refresh()
                }
            }
        } catch (_: Exception) {
            acknowledging.remove(purchase.purchaseToken)
            mutableState.update { it.copy(statusCode = "acknowledge:unavailable") }
        }
    }

    /** Schedules the reminder two days before a free trial that this flow just started ends. */
    private fun scheduleTrialReminderIfStarted(purchases: List<Purchase>): Boolean {
        val plan = trialLaunch ?: return false
        val purchase = purchases.firstOrNull { purchase ->
            plan.plan.productID in purchase.products && purchase.purchaseState == Purchase.PurchaseState.PURCHASED
        } ?: return false
        trialLaunch = null
        val trialDays = isoPeriodDays(plan.freeTrialPeriod) ?: return false
        val reminderDay = trialReminderDay(trialDays) ?: return false
        val startedAt = purchase.purchaseTime.takeIf { it > 0L } ?: System.currentTimeMillis()
        TrialReminderScheduler.schedule(
            context = appContext,
            triggerAtEpochMillis = startedAt + reminderDay * DAY_MILLIS,
        )
        return true
    }

    /** Shares the access with the capture services; paid access is remembered once it was seen. */
    private fun publishAccess(entitlement: VoxEntitlement, hadPaidAccess: Boolean): Boolean {
        val unlimited = entitlement == VoxEntitlement.UNLIMITED
        val had = hadPaidAccess || unlimited
        if (had && !planChangePreferences.getBoolean(KEY_HAD_PAID_ACCESS, false)) {
            planChangePreferences.edit().putBoolean(KEY_HAD_PAID_ACCESS, true).apply()
        }
        UnlimitedAccessRegistry.update(unlimited, hasHadPaidAccess = had)
        return had
    }

    private fun persistScheduledPlan(productID: String?) {
        planChangePreferences.edit().apply {
            if (productID == null) remove(KEY_SCHEDULED_PRODUCT) else putString(KEY_SCHEDULED_PRODUCT, productID)
        }.apply()
    }

    private fun publishUnavailable(code: String) {
        mutableState.update {
            it.copy(
                connectionPhase = BillingConnectionPhase.UNAVAILABLE,
                lastOutcome = BillingActionOutcome.UNAVAILABLE,
                statusCode = code,
                isEntitlementStale = it.entitlement == VoxEntitlement.UNLIMITED,
            )
        }
    }

    private fun retainedProductStatus(statusCode: String?): String? =
        statusCode?.takeIf { it == "productNotConfigured" || it.startsWith("productQuery:") }

    companion object {
        /** Lifetime one-time product; also the default key of the signed entitlement cache. */
        const val PRODUCT_ID = VoxPlayCatalog.LIFETIME_PRODUCT_ID
        const val LIFETIME_PRODUCT_ID = VoxPlayCatalog.LIFETIME_PRODUCT_ID
        const val YEARLY_PRODUCT_ID = VoxPlayCatalog.YEARLY_PRODUCT_ID
        const val WEEKLY_PRODUCT_ID = VoxPlayCatalog.WEEKLY_PRODUCT_ID
        val SUBSCRIPTION_PRODUCT_IDS: Set<String> = VoxPlayCatalog.SUBSCRIPTION_PRODUCT_IDS.toSet()
        val ALL_PRODUCT_IDS: Set<String> = setOf(LIFETIME_PRODUCT_ID) + SUBSCRIPTION_PRODUCT_IDS
        private const val DAY_MILLIS = 24L * 60L * 60L * 1000L
        private const val PLAN_CHANGE_PREFERENCES = "vox-play-plan-change-v1"
        private const val KEY_SCHEDULED_PRODUCT = "scheduled-product-id"
        private const val KEY_HAD_PAID_ACCESS = "had-paid-access"

        @Volatile private var shared: PlayBillingManager? = null

        fun get(context: Context): PlayBillingManager = shared ?: synchronized(this) {
            shared ?: PlayBillingManager(context).also { shared = it }
        }
    }
}
