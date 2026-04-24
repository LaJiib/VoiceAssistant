import FluidAudio
import OSLog

private let logger = Logger(subsystem: "com.voiceinterface", category: "DiarizationService")

// MARK: - SpeakerChangeEvent

/// Représente un changement de locuteur détecté par la diarisation.
struct SpeakerChangeEvent {
    let previousSpeakerIndex: Int
    let previousSpeakerLabel: String
    let newSpeakerIndex: Int
    let newSpeakerLabel: String
    let atTime: TimeInterval
}

// MARK: - DiarizationUpdate

/// Mise à jour de l'état de diarisation publiée au ViewModel.
struct DiarizationUpdate {
    /// Index du locuteur dominant sur la fenêtre récente (ou -1 si silence)
    let dominantSpeakerIndex: Int
    let dominantSpeakerLabel: String
    /// Segments finalisés depuis la dernière mise à jour
    let newFinalizedSegments: [SpeakerSegmentInfo]
}

struct SpeakerSegmentInfo {
    let speakerIndex: Int
    let label: String
    let startTime: TimeInterval
    let endTime: TimeInterval
}

// MARK: - DiarizationService

/// Service de diarisation en temps réel basé sur LSEENDDiarizer de FluidAudio.
///
/// **Pourquoi LSEENDDiarizer ?**
/// - Supporte jusqu'à 10 locuteurs (Sortformer limité à 4)
/// - Accepte `sourceSampleRate: 16000` → resample en 8kHz en interne
/// - Un seul flux audio 16kHz suffit pour ASR + diarisation
///
/// **Fonctionnement** :
/// Le service reçoit des chunks audio 16kHz, les passe au diariseur,
/// et publie des mises à jour de locuteur via le callback `onUpdate`.
///
/// **Latence** : ~100ms par update, ~900ms de warmup initial.
actor DiarizationService {

    // MARK: - Private state

    private var diarizer: LSEENDDiarizer?
    private var isInitialized = false

    // Tracking du locuteur actif pour détecter les transitions
    private var currentDominantSpeaker: Int = -1
    private var lastKnownSegmentCount: Int = 0

    // MARK: - Public callback

    /// Appelé sur l'actor — le ViewModel doit dispatcher vers @MainActor lui-même.
    var onUpdate: ((DiarizationUpdate) -> Void)?

    // MARK: - Lifecycle

    /// Initialise le diariseur LSEENDDiarizer.
    ///
    /// - Parameter variant: `.dihard3` (défaut) est le plus polyvalent pour les environnements mixtes.
    ///   Alternatives : `.ami` (salles de réunion), `.callhome` (appels téléphoniques).
    ///
    /// Note : le modèle (~100MB) est téléchargé depuis HuggingFace au premier appel
    /// et mis en cache dans ~/Library/Application Support/FluidAudio/Models/
    func initialize(variant: LSEENDVariant = .dihard3) async throws {
        logger.info("Initialisation LSEENDDiarizer — variant: \(variant.rawValue)")

        // cpuOnly : recommandé par FluidAudio docs (GPU/ANE float16 peut causer des artefacts)
        let d = LSEENDDiarizer(computeUnits: .cpuOnly)
        try await d.initialize(variant: variant)

        self.diarizer = d
        self.isInitialized = true
        logger.info("LSEENDDiarizer prêt — variant: \(variant.rawValue)")
    }

    // MARK: - Audio processing

    /// Traite un chunk audio 16kHz mono Float32.
    ///
    /// À appeler depuis MeetingViewModel à chaque chunk reçu de AudioCaptureEngine.
    /// LSEENDDiarizer resample en interne de 16kHz → 8kHz.
    func processAudioChunk(_ samples: [Float]) throws {
        guard let diarizer, isInitialized else {
            throw DiarizationError.notInitialized
        }

        // Alimentation du diariseur — sourceSampleRate: 16000 déclenche le resampling interne
        diarizer.addAudio(samples, sourceSampleRate: 16_000)

        // Tentative de traitement — retourne nil si pas assez de contexte accumulé
        guard let update = try diarizer.process() else { return }

        // Récupère la timeline complète après mise à jour
        let timeline = diarizer.timeline
        notifyUpdate(from: timeline, with: update)
    }

    // MARK: - Session management

    /// Finalise la session (flush du contexte résiduel).
    /// À appeler quand l'enregistrement s'arrête.
    func finalizeSession() throws {
        guard let diarizer, isInitialized else { return }
        try diarizer.finalizeSession()

        // Publication de la timeline finale
        let timeline = diarizer.timeline
        publishFinalUpdate(timeline: timeline)

        logger.info("Session diarisation finalisée")
    }

    /// Réinitialise l'état pour une nouvelle réunion.
    func reset() {
        diarizer?.reset()
        currentDominantSpeaker = -1
        lastKnownSegmentCount = 0
        logger.info("DiarizationService réinitialisé")
    }

    func cleanup() {
        diarizer?.cleanup()
        diarizer = nil
        isInitialized = false
    }

    // MARK: - Private helpers

    private func notifyUpdate(from timeline: DiarizerTimeline, with update: DiarizerTimelineUpdate) {
        // Détermine le locuteur dominant sur les frames tentatives récentes
        let dominant = dominantSpeakerIndex(in: timeline)

        // Collecte les nouveaux segments finalisés depuis la dernière update
        var newSegments: [SpeakerSegmentInfo] = []

        for (index, speaker) in timeline.speakers {
            let allFinalized = speaker.finalizedSegments
            // On publie tous les segments finalisés — le ViewModel déduplique par ID
            for segment in allFinalized {
                newSegments.append(SpeakerSegmentInfo(
                    speakerIndex: index,
                    label: speakerLabel(for: index),
                    startTime: segment.startTime,
                    endTime: segment.endTime
                ))
            }
        }

        let diarizationUpdate = DiarizationUpdate(
            dominantSpeakerIndex: dominant,
            dominantSpeakerLabel: speakerLabel(for: dominant),
            newFinalizedSegments: newSegments
        )

        onUpdate?(diarizationUpdate)
        currentDominantSpeaker = dominant
    }

    private func publishFinalUpdate(timeline: DiarizerTimeline) {
        var allSegments: [SpeakerSegmentInfo] = []
        for (index, speaker) in timeline.speakers {
            for segment in speaker.finalizedSegments {
                allSegments.append(SpeakerSegmentInfo(
                    speakerIndex: index,
                    label: speakerLabel(for: index),
                    startTime: segment.startTime,
                    endTime: segment.endTime
                ))
            }
        }

        let finalUpdate = DiarizationUpdate(
            dominantSpeakerIndex: currentDominantSpeaker,
            dominantSpeakerLabel: speakerLabel(for: currentDominantSpeaker),
            newFinalizedSegments: allSegments
        )

        onUpdate?(finalUpdate)
    }

    /// Identifie le locuteur dont l'activité vocale est la plus forte en ce moment.
    private func dominantSpeakerIndex(in timeline: DiarizerTimeline) -> Int {
        var maxDuration: TimeInterval = 0
        var dominant = -1

        for (index, speaker) in timeline.speakers {
            // On regarde les segments tentatives (les plus récents) pour réactivité
            let tentativeDuration = speaker.tentativeSegments
                .map(\.duration)
                .reduce(0, +)

            if tentativeDuration > maxDuration {
                maxDuration = tentativeDuration
                dominant = index
            }
        }

        // Fallback sur les segments finalisés si aucun tentative
        if dominant == -1 {
            for (index, speaker) in timeline.speakers {
                let finalDuration = speaker.finalizedSegments.last.map(\.duration) ?? 0
                if finalDuration > maxDuration {
                    maxDuration = finalDuration
                    dominant = index
                }
            }
        }

        return dominant
    }

    private func speakerLabel(for index: Int) -> String {
        guard index >= 0 else { return "Silence" }
        return "Locuteur \(index + 1)"
    }
}

// MARK: - DiarizationError

enum DiarizationError: Error, LocalizedError {
    case notInitialized
    case processingFailed(String)

    var errorDescription: String? {
        switch self {
        case .notInitialized:
            return "DiarizationService non initialisé. Appelez initialize() d'abord."
        case .processingFailed(let detail):
            return "Erreur de diarisation : \(detail)"
        }
    }
}
