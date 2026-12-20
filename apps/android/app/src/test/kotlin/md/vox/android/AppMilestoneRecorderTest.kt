package md.vox.android

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Anonymous setup counts (docs/analytics/app-milestones.md); mirrors iOS `AppMilestoneRecorderTests`. */
class AppMilestoneRecorderTest {
    private class Sender(var status: Int? = 204) {
        val bodies = mutableListOf<String>()
        suspend fun send(body: String): Int? {
            bodies += body
            return status
        }
    }

    private fun recorder(
        delivery: AppMilestoneRecorder.Delivery = AppMilestoneRecorder.Delivery.PRODUCTION,
        version: String? = "3.0.4",
        store: InMemoryAppMilestoneStateStore = InMemoryAppMilestoneStateStore(),
        sender: Sender = Sender(),
        region: AppMilestoneRegionRule? = AppMilestoneRegionRule.OPT_OUT,
        lookupFails: Boolean = false,
        override: AppMilestoneRegionRule? = null,
        withLookup: Boolean = true,
    ) = AppMilestoneRecorder(
        delivery = delivery,
        version = version,
        store = store,
        sender = sender::send,
        regionLookup = if (withLookup) ({ if (lookupFails) null else region }) else null,
        regionOverride = override,
    )

    private fun events(body: String) = Json.parseToJsonElement(body).jsonObject["events"]!!.jsonArray
        .map { it.jsonObject["name"]!!.jsonPrimitive.content to it.jsonObject["label"]!!.jsonPrimitive.content }

    // Consent table: region x choice

    @Test
    fun consentBasisFollowsRegionAndChoice() {
        val optIn = AppMilestoneRegionRule.OPT_IN
        val optOut = AppMilestoneRegionRule.OPT_OUT
        assertEquals("default", AppMilestoneConsent.basis(optOut, AppMilestoneChoice.UNDECIDED))
        assertNull(AppMilestoneConsent.basis(optIn, AppMilestoneChoice.UNDECIDED))
        assertNull(AppMilestoneConsent.basis(null, AppMilestoneChoice.UNDECIDED))
        for (rule in listOf(optIn, optOut, null)) {
            assertEquals("explicit", AppMilestoneConsent.basis(rule, AppMilestoneChoice.ALLOWED))
            assertNull(AppMilestoneConsent.basis(rule, AppMilestoneChoice.DECLINED))
        }
    }

    @Test
    fun welcomeShowsNoticePromptOrNothing() {
        val undecided = AppMilestoneChoice.UNDECIDED
        assertEquals(AppMilestoneWelcomePresentation.NOTICE, AppMilestoneConsent.welcome(AppMilestoneRegionRule.OPT_OUT, true, undecided))
        assertEquals(AppMilestoneWelcomePresentation.PROMPT, AppMilestoneConsent.welcome(AppMilestoneRegionRule.OPT_IN, true, undecided))
        // A failed lookup counts as opt-in.
        assertEquals(AppMilestoneWelcomePresentation.PROMPT, AppMilestoneConsent.welcome(null, true, undecided))
        assertEquals(AppMilestoneWelcomePresentation.NONE, AppMilestoneConsent.welcome(AppMilestoneRegionRule.OPT_OUT, false, undecided))
        assertEquals(AppMilestoneWelcomePresentation.NONE, AppMilestoneConsent.welcome(AppMilestoneRegionRule.OPT_IN, true, AppMilestoneChoice.ALLOWED))
        assertEquals(AppMilestoneWelcomePresentation.NONE, AppMilestoneConsent.welcome(AppMilestoneRegionRule.OPT_IN, true, AppMilestoneChoice.DECLINED))
    }

    @Test
    fun optOutRegionSendsByDefault() = runBlocking {
        val sender = Sender()
        val recorder = recorder(sender = sender)
        recorder.start()
        recorder.record(AppMilestoneName.ONBOARDING_STEP, "welcome")
        recorder.flush()
        assertEquals(1, sender.bodies.size)
        assertEquals("default", Json.parseToJsonElement(sender.bodies[0]).jsonObject["consent"]!!.jsonPrimitive.content)
        assertTrue(recorder.pendingEvents.isEmpty())
    }

    @Test
    fun optInRegionRecordsNothingUntilAllow() = runBlocking {
        val sender = Sender()
        val recorder = recorder(sender = sender, region = AppMilestoneRegionRule.OPT_IN)
        recorder.start()
        assertEquals(AppMilestoneWelcomePresentation.PROMPT, recorder.welcomePresentation)
        recorder.record(AppMilestoneName.ONBOARDING_STEP, "welcome")
        recorder.flush()
        assertTrue(sender.bodies.isEmpty())
        assertTrue(recorder.recordedKeys.isEmpty())

        recorder.allow()
        assertEquals(AppMilestoneWelcomePresentation.NONE, recorder.welcomePresentation)
        recorder.record(AppMilestoneName.ONBOARDING_STEP, "welcome")
        recorder.flush()
        assertEquals("explicit", Json.parseToJsonElement(sender.bodies.single()).jsonObject["consent"]!!.jsonPrimitive.content)
    }

