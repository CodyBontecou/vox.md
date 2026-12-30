package md.vox.android.data;
import androidx.annotation.NonNull;
import androidx.room.Entity;
import androidx.room.PrimaryKey;
/** A request that belongs to another request's note (an attachment, or a recording sent again). */
@Entity(tableName = "capture_note_member")
public final class CaptureNoteMemberEntity {
 @PrimaryKey @NonNull public String requestID; @NonNull public String noteID; public boolean noteIsSaved;
 public CaptureNoteMemberEntity(@NonNull String requestID, @NonNull String noteID, boolean noteIsSaved) { this.requestID=requestID; this.noteID=noteID; this.noteIsSaved=noteIsSaved; }
}
