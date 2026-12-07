# GoZen Audio

A local Audio AI module for [GoZen](https://codeberg.org/gozen/gozen) that adds offline transcription & subtitles, voice denoising, stem separation, and silence removal directly inside a right-side GoZen panel.

![Transcribe panel](screenshots/transcribe_panel.png)

## How to Install

1. Download `gozen_audio.gzmodule` from Releases (or build it yourself below).
2. In GoZen, open **Preferences > Module Manager** and install `gozen_audio.gzmodule`.
3. Restart GoZen. The **AudioAI** tab docks automatically next to **Effects** on the right side.

### Building from source

Requires Godot 4 on your `PATH`:

```bash
godot --headless --script export_module.gd
```

This outputs `gozen_audio.gzmodule` in the repo root.

## How to Use

1. **One-click setup:** Open the **Setup** tab in **AudioAI** and click **Download** on the tools you want (`DeepFilterNet`, `whisper.cpp CLI`, a Whisper model, and/or `Demucs`). Everything installs into an isolated `user://gozen_audio/` folder without touching system packages (toggle **Use system binaries (PATH)** if you prefer system installs). On Linux with an AMD GPU, Demucs automatically installs with AMD ROCm PyTorch (configurable in **Module Settings**).
2. **Select a clip:** Click any video or audio clip on the timeline and **AudioAI** tracks your selected clip automatically (or pick a whole file from the top dropdown).
3. **Transcribe:** Pick **Tiny**, **Base (Recommended)**, or **Small** and click **Transcribe**. Double-click any line to seek the playhead, or click **Add Subtitles**, **Add Markers**, **Cut Segment**, **Export .SRT**, or **Copy Text**.
4. **Denoise, split stems, or remove silences:** Open **Denoise & Split**. Re-running effects (e.g. changing denoise strength from `100 dB` to `50 dB`) always processes the **original audio** non-destructively, and **Reset Original** restores the clip's raw audio in one click.

![Denoise & Split panel](screenshots/denoise_split_panel.png)

![Setup panel](screenshots/setup_panel.png)

## Third-Party Tools & Licenses

- [whisper.cpp](https://github.com/ggml-org/whisper.cpp) & Whisper models (MIT)
- [DeepFilterNet](https://github.com/Rikorose/DeepFilterNet) (MIT / Apache-2.0)
- [Demucs](https://github.com/facebookresearch/demucs) (MIT)
- [uv](https://github.com/astral-sh/uv) (used for isolated Demucs install, MIT / Apache-2.0)
