import SwiftUI

// MARK: - WaveformView

/// Visualisation de l'amplitude micro en temps réel.
/// S'anime selon la valeur de `amplitude` (0.0 → 1.0).
struct WaveformView: View {
    let amplitude: Float
    var barCount: Int = 5
    var color: Color = .accentColor

    @State private var phase: Double = 0

    private let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<barCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: 3)
                    .fill(color)
                    .frame(width: 4, height: barHeight(for: index))
                    .animation(.easeInOut(duration: 0.1), value: amplitude)
            }
        }
        .onReceive(timer) { _ in
            phase += 0.3
        }
    }

    private func barHeight(for index: Int) -> CGFloat {
        let base: CGFloat = 6
        let maxExtra: CGFloat = 28

        // Chaque barre a une phase différente pour l'effet ondulant
        let offset = Double(index) * .pi / Double(barCount)
        let wave = (sin(phase + offset) + 1) / 2  // 0 → 1

        let amplitudeF = CGFloat(amplitude)
        let height = base + maxExtra * amplitudeF * CGFloat(wave)

        return max(base, height)
    }
}

// MARK: - PulsingCircle

/// Cercle pulsant pour indiquer l'état d'écoute.
struct PulsingCircle: View {
    let isActive: Bool
    var color: Color = .red

    @State private var scale: CGFloat = 1.0
    @State private var opacity: Double = 0.6

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.25))
                .scaleEffect(isActive ? scale : 1.0)
                .opacity(isActive ? opacity : 0)

            Circle()
                .fill(color)
                .frame(width: 12, height: 12)
        }
        .frame(width: 40, height: 40)
        .onChange(of: isActive) { _, active in
            if active {
                withAnimation(
                    .easeInOut(duration: 0.8).repeatForever(autoreverses: true)
                ) {
                    scale = 1.8
                    opacity = 0.0
                }
            } else {
                withAnimation(.easeOut(duration: 0.3)) {
                    scale = 1.0
                    opacity = 0.6
                }
            }
        }
    }
}

// MARK: - Preview

#Preview {
    VStack(spacing: 24) {
        WaveformView(amplitude: 0.0, color: .blue)
        WaveformView(amplitude: 0.5, color: .blue)
        WaveformView(amplitude: 1.0, color: .blue)
        PulsingCircle(isActive: true, color: .red)
        PulsingCircle(isActive: false, color: .red)
    }
    .padding()
}
