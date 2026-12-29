package md.vox.android.data

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import androidx.room.Room
import androidx.room.testing.MigrationTestHelper
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import md.vox.android.capturedomain.*
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** The free allowance is per note: what belongs to a charged note, and every retry, costs nothing. */
@RunWith(AndroidJUnit4::class)
class FreeNotesLedgerInstrumentationTest {
    @get:Rule val migration = MigrationTestHelper(InstrumentationRegistry.getInstrumentation(), CaptureDatabase::class.java)
    private val context: Context get() = ApplicationProvider.getApplicationContext()
    private lateinit var database: CaptureDatabase
    private lateinit var quota: RoomQuotaLedger
    private lateinit var index: RoomCaptureIndex

    @Before fun open() {
        FreeAllowanceState.updateAccess(hasUnlimitedAccess = false, hasHadPaidAccess = false)
        database = Room.inMemoryDatabaseBuilder(context, CaptureDatabase::class.java).build()
        database.freeAllowance = FreeAllowance.THREE_NOTES
        quota = RoomQuotaLedger(database)
        quota.initializeInstallation(INSTALLATION, 1)
        index = RoomCaptureIndex(database)
    }

    @After fun close() {
        FreeAllowanceState.updateAccess(hasUnlimitedAccess = false, hasHadPaidAccess = false)
        database.close()
    }

    @Test fun aNoteWithTwoPhotosUsesExactlyOneFreeNote() {
        deliver(1)
        for (photo in listOf(11, 12)) {
            index.recordNote(id(photo), CaptureNoteIdentity(id(1), isSaved = true))
            deliver(photo)
        }
        assertEquals(1, quota.freeNotesUsed())
        assertEquals(0, database.captureCoordinationDao().readTombstone(id(11)).quotaUnits)
    }

    @Test fun aPhotoAfterTheLastFreeNoteIsStillSaved() {
        (1..3).forEach(::deliver)
        index.recordNote(id(11), CaptureNoteIdentity(id(3), isSaved = true))
        deliver(11)
        assertEquals(QuotaReservationResult.LimitReached, reserve(4))
        assertEquals(3, quota.freeNotesUsed())
    }

    @Test fun aRetryOrRedeliveryDoesNotChargeAgain() {
        reserve(1)
        assertEquals(QuotaReservationResult.Existing(token(1)), quota.reserve(id(1), token(9), 3))
        commit(1)
        assertEquals(QuotaReservationResult.AlreadyCommitted, quota.reserve(id(1), token(8), 4))
        assertEquals(TerminalQuotaResult.IDENTICAL, quota.commitVerifiedTerminal(terminal(1)))
        assertEquals(1, quota.freeNotesUsed())
    }

    @Test fun aRecordingSentAgainUnderANewRequestIsTheSameNote() {
        deliver(1, chargeFreeQuota = false)
        index.recordNote(id(21), CaptureNoteIdentity(id(1)))
        deliver(21, chargeFreeQuota = false)
        assertEquals(1, quota.freeNotesUsed())
    }

    @Test fun typedVoiceAndSharedNotesEachUseOne() {
        deliver(1, chargeFreeQuota = true) // typed
        assertEquals(1, quota.freeNotesUsed())
        deliver(2, chargeFreeQuota = false) // voice: the caller leaves it to the transcription meter
        assertEquals(2, quota.freeNotesUsed())
        deliver(3, chargeFreeQuota = true) // shared
        assertEquals(3, quota.freeNotesUsed())
        assertEquals(QuotaReservationResult.LimitReached, reserve(4))
        assertEquals(QuotaReservationResult.LimitReached, quota.reserve(id(5), token(5), 9, chargeFreeQuota = false))
    }

    @Test fun discardingAChargedRequestPassesItsChargeToTheSameNote() {
        reserve(1)
        index.recordNote(id(21), CaptureNoteIdentity(id(1)))
        reserve(21)
        assertEquals(0, database.captureCoordinationDao().readReservation(id(21)).quotaUnits)
        assertTrue(quota.releaseDiscarded(discarded(1)))
        assertEquals(1, database.captureCoordinationDao().readReservation(id(21)).quotaUnits)
        commit(21)
        assertEquals(1, quota.freeNotesUsed())
        // With nothing else in the note, a discard gives the free note back.
        reserve(2)
        assertTrue(quota.releaseDiscarded(discarded(2)))
        assertTrue(reserve(3) is QuotaReservationResult.Reserved)
        assertTrue(reserve(4) is QuotaReservationResult.Reserved)
        assertEquals(QuotaReservationResult.LimitReached, reserve(5))
    }

    @Test fun aSavedCountAboveTheLimitReachesTheLimit() {
        database.freeAllowance = FreeAllowance.TEN_CAPTURES
        (1..10).forEach(::deliver)
        assertEquals(QuotaReservationResult.LimitReached, reserve(11))
        // A count above the limit is a limit, not an error.
        database.freeAllowance = FreeAllowance.THREE_NOTES
        assertEquals(10, quota.freeNotesUsed())
        assertEquals(QuotaReservationResult.LimitReached, reserve(11))
        FreeAllowanceState.updateAccess(hasUnlimitedAccess = true, hasHadPaidAccess = true)
        assertTrue(reserve(11) is QuotaReservationResult.Reserved)
    }

