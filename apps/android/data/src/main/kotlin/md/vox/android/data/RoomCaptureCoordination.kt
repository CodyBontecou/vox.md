package md.vox.android.data

import java.util.concurrent.ConcurrentHashMap
import md.vox.android.capturedomain.*

/** Raw coordination is module-internal; production access is lock-routed by CaptureDurabilityCoordinator. */
internal interface CaptureLeasePersistence {
    fun acquire(requestID: String, candidateToken: String, nowEpochMillis: Long, durationMillis: Long): LeasePlan
    fun renew(requestID: String, token: String, nowEpochMillis: Long, durationMillis: Long): LeasePlan
    fun isCurrent(requestID: String, token: String, nowEpochMillis: Long): LeasePlan
    fun release(requestID: String, token: String): Boolean
    fun clearExpired(nowEpochMillis: Long): LeaseClearResult

    /**
     * Releases leases no live worker in this process holds: they were left by a process that
     * died (force-stop, crash, low-memory kill) mid-drive. Returns how many were released.
     */
    fun releaseOrphaned(): Int = 0
}

/**
 * Lease tokens granted in this process. A lease lives in Room so it survives the process, but
 * its holder does not: after process death nothing will release it, and its capture would
 * stay busy until the lease expires (up to ten minutes). Capture work runs only in the
 * app's single process, so a persisted lease whose token is not listed here is orphaned.
 */
internal object ProcessLeaseOwnership {
    private val tokens = ConcurrentHashMap.newKeySet<String>()

    fun claim(token: String) { tokens.add(token) }
    fun forget(token: String) { tokens.remove(token) }
    fun holds(token: String): Boolean = token in tokens
}

internal class RoomCaptureCoordination(private val database: CaptureDatabase) : CaptureLeasePersistence {
    private val dao get() = database.captureCoordinationDao()

    override fun acquire(requestID: String, candidateToken: String, nowEpochMillis: Long, durationMillis: Long): LeasePlan = transaction {
        if (database.captureProjectionDao().read(requestID) == null) return@transaction LeasePlan.InvalidInput
        val plan = CaptureLeasePlanner.acquire(requestID, candidateToken, nowEpochMillis, durationMillis, dao.readClock()?.maxObservedEpochMillis, dao.readLease(requestID)?.domain())
        // Claim before the row is written so an orphan sweep can never see it unclaimed.
        if (plan is LeasePlan.Grant) ProcessLeaseOwnership.claim(candidateToken)
        persist(plan)
        plan
    }

    override fun renew(requestID: String, token: String, nowEpochMillis: Long, durationMillis: Long): LeasePlan = transaction {
        val plan = CaptureLeasePlanner.renew(requestID, token, nowEpochMillis, durationMillis, dao.readClock()?.maxObservedEpochMillis, dao.readLease(requestID)?.domain())
        persist(plan)
        plan
    }

    override fun isCurrent(requestID: String, token: String, nowEpochMillis: Long): LeasePlan = transaction {
        val plan = CaptureLeasePlanner.check(requestID, token, nowEpochMillis, dao.readClock()?.maxObservedEpochMillis, dao.readLease(requestID)?.domain())
        persist(plan)
        plan
    }

    /** Release is deliberately allowed during wall-clock rollback. */
    override fun release(requestID: String, token: String): Boolean =
        (dao.releaseLease(requestID, token) == 1).also { ProcessLeaseOwnership.forget(token) }

    override fun releaseOrphaned(): Int = transaction {
        dao.allLeases()
            .filterNot { ProcessLeaseOwnership.holds(it.token) }
            .sumOf { dao.releaseLease(it.requestID, it.token) }
    }

    override fun clearExpired(nowEpochMillis: Long): LeaseClearResult = transaction {
        val maximum = dao.readClock()?.maxObservedEpochMillis
        if (nowEpochMillis < 0) return@transaction LeaseClearResult.InvalidInput
        if (maximum != null && nowEpochMillis < maximum) return@transaction LeaseClearResult.ClockRollback
        dao.putClock(LeaseClockEntity(1, maxOf(maximum ?: 0, nowEpochMillis)))
        LeaseClearResult.Cleared(dao.clearExpired(nowEpochMillis))
    }

    private fun persist(plan: LeasePlan) {
        when (plan) {
            is LeasePlan.Grant -> {
                dao.putLease(plan.lease.entity())
                dao.putClock(LeaseClockEntity(1, plan.newMaximumEpochMillis))
            }
            is LeasePlan.Current -> dao.putClock(LeaseClockEntity(1, plan.newMaximumEpochMillis))
            is LeasePlan.Busy -> dao.putClock(LeaseClockEntity(1, plan.newMaximumEpochMillis))
            is LeasePlan.Lost -> dao.putClock(LeaseClockEntity(1, plan.newMaximumEpochMillis))
            LeasePlan.ClockRollback, LeasePlan.InvalidInput -> Unit
        }
    }

    private fun CaptureLeaseEntity.domain() = CaptureLease(requestID, token, expiresAtEpochMillis)
    private fun CaptureLease.entity() = CaptureLeaseEntity(requestID, token, expiresAtEpochMillis)
    private fun <T> transaction(block: () -> T): T { var value: T? = null; database.runInTransaction { value = block() }; @Suppress("UNCHECKED_CAST") return value as T }
}

sealed interface LeaseClearResult {
    data class Cleared(val count: Int) : LeaseClearResult
    data object ClockRollback : LeaseClearResult
    data object InvalidInput : LeaseClearResult
}
