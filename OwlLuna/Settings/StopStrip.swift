import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// A Settings strip of a few named stops: the title and what is chosen, a word at each end, and a square knob that
/// settles on a stop. The strip says the title and the stop to VoiceOver itself.
struct StopStrip<Stop: Hashable>: View {
    let title: LocalizedStringKey
    @Binding var selection: Stop
    let stops: [Stop]
    let name: (Stop) -> String
    let low: LocalizedStringKey
    let high: LocalizedStringKey
    let identifier: String
    @Environment(\.layoutDirection) private var direction
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            heading
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 0) {
                    track
                    HStack {
                        end(low)
                        Spacer(minLength: Space.x3)
                        end(high)
                    }
                }
            } else {
                HStack(spacing: Space.x3) {
                    end(low)
                    track
                    end(high)
                }
            }
        }
    }

    private var heading: some View {
        let label = Text(title), readout = Text(name(selection)).foregroundStyle(Color.textSecondary)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.x3) {
                label.lineLimit(1)
                Spacer(minLength: Space.x2)
                readout.lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 2) {
                label
                readout
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityHidden(true)
    }

    private var track: some View {
        StopTrack(level: $selection, stops: stops, label: Text(title), value: Text(name(selection)),
                  identifier: identifier, flipped: direction == .rightToLeft)
    }

    private func end(_ word: LocalizedStringKey) -> some View {
        Text(word)
            .font(.footnote)
            .foregroundStyle(Color.textSecondary)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// The well the knob slides in, a mustard mark at each stop. The knob follows a sideways slide and settles on the nearest stop.
private struct StopTrack<Stop: Hashable>: View {
    @Binding var level: Stop
    let stops: [Stop]
    let label: Text
    let value: Text
    let identifier: String
    let flipped: Bool
    /// Where the knob's middle is while it is slid, and how far from it the touch took hold.
    @State private var slide: (x: CGFloat, grip: CGFloat)?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let travel = max(proxy.size.width - StripKnob.width, 1), middle = proxy.size.height / 2
            let x = { (stop: Stop) in StripKnob.width / 2 + travel * along(place(of: stop)) }
            ZStack {
                Color.clear
                    .well(in: RoundedRectangle.thumb)
                    .frame(height: 16)
                ForEach(stops, id: \.self) { stop in
                    Rectangle()
                        .fill(Color.mustard)
                        .overlay { if contrast == .increased { Rectangle().strokeBorder(plateEdge(contrast), lineWidth: 0.5) } }
                        .frame(width: 3, height: 20)
                        .position(x: x(stop), y: middle)
                }
                StripKnob()
                    .position(x: slide?.x ?? x(level), y: middle)
                    .animation(slide == nil && !reduceMotion ? Motion.quick : nil, value: level)
            }
            .contentShape(Rectangle())
            // iOS 17 降级：用原生 DragGesture 替代 iOS 18 的 UIGestureRecognizerRepresentable。
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        let knob = x(level)
                        if slide == nil {
                            slide = (knob, abs(value.startLocation.x - knob) <= 22 ? value.startLocation.x - knob : 0)
                        }
                        guard let held = slide else { return }
                        let moved = min(max(value.location.x - held.grip, StripKnob.width / 2), StripKnob.width / 2 + travel)
                        slide = (moved, held.grip)
                        choose(nearest(to: moved, travel: travel))
                    }
                    .onEnded { _ in
                        withAnimation(reduceMotion ? nil : Motion.quick) { slide = nil }
                    }
            )
            .onTapGesture { choose(nearest(to: x(level), travel: travel)) }
            .focusable()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                switch press.key {
                case .leftArrow: step(flipped ? 1 : -1)
                case .rightArrow: step(flipped ? -1 : 1)
                case .upArrow: step(1)
                default: step(-1)
                }
                return .handled
            }
            .sensoryFeedback(.selection, trigger: level)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(1)
                case .decrement: step(-1)
                @unknown default: break
                }
            }
            // A tap from Voice Control or VoiceOver lands on the knob, which leaves the stop as it is.
            .accessibilityActivationPoint(UnitPoint(x: x(level) / max(proxy.size.width, 1), y: 0.5))
            .accessibilityIdentifier(identifier)
        }
        .frame(height: 44)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func place(of stop: Stop) -> CGFloat {
        guard stops.count > 1, let index = stops.firstIndex(of: stop) else { return 0 }
        return CGFloat(index) / CGFloat(stops.count - 1)
    }

    private func along(_ place: CGFloat) -> CGFloat {
        flipped ? 1 - place : place
    }

    /// The stop whose mark is nearest a point across the strip.
    private func nearest(to x: CGFloat, travel: CGFloat) -> Stop {
        let place = along(min(max((x - StripKnob.width / 2) / travel, 0), 1))
        let index = Int((place * CGFloat(stops.count - 1)).rounded())
        return stops[min(max(index, 0), stops.count - 1)]
    }

    private func step(_ by: Int) {
        guard let index = stops.firstIndex(of: level) else { return }
        choose(stops[min(max(index + by, 0), stops.count - 1)])
    }

    private func choose(_ stop: Stop) {
        if stop != level { level = stop }
    }
}

