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
import md.vox.android.capturedomain.CaptureDrainSummary
import md.vox.android.capturedomain.CaptureHistoryItem
import md.vox.android.capturedomain.CaptureState
import md.vox.android.capturedomain.CaptureRepository

class CaptureDrainWorker(
    appContext: Context,
    parameters: WorkerParameters,
    private val repository: CaptureRepository,
) : CoroutineWorker(appContext, parameters) {
    override suspend fun doWork(): Result = runCatching { captureDrainNeedsRetry(repository, MAX_ITEMS_PER_RUN) }.fold(
        onSuccess = { retry -> if (retry) Result.retry() else Result.success() },
        onFailure = { Result.retry() },
    )

    companion object {
        private const val UNIQUE_NAME = "capture-durable-drain-v1"
        private const val MAX_ITEMS_PER_RUN = 16

        fun schedule(context: Context) {
            val request = OneTimeWorkRequestBuilder<CaptureDrainWorker>()
                .setConstraints(Constraints.Builder().setRequiresStorageNotLow(true).build())
                .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
                .build()
            // REPLACE: a launch (or a wearable delivery) drains now. KEEP would leave an earlier
            // job that returned retry waiting out its backoff, and a capture that process death
            // left undelivered would stay queued for minutes. The drain is idempotent.
            WorkManager.getInstance(context).enqueueUniqueWork(UNIQUE_NAME, ExistingWorkPolicy.REPLACE, request)
        }
    }
}

internal fun shouldRetryCaptureDrain(summary: CaptureDrainSummary): Boolean = summary.retryable > 0

/** True when the drain job must not report success: the pass asked for a retry or work is still queued. */
internal suspend fun captureDrainNeedsRetry(repository: CaptureRepository, maxItems: Int): Boolean {
    val summary = repository.drainPending(maxItems)
    return shouldRetryCaptureDrain(summary) || resumableCaptureCount(repository.history()) > 0
}

/**
 * Captures a drain pass should still deliver. A pass is capped, so anything left here after it
 * means the queue is not empty and the job must not report success.
 */
internal fun resumableCaptureCount(history: List<CaptureHistoryItem>): Int = history.count {
    when (it.state) {
        CaptureState.QUEUED,
        CaptureState.PREPARING,
        CaptureState.MATERIALIZED,
        CaptureState.COMMITTING,
        CaptureState.UNKNOWN_OUTCOME,
        -> true
        else -> false
    }
}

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
        else -> null
    }
}
