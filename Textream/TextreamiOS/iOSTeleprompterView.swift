//
//  iOSTeleprompterView.swift
//  TextreamiOS
//

import SwiftUI
import Combine

struct iOSTeleprompterView: View {
    @Environment(iOSTextreamService.self) private var service

    private var settings: NotchSettings { service.settings }
    private var words: [String] { service.words }
    private var totalCharCount: Int { service.totalCharCount }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch settings.listeningMode {
            case .classic, .silencePaused:
                simplePrompterView
            case .wordTracking:
                wordTrackingView
            }
        }
        .overlay(alignment: .topTrailing) {
            if settings.showElapsedTime {
                ElapsedTimeView(fontSize: 20)
                    .padding(.top, 12)
                    .padding(.trailing, 20)
            }
        }
        .overlay(alignment: .topLeading) {
            Button {
                service.stopReading()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .padding(.top, 12)
            .padding(.leading, 20)
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    // MARK: - Classic / Voice-Activated: Simple pixel-rate scroll

    private var isScrollActive: Bool {
        switch settings.listeningMode {
        case .classic:
            return true
        case .silencePaused:
            return service.speechRecognizer.isListening && service.speechRecognizer.isSpeaking
        case .wordTracking:
            return false
        }
    }

    // Convert speed setting (words/sec) to pixels/sec based on font size
    private var pixelsPerSecond: CGFloat {
        CGFloat(settings.scrollSpeed) * teleprompterFontSize * 0.6
    }

    private var teleprompterFontSize: CGFloat {
        switch settings.fontSizePreset {
        case .xs: return 28
        case .sm: return 36
        case .lg: return 48
        case .xl: return 64
        }
    }

    private var teleprompterFont: UIFont {
        settings.fontFamilyPreset.font(size: teleprompterFontSize, weight: .semibold)
    }

    private var simplePrompterView: some View {
        VStack(spacing: 0) {
            SimpleAutoScrollView(
                text: service.currentText,
                font: teleprompterFont,
                textColor: settings.fontColorPreset.color,
                pixelsPerSecond: pixelsPerSecond,
                isActive: isScrollActive
            )

            // Minimal bottom bar for Classic/Voice-Activated
            SimpleBottomBar(
                speechRecognizer: service.speechRecognizer,
                listeningMode: settings.listeningMode
            )
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
    }

    // MARK: - Word Tracking: existing SpeechScrollView

    @State private var timerWordProgress: Double = 0
    @State private var isUserScrolling: Bool = false

    private var wordTrackingCharCount: Int {
        service.speechRecognizer.recognizedCharCount
    }

    private var wordTrackingView: some View {
        GeometryReader { geo in
            let hPad = max(20, geo.size.width * 0.06)

            VStack(spacing: 0) {
                Spacer().frame(height: 50)

                SpeechScrollView(
                    words: words,
                    highlightedCharCount: wordTrackingCharCount,
                    font: teleprompterFont,
                    highlightColor: settings.fontColorPreset.color,
                    cueColor: settings.cueColorPreset.color,
                    cueUnreadOpacity: settings.cueBrightness.unreadOpacity,
                    cueReadOpacity: settings.cueBrightness.readOpacity,
                    onWordTap: { charOffset in
                        service.speechRecognizer.jumpTo(charOffset: charOffset)
                    },
                    smoothScroll: false,
                    isListening: service.speechRecognizer.isListening
                )
                .padding(.horizontal, hPad)

                Spacer().frame(height: 12)

                TeleprompterBottomBar(
                    speechRecognizer: service.speechRecognizer,
                    effectiveCharCount: wordTrackingCharCount,
                    totalCharCount: totalCharCount,
                    listeningMode: .wordTracking
                )
                .padding(.horizontal, hPad)
                .padding(.bottom, 30)
            }
        }
        .animation(.easeInOut(duration: 0.5), value: wordTrackingCharCount >= totalCharCount)
        .onChange(of: wordTrackingCharCount >= totalCharCount) { _, done in
            if done {
                service.speechRecognizer.stop()
            }
        }
    }
}

// MARK: - Simple bottom bar for Classic/Voice-Activated

private struct SimpleBottomBar: View {
    @Bindable var speechRecognizer: SpeechRecognizer
    let listeningMode: ListeningMode

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if listeningMode == .silencePaused {
                // Show audio waveform for voice-activated
                AudioWaveformProgressView(
                    levels: speechRecognizer.audioLevels,
                    progress: 0
                )
                .frame(width: 140, height: 24)

                Spacer()

                Button {
                    if speechRecognizer.isListening {
                        speechRecognizer.stop()
                    } else {
                        speechRecognizer.resume()
                    }
                } label: {
                    Image(systemName: speechRecognizer.isListening ? "mic.fill" : "mic.slash.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(speechRecognizer.isListening ? .yellow.opacity(0.8) : .white.opacity(0.4))
                        .frame(width: 36, height: 36)
                        .background(.white.opacity(0.15))
                        .clipShape(Circle())
                }
            } else {
                Spacer()
            }
        }
        .frame(height: 36)
    }
}

// MARK: - Bottom bar for Word Tracking (reused from before)

private struct TeleprompterBottomBar: View {
    @Bindable var speechRecognizer: SpeechRecognizer
    let effectiveCharCount: Int
    let totalCharCount: Int
    let listeningMode: ListeningMode

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AudioWaveformProgressView(
                levels: speechRecognizer.audioLevels,
                progress: totalCharCount > 0
                    ? Double(effectiveCharCount) / Double(totalCharCount)
                    : 0
            )
            .frame(width: 180, height: 28)

            Text(speechRecognizer.lastSpokenText.split(separator: " ").suffix(5).joined(separator: " "))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                if speechRecognizer.isListening {
                    speechRecognizer.stop()
                } else {
                    speechRecognizer.resume()
                }
            } label: {
                Image(systemName: speechRecognizer.isListening ? "mic.fill" : "mic.slash.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(speechRecognizer.isListening ? .yellow.opacity(0.8) : .white.opacity(0.4))
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.15))
                    .clipShape(Circle())
            }
        }
    }
}
