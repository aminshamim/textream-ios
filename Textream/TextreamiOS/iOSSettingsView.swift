//
//  iOSSettingsView.swift
//  TextreamiOS
//

import SwiftUI
import Speech

struct iOSSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    private let settings = NotchSettings.shared

    @State private var availableLocales: [(id: String, name: String)] = []

    var body: some View {
        NavigationStack {
            Form {
                // MARK: - Listening Mode
                Section("Listening Mode") {
                    Picker("Mode", selection: Binding(
                        get: { settings.listeningMode },
                        set: { settings.listeningMode = $0 }
                    )) {
                        ForEach(ListeningMode.allCases) { mode in
                            Label {
                                VStack(alignment: .leading) {
                                    Text(mode.label)
                                }
                            } icon: {
                                Image(systemName: mode.icon)
                            }
                            .tag(mode)
                        }
                    }
                    .pickerStyle(.inline)

                    Text(settings.listeningMode.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // MARK: - Speech
                Section("Speech Recognition") {
                    Picker("Language", selection: Binding(
                        get: { settings.speechLocale },
                        set: { settings.speechLocale = $0 }
                    )) {
                        ForEach(availableLocales, id: \.id) { locale in
                            Text(locale.name).tag(locale.id)
                        }
                    }
                }

                // MARK: - Appearance
                Section("Font") {
                    Picker("Size", selection: Binding(
                        get: { settings.fontSizePreset },
                        set: { settings.fontSizePreset = $0 }
                    )) {
                        ForEach(FontSizePreset.allCases) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Family", selection: Binding(
                        get: { settings.fontFamilyPreset },
                        set: { settings.fontFamilyPreset = $0 }
                    )) {
                        ForEach(FontFamilyPreset.allCases) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Text Color") {
                    Picker("Color", selection: Binding(
                        get: { settings.fontColorPreset },
                        set: { settings.fontColorPreset = $0 }
                    )) {
                        ForEach(FontColorPreset.allCases) { preset in
                            HStack {
                                Circle()
                                    .fill(preset.color)
                                    .frame(width: 16, height: 16)
                                Text(preset.label)
                            }
                            .tag(preset)
                        }
                    }
                    .pickerStyle(.inline)
                }

                Section("Cue / Annotations") {
                    Picker("Color", selection: Binding(
                        get: { settings.cueColorPreset },
                        set: { settings.cueColorPreset = $0 }
                    )) {
                        ForEach(FontColorPreset.allCases) { preset in
                            HStack {
                                Circle()
                                    .fill(preset.color)
                                    .frame(width: 16, height: 16)
                                Text(preset.label)
                            }
                            .tag(preset)
                        }
                    }
                    .pickerStyle(.inline)

                    Picker("Brightness", selection: Binding(
                        get: { settings.cueBrightness },
                        set: { settings.cueBrightness = $0 }
                    )) {
                        ForEach(CueBrightness.allCases) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // MARK: - Scroll Speed
                Section("Scroll Speed") {
                    HStack {
                        Text("Speed")
                        Spacer()
                        Text(String(format: "%.1f w/s", settings.scrollSpeed))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { settings.scrollSpeed },
                            set: { settings.scrollSpeed = $0 }
                        ),
                        in: 0.5...10,
                        step: 0.5
                    )
                }

                // MARK: - Display
                Section("Display") {
                    Toggle("Show Elapsed Time", isOn: Binding(
                        get: { settings.showElapsedTime },
                        set: { settings.showElapsedTime = $0 }
                    ))
                }

                // MARK: - Server Ports
                Section("Network") {
                    HStack {
                        Text("Director Port")
                        Spacer()
                        Text("\(settings.directorServerPort)")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Browser Port")
                        Spacer()
                        Text("\(settings.browserServerPort)")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                loadAvailableLocales()
            }
        }
        .preferredColorScheme(.dark)
    }

    private func loadAvailableLocales() {
        let supportedLocales = SFSpeechRecognizer.supportedLocales()
        availableLocales = supportedLocales.map { locale in
            let name = Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
            return (id: locale.identifier, name: name)
        }
        .sorted { $0.name < $1.name }

        // Fix saved locale if it doesn't match any supported locale
        // (e.g. "en_BD" from Locale.current vs "en-BD" from SFSpeechRecognizer)
        let current = settings.speechLocale
        if !availableLocales.contains(where: { $0.id == current }) {
            // Try replacing underscore with hyphen
            let normalized = current.replacingOccurrences(of: "_", with: "-")
            if availableLocales.contains(where: { $0.id == normalized }) {
                settings.speechLocale = normalized
            } else {
                // Fall back to first matching language, or en-US
                let lang = current.components(separatedBy: CharacterSet(charactersIn: "_-")).first ?? "en"
                if let match = availableLocales.first(where: { $0.id.hasPrefix(lang + "-") }) {
                    settings.speechLocale = match.id
                } else {
                    settings.speechLocale = "en-US"
                }
            }
        }
    }
}
