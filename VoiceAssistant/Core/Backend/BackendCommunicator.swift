import Foundation

// MARK: - Types de données partagées

/// Résultat d'une utterance complète envoyée au backend.
struct AssistantQuery {
    let text: String
    let timestamp: Date
    let languageCode: String  // ex: "fr-FR"
}

/// Entrée de transcription d'une réunion avec attribution de locuteur.
struct MeetingTranscriptChunk {
    let speakerIndex: Int
    let speakerLabel: String  // ex: "Locuteur 1"
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval
}

/// Réponse brute du backend (placeholder — sera typée finement plus tard).
struct BackendResponse {
    let text: String
    let metadata: [String: String]
}

// MARK: - BackendCommunicator Protocol

/// Interface vers le backend LangGraph / MLX sur Mac Mini.
///
/// Implémentations attendues :
/// - `NoOpBackendCommunicator` : stub vide pour le développement UI (ci-dessous)
/// - `LocalNetworkBackendCommunicator` : WebSocket / HTTP vers Mac Mini (futur)
///
/// Les ViewModels dépendent UNIQUEMENT de ce protocole — jamais de l'implémentation.
protocol BackendCommunicator: Sendable {

    // MARK: Mode 1 — Assistant vocal

    /// Envoie une utterance finalisée et retourne la réponse du LLM.
    /// Pour l'instant : stub vide. Ne renvoie pas de fausse donnée.
    func sendAssistantQuery(_ query: AssistantQuery) async throws -> BackendResponse

    // MARK: Mode 2 — Réunion

    /// Envoie un chunk de transcription en continu pendant la réunion.
    /// Le backend peut l'utiliser pour construire un compte-rendu progressif.
    func sendMeetingTranscriptChunk(_ chunk: MeetingTranscriptChunk) async throws

    /// Déclenche la génération d'un compte-rendu complet de réunion.
    /// Retourne le texte du compte-rendu (Markdown ou JSON).
    func requestMeetingSummary(transcript: [MeetingTranscriptChunk]) async throws -> String

    // MARK: Lifecycle

    /// Vérifie si le backend est accessible.
    func checkConnectivity() async -> Bool
}

// MARK: - NoOpBackendCommunicator

/// Implémentation stub — ne génère AUCUNE fausse donnée.
/// Utilisée pendant le développement de l'interface.
struct NoOpBackendCommunicator: BackendCommunicator {

    func sendAssistantQuery(_ query: AssistantQuery) async throws -> BackendResponse {
        // TODO: Remplacer par un appel WebSocket/HTTP au Mac Mini (LangGraph)
        print("[Backend] Utterance reçue : \"\(query.text)\" — en attente de connexion backend")
        // On ne renvoie rien de significatif.
        // L'UI doit gérer l'état "pas de réponse" gracieusement.
        throw BackendError.notConnected
    }

    func sendMeetingTranscriptChunk(_ chunk: MeetingTranscriptChunk) async throws {
        // TODO: Streamer vers le backend en temps réel
        print("[Backend] Chunk réunion — \(chunk.speakerLabel) [\(String(format: "%.1f", chunk.startTime))s]: \(chunk.text)")
    }

    func requestMeetingSummary(transcript: [MeetingTranscriptChunk]) async throws -> String {
        // TODO: Appel API vers LangGraph pour synthèse
        print("[Backend] Demande de compte-rendu — \(transcript.count) segments")
        throw BackendError.notConnected
    }

    func checkConnectivity() async -> Bool {
        // TODO: Ping le Mac Mini
        return false
    }
}

// MARK: - BackendError

enum BackendError: Error, LocalizedError {
    case notConnected
    case timeout
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .notConnected:
            return "Backend non connecté. Vérifiez que le Mac Mini est accessible."
        case .timeout:
            return "Le backend n'a pas répondu dans les délais."
        case .invalidResponse(let detail):
            return "Réponse backend invalide : \(detail)"
        }
    }
}
