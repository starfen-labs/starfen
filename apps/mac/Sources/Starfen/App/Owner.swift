import Foundation
import LocalAuthentication

/// The one who owns this Mac says yes with a finger, or the password: for what no one else may allow.
enum Owner {
    /// Asks the system whether it is the owner. While pictures are taken nobody is there to ask.
    @MainActor static func confirms(_ reason: String) async -> Bool {
        if Launch.current.shots != nil || Launch.current.selfie != nil { return true }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        // The system answers on a thread of its own: awaiting it brings the answer back here.
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
