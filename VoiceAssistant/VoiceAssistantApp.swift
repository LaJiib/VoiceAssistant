//
//  VoiceAssistantApp.swift
//  VoiceAssistant
//
//  Created by JB SENET on 24/04/2026.
//

import SwiftUI

@main
struct VoiceAssistantApp: App {

    /// ModelManager est le seul singleton global.
    /// Il gère le cycle de vie des modèles FluidAudio (lourds, ~700MB).
    /// Injecté via @Environment pour être accessible depuis toute la hiérarchie de vues.
    @State private var modelManager = ModelManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(modelManager)
        }
    }
}
