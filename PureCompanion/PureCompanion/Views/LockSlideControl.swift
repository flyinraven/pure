import SwiftUI

/// Tactile OEM slide-to-lock / slide-to-unlock control with CoreHaptics detents.
struct LockSlideControl: View {
    let isConnected: Bool
    let isLocked: Bool
    let isMoving: Bool
    let onToggleLock: (Bool) -> Void

    @State private var dragOffset: CGFloat = 0
    @State private var passedMidDetent = false

    private let trackHeight: CGFloat = 62
    private let knobSize: CGFloat = 52
    private let horizontalPadding: CGFloat = 5

    private var targetLocked: Bool { !isLocked }

    private var accent: Color {
        AppTheme.stateAccent(isConnected: isConnected, isLocked: isLocked)
    }

    private var targetAccent: Color {
        guard isConnected else { return AppTheme.disconnectedAccent }
        return targetLocked ? AppTheme.lockedAccent : AppTheme.unlockedAccent
    }

    var body: some View {
        GeometryReader { geo in
            let maxTravel = max(1, geo.size.width - knobSize - horizontalPadding * 2)
            let progress = min(max(dragOffset / maxTravel, 0), 1)
            let isDisabled = !isConnected || isMoving

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: trackHeight / 2, style: .continuous)
                    .fill(AppTheme.surfaceElevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: trackHeight / 2, style: .continuous)
                            .strokeBorder(accent.opacity(isConnected ? 0.32 : 0.14), lineWidth: 1)
                    )

                // Fill sweep behind knob
                RoundedRectangle(cornerRadius: trackHeight / 2, style: .continuous)
                    .fill(targetAccent.opacity(0.14 * progress))
                    .frame(width: knobSize + horizontalPadding * 2 + dragOffset)

                // Center prompt text
                HStack(spacing: 6) {
                    Spacer()
                    if !isConnected {
                        Text("Connect scooter to lock or unlock")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.textSecondary)
                    } else if isMoving {
                        Text("Stop scooter before locking")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.textSecondary)
                    } else {
                        Text(isLocked ? "Slide to Unlock" : "Slide to Lock")
                            .font(.system(.subheadline, design: .rounded, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary.opacity(1.0 - progress * 0.7))
                        Image(systemName: "chevron.right.2")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(targetAccent.opacity(0.75 * (1.0 - progress)))
                    }
                    Spacer()
                }
                .padding(.leading, knobSize * 0.5)

                // Tactile thumb knob
                ZStack {
                    Circle()
                        .fill(isDisabled ? AppTheme.disconnectedAccent.opacity(0.45) : (progress > 0.7 ? targetAccent : accent))
                        .shadow(color: accent.opacity(isDisabled ? 0 : 0.28), radius: 8, y: 2)

                    Image(systemName: isLocked ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.white)
                }
                .frame(width: knobSize, height: knobSize)
                .offset(x: horizontalPadding + dragOffset)
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { value in
                            guard !isDisabled else { return }
                            let clamped = min(max(0, value.translation.width), maxTravel)
                            dragOffset = clamped
                            if clamped > maxTravel * 0.55 && !passedMidDetent {
                                passedMidDetent = true
                                HapticsService.shared.playDetent()
                            } else if clamped < maxTravel * 0.45 {
                                passedMidDetent = false
                            }
                        }
                        .onEnded { value in
                            guard !isDisabled else {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                                    dragOffset = 0
                                    passedMidDetent = false
                                }
                                return
                            }
                            let threshold = maxTravel * 0.72
                            if dragOffset >= threshold {
                                onToggleLock(targetLocked)
                            }
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                                dragOffset = 0
                                passedMidDetent = false
                            }
                        }
                )
            }
            .contentShape(RoundedRectangle(cornerRadius: trackHeight / 2, style: .continuous))
            .onLongPressGesture(minimumDuration: 0.55) {
                guard !isDisabled else { return }
                onToggleLock(targetLocked)
            }
        }
        .frame(height: trackHeight)
        .accessibilityLabel(isLocked ? "Slide or hold to unlock scooter" : "Slide or hold to lock scooter")
    }
}
