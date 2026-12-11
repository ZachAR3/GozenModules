# GoZen Modules

A collection of custom modules for [GoZen](https://github.com/VoylinsGamedevJourney/gozen).

## Included Modules

| Module | Binary | Description |
| --- | --- | --- |
| [**GoSprite**](GoSprite/README.md) | `gosprite.gzmodule` | Native Aseprite (`.ase`, `.aseprite`, `.fli`/`.flc`, sprite sheet `.json`) importer with animation tags and per-clip properties. |
| [**GoZen Audio**](GozenAudio/README.md) | `gozen_audio.gzmodule` | Local Audio AI suite: Whisper transcription & subtitles, DeepFilterNet voice denoise, Demucs stem splitting, and offline silence removal. |
| [**GoZen Dev**](GozenDev/README.md) | `gozen_dev.gzmodule` | Data-driven code & diff animator, 2D function/vector/matrix plots, node graphs, memory/grid diagrams, 2D shape canvas, charts, and live `.gdshader` / GLSL clip shaders. |
| [**GoZen Key**](GozenKey/README.md) | `gozen_key.gzmodule` | Self-contained CorridorKey 2.0 AI keying studio with rough frame hint painting, multi-frame sparse hints, single-frame preview, and RGBA cutout output. |
| [**GoZen Theme**](GozenTheme/README.md) | `gozen_theme.gzmodule` | Interactive GoZen theme editor with starter presets, live preview, timeline clip colors, full inspector, and `.tres` / `.gzmodule` import & export. |

## Screenshots

### GoSprite
![GoSprite Import Properties](GoSprite/screenshots/media_import_properties.png)

### GoZen Audio
![GoZen Audio Transcribe](GozenAudio/screenshots/transcribe_panel.png)

### GoZen Dev
![GoZen Dev Code & Diff](GozenDev/screenshots/code_diff_panel.png)

### GoZen Key
![GoZen Key Panel](GozenKey/screenshots/corridorkey_panel.png)

### GoZen Theme
![GoZen Theme Maker](GozenTheme/screenshots/theme_maker_panel.png)

## Installation

1. Download the `.gzmodule` file(s) you want from the [latest release](https://github.com/ZachAR3/GozenModules/releases/latest).
2. In GoZen, go to **Preferences > Module Manager** and install each `.gzmodule` (or copy them into `~/.config/gozen/modules/`).
3. Restart GoZen.

## Building from Source

Pack all 5 modules into `build/`:

```bash
godot --headless --script export_all.gd
```

Or pack an individual module from its folder:

```bash
cd GozenDev && godot --headless --script export_module.gd
```

## Running Tests

Run the full self-contained test suite against all 5 modules (packs modules, runs static checks, and tests every module inside GoZen using a temporary isolated config and project):

```bash
./tests/run_tests.sh /path/to/gozen/src
```

## License

MIT License. See individual module READMEs for third-party tool licenses.
