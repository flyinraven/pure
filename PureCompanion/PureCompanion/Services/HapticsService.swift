import Foundation
import CoreHaptics
import UIKit

@MainActor
final class HapticsService {
    static let shared = HapticsService()

    private var engine: CHHapticEngine?

    private init() {
        prepareEngine()
    }

    private func prepareEngine() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let created = try CHHapticEngine()
            created.stoppedHandler = { [weak self] _ in
                Task { @MainActor in
                    self?.engine = nil
                }
            }
            created.resetHandler = { [weak self] in
                Task { @MainActor in
                    try? self?.engine?.start()
                }
            }
            try created.start()
            engine = created
        } catch {
            engine = nil
        }
    }

    func playLockPattern() {
        if playCustomPattern([
            (time: 0.00, intensity: 0.85, sharpness: 0.70, duration: 0.07),
            (time: 0.09, intensity: 1.00, sharpness: 0.45, duration: 0.11)
        ]) { return }
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(.warning)
    }

    func playUnlockPattern() {
        if playCustomPattern([
            (time: 0.00, intensity: 0.55, sharpness: 0.45, duration: 0.06),
            (time: 0.07, intensity: 0.95, sharpness: 0.85, duration: 0.09)
        ]) { return }
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(.success)
    }

    func playDetent() {
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.impactOccurred(intensity: 0.65)
    }

    func playModeSwitch() {
        let gen = UIImpactFeedbackGenerator(style: .medium)
        gen.impactOccurred(intensity: 0.85)
    }

    private func playCustomPattern(_ events: [(time: TimeInterval, intensity: Float, sharpness: Float, duration: TimeInterval)]) -> Bool {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return false }
        if engine == nil { prepareEngine() }
        guard let engine else { return false }

        do {
            try engine.start()
            let hapticEvents = events.map { spec in
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: spec.intensity),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: spec.sharpness)
                    ],
                    relativeTime: spec.time,
                    duration: spec.duration
                )
            }
            let pattern = try CHHapticPattern(events: hapticEvents, parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            return false
        }
    }
}
