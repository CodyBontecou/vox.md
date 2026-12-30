// Stops a Play subscription from renewing after the same person bought Vox.md Lifetime.
// Uses purchases.subscriptionsv2:cancel with USER_REQUESTED_STOP_RENEWALS (access stays until the
// paid period ends; nothing is revoked or refunded). Stores nothing and logs no purchase tokens.
const API = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications";
const ROUTE = "/v1/play-lifetime-cancel";

const json = (status, body) => Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
const b64url = (input) => {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : new Uint8Array(input);
  let text = "";
  for (const byte of bytes) text += String.fromCharCode(byte);
  return btoa(text).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
};

export async function accessToken(account, fetchImpl, now = Date.now()) {
  const iat = Math.floor(now / 1000);
  const claims = {
    iss: account.client_email,
    scope: "https://www.googleapis.com/auth/androidpublisher",
    aud: "https://oauth2.googleapis.com/token",
    iat,
    exp: iat + 600,
  };
  const unsigned = `${b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }))}.${b64url(JSON.stringify(claims))}`;
  const pem = account.private_key.replace(/-----[A-Z ]+-----|\s/g, "");
  const key = await crypto.subtle.importKey(
    "pkcs8", Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"],
  );
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned));
  const response = await fetchImpl("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${unsigned}.${b64url(signature)}`,
    }),
  });
  if (!response.ok) throw new Error("token");
  return (await response.json()).access_token;
}

/** Pure decision: a Lifetime purchase and a subscription that is active and still renewing. */
export function eligibility({ lifetime, subscription }, subscriptionProductIds) {
  if (!lifetime || lifetime.purchaseState !== 0) return "lifetime-not-purchased";
  if (!subscription) return "subscription-unknown";
  const items = subscription.lineItems ?? [];
  if (!items.some((item) => subscriptionProductIds.includes(item.productId))) return "not-a-vox-subscription";
  if (subscription.subscriptionState !== "SUBSCRIPTION_STATE_ACTIVE") return "subscription-not-active";
  if (!items.some((item) => item.autoRenewingPlan?.autoRenewEnabled === true)) return "already-not-renewing";
  return "ok";
}

export async function handle(request, env, fetchImpl = fetch) {
  const url = new URL(request.url);
  if (!url.pathname.replace(/\/+$/, "").endsWith(ROUTE)) return json(404, { error: "not-found" });
  if (request.method !== "POST") return json(405, { error: "method" });
  let body;
  try { body = await request.json(); } catch { return json(400, { error: "body" }); }
  const { packageName, subscriptionToken, lifetimeToken } = body ?? {};
  if (packageName !== env.PLAY_PACKAGE_NAME) return json(400, { error: "package" });
  for (const token of [subscriptionToken, lifetimeToken]) {
    if (typeof token !== "string" || token.length < 20 || token.length > 2048) return json(400, { error: "token" });
  }
  let bearer;
  try {
    bearer = await accessToken(JSON.parse(env.PLAY_SERVICE_ACCOUNT_JSON), fetchImpl);
  } catch { return json(503, { error: "credentials" }); }
  const headers = { Authorization: `Bearer ${bearer}` };
  const base = `${API}/${encodeURIComponent(packageName)}/purchases`;
  const get = async (path) => {
    const response = await fetchImpl(`${base}/${path}`, { headers });
    return response.ok ? response.json() : null;
  };
  const lifetime = await get(`products/${encodeURIComponent(env.PLAY_LIFETIME_PRODUCT_ID)}/tokens/${encodeURIComponent(lifetimeToken)}`);
  const subscription = await get(`subscriptionsv2/tokens/${encodeURIComponent(subscriptionToken)}`);
  const verdict = eligibility({ lifetime, subscription }, env.PLAY_SUBSCRIPTION_PRODUCT_IDS.split(","));
  // Nothing to stop: the buyer is not paying twice, so the client may treat this as done.
  if (verdict === "already-not-renewing") return json(200, { status: "already-not-renewing" });
  if (verdict !== "ok") return json(409, { error: verdict });
  const cancel = await fetchImpl(`${base}/subscriptionsv2/tokens/${encodeURIComponent(subscriptionToken)}:cancel`, {
    method: "POST",
    headers: { ...headers, "Content-Type": "application/json" },
    body: JSON.stringify({ cancellationContext: { cancellationType: "USER_REQUESTED_STOP_RENEWALS" } }),
  });
  return cancel.ok ? json(200, { status: "cancelled" }) : json(502, { error: "play-cancel-failed" });
}

export default { fetch: (request, env) => handle(request, env) };