    @Test
    fun failedLookupCountsAsOptInAndIsAskedAgainNextLaunch() = runBlocking {
        val store = InMemoryAppMilestoneStateStore()
        val first = recorder(store = store, lookupFails = true)
        first.start()
        assertTrue(first.ui.value.regionResolved)
        assertNull(first.ui.value.regionRule)
        assertFalse(first.isSharing)
        assertNull(store.state.regionRule)

        val second = recorder(store = store, region = AppMilestoneRegionRule.OPT_OUT)
        second.start()
        assertEquals(AppMilestoneRegionRule.OPT_OUT, store.state.regionRule)
        assertTrue(second.isSharing)
    }

    @Test
    fun milestonesDuringLookupAreKeptOnlyForOptOut() = runBlocking {
        val optOut = recorder(region = AppMilestoneRegionRule.OPT_OUT, sender = Sender(status = null))
        optOut.record(AppMilestoneName.ONBOARDING_STEP, "welcome")
        assertTrue(optOut.pendingEvents.isEmpty())
        optOut.resolveRegionIfNeeded()
        assertEquals(listOf(AppMilestoneEvent(AppMilestoneName.ONBOARDING_STEP, "welcome")), optOut.pendingEvents)

        val optIn = recorder(region = AppMilestoneRegionRule.OPT_IN)
        optIn.record(AppMilestoneName.ONBOARDING_STEP, "welcome")
        optIn.resolveRegionIfNeeded()
        assertTrue(optIn.pendingEvents.isEmpty())
        assertTrue(optIn.recordedKeys.isEmpty())
    }

    @Test
    fun decliningDeletesTheQueue() = runBlocking {
        val recorder = recorder(sender = Sender(status = 503))
        recorder.start()
        recorder.record(AppMilestoneName.ONBOARDING_STEP, "welcome")
        recorder.flush()
        assertEquals(1, recorder.pendingEvents.size)
        recorder.decline()
        assertTrue(recorder.pendingEvents.isEmpty())
        assertFalse(recorder.isSharing)
        recorder.record(AppMilestoneName.ONBOARDING_STEP, "setup")
        assertTrue(recorder.pendingEvents.isEmpty())
        // Turning the switch back on is explicit consent.
        recorder.setSharing(true)
        assertEquals("explicit", recorder.consentBasis)
    }

    @Test
    fun choiceAndRegionPersist() = runBlocking {
        val store = InMemoryAppMilestoneStateStore()
        recorder(store = store, region = AppMilestoneRegionRule.OPT_IN).apply { start(); allow() }
        val reloaded = recorder(store = store, withLookup = false)
        assertEquals(AppMilestoneChoice.ALLOWED, reloaded.ui.value.choice)
        assertEquals(AppMilestoneRegionRule.OPT_IN, reloaded.ui.value.regionRule)
        assertTrue(reloaded.isSharing)
    }

    // Once per install, cap, batching

    @Test
    fun eachPairIsRecordedOncePerInstall() = runBlocking {
        val store = InMemoryAppMilestoneStateStore()
        val sender = Sender()
        val recorder = recorder(store = store, sender = sender)
        recorder.start()
        repeat(3) { recorder.record(AppMilestoneName.ONBOARDING_STEP, "welcome") }
        recorder.record(AppMilestoneName.ONBOARDING_STEP, "setup")
        recorder.flush()
        assertEquals(listOf("onboarding_step" to "welcome", "onboarding_step" to "setup"), events(sender.bodies.single()))

        // A new launch on the same install remembers what was recorded.
        val next = recorder(store = store, sender = sender)
        next.start()
        next.record(AppMilestoneName.ONBOARDING_STEP, "welcome")
        next.flush()
        assertEquals(1, sender.bodies.size)
    }

    @Test
    fun queueIsCappedAtFifty() {
        val state = AppMilestoneState(
            regionRule = AppMilestoneRegionRule.OPT_OUT,
            queue = List(50) { AppMilestoneEvent("onboarding_step", "x$it") },
        )
        val recorder = recorder(store = InMemoryAppMilestoneStateStore(state))
        recorder.record(AppMilestoneName.FIRST_CAPTURE)
        assertEquals(50, recorder.pendingEvents.size)
        assertFalse("first_capture|" in recorder.recordedKeys)
    }

