import FluidAudio
import OSLog
import Foundation

private let logger = Logger(subsystem: "com.voiceinterface", category: "AssistantViewModel")

// MARK: - AssistantState

enum AssistantState {
    /// Idle — prêt à écouter
    case ready
    /// L'utilisateur tient le bouton — enregistrement en cours
    case listening
    /// Transcription en cours (après relâchement du bouton)
    case transcribing
    /// Attente de la réponse backend
    case waitingForBackend
    /// Réponse reçue (ou erreur backend — pas de fausse donnée)
    case responded
    /// Erreur non-backend (micro, modèle, etc.)
    case error(String)
}

// MARK: - ConversationTurn

struct ConversationTurn: Identifiable {
    let id: UUID = UUID()
    let userText: String
    /// nil tant que le backend n'a pas répondu
    var assistantText: String?
    let timestamp: Date = Date()
}

// MARK: - AssistantViewModel

@Observable
@MainActor
final class AssistantViewModel {

    // MARK: - Dependencies

    private let audioEngine: AudioCaptureEngine
    private let asrService: ASRService
    private let backend: any BackendCommunicator

    // MARK: - State observable

    var state: AssistantState = .ready
    var conversationHistory: [ConversationTurn] = []

    /// Texte en cours de saisie (affiché pendant la transcription)
    var currentTranscription: String = ""

    /// Amplitude du signal micro — pour l'animation waveform
    var micAmplitude: Float = 0.0

    // MARK: - Private

    private var audioBuffer: [Float] = []
    private var isServiceReady = false
    // Timer pour le feedback visuel amplitude
    private var amplitudeUpdateTimer: Task<Void, Never>?

    // MARK: - Init

    init(
        audioEngine: AudioCaptureEngine,
        modelManager: ModelManager,
        backend: any BackendCommunicator
    ) {
        self.audioEngine = audioEngine
        self.backend = backend

        // ASRService est un actor — initialisé après le chargement des modèles
        guard let models = modelManager.asrModels else {
            fatalError("ModelManager doit être prêt avant d'instancier AssistantViewModel")
        }
        self.asrService = ASRService(models: models)
    }

    // MARK: - Setup

    func setup() async {
        guard !isServiceReady else { return }
        do {
            try await asrService.prepare()
            isServiceReady = true
            logger.info("AssistantViewModel prêt")
        } catch {
            state = .error("Initialisation ASR échouée : \(error.localizedDescription)")
            logger.error("Échec setup AssistantViewModel : \(error.localizedDescription)")
        }
    }

    // MARK: - Push-to-talk

    /// Appelé quand l'utilisateur appuie sur le bouton.
    func startListening() {
        guard isServiceReady else { return }
        guard case .ready = state else { return }

        audioBuffer.removeAll(keepingCapacity: true)
        currentTranscription = ""
        state = .listening

        // Branche le callback audio sur notre buffer
        audioEngine.onSamplesReceived = { [weak self] samples in
            // ⚠️ Callback sur le thread audio — dispatch vers MainActor
            Task { @MainActor [weak self] in
                self?.receiveAudioSamples(samples)
            }
        }

        do {
            try audioEngine.startCapturing()
            startAmplitudeTracking()
            logger.info("Écoute démarrée")
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    /// Appelé quand l'utilisateur relâche le bouton.
    func stopListening() {
        guard case .listening = state else { return }

        audioEngine.stopCapturing()
        audioEngine.onSamplesReceived = nil
        stopAmplitudeTracking()

        let capturedBuffer = audioBuffer
        audioBuffer.removeAll()

        Task {
            await transcribeAndSend(capturedBuffer)
        }
    }

    // MARK: - Audio reception

    private func receiveAudioSamples(_ samples: [Float]) {
        audioBuffer.append(contentsOf: samples)

        // Calcul amplitude RMS pour feedback visuel
        let rms = sqrt(samples.map { $0 * $0 }.reduce(0, +) / Float(samples.count))
        micAmplitude = min(1.0, rms * 8)  // Normalisation empirique
    }

    // MARK: - Transcription pipeline

    private func transcribeAndSend(_ buffer: [Float]) async {
        state = .transcribing
        currentTranscription = ""

        guard buffer.count > 3200 else {  // < 200ms → probablement un tap accidentel
            logger.warning("Buffer trop court (\(buffer.count) samples) — ignoré")
            state = .ready
            return
        }

        do {
            // FluidAudio AsrManager — Parakeet TDT v3 — support français
            let transcribedText = try await asrService.transcribeUtterance(buffer)

            guard !transcribedText.isEmpty else {
                logger.info("Transcription vide — retour à idle")
                state = .ready
                return
            }

            currentTranscription = transcribedText
            logger.info("Transcription : \"\(transcribedText)\"")

            // Ajoute le tour de conversation
            let turn = ConversationTurn(userText: transcribedText)
            conversationHistory.append(turn)

            // Envoi au backend (stub vide pour l'instant)
            await sendToBackend(turn: turn, text: transcribedText)

        } catch {
            logger.error("Erreur transcription : \(error.localizedDescription)")
            state = .error("Transcription échouée : \(error.localizedDescription)")
        }
    }

    private func sendToBackend(turn: ConversationTurn, text: String) async {
        state = .waitingForBackend

        let query = AssistantQuery(
            text: text,
            timestamp: turn.timestamp,
            languageCode: "fr-FR"
        )

        do {
            // TODO: Backend connecté → retournera une vraie réponse
            let response = try await backend.sendAssistantQuery(query)

            // Met à jour le dernier tour avec la réponse
            if let idx = conversationHistory.firstIndex(where: { $0.id == turn.id }) {
                conversationHistory[idx].assistantText = response.text
            }
            state = .responded

        } catch BackendError.notConnected {
            // Comportement attendu tant que le backend n'est pas connecté
            logger.info("Backend non connecté — utterance loggée localement")
            state = .ready

        } catch {
            logger.error("Erreur backend : \(error.localizedDescription)")
            state = .ready  // On retourne à .ready sans crasher l'UI
        }
    }

    // MARK: - Amplitude tracking

    private func startAmplitudeTracking() {
        amplitudeUpdateTimer = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                // L'amplitude est déjà mise à jour via receiveAudioSamples
                // Ici on peut déclencher une animation de decay si silence
                if case .listening = state {
                    // Decay progressif si pas de son récent
                    micAmplitude = max(0, micAmplitude * 0.92)
                }
            }
        }
    }

    private func stopAmplitudeTracking() {
        amplitudeUpdateTimer?.cancel()
        amplitudeUpdateTimer = nil
        micAmplitude = 0
    }

    // MARK: - Helpers

    func resetConversation() {
        conversationHistory.removeAll()
        currentTranscription = ""
        state = .ready
    }
}
