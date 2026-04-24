import FluidAudio
import OSLog

private let logger = Logger(subsystem: "com.voiceinterface", category: "ModelManager")

// MARK: - ModelLoadingState

enum ModelLoadingState: Equatable {
    case idle
    case loading(step: String)
    case ready
    case failed(String)

    static func == (lhs: ModelLoadingState, rhs: ModelLoadingState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle), (.ready, .ready): return true
        case (.loading(let a), .loading(let b)): return a == b
        case (.failed(let a), .failed(let b)): return a == b
        default: return false
        }
    }
}

// MARK: - ModelManager

/// Gère le téléchargement et le chargement des modèles FluidAudio.
///
/// Les modèles sont lourds (~700MB pour l'ASR v3, ~100MB pour LSEENDDiarizer).
/// Ce manager :
/// 1. Télécharge depuis HuggingFace au premier lancement (mis en cache ensuite)
/// 2. Expose les modèles chargés aux services qui en ont besoin
/// 3. Publie son état de chargement pour l'UI d'onboarding
///
/// Inject en `@Environment` depuis `VoiceInterfaceApp`.
@Observable
@MainActor
final class ModelManager {

    // MARK: - Published state

    var loadingState: ModelLoadingState = .idle

    // MARK: - Loaded models (nil jusqu'au chargement)

    /// Modèles ASR v3 — support 25 langues européennes dont le français.
    /// Référence partagée entre AssistantViewModel et MeetingViewModel.
    private(set) var asrModels: AsrModels?

    // MARK: - Init

    init() {}

    // MARK: - Public API

    var isReady: Bool {
        if case .ready = loadingState { return true }
        return false
    }

    /// Lance le chargement asynchrone de tous les modèles nécessaires.
    /// Idempotent — peut être appelé plusieurs fois sans effet si déjà chargé.
    func loadAllModels() async {
        guard case .idle = loadingState else { return }

        logger.info("Début du chargement des modèles FluidAudio")

        // ── Étape 1 : Modèles ASR v3 (multilingue, ~700MB) ──────────────────
        // FluidAudio gère le cache automatiquement dans ~/Library/Application Support/FluidAudio/
        // Le téléchargement n'a lieu qu'une seule fois.
        loadingState = .loading(step: "Chargement du modèle de transcription (v3)…")
        logger.info("Chargement AsrModels v3")

        do {
            // AsrModels.downloadAndLoad télécharge si absent, charge depuis le cache sinon.
            // version: .v3 → Parakeet TDT 0.6B v3 — supporte fr, de, es, it, pl, etc.
            let models = try await AsrModels.downloadAndLoad(version: .v3)
            self.asrModels = models
            logger.info("AsrModels v3 chargés avec succès")
        } catch {
            logger.error("Échec chargement ASR : \(error.localizedDescription)")
            loadingState = .failed("Modèle de transcription : \(error.localizedDescription)")
            return
        }

        // ── Étape 2 : Modèle LSEEND Diariseur ────────────────────────────────
        // Note : LSEENDDiarizer charge son propre modèle lors de l'initialisation.
        // On ne le précharge pas ici — il sera initialisé dans DiarizationService
        // à la demande, pour ne pas consommer de mémoire si le Mode Réunion n'est
        // jamais utilisé.
        loadingState = .loading(step: "Finalisation…")

        loadingState = .ready
        logger.info("Tous les modèles sont prêts")
    }

    /// Libère les modèles de la mémoire (utile si l'app passe en background prolongé).
    func unloadModels() {
        asrModels = nil
        loadingState = .idle
        logger.info("Modèles déchargés")
    }
}
