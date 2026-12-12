# Changelog

All notable changes to **EchoSpool** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-12-12

### Added
- **Per-App Core Audio Process Taps** (`CATapDescription` + private Aggregate Devices) supporting Auto Per-App, Pinned Apps Only, and Global System Mixdown modes without virtual audio drivers.
- **Real-Time Safe Audio Path (`CEchoSpoolRT`)**: C11 lock-free SPSC ring buffer inside `es_coreaudio_ioproc` with zero heap allocations, locks, or Swift/ObjC calls on the audio thread.
- **RAM-Only 16 kHz Mono Float32 Ring Buffers** with configurable retention (`30s`–`10m`), non-destructive snapshotting, live RMS/speech meters, 1-click **Wipe RAM**, and automatic zero-fill wiping on app quit and macOS sleep.
- **Silent-Zero Permission Detection** alerting users with a 1-click System Settings link when *System Audio Recording Only* is disabled.
- **Optional Synchronized Microphone Buffer** (`"You"`) merged chronologically with remote app speech.
- **On-Device ML Pipeline**: WhisperKit Core ML transcription (`Tiny`, `Base`, `Small`, `Large-v3-Turbo`), energy/VAD silence trimming, optional Core ML SpeakerKit multi-speaker diarization, and optional off-by-default 2-sentence Quick Recap (macOS `FoundationModels` or local OpenAI-compatible server).
- **Menu Bar Agent & Floating Rewind HUD (`⌘⇧R`)**: Translucent Spotlight-style `NSPanel` with per-app stream tabs, lookback chips, inline waveform player/scrubber, transcript search, Copy Text/Markdown, and explicit `.wav` export.
- **Packaging & CI/CD**: XcodeGen project specification, release packaging scripts, Homebrew Cask template, and GitHub Actions workflows.