    @Test fun existingInstallsKeepTenCapturesAndDoNotChargeVoice() {
        database.freeAllowance = FreeAllowance.TEN_CAPTURES
        repeat(5) { deliver(it + 20, chargeFreeQuota = false) }
        assertEquals(0, quota.freeNotesUsed())
        (1..10).forEach(::deliver)
        assertEquals(10, quota.freeNotesUsed())
        assertEquals(QuotaReservationResult.LimitReached, reserve(11))
        assertTrue(quota.reserve(id(12), token(12), 9, chargeFreeQuota = false) is QuotaReservationResult.Reserved)
    }

    /** iOS `UsageTracker`: an install that ever had paid access never falls back to free notes. */
    @Test fun endedPaidAccessGetsNoFreeNotesButFinishesWhatWasAdmitted() {
        FreeAllowanceState.updateAccess(hasUnlimitedAccess = true, hasHadPaidAccess = true)
        (1..5).forEach(::deliver)
        reserve(6)
        assertEquals(0, quota.freeNotesUsed())
        FreeAllowanceState.updateAccess(hasUnlimitedAccess = false, hasHadPaidAccess = true)
        assertEquals(QuotaReservationResult.LimitReached, reserve(7))
        assertEquals(QuotaReservationResult.Existing(token(6)), reserve(6))
        commit(6)
        assertEquals(0, quota.freeNotesUsed())
    }

    @Test fun migrationFiveToSixAddsOnlyTheNoteTableAndKeepsTheCount() {
        val name = "capture-migration-v6-${System.nanoTime()}"
        migration.createDatabase(name, 5).apply {
            execSQL("INSERT INTO quota_reservation VALUES ('${id(1)}','${token(1)}','$INSTALLATION',1,2,1)")
            close()
        }
        val migrated = migration.runMigrationsAndValidate(name, 6, true, CaptureDatabase.MIGRATION_5_6)
        try {
            migrated.query("SELECT quotaUnits FROM quota_reservation").use { assertTrue(it.moveToFirst()); assertEquals(1, it.getInt(0)) }
            migrated.query("SELECT COUNT(*) FROM capture_note_member").use { assertTrue(it.moveToFirst()); assertEquals(0, it.getInt(0)) }
        } finally { migrated.close(); context.deleteDatabase(name) }
    }

    @Test fun aNewInstallDecidesOnceForThreeNotesAndAnUpdatedOneForTenCaptures() {
        val before = FreeAllowanceState.allowance
        try {
            val fresh = InstallContext(context)
            assertEquals(FreeAllowance.THREE_NOTES, FreeAllowanceStore.resolve(fresh, DATABASE))
            // The database now exists, as on every later launch: the decision stays.
            fresh.getDatabasePath(DATABASE).writeText("")
            assertEquals(FreeAllowance.THREE_NOTES, FreeAllowanceStore.resolve(fresh, DATABASE))

            val updated = InstallContext(context)
            updated.getDatabasePath(DATABASE).writeText("")
            assertEquals(FreeAllowance.TEN_CAPTURES, FreeAllowanceStore.resolve(updated, DATABASE))
            assertTrue(updated.getDatabasePath(DATABASE).delete())
            assertEquals(FreeAllowance.TEN_CAPTURES, FreeAllowanceStore.resolve(updated, DATABASE))
            assertEquals(FreeAllowance.TEN_CAPTURES, FreeAllowanceState.allowance)
        } finally { before?.let(FreeAllowanceState::install) }
    }

    /** One install of the app: its own database folder and settings. */
    private class InstallContext(private val base: Context) : ContextWrapper(base) {
        private val name = "install-${System.nanoTime()}"
        private val root = File(base.cacheDir, name).apply { mkdirs() }
        override fun getApplicationContext(): Context = this
        override fun getDatabasePath(name: String): File = File(root, name)
        override fun getSharedPreferences(name: String, mode: Int): SharedPreferences =
            base.getSharedPreferences("${this.name}-$name", mode)
    }

    private fun reserve(n: Int) = quota.reserve(id(n), token(n), 2)
    private fun commit(n: Int) = assertEquals(TerminalQuotaResult.COMMITTED, quota.commitVerifiedTerminal(terminal(n)))
    private fun deliver(n: Int) = deliver(n, chargeFreeQuota = true)
    private fun deliver(n: Int, chargeFreeQuota: Boolean) {
        assertEquals(QuotaReservationResult.Reserved(token(n)), quota.reserve(id(n), token(n), 2, chargeFreeQuota))
        commit(n)
    }

    private fun terminal(n: Int) = VerifiedTerminalDraft(id(n), 3, INSTALLATION, token(n), 1, 1, 1, 5, "0.1.0-alpha.1", "swift-legacy-m0", "apple-parity-v1", 1)
    private fun discarded(n: Int): JournalSnapshot {
        fun reduce(prior: JournalSnapshot?, event: JournalEvent) =
            (CaptureJournalReducer.reduce(id(n), prior, event) as JournalReduction.Accepted).snapshot
        val queued = reduce(null, JournalEvent(0, null, CaptureState.QUEUED, JournalCode.ENQUEUED, 1))
        return reduce(queued, JournalEvent(1, CaptureState.QUEUED, CaptureState.DISCARDED, JournalCode.USER_DISCARDED, 2))
    }
    private fun id(n: Int) = "00000000-0000-4000-8000-${n.toString().padStart(12, '0')}"
    private fun token(n: Int) = "10000000-0000-4000-8000-${n.toString().padStart(12, '0')}"

    private companion object {
        const val INSTALLATION = "44444444-4444-4444-8444-444444444444"
        const val DATABASE = "capture-index-v1.db"
    }
}
