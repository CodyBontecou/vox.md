# Play Lifetime auto-cancel worker (not deployed)

After an Android buyer with a renewing Play subscription buys Lifetime, the app POSTs
`{packageName, subscriptionToken, lifetimeToken}` to `/_i/v1/play-lifetime-cancel`. The worker
verifies the Lifetime purchase (`purchases.products.get`) and that the subscription is active and
auto-renewing (`purchases.subscriptionsv2.get`), then calls `purchases.subscriptionsv2:cancel` with
`USER_REQUESTED_STOP_RENEWALS`. Access stays until the paid period ends; nothing is revoked or refunded.
Any non-200 leaves the app's in-app "Cancel subscription" prompt as the fallback.

Stores nothing and logs no tokens. Needs the owner to: create a Play Console service account with
the "Manage orders and subscriptions" permission, `wrangler secret put PLAY_SERVICE_ACCOUNT_JSON`,
deploy, and route `vox.isolated.tech/_i/v1/play-lifetime-cancel` here. Until then the app's call
fails and the prompt shows, as before. Possession of both purchase tokens is the proof of the same
buyer; there is no account system to check against.

Test: `npm test`.
