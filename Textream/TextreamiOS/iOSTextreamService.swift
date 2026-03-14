//
//  iOSTextreamService.swift
//  TextreamiOS
//

import Foundation
import SwiftUI

@Observable
class iOSTextreamService {
    let settings = NotchSettings.shared
    let speechRecognizer = SpeechRecognizer()
    let browserServer = BrowserServer()
    let directorServer = DirectorServer()

    var isReading = false
    var words: [String] = []
    var totalCharCount: Int = 0
    var pages: [String] = [""]
    var currentPageIndex: Int = 0
    var currentText: String = ""

    var hasNextPage: Bool {
        for i in (currentPageIndex + 1)..<pages.count {
            if !pages[i].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
        }
        return false
    }

    init() {
        wireDirectorCallbacks()
        startServers()
    }

    // MARK: - Server Management

    func startServers() {
        directorServer.start()
        browserServer.start()
    }

    func stopServers() {
        directorServer.stop()
        browserServer.stop()
    }

    // MARK: - Reading

    func startReading(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        currentText = trimmed
        words = splitTextIntoWords(trimmed)
        totalCharCount = words.joined(separator: " ").count

        // Only start speech recognizer for modes that need the microphone
        switch settings.listeningMode {
        case .wordTracking, .silencePaused:
            speechRecognizer.start(with: trimmed)
        case .classic:
            break // Classic mode doesn't need the mic
        }
        isReading = true

        directorServer.showContent(
            speechRecognizer: speechRecognizer,
            words: words,
            totalCharCount: totalCharCount
        )

        if browserServer.isRunning {
            browserServer.showContent(
                speechRecognizer: speechRecognizer,
                words: words,
                totalCharCount: totalCharCount,
                hasNextPage: hasNextPage
            )
        }
    }

    func stopReading() {
        if speechRecognizer.isListening {
            speechRecognizer.forceStop()
        }
        isReading = false
        directorServer.hideContent()
        browserServer.hideContent()
    }

    func advanceToNextPage() {
        var nextIndex = currentPageIndex + 1
        while nextIndex < pages.count {
            let text = pages[nextIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { break }
            nextIndex += 1
        }
        guard nextIndex < pages.count else { return }

        speechRecognizer.stop()
        currentPageIndex = nextIndex

        let trimmed = pages[currentPageIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        currentText = trimmed
        words = splitTextIntoWords(trimmed)
        totalCharCount = words.joined(separator: " ").count

        directorServer.updateContent(words: words, totalCharCount: totalCharCount)
        if browserServer.isRunning {
            browserServer.updateContent(words: words, totalCharCount: totalCharCount, hasNextPage: hasNextPage)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            self.speechRecognizer.start(with: self.currentText)
        }
    }

    // MARK: - Director Callbacks

    private func wireDirectorCallbacks() {
        directorServer.onSetText = { [weak self] text in
            Task { @MainActor in
                self?.setTextFromDirector(text)
            }
        }
        directorServer.onUpdateText = { [weak self] text, readCharCount in
            Task { @MainActor in
                self?.updateTextFromDirector(text, readCharCount: readCharCount)
            }
        }
        directorServer.onStop = { [weak self] in
            Task { @MainActor in
                self?.stopReading()
            }
        }
    }

    func setTextFromDirector(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        pages = [trimmed]
        currentPageIndex = 0
        startReading(text: trimmed)
    }

    func updateTextFromDirector(_ text: String, readCharCount: Int) {
        guard isReading else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        pages = [trimmed]
        currentText = trimmed
        words = splitTextIntoWords(trimmed)
        totalCharCount = words.joined(separator: " ").count

        let preservedCharCount = speechRecognizer.recognizedCharCount
        speechRecognizer.updateText(trimmed, preservingCharCount: preservedCharCount)

        directorServer.updateContent(words: words, totalCharCount: totalCharCount)
        if browserServer.isRunning {
            browserServer.updateContent(words: words, totalCharCount: totalCharCount, hasNextPage: false)
        }
    }

    // MARK: - URL Handling

    func handleURL(_ url: URL) {
        guard url.scheme == "textream" else { return }

        if url.host == "read" || url.path == "/read" {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let textParam = components.queryItems?.first(where: { $0.name == "text" })?.value {
                startReading(text: textParam)
            }
        }
    }

    // MARK: - File Operations

    func loadTextreamFile(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let loadedPages = try JSONDecoder().decode([String].self, from: data)
            guard !loadedPages.isEmpty else { return }
            pages = loadedPages
            currentPageIndex = 0
        } catch {
            // Silently fail on iOS
        }
    }

    func importPresentation(from url: URL) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let notes = try PresentationNotesExtractor.extractNotes(from: url)
                DispatchQueue.main.async {
                    self?.pages = notes
                    self?.currentPageIndex = 0
                }
            } catch {
                // Silently fail on iOS
            }
        }
    }
}
