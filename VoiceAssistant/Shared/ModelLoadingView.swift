import SwiftUI

// MARK: - ModelLoadingView

/// Écran affiché au premier lancement pendant le téléchargement des modèles FluidAudio.
///
/// Les modèles (~700MB pour ASR v3) sont téléchargés depuis HuggingFace
/// et mis en cache dans ~/Library/Application Support/FluidAudio/Models/
/// Les lancements suivants utilisent directement le cache — pas de re-téléchargement.
struct ModelLoadingView: View {
    @Environment(ModelManager.self) private var modelManager

    var body: some View {
        ZStack {
            // Background
            Color(.systemBackground)
                .ignoresSafeArea()

            VStack(spacing: 32) {
                Spacer()

                // Logo / icône
                ZStack {
                    Circle()
                        .fill(.blue.opacity(0.1))
                        .frame(width: 100, height: 100)
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(.blue)
                        .symbolEffect(.pulse, isActive: isLoading)
                }

                // Titre
                VStack(spacing: 8) {
                    Text("Interface Vocale")
                        .font(.largeTitle.bold())

                    Text("Préparation des modèles IA locaux")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                // État du chargement
                VStack(spacing: 16) {
                    switch modelManager.loadingState {
                    case .idle:
                        EmptyView()

                    case .loading(let step):
                        VStack(spacing: 12) {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .scaleEffect(1.2)
                            Text(step)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                        }
                        .transition(.opacity)

                    case .ready:
                        Label("Modèles prêts", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.headline)
                            .transition(.scale.combined(with: .opacity))

                    case .failed(let message):
                        VStack(spacing: 12) {
                            Label("Erreur de chargement", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                                .font(.headline)

                            Text(message)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)

                            Button("Réessayer") {
                                Task { await modelManager.loadAllModels() }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.3), value: modelManager.loadingState)

                Spacer()

                // Note informative
                VStack(spacing: 4) {
                    Text("Traitement 100% local — aucune donnée envoyée")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text("Téléchargement unique ~700MB requis")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.bottom, 32)
            }
            .padding()
        }
        .task {
            await modelManager.loadAllModels()
        }
    }

    private var isLoading: Bool {
        if case .loading = modelManager.loadingState { return true }
        return false
    }
}

#Preview {
    ModelLoadingView()
        .environment(ModelManager())
}
