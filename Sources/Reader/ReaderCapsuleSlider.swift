import SwiftUI

/// Tactile, WeChat-Read-inspired thick capsule slider with value/label centered inside the thumb knob.
/// Works identically across iOS, iPadOS, and macOS with real-time drag and tap scrubbing.
struct ReaderCapsuleSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var leadingLabel: String = ""
    var trailingLabel: String = ""
    var leadingSystemImage: String? = nil
    var trailingSystemImage: String? = nil
    var knobText: String = ""
    var trackFill: Color
    var activeFill: Color
    var knobFill: Color
    var labelColor: Color
    var knobTextColor: Color
    var height: CGFloat = 38

    private var normalized: Double {
        let span = max(range.upperBound - range.lowerBound, 0.0001)
        return min(max((value - range.lowerBound) / span, 0), 1)
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, height)
            let knobW: CGFloat = max(height - 6, knobText.count >= 2 ? 42 : height - 6)
            let knobH: CGFloat = height - 6
            let travel = max(w - knobW - 6, 1)
            let knobX = 3 + travel * normalized

            ZStack(alignment: .leading) {
                // Capsule track background
                Capsule(style: .continuous)
                    .fill(trackFill)

                // Active subtle fill up to knob center
                Capsule(style: .continuous)
                    .fill(activeFill)
                    .frame(width: min(w, knobX + knobW * 0.55))

                // Leading & trailing labels inside the track
                HStack {
                    if let sys = leadingSystemImage {
                        Image(systemName: sys)
                            .font(.system(size: 13, weight: .medium))
                    } else if !leadingLabel.isEmpty {
                        Text(leadingLabel)
                            .font(.system(size: 12, weight: .medium))
                    }
                    Spacer()
                    if let sys = trailingSystemImage {
                        Image(systemName: sys)
                            .font(.system(size: 13, weight: .medium))
                    } else if !trailingLabel.isEmpty {
                        Text(trailingLabel)
                            .font(.system(size: 13, weight: .medium))
                    }
                }
                .foregroundStyle(labelColor)
                .padding(.horizontal, 14)

                // Elevated pill/circle knob with live value label
                Capsule(style: .continuous)
                    .fill(knobFill)
                    .frame(width: knobW, height: knobH)
                    .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
                    .overlay {
                        if !knobText.isEmpty {
                            Text(knobText)
                                .font(.system(size: knobText.count >= 2 ? 11 : 12, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(knobTextColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    .offset(x: knobX)
            }
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let clamped = min(max(gesture.location.x - knobW * 0.5 - 3, 0), travel)
                        let fraction = clamped / travel
                        var next = range.lowerBound + fraction * (range.upperBound - range.lowerBound)
                        if let step, step > 0 {
                            next = (next / step).rounded() * step
                        }
                        next = min(max(next, range.lowerBound), range.upperBound)
                        if abs(next - value) > 0.0001 {
                            value = next
                        }
                    }
            )
        }
        .frame(height: height)
    }
}
