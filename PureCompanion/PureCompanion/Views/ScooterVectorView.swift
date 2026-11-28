import SwiftUI

/// Bespoke vector side-profile illustration of the Pure Air 6 Ultra Suspension.
/// Renders state-driven ambient lighting (headlight beam, deck accent strip, front/rear suspension struts).
struct ScooterVectorView: View {
    let isConnected: Bool
    let isLocked: Bool
    let headlightOn: Bool
    let speedKmh: Double

    @Environment(\.colorScheme) private var colorScheme

    private var accentColor: Color {
        AppTheme.stateAccent(isConnected: isConnected, isLocked: isLocked)
    }

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let scale = min(w / 320.0, h / 170.0)
                let ox = (w - 320.0 * scale) * 0.5
                let oy = (h - 170.0 * scale) * 0.5

                func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    CGPoint(x: ox + x * scale, y: oy + y * scale)
                }

                // Ground contact line & subtle state underglow
                let groundY = oy + 146.0 * scale
                let floorRect = CGRect(
                    x: ox + 36 * scale,
                    y: groundY - 3 * scale,
                    width: 248 * scale,
                    height: 8 * scale
                )
                context.fill(
                    Path(ellipseIn: floorRect),
                    with: .color(accentColor.opacity(isConnected ? 0.16 : 0.05))
                )

                // Headlight beam cone (when connected & headlight on)
                if isConnected && headlightOn {
                    var beam = Path()
                    beam.move(to: pt(241, 34))
                    beam.addLine(to: pt(318, 12))
                    beam.addLine(to: pt(318, 68))
                    beam.addLine(to: pt(241, 42))
                    beam.closeSubpath()
                    context.fill(
                        beam,
                        with: .linearGradient(
                            Gradient(colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.34 : 0.25),
                                Color.white.opacity(0.0)
                            ]),
                            startPoint: pt(241, 38),
                            endPoint: pt(318, 40)
                        )
                    )
                }

                let chassisPrimary = colorScheme == .dark
                    ? Color(red: 0.84, green: 0.87, blue: 0.91)
                    : Color(red: 0.14, green: 0.16, blue: 0.20)
                let chassisSecondary = colorScheme == .dark
                    ? Color(red: 0.42, green: 0.46, blue: 0.53)
                    : Color(red: 0.46, green: 0.50, blue: 0.56)
                let tireOuter = colorScheme == .dark
                    ? Color(red: 0.18, green: 0.20, blue: 0.24)
                    : Color(red: 0.16, green: 0.18, blue: 0.22)
                let hubFill = colorScheme == .dark
                    ? Color(red: 0.28, green: 0.31, blue: 0.37)
                    : Color(red: 0.78, green: 0.81, blue: 0.85)

                // Wheels (rear x=72, front x=254, y=121, radius=24)
                let rearCenter = pt(72, 121)
                let frontCenter = pt(254, 121)
                let wheelR = 24.0 * scale

                for center in [rearCenter, frontCenter] {
                    let outerRect = CGRect(x: center.x - wheelR, y: center.y - wheelR, width: wheelR * 2, height: wheelR * 2)
                    context.fill(Path(ellipseIn: outerRect), with: .color(tireOuter))
                    context.stroke(Path(ellipseIn: outerRect), with: .color(chassisSecondary.opacity(0.65)), lineWidth: 2.0 * scale)

                    let rimR = 13.5 * scale
                    let rimRect = CGRect(x: center.x - rimR, y: center.y - rimR, width: rimR * 2, height: rimR * 2)
                    context.fill(Path(ellipseIn: rimRect), with: .color(hubFill))
                    context.stroke(Path(ellipseIn: rimRect), with: .color(chassisPrimary.opacity(0.45)), lineWidth: 1.5 * scale)

                    let axleR = 4.2 * scale
                    let axleRect = CGRect(x: center.x - axleR, y: center.y - axleR, width: axleR * 2, height: axleR * 2)
                    context.fill(Path(ellipseIn: axleRect), with: .color(accentColor))
                }

                // Rear fender & tail lamp
                var rearFender = Path()
                rearFender.move(to: pt(48, 114))
                rearFender.addQuadCurve(to: pt(96, 102), control: pt(64, 88))
                context.stroke(rearFender, with: .color(chassisPrimary), style: StrokeStyle(lineWidth: 4.5 * scale, lineCap: .round))

                // Rear suspension swingarm & coil detail
                var rearSwing = Path()
                rearSwing.move(to: pt(72, 121))
                rearSwing.addLine(to: pt(106, 118))
                rearSwing.addLine(to: pt(115, 106))
                context.stroke(rearSwing, with: .color(chassisSecondary), style: StrokeStyle(lineWidth: 4.0 * scale, lineCap: .round, lineJoin: .round))

                var rearSpring = Path()
                rearSpring.move(to: pt(85, 106))
                rearSpring.addLine(to: pt(98, 116))
                context.stroke(rearSpring, with: .color(accentColor.opacity(0.85)), style: StrokeStyle(lineWidth: 2.6 * scale, lineCap: .round))

                // Footboard / Battery Deck (Pure Air 6 Ultra angled deck housing)
                var deck = Path()
                deck.move(to: pt(94, 115))
                deck.addLine(to: pt(204, 115))
                deck.addLine(to: pt(222, 92))
                deck.addLine(to: pt(214, 85))
                deck.addLine(to: pt(196, 105))
                deck.addLine(to: pt(98, 105))
                deck.closeSubpath()
                context.fill(deck, with: .color(chassisPrimary))

                // Deck side status light bar
                var deckStripe = Path()
                deckStripe.move(to: pt(104, 110))
                deckStripe.addLine(to: pt(194, 110))
                context.stroke(deckStripe, with: .color(accentColor), style: StrokeStyle(lineWidth: 2.4 * scale, lineCap: .round))

                // Front telescopic suspension fork
                var frontFork = Path()
                frontFork.move(to: pt(254, 121))
                frontFork.addLine(to: pt(232, 74))
                context.stroke(frontFork, with: .color(chassisSecondary), style: StrokeStyle(lineWidth: 5.5 * scale, lineCap: .round))

                // Front suspension stanchion highlight
                var stanchion = Path()
                stanchion.move(to: pt(246, 104))
                stanchion.addLine(to: pt(238, 86))
                context.stroke(stanchion, with: .color(accentColor.opacity(0.85)), style: StrokeStyle(lineWidth: 2.5 * scale, lineCap: .round))

                // Front fender
                var frontFender = Path()
                frontFender.move(to: pt(227, 102))
                frontFender.addQuadCurve(to: pt(268, 96), control: pt(244, 88))
                context.stroke(frontFender, with: .color(chassisPrimary), style: StrokeStyle(lineWidth: 3.8 * scale, lineCap: .round))

                // Steering stem (swept Pure stem)
                var stem = Path()
                stem.move(to: pt(232, 74))
                stem.addLine(to: pt(212, 24))
                context.stroke(stem, with: .color(chassisPrimary), style: StrokeStyle(lineWidth: 6.0 * scale, lineCap: .round))

                // Stem collar & folding latch accent
                var collar = Path()
                collar.move(to: pt(222, 68))
                collar.addLine(to: pt(236, 62))
                context.stroke(collar, with: .color(chassisSecondary), style: StrokeStyle(lineWidth: 3.0 * scale, lineCap: .round))

                // Cockpit handlebar & integrated dash
                var bar = Path()
                bar.move(to: pt(194, 24))
                bar.addLine(to: pt(226, 22))
                context.stroke(bar, with: .color(chassisPrimary), style: StrokeStyle(lineWidth: 5.5 * scale, lineCap: .round))

                // Grip end & indicator cap
                let gripRect = CGRect(x: ox + 188 * scale, y: oy + 20.5 * scale, width: 12 * scale, height: 7 * scale)
                context.fill(Path(roundedRect: gripRect, cornerRadius: 3 * scale), with: .color(chassisSecondary))

                // Headlight housing
                let lampRect = CGRect(x: ox + 224 * scale, y: oy + 32 * scale, width: 16 * scale, height: 10 * scale)
                context.fill(Path(roundedRect: lampRect, cornerRadius: 4 * scale), with: .color(chassisSecondary))
                if isConnected && headlightOn {
                    let lensRect = CGRect(x: ox + 237 * scale, y: oy + 33.5 * scale, width: 4 * scale, height: 7 * scale)
                    context.fill(Path(roundedRect: lensRect, cornerRadius: 2 * scale), with: .color(.white))
                }

                // Tail light dot
                let tailRect = CGRect(x: ox + 46 * scale, y: oy + 109 * scale, width: 5 * scale, height: 5 * scale)
                context.fill(
                    Path(ellipseIn: tailRect),
                    with: .color(isConnected ? (isLocked ? accentColor : Color(red: 0.92, green: 0.28, blue: 0.24)) : chassisSecondary)
                )

                // Subtle motion lines when riding
                if isConnected && speedKmh > 2.0 {
                    for (idx, yPos) in [54.0, 74.0, 94.0].enumerated() {
                        var streak = Path()
                        let startX = 18.0 + Double(idx) * 10.0
                        streak.move(to: pt(startX, yPos))
                        streak.addLine(to: pt(startX + 26.0, yPos))
                        context.stroke(streak, with: .color(accentColor.opacity(0.45)), style: StrokeStyle(lineWidth: 1.8 * scale, lineCap: .round))
                    }
                }
            }
        }
    }
}
