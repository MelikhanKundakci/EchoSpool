import SwiftUI

struct AudioLevelMeterView: View {
    let rmsLevel: Float
    let isSpeechActive: Bool

    private var normalizedLevel: Double {
        guard rmsLevel > 0.0001 else { return 0 }
        let db = 20.0 * log10(Double(rmsLevel))
        // Map -55 dB ... -6 dB to 0.0 ... 1.0
        return min(1.0, max(0.0, (db + 55.0) / 49.0))
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<8, id: \.self) { index in
                let threshold = Double(index) / 8.0
                let active = normalizedLevel > threshold
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(barColor(index: index, active: active))
                    .frame(width: 3, height: 10)
            }
        }
        .animation(.linear(duration: 0.08), value: normalizedLevel)
        .accessibilityLabel(isSpeechActive ? "Speech active" : "Audio level")
    }

    private func barColor(index: Int, active: Bool) -> Color {
        guard active else { return Color.secondary.opacity(0.20) }
        if index >= 6 { return Color.orange }
        if isSpeechActive { return Color.teal }
        return Color.accentColor
    }
}
