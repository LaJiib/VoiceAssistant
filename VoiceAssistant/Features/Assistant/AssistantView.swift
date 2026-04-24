import SwiftUI

// MARK: - AssistantView

struct AssistantView: View {
    @State var viewModel: AssistantViewModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // ── Historique de conversation ───────────────────────────────
                conversationScrollView

                Divider()

                // ── Zone de transcription en cours ──────────────────────────
                transcriptionStatusBar

                // ── Contrôles ──────────────────────────────────────────────
                controlsSection
            }
            .navigationTitle("Assistant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Effacer") {
                        viewModel.resetConversation()
                    }
                    .disabled(viewModel.conversationHistory.isEmpty)
                }
            }
        }
        .task {
            await viewModel.setup()
        }
    }

    // MARK: - Conversation scroll view

    @ViewBuilder
    private var conversationScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if viewModel.conversationHistory.isEmpty {
                        emptyStateView
                    } else {
                        ForEach(viewModel.conversationHistory) { turn in
                            ConversationTurnView(turn: turn)
                                .id(turn.id)
                        }
                    }
                }
                .padding()
            }
            .onChange(of: viewModel.conversationHistory.count) { _, _ in
                if let last = viewModel.conversationHistory.last {
                    withAnimation(.easeOut(duration: 0.3)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 80)
            Image(systemName: "waveform")
                .font(.system(size: 48))
                .foregroundStyle(.secondary.opacity(0.5))
            Text("Maintenez le bouton pour parler")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Transcription status bar

    @ViewBuilder
    private var transcriptionStatusBar: some View {
        HStack(spacing: 12) {
            switch viewModel.state {
            case .listening:
                PulsingCircle(isActive: true, color: .red)
                WaveformView(amplitude: viewModel.micAmplitude, color: .red)
                    .frame(height: 32)
                Text("Écoute…")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.red)

            case .transcribing:
                ProgressView()
                    .scaleEffect(0.8)
                Text("Transcription…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

            case .waitingForBackend:
                ProgressView()
                    .scaleEffect(0.8)
                Text("Envoi au backend…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

            case .error(let msg):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

            default:
                Text("Prêt")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            }

            Spacer()
        }
        .padding(.horizontal, 20)
        .frame(height: 52)
        .background(.ultraThinMaterial)
        .animation(.snappy(duration: 0.2), value: statusKey)
    }

    /// Clé pour animer les transitions d'état (évite le casting dans `animation`)
    private var statusKey: String {
        switch viewModel.state {
        case .ready: return "ready"
        case .listening: return "listening"
        case .transcribing: return "transcribing"
        case .waitingForBackend: return "waiting"
        case .responded: return "responded"
        case .error: return "error"
        }
    }

    // MARK: - Controls section

    private var controlsSection: some View {
        VStack(spacing: 20) {
            // Hint text
            Text(hintText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .animation(.easeInOut(duration: 0.2), value: hintText)

            // Bouton push-to-talk
            PushToTalkButton(
                isListening: {
                    if case .listening = viewModel.state { return true }
                    return false
                }(),
                isDisabled: {
                    switch viewModel.state {
                    case .ready, .responded, .listening: return false
                    default: return true
                    }
                }()
            ) {
                viewModel.startListening()
            } onRelease: {
                viewModel.stopListening()
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 40)
        .background(.ultraThinMaterial)
    }

    private var hintText: String {
        switch viewModel.state {
        case .ready: return "Maintenez pour parler en français"
        case .listening: return "Relâchez pour transcrire"
        case .transcribing: return "Analyse en cours…"
        case .waitingForBackend: return "Connexion au backend…"
        case .responded: return "Maintenez pour continuer"
        case .error: return "Erreur — réessayez"
        }
    }
}

// MARK: - ConversationTurnView

private struct ConversationTurnView: View {
    let turn: ConversationTurn

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Message utilisateur (bulle droite)
            HStack {
                Spacer(minLength: 60)
                Text(turn.userText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.blue)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .font(.body)
            }

            // Réponse assistant (bulle gauche) — uniquement si disponible
            if let assistantText = turn.assistantText {
                HStack {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "brain.head.profile")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)

                        Text(assistantText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color(.secondarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .font(.body)
                    }
                    Spacer(minLength: 60)
                }
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - Preview

#Preview {
    let modelManager = ModelManager()
    let audioEngine = AudioCaptureEngine()
    let vm = AssistantViewModel(
        audioEngine: audioEngine,
        modelManager: modelManager,
        backend: NoOpBackendCommunicator()
    )
    AssistantView(viewModel: vm)
        .environment(modelManager)
}
