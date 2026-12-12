# EchoSpool Media & Demo Capture Playbook

Use this guide to replace the placeholder cards in `docs/assets/` with crisp, real macOS screen captures before promoting EchoSpool publicly.

---

## 1. Recommended Environment Setup

- **Display Resolution:** Set macOS Display scaling to **1440×900** (or **1512×982** Retina) so UI text and HUD proportions stay crisp at 1080px–1280px width.
- **Appearance:** Dark Mode (matches the obsidian aesthetic of the README and social preview) or capture both light & dark variants.
- **Audio Test Setup (The Killer Scenario):**
  1. Open **Discord** (or a second browser/Zoom call) playing speech audio on the left half of the screen.
  2. Open **Safari / Chrome** playing a YouTube video on the right half of the screen.
  3. Enable **"You" Microphone Buffer** in EchoSpool Menu Bar if you want to show `You` vs `Speaker A` / `Speaker B` labels in the transcript.
  4. Make sure a WhisperKit model (e.g., `Small`) is already downloaded so rewind transcription completes in ~1 second.

---

## 2. 12-Second Hero Demo Video / GIF Storyboard

Record a **12-second** clip (`Cmd + Shift + 5` → *Record Selected Portion* at `1280×800` or `1440×900`, 30/60 fps, cursor visible, click highlights off):

| Time | Action | What the Viewer Sees |
| :--- | :--- | :--- |
| `0:00 – 0:03` | Play Discord call + YouTube video side-by-side | Click the EchoSpool menu bar icon briefly to show both **Discord** and **Safari** actively buffering in RAM with live level meters (`7.6 MB in RAM • 0 B on disk`). |
| `0:03 – 0:05` | Press `Cmd + Shift + R` | The translucent **Rewind HUD** floats cleanly over the active apps, auto-selecting Discord. |
| `0:05 – 0:08` | View transcript + switch tabs | Instant timestamped transcript with `You` / `Speaker A` badges appears; click the **Safari** tab to show isolated YouTube transcript! |
| `0:08 – 0:10` | Click `30s` lookback chip & press Play | Inline mini waveform animates & scrubs cleanly. |
| `0:10 – 0:12` | Click **Copy Markdown** | Toast confirms `"Copied Markdown transcript"`, then press `Esc`. |

### Convert Raw `.mov` to GitHub-Ready MP4 & GIF

```bash
./Scripts/optimize-media.sh ~/Desktop/EchoSpool-Demo.mov
```

This generates:
- `docs/assets/demo.gif` (15 fps, 1080px wide, 2-pass palettegen/paletteuse)
- `docs/assets/demo.mp4` (H.264, `yuv420p`, `+faststart`)

> **Pro Tip for GitHub README:** Open GitHub's web editor on `README.md`, drag `docs/assets/demo.mp4` directly into the `<!-- HERO VIDEO SLOT -->` comment to get GitHub's native inline `<video>` player!

---

## 3. Screenshot Shot List (`2×2` Feature Gallery)

Use `Cmd + Shift + 4` → `Space` (capture window with clean macOS shadow) or `Cmd + Shift + 5`, then save directly to these exact filenames:

| Target File | Window / State to Capture |
| :--- | :--- |
| `docs/assets/screenshot-hud.png` | Floating Rewind HUD open with 2+ app tabs (`Discord` \| `Safari` \| `You (Mic)`), lookback chips, mini waveform loaded, and transcript visible. |
| `docs/assets/screenshot-menubar.png` | Menu bar popover open with 2–3 actively buffering apps, live green/teal level bars, filled progress bars, and `X.X MB in RAM • 0 B on disk` header. |
| `docs/assets/screenshot-diarization.png` | Rewind HUD zoomed on a multi-speaker conversation showing color-coded `Speaker A`, `Speaker B`, and `You` badges alongside `-00:42` timestamps. |
| `docs/assets/screenshot-settings.png` | Settings window open on the **Models & ML** tab showing WhisperKit presets (`Tiny`, `Base`, `Small`, `Large-v3-Turbo`), disk size badges, and Diarization toggle. |
