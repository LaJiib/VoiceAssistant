import AVFoundation
import OSLog

private let logger = Logger(subsystem: "com.voiceinterface", category: "AudioCaptureEngine")

// MARK: - Errors

enum AudioCaptureError: Error, LocalizedError {
    case microphonePermissionDenied
    case converterCreationFailed
    case engineStartFailed(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "L'accès au microphone a été refusé."
        case .converterCreationFailed:
            return "Impossible de créer le convertisseur audio vers 16kHz mono."
        case .engineStartFailed(let err):
            return "Échec du démarrage du moteur audio : \(err.localizedDescription)"
        }
    }
}

// MARK: - AudioCaptureEngine

/// Capture audio depuis le microphone et livre des échantillons 16kHz mono Float32.
///
/// Format de sortie : 16000 Hz, mono, Float32, non-entrelacé.
/// Ce format est le format universel attendu par FluidAudio (ASR, VAD, Diarisation).
///
/// Usage :
/// ```swift
/// let engine = AudioCaptureEngine()
/// try await engine.requestPermission()
/// engine.onSamplesReceived = { samples in ... }
/// try engine.startCapturing()
/// engine.stopCapturing()
/// ```
final class AudioCaptureEngine {

    // MARK: - Constants

    /// Fréquence d'échantillonnage cible pour FluidAudio.
    static let targetSampleRate: Double = 16_000

    /// LSEENDDiarizer accepte `sourceSampleRate: 16000` et resample en interne à 8kHz.
    /// Un seul tap suffit pour alimenter ASR (16kHz) ET le diariseur.

    // MARK: - Public interface

    /// Appelé sur le thread audio interne d'AVAudioEngine.
    /// ⚠️ Ne pas mettre à jour l'UI directement ici — dispatcher via Task ou DispatchQueue.main.
    var onSamplesReceived: (([Float]) -> Void)?

    // MARK: - Private state

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var isCapturing = false

    // MARK: - Permission

    func requestPermission() async throws {
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else {
            throw AudioCaptureError.microphonePermissionDenied
        }
    }

    // MARK: - Lifecycle

    func startCapturing() throws {
        guard !isCapturing else { return }

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        // Format cible : 16kHz, mono, Float32 non-entrelacé
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioCaptureError.converterCreationFailed
        }

        guard let conv = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioCaptureError.converterCreationFailed
        }
        self.converter = conv

        // Taille du buffer : ~256ms à la fréquence native du hardware
        let tapBufferSize = AVAudioFrameCount(inputFormat.sampleRate * 0.256)

        inputNode.installTap(
            onBus: 0,
            bufferSize: tapBufferSize,
            format: inputFormat
        ) { [weak self] inputBuffer, _ in
            self?.processBuffer(inputBuffer, with: conv, targetFormat: targetFormat)
        }

        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw AudioCaptureError.engineStartFailed(underlying: error)
        }

        isCapturing = true
        logger.info("Capture audio démarrée — format hw: \(inputFormat.sampleRate)Hz → cible: 16kHz mono Float32")
    }

    func stopCapturing() {
        guard isCapturing else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        converter = nil
        isCapturing = false
        logger.info("Capture audio arrêtée")
    }

    // MARK: - Private conversion

    private func processBuffer(
        _ inputBuffer: AVAudioPCMBuffer,
        with converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) {
        // Calcul du nombre de frames après conversion (ratio fréquences)
        let ratio = targetFormat.sampleRate / inputBuffer.format.sampleRate
        let outputFrameCapacity = AVAudioFrameCount(
            ceil(Double(inputBuffer.frameLength) * ratio)
        ) + 1  // +1 pour absorber les arrondis de conversion

        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: outputFrameCapacity
        ) else {
            logger.error("Impossible d'allouer le buffer de sortie")
            return
        }

        var conversionError: NSError?
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            outStatus.pointee = .haveData
            return inputBuffer
        }

        let status = converter.convert(to: outputBuffer, error: &conversionError, withInputFrom: inputBlock)

        guard status != .error, conversionError == nil else {
            logger.warning("Erreur de conversion audio : \(conversionError?.localizedDescription ?? "inconnue")")
            return
        }

        guard
            let channelData = outputBuffer.floatChannelData,
            outputBuffer.frameLength > 0
        else { return }

        let samples = Array(UnsafeBufferPointer(
            start: channelData[0],
            count: Int(outputBuffer.frameLength)
        ))

        onSamplesReceived?(samples)
    }
}