    @Test
    fun sendsInBatchesOfTwenty() = runBlocking {
        val state = AppMilestoneState(
            regionRule = AppMilestoneRegionRule.OPT_OUT,
            queue = List(45) { AppMilestoneEvent("onboarding_step", "welcome") },
        )
        val sender = Sender()
        recorder(store = InMemoryAppMilestoneStateStore(state), sender = sender).flush()
        assertEquals(listOf(20, 20, 5), sender.bodies.map { events(it).size })
    }

    @Test
    fun statusHandling() = runBlocking {
        for ((status, remaining) in listOf(204 to 0, 400 to 0, 500 to 1, 429 to 1, null to 1)) {
            val recorder = recorder(sender = Sender(status = status))
            recorder.start()
            recorder.record(AppMilestoneName.FIRST_CAPTURE)
            recorder.flush()
            assertEquals("status $status", remaining, recorder.pendingEvents.size)
        }
    }

    @Test
    fun failedSendIsRetriedOnTheNextTrigger() = runBlocking {
        val sender = Sender(status = null)
        val recorder = recorder(sender = sender)
        recorder.start()
        recorder.record(AppMilestoneName.FIRST_CAPTURE)
        recorder.flush()
        sender.status = 204
        recorder.flush()
        assertEquals(2, sender.bodies.size)
        assertTrue(recorder.pendingEvents.isEmpty())
    }

    // Wire format

    @Test
    fun versionFilter() {
        assertEquals("3.0.4", AppMilestoneLabels.sendableVersion("3.0.4"))
        assertEquals("3.1", AppMilestoneLabels.sendableVersion("3.1"))
        assertNull(AppMilestoneLabels.sendableVersion("3.0.4-qualification"))
        assertNull(AppMilestoneLabels.sendableVersion("3.0.4.1"))
        assertNull(AppMilestoneLabels.sendableVersion("1000.0"))
        assertNull(AppMilestoneLabels.sendableVersion(null))
    }

    @Test
    fun suffixedVersionIsNeverSent() = runBlocking {
        val sender = Sender()
        val recorder = recorder(version = "3.0.4-qualification", sender = sender)
        recorder.start()
        recorder.record(AppMilestoneName.FIRST_CAPTURE)
        recorder.flush()
        assertTrue(sender.bodies.isEmpty())
        assertTrue(recorder.pendingEvents.isEmpty())
    }

    @Test
    fun payloadHasExactlyTheFourKeys() = runBlocking {
        val sender = Sender()
        val recorder = recorder(sender = sender)
        recorder.start()
        recorder.record(AppMilestoneName.FIRST_CAPTURE)
        recorder.flush()
        val body = sender.bodies.single()
        val root = Json.parseToJsonElement(body).jsonObject
        assertEquals(setOf("consent", "platform", "version", "events"), root.keys)
        assertEquals("android", root["platform"]!!.jsonPrimitive.content)
        assertEquals("3.0.4", root["version"]!!.jsonPrimitive.content)
        assertEquals(setOf("name", "label"), root["events"]!!.jsonArray.single().jsonObject.keys)
        assertEquals(
            """{"consent":"default","platform":"android","version":"3.0.4","events":[{"name":"first_capture","label":""}]}""",
            body,
        )
        assertTrue(body.toByteArray().size <= 4000)
    }

    @Test
    fun fullBatchFitsTheBodyLimit() {
        val longest = AppMilestoneName.entries.flatMap { name -> name.allowedLabels.map { AppMilestoneEvent(name.wire, it) } }
            .maxBy { it.name.length + it.label.length }
        val body = AppMilestonePayload.json("explicit", "android", "999.999.999", List(20) { longest })
        assertTrue(body.toByteArray().size <= 4000)
    }

    @Test
    fun everyNameAndLabelMatchesTheWirePatterns() {
        val name = Regex("^[a-z][a-z0-9_]{0,39}$")
        val label = Regex("^[a-z0-9_]{0,40}$")
        AppMilestoneName.entries.forEach { milestone ->
            assertTrue(milestone.wire, name.matches(milestone.wire))
            milestone.allowedLabels.forEach { assertTrue("${milestone.wire}|$it", label.matches(it)) }
        }
    }

    @Test
    fun unknownPairsAreRefused() {
        val recorder = recorder(override = AppMilestoneRegionRule.OPT_OUT)
        recorder.record(AppMilestoneName.ONBOARDING_STEP, "paywall")
        recorder.record(AppMilestoneName.PAYWALL_VIEW, "onboarding") // No first-run access gate on Android.
        recorder.record(AppMilestoneName.PURCHASE_DONE, "family_yearly") // No family plans on Android.
        assertTrue(recorder.pendingEvents.isEmpty())
        assertFalse(AppMilestoneEvent("onboarding_done", "").isAllowed)
    }

