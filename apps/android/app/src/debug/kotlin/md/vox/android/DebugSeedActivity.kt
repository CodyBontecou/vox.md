package md.vox.android

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import kotlinx.coroutines.runBlocking

/**
 * Debug-only e2e setup (`<applicationId>://debug-seed`): binds the vault to a folder inside the
 * app's own container (TestDocumentsProvider), installs the starter routes and marks onboarding
 * done, so an e2e test can start from a freshly installed app without a system picker. Then it
 * opens the app. Idempotent: an existing vault is kept.
 *
 * `?vault=missing` binds the vault but leaves its folder uncreated, so a capture saved now
 * cannot be delivered and stays queued. A later plain link creates the folder, which lets a
 * test exercise recovery of an undelivered capture.
 */
class DebugSeedActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val repository = (application as VoxApplication).compositionRoot.captureRepository
        val missing = intent.data?.getQueryParameter("vault") == "missing"
        val rootTree = DocumentsContract.buildTreeDocumentUri(TestDocumentsProvider.AUTHORITY, TestDocumentsProvider.ROOT_ID)
        val vaultTree = DocumentsContract.buildTreeDocumentUri(TestDocumentsProvider.AUTHORITY, VAULT_ID)
        runBlocking {
            if (repository.currentDestination() == null) {
                // Own provider: grant ourselves the tree, then persist it like a picker result.
                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                grantUriPermission(packageName, vaultTree, flags or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                contentResolver.takePersistableUriPermission(vaultTree, flags)
                repository.saveDestination(vaultTree.toString(), "E2E Vault")
                val presets = StarterRoute.installOrder.associateWith { it.preset(it.nameSource) }
                presets.values.forEach { repository.saveCapturePreset(it) }
                presets[StarterRoute.INBOX]?.let { repository.selectCapturePreset(it.id) }
            }
        }
        if (!missing) {
            val rootDocument = DocumentsContract.buildDocumentUriUsingTree(rootTree, TestDocumentsProvider.ROOT_ID)
            // Already there on a repeat run: the provider refuses a duplicate.
            runCatching {
                DocumentsContract.createDocument(contentResolver, rootDocument, DocumentsContract.Document.MIME_TYPE_DIR, VAULT_ID)
            }
        }
        OnboardingPreferences.markCompleted(this)
        VoxReleaseNotes.markSeen(this, VoxReleaseNotes.currentVersion(this))
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
        finish()
    }

    private companion object {
        const val VAULT_ID = "E2E Vault"
    }
}
