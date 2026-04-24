import FluidAudio
import OSLog
import Foundation

private let logger = Logger(subsystem: "com.voiceinterface", category: "MeetingViewModel")

// MARK: - MeetingState

enum MeetingState {
    case idle
    case initializing   // Chargement du diariseur
    case recording      // Réunion en cours
    case paused
    case processing     // Post-traitement final
    case finished
    case error(String)
}

// MARK: - MeetingViewModel

/// ViewModel du Mode Réunion.
///
/// **Architecture audio** :
/// AudioCaptureEngine → chunks 16kHz Float32
///     ├─→ DiarizationService (LSEENDDiarizer, resample interne 16→8kHz)
///     └─→ AudioSegmentAccumulator → ASRService (par segment locuteur)
///
/// **Logique de segmentation** :
/// Le diariseur identifie le locuteur dominant en continu.
/// Quand le locuteur change (transition), le buffer accumulé pour l'ancien
/// locuteur est envoyé en ASR et le résultat est ajouté à la timeline.
@Observable
@MainActor
final class MeetingViewModel {

    // MARK: - Dependencies

    private let audioEngine: AudioCaptureEngine
    private let asrService: ASRService
    private let diarizationService: DiarizationService
    private let backend: any BackendCommunicator

    // MARK: - Observable state

    var state: MeetingState = .idle
    var transcript: MeetingTranscript = MeetingTranscript()
    var elapsedSeconds: TimeInterval = 0
    var currentSpeakerLabel: String = ""
    var meetingSummary: String? = nil
    var isFetchingSummary: Bool = false

    // MARK: - Private

    /// Buffer audio par locuteur — accumulé jusqu'à la transition
    private var speakerAudioBuffer: [Float] = []
    private var currentSpeakerIndex: Int = -1
    private var segmentStartTime: TimeInterval = 0
    private var sessionStartDate: Date = Date()

    /// Suivi des IDs de segments déjà traités (évite les doublons)
    private var processedSegmentIds: Set<String> = []

    private var isServicesReady = false
    private var clockTask: Task<Void, Never>?

    // MARK: - Init

    init(
        audioEngine: AudioCaptureEngine,
        modelManager: ModelManager,
        backend: any BackendCommunicator
    ) {
        self.audioEngine = audioEngine
        self.backend = backend

        guard let models = modelManager.asrModels else {
            fatalError("ModelManager doit être prêt avant d'instancier MeetingViewModel")
        }
        self.asrService = ASRService(models: models)
        self.diarizationService = DiarizationService()
    }

    // MARK: - Setup

    func setup() async {
        guard !isServicesReady else { return }
        state = .initializing

        do {
            // Initialisation parallèle ASR + Diarizer
            async let asrSetup: () = asrService.prepare()

            // LSEENDDiarizer — variant dihard3 : polyvalent pour environnements mixtes
            // Alternatives : .ami (salles de conf), .callhome (appels téléphoniques)
            async let diarSetup: () = diarizationService.initialize(variant: .dihard3)

            try await asrSetup
            try await diarSetup

            // Branchement du callback de mise à jour diarisation
            await diarizationService.setUpdateCallback { [weak self] update in
                Task { @MainActor [weak self] in
                    self?.handleDiarizationUpdate(update)
                }
            }

            isServicesReady = true
            state = .idle
            logger.info("MeetingViewModel prêt")

        } catch {
            state = .error("Initialisation échouée : \(error.localizedDescription)")
            logger.error("Échec setup MeetingViewModel : \(error.localizedDescription)")
        }
    }

    // MARK: - Recording control

    func startMeeting() {
        guard isServicesReady else { return }
        guard case .idle = state else { return }

        transcript = MeetingTranscript()
        speakerAudioBuffer.removeAll()
        currentSpeakerIndex = -1
        sessionStartDate = Date()
        elapsedSeconds = 0
        processedSegmentIds.removeAll()

        // Branchement audio
        audioEngine.onSamplesReceived = { [weak self] samples in
            Task { @MainActor [weak self] in
                self?.processIncomingAudio(samples)
            }
        }

        do {
            try audioEngine.startCapturing()
        } catch {
            state = .error(error.localizedDescription)
            return
        }

        startClock()
        state = .recording
        logger.info("Réunion démarrée")
    }

    func pauseMeeting() {
        guard case .recording = state else { return }
        audioEngine.stopCapturing()
        stopClock()
        state = .paused
        logger.info("Réunion mise en pause")
    }

    func resumeMeeting() {
        guard case .paused = state else { return }
        do {
            try audioEngine.startCapturing()
        } catch {
            state = .error(error.localizedDescription)
            return
        }
        startClock()
        state = .recording
    }

    func stopMeeting() {
        audioEngine.stopCapturing()
        audioEngine.onSamplesReceived = nil
        stopClock()
        state = .processing

        Task {
            await finalizeMeeting()
        }
    }

    // MARK: - Audio processing

