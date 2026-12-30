import AppKit

/// What a finger feels on the trackpad. The system has one strength only, so what should feel stronger is a few in a row.
@MainActor
enum Thump {
    private static var going: Task<Void, Never>?

    /// `strength` goes from 0 to 1: two in a row up to five, so close together that they feel like one.
    static func play(_ strength: Double) {
        going?.cancel()
        let count = 2 + Int((min(1, max(0, strength)) * 3).rounded())
        going = Task {
            for place in 0..<count {
                if place > 0, (try? await Task.sleep(for: .milliseconds(24))) == nil { return }
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
        }
    }
}
