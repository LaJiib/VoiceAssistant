import SwiftUI

// MARK: - ContentView

struct ContentView: View {
    @Environment(ModelManager.self) private var modelManager
    @Environment(\.scenePhase) private var scenePhase

    // Services partagés entre les deux modes (un seul AudioCaptureEngine)
    @State private var audioEngine = AudioCaptureEngine()
    @State private var selectedTab: AppTab = .assistant

    var body: some View {
        Group {
            if modelManager.isReady {
                mainTabView
            } else {
                ModelLoadingView()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Arrêt propre de la capture audio si l'app passe en background
            if phase == .background {
                audioEngine.stopCapturing()
            }
        }
    }

    // MARK: - Main TabView

    @ViewBuilder
    private var mainTabView: some View {
        TabView(selection: $selectedTab) {
            // ── Mode 1 : Assistant Vocal ──────────────────────────────────
            Tab("Assistant", systemImage: "mic.circle.fill", value: AppTab.assistant) {
                AssistantView(
                    viewModel: AssistantViewModel(
                        audioEngine: audioEngine,
                        modelManager: modelManager,
                        backend: NoOpBackendCommunicator()
                    )
                )
            }

            // ── Mode 2 : Réunion ──────────────────────────────────────────
            Tab("Réunion", systemImage: "person.2.wave.2.fill", value: AppTab.meeting) {
                MeetingView(
                    viewModel: MeetingViewModel(
                        audioEngine: audioEngine,
                        modelManager: modelManager,
                        backend: NoOpBackendCommunicator()
                    )
                )
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }
}

// MARK: - AppTab

enum AppTab: Hashable {
    case assistant
    case meeting
}

// MARK: - Preview

#Preview {
    ContentView()
        .environment(ModelManager())
}
