import test from "node:test";
import assert from "node:assert/strict";
import { generateKeyPairSync } from "node:crypto";
import { eligibility, handle } from "../src/index.mjs";

const subs = ["vox_unlimited_weekly", "vox_unlimited_yearly"];
const activeRenewing = {
  subscriptionState: "SUBSCRIPTION_STATE_ACTIVE",
  lineItems: [{ productId: "vox_unlimited_yearly", autoRenewingPlan: { autoRenewEnabled: true } }],
};
const bought = { purchaseState: 0 };

test("eligible only when Lifetime is purchased and an active subscription renews", () => {
  assert.equal(eligibility({ lifetime: bought, subscription: activeRenewing }, subs), "ok");
  assert.equal(eligibility({ lifetime: { purchaseState: 1 }, subscription: activeRenewing }, subs), "lifetime-not-purchased");
  assert.equal(eligibility({ lifetime: null, subscription: activeRenewing }, subs), "lifetime-not-purchased");
  assert.equal(eligibility({ lifetime: bought, subscription: null }, subs), "subscription-unknown");
  assert.equal(eligibility({ lifetime: bought, subscription: { ...activeRenewing, subscriptionState: "SUBSCRIPTION_STATE_EXPIRED" } }, subs), "subscription-not-active");
  assert.equal(eligibility({ lifetime: bought, subscription: { ...activeRenewing, lineItems: [{ productId: "other", autoRenewingPlan: { autoRenewEnabled: true } }] } }, subs), "not-a-vox-subscription");
  assert.equal(eligibility({ lifetime: bought, subscription: { ...activeRenewing, lineItems: [{ productId: "vox_unlimited_yearly", autoRenewingPlan: { autoRenewEnabled: false } }] } }, subs), "already-not-renewing");
});

const { privateKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
const env = {
  PLAY_PACKAGE_NAME: "md.vox.android",
  PLAY_LIFETIME_PRODUCT_ID: "vox_unlimited_lifetime",
  PLAY_SUBSCRIPTION_PRODUCT_IDS: subs.join(","),
  PLAY_SERVICE_ACCOUNT_JSON: JSON.stringify({
    client_email: "svc@example.iam.gserviceaccount.com",
    private_key: privateKey.export({ type: "pkcs8", format: "pem" }),
  }),
};
const token = "t".repeat(30);
const post = (body) => new Request("https://vox.isolated.tech/_i/v1/play-lifetime-cancel", { method: "POST", body: JSON.stringify(body) });
const good = { packageName: "md.vox.android", subscriptionToken: token + "s", lifetimeToken: token + "l" };

function fakePlay({ lifetime = bought, subscription = activeRenewing, cancelOk = true } = {}) {
  const calls = [];
  const fetchImpl = async (url, init = {}) => {
    calls.push({ url: String(url), method: init.method ?? "GET", body: init.body });
    url = String(url);
    if (url.includes("oauth2")) return Response.json({ access_token: "a" });
    if (url.includes("/products/")) return Response.json(lifetime);
    if (url.endsWith(":cancel")) return cancelOk ? Response.json({}) : new Response("no", { status: 500 });
    return Response.json(subscription);
  };
  return { fetchImpl, calls };
}

test("cancels renewal (never revokes) after verifying both purchases", async () => {
  const { fetchImpl, calls } = fakePlay();
  const response = await handle(post(good), env, fetchImpl);
  assert.equal(response.status, 200);
  const cancel = calls.find((call) => call.url.endsWith(":cancel"));
  assert.match(cancel.url, /subscriptionsv2\/tokens\/.+:cancel$/);
  assert.deepEqual(JSON.parse(cancel.body), { cancellationContext: { cancellationType: "USER_REQUESTED_STOP_RENEWALS" } });
  assert.equal(calls.some((call) => call.url.includes("revoke")), false);
});

test("does not cancel when Lifetime is not verified as purchased", async () => {
  const { fetchImpl, calls } = fakePlay({ lifetime: { purchaseState: 2 } });
  const response = await handle(post(good), env, fetchImpl);
  assert.equal(response.status, 409);
  assert.equal(calls.some((call) => call.url.endsWith(":cancel")), false);
});

test("a Play failure is a 502 so the app keeps its cancel prompt", async () => {
  const response = await handle(post(good), env, fakePlay({ cancelOk: false }).fetchImpl);
  assert.equal(response.status, 502);
});

test("rejects other packages, short tokens and other methods", async () => {
  const { fetchImpl } = fakePlay();
  assert.equal((await handle(post({ ...good, packageName: "evil" }), env, fetchImpl)).status, 400);
  assert.equal((await handle(post({ ...good, lifetimeToken: "x" }), env, fetchImpl)).status, 400);
  const get = new Request("https://vox.isolated.tech/_i/v1/play-lifetime-cancel");
  assert.equal((await handle(get, env, fetchImpl)).status, 405);
});
