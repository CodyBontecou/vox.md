package md.vox.android

import java.net.HttpURLConnection
import java.net.URL
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * Asks the server to stop a subscription from renewing after Lifetime was bought. The server
 * calls Play's `purchases.subscriptionsv2:cancel` (stop renewals, never revoke), so the buyer
 * keeps access they already paid for. Any failure leaves the in-app cancel prompt as the fallback.
 */
internal fun interface LifetimeSubscriptionCanceller {
    /** True only when the server confirmed that renewal is stopped. Never throws. */
    fun cancelRenewal(packageName: String, subscriptionToken: String, lifetimeToken: String): Boolean
}

internal object LifetimeAutoCancelNetwork : LifetimeSubscriptionCanceller {
    const val CANCEL_URL = "https://vox.isolated.tech/_i/v1/play-lifetime-cancel"
    private const val TIMEOUT_MILLIS = 20_000

    /** Purchase tokens are sent only to this endpoint, in the body, and never logged. */
    fun requestBody(packageName: String, subscriptionToken: String, lifetimeToken: String): String =
        buildJsonObject {
            put("packageName", packageName)
            put("subscriptionToken", subscriptionToken)
            put("lifetimeToken", lifetimeToken)
        }.toString()

    /** Only a 200 means renewal is stopped; anything else keeps the fallback prompt. */
    fun succeeded(status: Int?): Boolean = status == 200

    override fun cancelRenewal(packageName: String, subscriptionToken: String, lifetimeToken: String): Boolean =
        succeeded(post(CANCEL_URL, requestBody(packageName, subscriptionToken, lifetimeToken)))

    /** The HTTP status, or null when no response arrived (offline, refused, timed out). */
    fun post(url: String, body: String): Int? = runCatching {
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"
            connection.connectTimeout = TIMEOUT_MILLIS
            connection.readTimeout = TIMEOUT_MILLIS
            connection.useCaches = false
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            connection.responseCode
        } finally {
            connection.disconnect()
        }
    }.getOrNull()
}

/** What the screen should show once the automatic cancel call has finished. */
internal fun BillingUiState.afterLifetimeAutoCancel(succeeded: Boolean): BillingUiState = copy(
    lifetimeAutoCancelInFlight = false,
    // Success: nothing to prompt (the follow-up Play query confirms isAutoRenewing is off).
    // Failure: keep the prompt as the fallback so they can cancel in Play.
    lifetimeCancelPromptPending = if (succeeded) false else lifetimeCancelPromptPending,
    renewingSubscriptionProductID = if (succeeded) null else renewingSubscriptionProductID,
)
