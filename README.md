<p align="center">
  <img src="Textream/Textream/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="128" height="128" alt="Textream icon">
</p>

<h1 align="center">Textream iOS</h1>

<p align="center">
  <strong>Turn your iPhone or iPad into a professional teleprompter, controlled from your Mac.</strong>
</p>

<p align="center">
  <a href="#features">Features</a> &middot; <a href="#how-it-works">How It Works</a> &middot; <a href="#getting-started">Getting Started</a> &middot; <a href="#director-mode">Director Mode</a> &middot; <a href="#building">Building</a>
</p>

---

## What is Textream iOS?

Textream iOS is a companion teleprompter app for iPhone and iPad. Place your phone on a stand, type your script on your Mac's browser, hit Go, and read from the smooth-scrolling teleprompter display. Perfect for video recording, live streaming, presentations, and public speaking.

This is the **iOS target** added to the [Textream](https://github.com/f/textream) macOS teleprompter project. The macOS app remains fully functional — this adds a separate iOS app that shares core infrastructure.

## Features

### Three Scrolling Modes

| Mode | How It Works | Mic Required |
|------|-------------|:---:|
| **Classic** | Constant-speed smooth auto-scroll. Just read along. | No |
| **Voice-Activated** | Scrolls while you speak, pauses on silence. | Yes |
| **Word Tracking** | Highlights each word as you say it using speech recognition. | Yes |

### Director Mode (Remote Control)

Control the teleprompter from any browser on your local network:

1. Open the URL shown on the iPhone (e.g., `http://192.168.1.5:7575`)
2. Type or paste your script in the Director panel
3. Click **Go** — the script starts scrolling on the iPhone

The Director panel includes:
- **Live text editor** with read/unread boundary tracking
- **Typography settings** (font size, line height, paragraph spacing, text color)
- **Connection status** indicator and progress percentage
- **Text persistence** across page reloads via localStorage

### Teleprompter Display

- **Fullscreen black background** with large, clear text
- **Smooth 120fps scrolling** via CADisplayLink (ProMotion support)
- **Tap to seek** — tap any point to jump there, scrolling continues
- **Swipe to scroll** — manual pan gesture, auto-scroll resumes on release
- **Fade masks** at top and bottom edges
- **Screen always on** during reading
- **Status bar hidden** for distraction-free display

### Multi-Language Support

- Full **Bengali (বাংলা)** support including complex conjuncts (যুক্তাক্ষর)
- Proper rendering via UITextView with TextKit 1
- Works with any language supported by iOS speech recognition
- All Apple system languages for the teleprompter display

### Settings

- **Font size**: XS / SM / LG / XL (28–64pt on teleprompter)
- **Font family**: Sans / Serif / Mono / Dyslexia (OpenDyslexic)
- **Text color**: White, Yellow, Green, Blue, Pink, Orange
- **Cue color & brightness** for annotation text
- **Scroll speed**: 0.5–10 words/sec
- **Speech locale**: All iOS-supported languages
- **Listening mode**: Classic / Voice-Activated / Word Tracking

## How It Works

```
┌─────────────────────┐         ┌──────────────────────┐
│   Mac Browser        │         │   iPhone/iPad         │
│   (Director Panel)   │         │   (Teleprompter)      │
│                      │  HTTP   │                       │
│   Type script ──────────────→  DirectorServer :7575   │
│                      │         │   Returns director.html│
│                      │   WS    │                       │
│   Go / Stop  ──────────────→  DirectorServer :7576   │
│                      │         │   setText / stop       │
│                      │         │                       │
│   Progress ←────────────────  Broadcasts state 10/sec │
│   Waveform           │         │                       │
│   Connection status   │         │   ┌─────────────────┐ │
│                      │         │   │ Teleprompter UI  │ │
│                      │         │   │ UITextView       │ │
│                      │         │   │ CADisplayLink    │ │
│                      │         │   │ 120fps smooth    │ │
│                      │         │   └─────────────────┘ │
└─────────────────────┘         └──────────────────────┘
```

## Getting Started

### Prerequisites

- **Xcode 16+** (tested with Xcode 26.2)
- **iPhone or iPad** running iOS 17.0+ (or iOS Simulator)
- Mac and iPhone on the **same Wi-Fi network** (for Director Mode)

### Quick Start

1. Open `Textream.xcodeproj` in Xcode
2. Select the **TextreamiOS** scheme
3. Choose your iPhone/iPad or a simulator
4. Build and run (⌘R)
5. The app shows a QR code and URL for Director Mode
6. Open that URL on your Mac's browser
7. Type your script, click **Go**

### Standalone Mode

You can also use the app without Director Mode:
1. Tap **Enter Text** on the home screen
2. Type or paste your script
3. Tap **Play**

## Director Mode

### Director Panel Features

The web-based Director panel served at `http://<iPhone-IP>:7575` provides:

- **Rich text editor** — contenteditable div with live editing during reading
- **Typography controls** — gear icon opens a settings panel with:
  - Font size slider (12–28px)
  - Line height slider (1.2–2.6)
  - Paragraph spacing slider (0–24px)
  - Text color picker (6 eye-friendly presets)
- **WebSocket authentication** — token-based security for each session
- **Auto-reconnection** — reconnects automatically if connection drops
- **Text persistence** — script saved to localStorage, survives page reloads

### Security

- Each server start generates a unique 32-byte authentication token
- Token is embedded in the served HTML and required for WebSocket commands
- Unauthenticated connections are auto-disconnected after 5 seconds
- Maximum 5 concurrent connections

## Building

### Project Structure

```
Textream/
  Textream.xcodeproj       ← Both macOS and iOS targets
  Textream/                ← macOS app sources
  TextreamiOS/             ← iOS-specific sources
    TextreamiOSApp.swift
    iOSContentView.swift
    iOSTeleprompterView.swift
    iOSSettingsView.swift
    iOSTextreamService.swift
    iOSHighlightingTextEditor.swift
    iOSSimpleScrollView.swift
    TextreamiOS.entitlements
  TextreamiOS-Info.plist
  Shared/
    PlatformTypes.swift    ← NSFont/UIFont bridge
```

### Shared Files (both targets)

These files compile for both macOS and iOS with `#if os()` guards:

- `NotchSettings.swift` — Settings with UserDefaults persistence
- `SpeechRecognizer.swift` — Speech-to-text with fuzzy matching
- `DictationManager.swift` — Dictation capture
- `MarqueeTextView.swift` — Word flow layout and scroll views
- `BrowserServer.swift` — Remote teleprompter viewer (HTTP + WebSocket)
- `DirectorServer.swift` — Director control panel (HTTP + WebSocket)
- `PresentationNotesExtractor.swift` — PPTX import (macOS only)

### Build Both Targets

```bash
# iOS
xcodebuild -scheme TextreamiOS -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build

# macOS
xcodebuild -scheme Textream -configuration Release build
```

## Requirements

- iOS 17.0+ (iPhone and iPad)
- macOS 15.7+ (for the macOS target)
- Microphone permission (Voice-Activated and Word Tracking modes)
- Speech Recognition permission (Word Tracking mode)
- Local Network permission (Director Mode)

## Credits

- **Original macOS app**: [Textream](https://github.com/f/textream) by [Fatih Kadir Akin](https://github.com/f)
- **iOS companion app**: Added by [Amin Shamim](https://github.com/aminshamim)
- **Font**: [OpenDyslexic](https://opendyslexic.org/) by Abbie Gonzalez

## License

MIT