    @Test
    fun labelMappings() {
        assertEquals("weekly", AppMilestoneLabels.plan(VoxPlan.WEEKLY))
        assertEquals("yearly", AppMilestoneLabels.plan(VoxPlan.YEARLY))
        assertEquals("lifetime", AppMilestoneLabels.plan(VoxPlan.LIFETIME))
        VoxPlan.entries.forEach { assertEquals(AppMilestoneLabels.plan(it), AppMilestoneLabels.planForProduct(it.productID)) }
        assertNull(AppMilestoneLabels.planForProduct("unknown.product"))
        assertNull(AppMilestoneLabels.planForProduct(null))
        assertEquals("granted", AppMilestoneLabels.microphone(true))
        assertEquals("denied", AppMilestoneLabels.microphone(false))
        AppMilestoneLabels.planLabels.forEach {
            assertTrue(AppMilestoneEvent(AppMilestoneName.PAYWALL_TAP, it).isAllowed)
            assertTrue(AppMilestoneEvent(AppMilestoneName.PURCHASE_DONE, it).isAllowed)
        }
    }

    @Test
    fun regionResponseParsing() {
        assertEquals(AppMilestoneRegionRule.OPT_IN, AppMilestoneRegionRule.parse("""{"rule":"opt-in"}"""))
        assertEquals(AppMilestoneRegionRule.OPT_OUT, AppMilestoneRegionRule.parse("""{"rule":"opt-out","country":"US"}"""))
        assertNull(AppMilestoneRegionRule.parse("""{"rule":"maybe"}"""))
        assertNull(AppMilestoneRegionRule.parse("not json"))
    }

    @Test
    fun stateRoundTripsAndToleratesCorruption() {
        val state = AppMilestoneState(
            regionRule = AppMilestoneRegionRule.OPT_IN,
            choice = AppMilestoneChoice.ALLOWED,
            recorded = setOf("onboarding_step|welcome", "first_capture|"),
            queue = listOf(AppMilestoneEvent("first_capture", "")),
        )
        assertEquals(state, AppMilestoneState.decode(state.encode()))
        assertEquals(AppMilestoneState(), AppMilestoneState.decode("{broken"))
        assertEquals(AppMilestoneState(), AppMilestoneState.decode(null))
    }

    // Log-only and disabled delivery

    @Test
    fun logOnlyNeverCallsTheSender() = runBlocking {
        val sender = Sender()
        val logged = mutableListOf<String>()
        val recorder = AppMilestoneRecorder(
            delivery = AppMilestoneRecorder.Delivery.LOG_ONLY,
            version = "3.0.4",
            store = InMemoryAppMilestoneStateStore(),
            sender = sender::send,
            regionOverride = AppMilestoneRegionRule.OPT_IN,
            log = { logged += it },
        )
        recorder.start()
        recorder.allow()
        recorder.record(AppMilestoneName.ONBOARDING_STEP, "welcome")
        recorder.flush()
        assertTrue(sender.bodies.isEmpty())
        assertTrue(recorder.pendingEvents.isEmpty())
        assertEquals(
            """{"consent":"explicit","platform":"android","version":"3.0.4","events":[{"name":"onboarding_step","label":"welcome"}]}""",
            recorder.lastLoggedPayload,
        )
        assertTrue(logged.single().contains("log-only"))
    }

    @Test
    fun logOnlyWithoutOverrideStaysUndecided() = runBlocking {
        val recorder = recorder(delivery = AppMilestoneRecorder.Delivery.LOG_ONLY, withLookup = false)
        recorder.start()
        assertFalse(recorder.ui.value.regionResolved)
        assertEquals(AppMilestoneWelcomePresentation.NONE, recorder.welcomePresentation)
        recorder.record(AppMilestoneName.ONBOARDING_STEP, "welcome")
        assertTrue(recorder.pendingEvents.isEmpty())
    }

    @Test
    fun disabledRecordsAndSendsNothing() = runBlocking {
        val store = InMemoryAppMilestoneStateStore()
        val sender = Sender()
        val recorder = recorder(delivery = AppMilestoneRecorder.Delivery.DISABLED, store = store, sender = sender)
        recorder.start()
        recorder.allow()
        recorder.record(AppMilestoneName.FIRST_CAPTURE)
        recorder.flush()
        assertTrue(sender.bodies.isEmpty())
        assertEquals(AppMilestoneState(), store.state)
        assertEquals(AppMilestoneWelcomePresentation.NONE, recorder.welcomePresentation)
    }
}
