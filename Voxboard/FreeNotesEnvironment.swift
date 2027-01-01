import SwiftUI

private struct FreeNotesCoordinatorKey: EnvironmentKey {
    static let defaultValue: FreeNotesCoordinator? = nil
}

extension EnvironmentValues {
    /// Decides the required plans and the one-time offer; nil outside the iPhone app root.
    var freeNotesCoordinator: FreeNotesCoordinator? {
        get { self[FreeNotesCoordinatorKey.self] }
        set { self[FreeNotesCoordinatorKey.self] = newValue }
    }
}
