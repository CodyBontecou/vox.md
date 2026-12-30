package md.vox.android

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.ListenableWorker
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkManager
import androidx.work.WorkerFactory
import androidx.work.WorkerParameters
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import md.vox.android.capturedomain.CaptureDrainSummary
import md.vox.android.capturedomain.CaptureRepository
import md.vox.android.ui.CaptureViewModel

class CaptureDrainWorker(
    appContext: Context,
    parameters: WorkerParameters,
    private val repository: CaptureRepository,
) : CoroutineWorker(appContext, parameters) {
    override suspend fun doWork(): Result = runCatching {
        // The launch drain and the regular one can start together; driving the same capture
        // at once makes one read it as busy and both back off, so passes take turns.
        drainPasses.withLock { drainOnce() }
    }.fold(
        onSuccess = { retry -> if (retry) Result.retry() else Result.success() },
        onFailure = { Result.retry() },
    )

    private suspend fun drainOnce(): Boolean {
        val queuedBefore = queuedCaptureIDs()
        val summary = repository.drainPending(MAX_ITEMS_PER_RUN)
        return shouldRetryCaptureDrain(summary, queuedBefore, queuedCaptureIDs())
    }

    private suspend fun queuedCaptureIDs(): Set<String> = repository.history()
        .filter { it.state in CaptureViewModel.IN_FLIGHT_CAPTURE_STATES }
        .mapTo(mutableSetOf()) { it.requestID }

    companion object {
        private const val UNIQUE_NAME = "capture-durable-drain-v1"
        private const val LAUNCH_UNIQUE_NAME = "capture-durable-drain-launch-v1"
        private const val MAX_ITEMS_PER_RUN = 16
        private val drainPasses = Mutex()

        fun schedule(context: Context) {
            val request = request()
            WorkManager.getInstance(context).enqueueUniqueWork(UNIQUE_NAME, ExistingWorkPolicy.KEEP, request)
        }

        /**
         * App launch: drain now. The regular drain may be waiting out a long retry backoff
         * (KEEP leaves it there), and captures a process death interrupted should resume on
         * the next launch, not hours later. REPLACE only ever replaces an earlier launch drain.
         */
        fun scheduleOnLaunch(context: Context) {
            WorkManager.getInstance(context).enqueueUniqueWork(LAUNCH_UNIQUE_NAME, ExistingWorkPolicy.REPLACE, request())
        }

        private fun request() = OneTimeWorkRequestBuilder<CaptureDrainWorker>()
            .setConstraints(Constraints.Builder().setRequiresStorageNotLow(true).build())
            .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
            .build()
    }
}

/**
 * Success only when nothing the drain should deliver is still queued. [queuedBefore] and
 * [queuedAfter] are the captures in a state the drain advances on its own, read around the
 * pass. A capture waiting on the person (folder access, destination) keeps its state, so a
 * capture the pass inspected doesn't count again; what does count: busy or transient
 * failures ([CaptureDrainSummary.retryable]), captures past the per-run limit, and captures
 * admitted during the pass.
 */
internal fun shouldRetryCaptureDrain(
    summary: CaptureDrainSummary,
    queuedBefore: Set<String>,
    queuedAfter: Set<String>,
): Boolean = summary.retryable > 0 || queuedBefore.size > summary.inspected || (queuedAfter - queuedBefore).isNotEmpty()

class VoxWorkerFactory(
    private val repository: () -> CaptureRepository,
) : WorkerFactory() {
    override fun createWorker(
        appContext: Context,
        workerClassName: String,
        workerParameters: WorkerParameters,
    ): ListenableWorker? = when (workerClassName) {
        CaptureDrainWorker::class.java.name -> CaptureDrainWorker(appContext, workerParameters, repository())
        RecordingRetentionWorker::class.java.name -> RecordingRetentionWorker(appContext, workerParameters)
        TrialReminderWorker::class.java.name -> TrialReminderWorker(appContext, workerParameters)
        WearTranscriptDeliveryWorker::class.java.name ->
            WearTranscriptDeliveryWorker(appContext, workerParameters, repository())
        KeyboardRouteDeliveryWorker::class.java.name ->
            KeyboardRouteDeliveryWorker(appContext, workerParameters, repository())
        else -> null
    }
}