    private func processIncomingAudio(_ samples: [Float]) {
        // Alimente le diariseur (LSEENDDiarizer gère le resampling 16kHz→8kHz)
        Task {
            do {
                try await diarizationService.processAudioChunk(samples)
            } catch {
                logger.warning("Erreur diarisation chunk : \(error.localizedDescription)")
            }
        }

        // Accumule le buffer audio pour l'ASR du locuteur courant
        speakerAudioBuffer.append(contentsOf: samples)

        // Flush automatique toutes les 8 secondes (évite des segments trop longs)
        let bufferDuration = Double(speakerAudioBuffer.count) / AudioCaptureEngine.targetSampleRate
        if bufferDuration >= 8.0 && currentSpeakerIndex >= 0 {
            flushCurrentSpeakerBuffer(isFinal: false)
        }
    }

    // MARK: - Diarization updates

    private func handleDiarizationUpdate(_ update: DiarizationUpdate) {
        let newSpeaker = update.dominantSpeakerIndex
        currentSpeakerLabel = update.dominantSpeakerLabel

        // Détection de transition de locuteur
        if newSpeaker != currentSpeakerIndex && newSpeaker >= 0 {
            if currentSpeakerIndex >= 0 && !speakerAudioBuffer.isEmpty {
                // Flush le buffer de l'ancien locuteur
                flushCurrentSpeakerBuffer(isFinal: true)
            }
            // Nouveau locuteur
            currentSpeakerIndex = newSpeaker
            segmentStartTime = elapsedSeconds
            logger.debug("Transition → \(update.dominantSpeakerLabel) à \(String(format: "%.1f", self.elapsedSeconds))s")
        }
    }

    // MARK: - ASR flush

    private func flushCurrentSpeakerBuffer(isFinal: Bool) {
        guard speakerAudioBuffer.count > 3200 else {  // < 200ms → trop court
            speakerAudioBuffer.removeAll()
            return
        }

        let bufferCopy = speakerAudioBuffer
        let speakerIdx = currentSpeakerIndex
        let startTime = segmentStartTime
        speakerAudioBuffer.removeAll(keepingCapacity: true)

        if isFinal {
            segmentStartTime = elapsedSeconds
        }

        Task {
            await transcribeBuffer(bufferCopy, speakerIndex: speakerIdx, startTime: startTime)
        }
    }

    private func transcribeBuffer(_ buffer: [Float], speakerIndex: Int, startTime: TimeInterval) async {
        do {
            let text = try await asrService.transcribeSegment(buffer, isFinalSegment: true)
            guard !text.isEmpty else { return }

            let entry = TranscriptEntry(
                speakerIndex: speakerIndex,
                speakerLabel: TranscriptEntry.colorForSpeaker(speakerIndex) != .gray
                    ? "Locuteur \(speakerIndex + 1)"
                    : "Inconnu",
                text: text,
                startTime: startTime,
                isFinalized: true
            )

            transcript.addEntry(entry)
            logger.debug("Transcription Locuteur \(speakerIndex + 1) : \"\(text)\"")

            // Envoi progressif au backend
            let chunk = MeetingTranscriptChunk(
                speakerIndex: speakerIndex,
                speakerLabel: entry.speakerLabel,
                text: text,
                startTime: startTime,
                endTime: elapsedSeconds
            )
            try? await backend.sendMeetingTranscriptChunk(chunk)

        } catch {
            logger.warning("Transcription segment échouée : \(error.localizedDescription)")
        }
    }

    // MARK: - Finalization

    private func finalizeMeeting() async {
        // Transcrit le dernier buffer
        if !speakerAudioBuffer.isEmpty && currentSpeakerIndex >= 0 {
            await transcribeBuffer(speakerAudioBuffer, speakerIndex: currentSpeakerIndex, startTime: segmentStartTime)
            speakerAudioBuffer.removeAll()
        }

        // Finalise le diariseur
        Task {
            try? await diarizationService.finalizeSession()
        }

        state = .finished
        logger.info("Réunion finalisée — \(self.transcript.entries.count) segments")
    }

    // MARK: - Summary (backend)

    func requestSummary() {
        guard case .finished = state else { return }
        isFetchingSummary = true

        Task {
            do {
                let summary = try await backend.requestMeetingSummary(
                    transcript: transcript.asMeetingTranscriptChunks()
                )
                meetingSummary = summary
            } catch BackendError.notConnected {
                meetingSummary = nil
                logger.info("Backend non connecté — compte-rendu non disponible")
            } catch {
                logger.error("Erreur compte-rendu : \(error.localizedDescription)")
            }
            isFetchingSummary = false
        }
    }

    // MARK: - Clock

    private func startClock() {
        clockTask = Task { @MainActor in
            let start = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                elapsedSeconds = Date().timeIntervalSince(start)
            }
        }
    }

    private func stopClock() {
        clockTask?.cancel()
        clockTask = nil
    }
}

// MARK: - DiarizationService extension for callback

extension DiarizationService {
    func setUpdateCallback(_ callback: @escaping (DiarizationUpdate) -> Void) {
        self.onUpdate = callback
    }
}
