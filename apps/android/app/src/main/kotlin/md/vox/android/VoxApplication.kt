package md.vox.android

import android.app.Application
import androidx.work.Configuration
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import md.vox.android.capturedomain.CaptureRepository
import md.vox.android.corebridge.productionCoreBridge
import md.vox.android.data.AndroidCaptureRepository
import md.vox.android.platformservices.FreeNotesRegistry
import md.vox.android.platformservices.installLocalLiveSpeechProvider
import md.vox.android.platformservices.SpeechModelManager
import md.vox.android.platformservices.UnlimitedAccessRegistry

class VoxApplication : Application(), Configuration.Provider {
    val compositionRoot: AppCompositionRoot by lazy { AppCompositionRoot.create(this) }

    override val workManagerConfiguration: Configuration
        get() = Configuration.Builder()
            .setWorkerFactory(VoxWorkerFactory { compositionRoot.captureRepository })
            .build()

    override fun onCreate() {
        super.onCreate()
        installLocalLiveSpeechProvider()
        // Begin verifying/materializing the install-time Whisper Small AI pack before the first
        // recording completes. Selection switches to it automatically as soon as it is ready.
        SpeechModelManager.get(this)
        compositionRoot.billingManager.start()
        PrivacySafeDebugLog.record(
            this,
            PrivacySafeDebugLog.Event.APP_STARTED,
            mapOf("version" to appVersionString(this)),
        )
        URLDeliveryWorker.schedule(this)
        CaptureDrainWorker.schedule(this)
        RecordingRetentionWorker.scheduleSweep(this)
    }
}

class AppCompositionRoot private constructor(
    val captureRepository: CaptureRepository,
    val billingManager: PlayBillingManager,
    /** Live Notes: whole-file reads/replaces of the bound note and the Files tree listings. */
    val liveNoteStore: md.vox.android.data.SafLiveNoteFileStore,
) {
    companion object {
        fun create(application: Application): AppCompositionRoot {
            val app = application
            val coreBridge = productionCoreBridge()
            val billingManager = PlayBillingManager.get(app)
            val repository = AndroidCaptureRepository(
                app,
                coreBridge,
                prepareURLDelivery = { id, text, date, settings -> URLDeliveryOutbox(app).prepare(id, text, date, settings) },
                captureEnqueued = { id -> URLDeliveryOutbox(app).admit(id); URLDeliveryWorker.schedule(app) },
                hasUnlimitedAccess = UnlimitedAccessRegistry::hasUnlimitedAccess,
                isAccessEnded = { billingManager.state.value.hasAccessEnded },
                freeNotesUsedChanged = FreeNotesRegistry::update,
                canDiscardAuxiliaryDelivery = { URLDeliveryOutbox(app).canDiscardLocalCapture(it) },
                previouslyProcessedRecording = { id, text, preset ->
                    md.vox.android.platformservices.reusableRecordingProcessing(
                        md.vox.android.platformservices.RecordingTranscriptionClient.get(app).states.value[id],
                        md.vox.android.platformservices.AudioCaptureClient(app).frozenPreset(id), text, preset)
                },
                processCaptureText = md.vox.android.platformservices.LocalIntelligenceProcessor.get(app)::process,
                generateImageAltText = LocalImageAltTextGenerator.get()::describe,
            )
            CoroutineScope(Dispatchers.IO).launch { runCatching { repository.publishFreeNotesUsed() } }
            return AppCompositionRoot(repository, billingManager, md.vox.android.data.SafLiveNoteFileStore(app))
        }
    }
}
