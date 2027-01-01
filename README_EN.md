<div align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_mac_256.png" width="96" height="96" alt="EchoRead Icon" />
  <h1>EchoRead (阅声)</h1>
  <p><b>Open-source, 100% local-first, ad-free cross-platform e-book reader & built-in offline neural audiobook player</b></p>
  <p>Native apps for <b>macOS 14+</b> · <b>iOS / iPadOS 17+</b> · <b>Android 8+</b> · <b>Windows 10 & 11 (x64)</b> — your library and notes stay 100% on your own devices.</p>

  <p>
    <a href="README.md"><b>简体中文</b></a> · <b>English</b>
  </p>

  <p>
    <a href="https://github.com/mrj888/EchoRead/releases/latest">
      <img src="https://img.shields.io/github/v/release/mrj888/EchoRead?label=Release&color=6B7E5C" alt="Latest Release" />
    </a>
    <img src="https://img.shields.io/badge/Platform-macOS%20%7C%20iOS%20%7C%20iPadOS%20%7C%20Android%20%7C%20Windows-4A6C8C" alt="Platforms" />
    <img src="https://img.shields.io/badge/Formats-16%20Local%20Formats-AA8963" alt="16 Formats" />
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/License-MIT-7A8E93" alt="MIT License" />
    </a>
  </p>

  <p>
    <a href="https://github.com/mrj888/EchoRead/releases/latest"><b>Download Latest Release</b></a> ·
    <a href="#downloads">Downloads</a> ·
    <a href="#key-features">Key Features</a> ·
    <a href="CHANGELOG.md">Changelog</a> ·
    <a href="THIRD_PARTY_NOTICES.md">Third-Party Notices</a>
  </p>
</div>

---

## Downloads

Get the latest installers from [**GitHub Releases**](https://github.com/mrj888/EchoRead/releases/latest):

| Platform | Package | Notes & Updates |
|---|---|---|
| **macOS 14+** (Apple Silicon & Intel Universal) | `EchoRead-Mac-Universal.dmg` | Drag to Applications; built-in **Sparkle in-app auto-updater** |
| **Windows 10 / 11 (x64)** Setup | `EchoRead-Windows-x64-Setup.exe` | Standard installer with shortcuts & **in-app auto-updater** |
| **Windows 10 / 11 (x64)** Portable | `EchoRead-Windows-x64-Portable.exe` | Zero-install portable executable |
| **iOS / iPadOS 17+** | `EchoRead-iOS-arm64.ipa` | Native SwiftUI for iPhone & iPad; sideload-ready |
| **Android 8+ (arm64)** | `EchoRead-Android-universal.apk` | Native Jetpack Compose with built-in 8 MB offline `mili-tts` engine |

> **16 Local Formats Supported Out of the Box**: `EPUB` · `PDF` · `MOBI` / `PRC` / `AZW` / `AZW3` (DRM-free) · `FB2` · `CBZ` · `TXT` · `Markdown (.md)` · `HTML` · `WebArchive` · `RTF` · `DOC` / `DOCX` · `ODT`

---

## Key Features

### 1. Distraction-Free Reading & 5 Morandi Themes
- **Single-Page & Two-Page Spread**: Clean vertical scroll or crisp paginated page turns with integer line-height snapping and zero clipped lines.
- **5 Morandi Six-Layer Paper Themes**: **Fog · Malt · Olive · Slate · Night**, applied uniformly across canvas, sidebar, sheets, popovers, and accents.
- **Bundled Reading Typography**: Built-in **LXGW WenKai Lite**, **Fandol Song**, **Fandol Kai**, and **Inter** across all 5 platforms, with adjustable font size, line height, margins, weight, and first-line indent.
- **Comic / Manga Mode & Image Lightbox**: Two-page spread, L→R / Manga R→L direction, zoom/pan, immersive fullscreen, and one-click original image saving.

### 2. Built-In 8 MB Offline Neural Audiobook Engine (`mili-tts`)
- **Zero Downloads, Works in Airplane Mode**: Every installer ships with a built-in **8.1 MB Apache-2.0 bilingual ZH/EN 24 kHz neural TTS engine** powered by [`kevinzhow/mili-tts`](https://huggingface.co/kevinzhow/mili-tts) (`chibi-runtime` pure Rust engine) with **3 instant voices**:
  - **Suqing** (`mili:suqing`) — Warm natural female (ZH/EN)
  - **Linxi** (`mili:linxi`) — Clear gentle female (ZH/EN)
  - **Luchuan** (`mili:luchuan`) — Calm rich male (ZH/EN)
- **System Voices & Custom OpenAI TTS API**: Freely switch to Apple / Android / Windows system voices or any local/LAN/cloud OpenAI `/v1/audio/speech` server (**VoiceStudio, CosyVoice, Fish Speech, GPT-SoVITS, Kokoro-FastAPI, OpenAI**).
- **Spotlight Listening & Background Controls**: Dims surrounding paragraphs to keep focus on the active sentence, auto-skips footnotes/headers/page numbers, supports 0.75x–2.0x speed, custom sleep timer, and Lock Screen / AirPods media controls.

### 3. Highlights, Notes, Multi-Select Export & Quote Cards
- **3 Highlight Styles × 4 Morandi Colors**: Marker highlight, solid underline, and wavy underline with inline note bubbles.
- **Batch Note Management**: Multi-select, Select All / Invert, export selected or all notes to Markdown (`.md`), and batch delete.
- **Editorial Quote Share Cards**: Generate high-resolution quote cards with surrounding passage context, 6 palettes, 3 aspect ratios, 4 fonts, and offline QR codes.
- **Full-Book Search**: Fast offline keyword search across chapters and PDF text layers.

### 4. Local-First Library, Collections & Cross-Device Backup
- **Collections, Sorting & Filtering**: Create/rename/delete collections, Ungrouped view, pin books, grid/list switch, sort by recent/added/title/progress/reading time, and filter by status or format.
- **Unified Library Folder & Zero-Cloud Sync**: Real-time `library-data.json` stores progress, notes, bookmarks, collections, and settings; export/restore complete `.zip` backups anytime across all 5 platforms.
- **Full Bilingual UI**: Instant one-click switch between **English** and **简体中文** on every platform.

---

## License & Third-Party Notices

EchoRead is released under the [MIT License](LICENSE). Built-in offline TTS weights (`kevinzhow/mili-tts`) and inference runtime (`chibi-runtime`) are used under the Apache-2.0 License — see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for full attributions.
