import FluidAudio
import OSLog

private let logger = Logger(subsystem: "com.voiceinterface", category: "ASRService")

// MARK: - ASRService

/// Service d'inférence ASR basé sur FluidAudio.
///
/// Deux modes d'utilisation :
///
/// **Mode 1 — Assistant (utterance complète)** :
/// Utilisez `transcribeUtterance(_:)` — prend un buffer audio complet (PTT relâché)
/// et retourne le texte final. AsrManager gère le chunking interne pour les longs buffers.
///
/// **Mode 2 — Réunion (chunks continus)** :
/// Utilisez `transcribeSegment(_:)` — segmentation initiée par la diarisation.
/// Réinitialise le SlidingWindowAsrManager entre chaque appel de segment.
actor ASRService {

    // MARK: - Private state

    private var utteranceManager: AsrManager?
    private var slidingWindowManager: SlidingWindowAsrManager?
    private let models: AsrModels

    // MARK: - Init

    init(models: AsrModels) {
        self.models = models
    }

    // MARK: - Lifecycle

    /// Initialise les deux managers ASR. À appeler une fois avant utilisation.
    func prepare() async throws {
        logger.info("Préparation ASRService")

        // Manager pour les utterances complètes (Mode 1)
        let utteranceMgr = AsrManager(config: .default)
        try await utteranceMgr.configure(models: models)
        self.utteranceManager = utteranceMgr

        // Manager sliding window pour les segments de réunion (Mode 2)
        // SlidingWindowAsrManager maintient un état interne d'overlap entre chunks
        let slidingMgr = try await SlidingWindowAsrManager(models: models, config: .default)
        self.slidingWindowManager = slidingMgr

        logger.info("ASRService prêt")
    }

    // MARK: - Mode 1 : Utterance complète (push-to-talk)

    /// Transcrit un buffer audio complet capturé pendant le PTT.
    ///
    /// - Parameter samples: Echantillons 16kHz mono Float32 (toute durée)
    /// - Returns: Texte transcrit
    ///
    /// Note : AsrManager.transcribe() gère en interne le chunking en fenêtres de ~15s
    /// avec overlap pour les longs buffers. Pas de limite de durée côté appelant.
    func transcribeUtterance(_ samples: [Float]) async throws -> String {
        guard let manager = utteranceManager else {
            throw ASRServiceError.notInitialized
        }

        guard samples.count > 1600 else {  // < 100ms → trop court
            logger.warning("Buffer trop court pour la transcription : \(samples.count) samples")
            return ""
        }

        logger.info("Transcription utterance : \(samples.count) samples (~\(String(format: "%.1f", Double(samples.count) / 16000))s)")

        // source: .microphone → AsrManager applique le pipeline optimisé micro
        let result = try await manager.transcribe(samples, source: .microphone)

        logger.info("Résultat ASR : \"\(result.text)\" (confidence: \(String(format: "%.2f", result.confidence)))")
        return result.text
    }

    // MARK: - Mode 2 : Segment de réunion

    /// Transcrit un segment audio d'un locuteur identifié.
    ///
    /// - Parameters:
    ///   - samples: Echantillons 16kHz mono Float32
    ///   - isFinalSegment: `true` si c'est le dernier chunk de cet segment (flush overlap)
    /// - Returns: Texte transcrit pour ce segment
    func transcribeSegment(_ samples: [Float], isFinalSegment: Bool = true) async throws -> String {
        guard let manager = slidingWindowManager else {
            throw ASRServiceError.notInitialized
        }

        guard samples.count > 1600 else {
            return ""
        }

        let result = try await manager.transcribeChunk(samples, isLastChunk: isFinalSegment)

        if isFinalSegment {
            // Réinitialise le state entre segments pour éviter le carry-over de contexte
            manager.reset()
        }

        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Reset

    func resetSlidingWindow() {
        slidingWindowManager?.reset()
    }
}

// MARK: - ASRServiceError

enum ASRServiceError: Error, LocalizedError {
    case notInitialized
    case transcriptionFailed(String)

    var errorDescription: String? {
        switch self {
        case .notInitialized:
            return "ASRService non initialisé. Appelez prepare() d'abord."
        case .transcriptionFailed(let detail):
            return "Transcription échouée : \(detail)"
        }
    }
}
