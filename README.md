<div align="center">

<img src="docs/assets/logo.png" alt="EchoSpool Logo" width="112" height="112" />

# EchoSpool

**ShadowPlay for Mac audio — per-app rolling RAM buffers with instant local transcription & speaker labels.**

[![macOS 14.2+](https://img.shields.io/badge/macOS-14.2%2B-0f172a?style=flat-square&logo=apple&logoColor=white)](https://github.com/MelikhanKundakci/EchoSpool)
[![Swift](https://img.shields.io/badge/Swift-5.10-f05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![Core ML](https://img.shields.io/badge/On--Device-Core%20ML%20%2B%20ANE-2dd4bf?style=flat-square)](https://github.com/argmaxinc/argmax-oss-swift)
[![Zero Disk Writes](https://img.shields.io/badge/Disk%20Recording-0%20Bytes-10b981?style=flat-square)](#ram-footprint--privacy-guarantee)
[![License: MPL-2.0](https://img.shields.io/badge/License-MPL--2.0-6366f1?style=flat-square)](LICENSE)
[![Latest Release](https://img.shields.io/github/v/release/MelikhanKundakci/EchoSpool?style=flat-square&color=38bdf8)](https://github.com/MelikhanKundakci/EchoSpool/releases)
[![Homebrew Cask](https://img.shields.io/badge/Homebrew-echospool-f59e0b?style=flat-square&logo=homebrew&logoColor=white)](#installation)

[Install via Homebrew](#installation) · [How It Works](#architecture-overview) · [Privacy & RAM Math](#ram-footprint--privacy-guarantee) · [Build from Source](#building-from-source)

</div>

---

## Instant Rewind Demo

> **Scenario:** A **Discord** call and a **YouTube** video in Safari are playing simultaneously. Press **`⌘⇧R`** — EchoSpool opens its floating Spotlight-style HUD with **separate per-app tabs**, instant **on-device WhisperKit transcription**, speaker labels (`You`, `Speaker A`, `Speaker B`), and an **inline waveform player**.

<div align="center">

<!-- HERO VIDEO SLOT: Drag-and-drop docs/assets/demo.mp4 directly here in GitHub's README editor for native inline video playback -->
<img src="docs/assets/demo.gif" alt="EchoSpool Instant Rewind Demo" width="900" />

*Recording & optimization instructions: see [`docs/MEDIA_GUIDE.md`](docs/MEDIA_GUIDE.md) and [`Scripts/optimize-media.sh`](Scripts/optimize-media.sh).*

</div>

---

## Visual Feature Gallery

| Floating Rewind HUD | Live Menu Bar Agent |
| :---: | :---: |
| <img src="docs/assets/screenshot-hud.png" alt="Floating Rewind HUD" width="440" /> | <img src="docs/assets/screenshot-menubar.png" alt="Menu Bar Popover" width="440" /> |
| *Floating Rewind HUD with per-app tabs & waveform replay* | *Menu bar popover with live per-app audio meters & RAM footprint* |

| Multi-Speaker Diarization | On-Device Models & Buffer Controls |
| :---: | :---: |
| <img src="docs/assets/screenshot-diarization.png" alt="Speaker Diarization" width="440" /> | <img src="docs/assets/screenshot-settings.png" alt="Settings and Model Manager" width="440" /> |
| *Multi-speaker transcript with "You" vs. call speaker separation* | *On-device Whisper model manager & buffer duration controls* |

---

## Why EchoSpool?

- **Per-App Core Audio Process Taps (No BlackHole / Virtual Drivers):** Uses native macOS 14.2+ `CATapDescription` + private Aggregate Devices (`AudioHardwareCreateProcessTap`) to isolate every active app into its own buffer. Automatically groups helper processes (Teams, Discord, Safari WebKit) under their parent app and excludes macOS system sounds (`systemsoundserverd`, `PowerChime`, `Mail`, notification chimes) plus ignored music apps like Spotify and Apple Music.
- **100% RAM-Only Privacy:** Continuous capture lives exclusively in fixed-capacity `16 kHz Mono Float32` circular RAM buffers. **Zero bytes are written to disk** unless you explicitly click *Export Audio Clip (.wav)*. Includes 1-click **Wipe RAM** plus automatic zero-fill wiping on app quit and macOS system sleep.
- **Instant 2-Minute Rewind & Local Neural Engine ASR:** Powered by **WhisperKit** (`argmax-oss-swift`) on Core ML with background **Live Rolling Transcript Caching** (so 2m rewinds only transcribe the final few seconds!), energy/VAD silence short-circuiting, word-level **SpeakerKit** multi-speaker diarization (`Speaker A`, `Speaker B`), and an optional synchronized `"You"` microphone buffer.
- **Automatic "Catch-Up" Recap for Calls:** Built-in zero-latency local catch-up summary (plus optional macOS `FoundationModels` or local OpenAI-compatible server like Ollama) automatically highlights what was just discussed and any direct question asked so you can answer immediately.

---

## RAM Footprint & Privacy Guarantee

All rolling buffers are stored internally as **16,000 Hz, Mono, 32-bit Float PCM** (`16,000 × 4 bytes = 64,000 B/s ≈ 3.66 MiB/min`).

| Buffer Duration | RAM per Active App | 4 Concurrent Apps | Disk Writes (Continuous) |
| :--- | :--- | :--- | :--- |
| `30s` | **1.8 MB** | ~7.3 MB | **0 B** |
| `60s` | **3.7 MB** | ~14.6 MB | **0 B** |
| `2m` *(Default)* | **7.3 MB** | ~29.3 MB | **0 B** |
| `5m` | **18.3 MB** | ~73.2 MB | **0 B** |
| `10m` | **36.6 MB** | ~146.5 MB | **0 B** |

> All RAM buffers are zero-filled with `memset_s` / volatile scrub loops on **Wipe Buffers Now**, **App Quit**, and **macOS System Sleep**.

---

## Installation

### Homebrew Cask (Recommended)

```bash
brew tap MelikhanKundakci/tap
brew install --cask echospool
xattr -cr /Applications/EchoSpool.app
```

### Direct Download

1. Download the latest `EchoSpool-<version>.zip` from [**GitHub Releases**](https://github.com/MelikhanKundakci/EchoSpool/releases).
2. Unzip and drag `EchoSpool.app` into `/Applications`.
3. Because releases are currently **ad-hoc signed** (no Apple Developer account required), remove macOS's quarantine flag once before launching:

```bash
xattr -cr /Applications/EchoSpool.app
```

**Requirements:** macOS 14.2 (Sonoma) or later. Apple Silicon recommended for Neural Engine WhisperKit & SpeakerKit acceleration.

---

## Architecture Overview

EchoSpool enforces strict separation between real-time audio, core DSP/ML logic, and native macOS UI:

- **`CEchoSpoolRT` (C11 Static Library):** Lock-free single-producer, single-consumer (SPSC) atomic ring buffer (`<stdatomic.h>`) and `es_coreaudio_ioproc`. Guarantees **zero heap allocations, zero locks, zero Objective-C messaging, and zero Swift runtime calls** inside Core Audio's real-time IOProc thread.
- **`EchoSpoolCore` (Framework):**
  - `AudioProcessDiscovery` & `ProcessAudioTapEngine` (`CATapDescription` + private Aggregate Device + silent-zero permission watchdog)
  - `TapCoordinator` (Auto Per-App, Pinned Apps, Global System Mixdown, output device hot-swap, sleep/quit zero-wipe) & optional `MicCaptureEngine`
  - `AudioResampler` (`AVAudioConverter` → 16 kHz Mono Float32), `AudioRingBuffer`, `VADTrimmer`, `WAVExporter`
  - `EchoSpoolModelManager`, `WhisperKitEngine`, `SpeakerKitEngine`, `SpeakerTimelineMerger`, `RewindPipeline`, and `RecapEngine`
- **`EchoSpoolApp` (macOS Menu Bar Agent):** `LSUIElement` app with `NSStatusItem` template state icons, `NSPopover` live stream inspector, Carbon `RegisterEventHotKey` global shortcut (`⌘⇧R`), translucent non-activating `RewindHUDPanel` (`NSPanel`), in-memory `MiniWaveformPlayer`, and Settings / Model Manager.

---

## Permissions & Troubleshooting

- **System Audio Recording Only (`NSAudioCaptureUsageDescription`):** EchoSpool **does not require Screen Recording permission**. When macOS prompts for *"System Audio Recording Only"*, click Allow.
- **Silent Audio / Amber Warning Banner:** Core Audio Process Taps silently deliver zeroed PCM samples if permission was denied. EchoSpool detects sustained zero frames while an app outputs audio and displays an amber banner with a 1-click button to **System Settings → Privacy & Security → Screen & System Audio Recording → System Audio Recording Only**.
- **Microphone (`NSMicrophoneUsageDescription`):** Requested *only* if you enable the optional `"You"` microphone buffer.

---

## Building from Source

Requires Xcode 16+ (or Swift 5.10+ toolchain), `xcodegen`, and macOS 14.2+ SDK:

```bash
brew install xcodegen
git clone https://github.com/MelikhanKundakci/EchoSpool.git
cd EchoSpool

# Regenerate icons & docs assets if desired
swift Scripts/generate-assets.swift

# Generate EchoSpool.xcodeproj and run unit tests
xcodegen generate
xcodebuild test -project EchoSpool.xcodeproj -scheme EchoSpool -destination 'platform=macOS'
```

---

## License

Licensed under the **Mozilla Public License 2.0 (`MPL-2.0`)**. See [`LICENSE`](LICENSE) for full details.
