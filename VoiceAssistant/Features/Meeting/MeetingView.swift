import SwiftUI

// MARK: - MeetingView

struct MeetingView: View {
    @State var viewModel: MeetingViewModel

    @State private var showSummarySheet: Bool = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    // ── Barre de statut réunion ─────────────────────────────
                    meetingStatusBar

                    // ── Timeline de transcription ───────────────────────────
                    transcriptTimeline

                }

                // ── Contrôles flottants ─────────────────────────────────────
                floatingControls
            }
            .navigationTitle("Réunion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if case .finished = viewModel.state {
                        Button {
                            showSummarySheet = true
                        } label: {
                            Label("Compte-rendu", systemImage: "doc.text.magnifyingglass")
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showSummarySheet) {
            SummarySheet(viewModel: viewModel)
        }
        .task {
            await viewModel.setup()
        }
    }

    // MARK: - Status bar

    @ViewBuilder
    private var meetingStatusBar: some View {
        HStack(spacing: 12) {
            // Indicateur d'état
            Circle()
                .fill(recordingIndicatorColor)
                .frame(width: 10, height: 10)
                .overlay {
                    if case .recording = viewModel.state {
                        Circle()
                            .stroke(recordingIndicatorColor.opacity(0.4), lineWidth: 6)
                            .scaleEffect(1.4)
                            .opacity(0.8)
                    }
                }

            Text(viewModel.state.statusLabel)
                .font(.subheadline.weight(.medium))

            Spacer()

            // Durée
            if viewModel.elapsedSeconds > 0 {
                Text(formattedDuration)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            // Locuteur actif
            if !viewModel.currentSpeakerLabel.isEmpty, case .recording = viewModel.state {
                Label(viewModel.currentSpeakerLabel, systemImage: "person.wave.2.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.gradient)
                    .clipShape(Capsule())
                    .transition(.scale.combined(with: .opacity))
                    .animation(.snappy(duration: 0.2), value: viewModel.currentSpeakerLabel)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Transcript timeline

    @ViewBuilder
    private var transcriptTimeline: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if viewModel.transcript.entries.isEmpty {
                        emptyTranscriptView
                    } else {
                        ForEach(viewModel.transcript.entries) { entry in
                            TranscriptEntryView(entry: entry)
                                .id(entry.id)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                        }
                    }

                    // Padding pour les contrôles flottants
                    Color.clear.frame(height: 100)
                }
                .padding(.top, 8)
            }
            .onChange(of: viewModel.transcript.entries.count) { _, _ in
                if let last = viewModel.transcript.entries.last {
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var emptyTranscriptView: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 60)
            Image(systemName: "person.2.wave.2")
                .font(.system(size: 48))
                .foregroundStyle(.secondary.opacity(0.4))
            Text("La transcription apparaîtra ici")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("Appuyez sur Démarrer pour commencer")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    // MARK: - Floating controls

    @ViewBuilder
    private var floatingControls: some View {
        HStack(spacing: 16) {
            switch viewModel.state {
            case .idle, .finished:
                // Bouton Démarrer
                Button {
                    viewModel.startMeeting()
                } label: {
                    Label("Démarrer la réunion", systemImage: "record.circle")
                        .font(.headline)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .clipShape(Capsule())
                .shadow(color: .accentColor.opacity(0.4), radius: 12, y: 6)

            case .recording:
                // Pause
                Button {
                    viewModel.pauseMeeting()
                } label: {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.secondary)
                }

                // Stop
                Button {
                    viewModel.stopMeeting()
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(.red)
                }

            case .paused:
                // Reprendre
                Button {
                    viewModel.resumeMeeting()
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(.green)
                }

                // Stop
                Button {
                    viewModel.stopMeeting()
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(.red)
                }

            case .initializing:
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Chargement du diariseur…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

            case .processing:
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Finalisation…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

            case .error(let msg):
                Label(msg, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(.ultraThickMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.12), radius: 16, y: -4)
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .animation(.spring(duration: 0.3, bounce: 0.2), value: viewModel.state.statusLabel)
    }

    // MARK: - Helpers

    private var formattedDuration: String {
        let total = Int(viewModel.elapsedSeconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    private var recordingIndicatorColor: Color {
        switch viewModel.state {
        case .recording: return .red
        case .paused: return .orange
        case .finished: return .green
        case .initializing, .processing: return .yellow
        default: return .gray
        }
    }
}

// MARK: - TranscriptEntryView

private struct TranscriptEntryView: View {
    let entry: TranscriptEntry

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Indicateur locuteur
            VStack(spacing: 0) {
                Circle()
                    .fill(entry.speakerColor)
                    .frame(width: 32, height: 32)
                    .overlay {
                        Text(entry.speakerIndex >= 0 ? "\(entry.speakerIndex + 1)" : "?")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                    }
                // Ligne verticale si ce n'est pas le dernier
                Rectangle()
                    .fill(entry.speakerColor.opacity(0.25))
                    .frame(width: 2)
            }

            // Contenu
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(entry.speakerLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(entry.speakerColor)
                    Spacer()
                    Text(entry.formattedTime)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                Text(entry.text)
                    .font(.body)
                    .foregroundStyle(entry.isFinalized ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .animation(.easeInOut(duration: 0.15), value: entry.text)

                if !entry.isFinalized {
                    // Indicateur "en cours" discret
                    HStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle()
                                .fill(Color.secondary.opacity(0.4))
                                .frame(width: 4, height: 4)
                        }
                    }
                }
            }
            .padding(.bottom, 12)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - SummarySheet

private struct SummarySheet: View {
    @Bindable var viewModel: MeetingViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if viewModel.isFetchingSummary {
                        HStack {
                            Spacer()
                            VStack(spacing: 12) {
                                ProgressView()
                                Text("Génération du compte-rendu…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.top, 60)
                    } else if let summary = viewModel.meetingSummary {
                        Text(summary)
                            .font(.body)
                            .padding()
                    } else {
                        // Backend non connecté — affichage de la transcription brute
                        VStack(alignment: .leading, spacing: 8) {
                            Label(
                                "Backend non connecté — voici la transcription brute",
                                systemImage: "wifi.slash"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal)

                            Divider()

                            Text(viewModel.transcript.asPlainText())
                                .font(.body)
                                .padding()
                        }
                    }
                }
            }
            .navigationTitle("Compte-rendu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Fermer") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if viewModel.meetingSummary == nil && !viewModel.isFetchingSummary {
                        Button("Générer") {
                            viewModel.requestSummary()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }
}

// MARK: - MeetingState extension

extension MeetingState: Equatable {
    var statusLabel: String {
        switch self {
        case .idle: return "Prêt"
        case .initializing: return "Initialisation…"
        case .recording: return "En cours"
        case .paused: return "En pause"
        case .processing: return "Traitement…"
        case .finished: return "Terminée"
        case .error: return "Erreur"
        }
    }

    public static func == (lhs: MeetingState, rhs: MeetingState) -> Bool {
        lhs.statusLabel == rhs.statusLabel
    }
}

// MARK: - Preview

#Preview {
    let modelManager = ModelManager()
    let audioEngine = AudioCaptureEngine()
    let vm = MeetingViewModel(
        audioEngine: audioEngine,
        modelManager: modelManager,
        backend: NoOpBackendCommunicator()
    )
    MeetingView(viewModel: vm)
        .environment(modelManager)
}
