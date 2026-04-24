import SwiftUI

// MARK: - PushToTalkButton

/// Bouton press-and-hold pour le mode Assistant.
/// Déclenche `onPress` au toucher, `onRelease` au relâchement.
/// Fournit un feedback haptique et une animation visuelle claire.
struct PushToTalkButton: View {
    let isListening: Bool
    let isDisabled: Bool
    let onPress: () -> Void
    let onRelease: () -> Void

    @State private var isPressed: Bool = false

    private let generator = UIImpactFeedbackGenerator(style: .medium)

    var body: some View {
        ZStack {
            // Halo externe animé pendant l'écoute
            Circle()
                .fill(Color.red.opacity(0.2))
                .scaleEffect(isListening ? 1.3 : 1.0)
                .opacity(isListening ? 1.0 : 0.0)
                .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: isListening)

            // Bouton principal
            Circle()
                .fill(buttonFill)
                .frame(width: 80, height: 80)
                .overlay {
                    Image(systemName: isListening ? "waveform" : "mic.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                }
                .shadow(color: shadowColor, radius: isPressed ? 4 : 12, y: isPressed ? 2 : 6)
                .scaleEffect(isPressed ? 0.94 : 1.0)
                .animation(.spring(duration: 0.15, bounce: 0.3), value: isPressed)
        }
        .frame(width: 110, height: 110)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1.0)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isPressed {
                        isPressed = true
                        generator.impactOccurred()
                        onPress()
                    }
                }
                .onEnded { _ in
                    if isPressed {
                        isPressed = false
                        let releaseGen = UIImpactFeedbackGenerator(style: .light)
                        releaseGen.impactOccurred()
                        onRelease()
                    }
                }
        )
    }

    // MARK: - Styling helpers

    private var buttonFill: some ShapeStyle {
        if isDisabled {
            return AnyShapeStyle(Color.gray)
        }
        if isListening {
            return AnyShapeStyle(Color.red)
        }
        return AnyShapeStyle(
            LinearGradient(
                colors: [Color.accentColor, Color.accentColor.opacity(0.7)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    private var shadowColor: Color {
        isListening ? .red.opacity(0.5) : .accentColor.opacity(0.4)
    }
}

// MARK: - Preview

#Preview {
    VStack(spacing: 40) {
        PushToTalkButton(isListening: false, isDisabled: false) {} onRelease: {}
        PushToTalkButton(isListening: true, isDisabled: false) {} onRelease: {}
        PushToTalkButton(isListening: false, isDisabled: true) {} onRelease: {}
    }
    .padding()
}
