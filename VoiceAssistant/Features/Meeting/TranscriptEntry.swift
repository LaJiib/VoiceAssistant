import Foundation
import SwiftUI

// MARK: - TranscriptEntry

/// Une entrée dans la transcription de réunion, associée à un locuteur.
struct TranscriptEntry: Identifiable {
    let id: UUID
    let speakerIndex: Int
    let speakerLabel: String

    /// Texte transcrit. Peut être mis à jour tant que `isFinalized == false`.
    var text: String

    let startTime: TimeInterval

    /// `true` une fois que le segment ASR est confirmé (plus de modifications attendues).
    var isFinalized: Bool

    // MARK: - Init

    init(
        id: UUID = UUID(),
        speakerIndex: Int,
        speakerLabel: String,
        text: String,
        startTime: TimeInterval,
        isFinalized: Bool = false
    ) {
        self.id = id
        self.speakerIndex = speakerIndex
        self.speakerLabel = speakerLabel
        self.text = text
        self.startTime = startTime
        self.isFinalized = isFinalized
    }

    // MARK: - Computed

    var formattedTime: String {
        let minutes = Int(startTime) / 60
        let seconds = Int(startTime) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// Couleur associée au locuteur — cohérente sur toute la timeline.
    var speakerColor: Color {
        TranscriptEntry.colorForSpeaker(speakerIndex)
    }

    static func colorForSpeaker(_ index: Int) -> Color {
        let colors: [Color] = [
            .blue, .green, .orange, .purple,
            .red, .cyan, .yellow, .pink,
            .indigo, .mint
        ]
        guard index >= 0 else { return .gray }
        return colors[index % colors.count]
    }
}

// MARK: - MeetingTranscript

/// Modèle de données de la transcription complète d'une réunion.
struct MeetingTranscript {
    var entries: [TranscriptEntry] = []
    let startDate: Date = Date()

    // MARK: - Mutations

    mutating func addEntry(_ entry: TranscriptEntry) {
        entries.append(entry)
    }

    mutating func updateLastEntry(for speakerIndex: Int, appendingText text: String) {
        guard
            let lastIdx = entries.indices.last(where: { entries[$0].speakerIndex == speakerIndex }),
            !entries[lastIdx].isFinalized
        else {
            return
        }
        entries[lastIdx].text += " " + text
    }

    mutating func finalizeLastEntry(for speakerIndex: Int) {
        guard let lastIdx = entries.indices.last(where: { entries[$0].speakerIndex == speakerIndex }) else {
            return
        }
        entries[lastIdx].isFinalized = true
    }

    // MARK: - Queries

    var speakers: [Int] {
        Array(Set(entries.map(\.speakerIndex))).sorted()
    }

    func entries(for speakerIndex: Int) -> [TranscriptEntry] {
        entries.filter { $0.speakerIndex == speakerIndex }
    }

    /// Export texte brut pour envoi au backend.
    func asPlainText() -> String {
        entries.map { "[\($0.speakerLabel)] \($0.text)" }.joined(separator: "\n")
    }

    /// Export pour `BackendCommunicator.requestMeetingSummary`.
    func asMeetingTranscriptChunks() -> [MeetingTranscriptChunk] {
        entries.map { entry in
            MeetingTranscriptChunk(
                speakerIndex: entry.speakerIndex,
                speakerLabel: entry.speakerLabel,
                text: entry.text,
                startTime: entry.startTime,
                endTime: entry.startTime // endTime sera affiné plus tard
            )
        }
    }
}
