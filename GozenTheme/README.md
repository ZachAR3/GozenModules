# GoZen Theme

An interactive theme editor and exporter module for [GoZen](https://github.com/VoylinsGamedevJourney/gozen).

Create themes from scratch, load any installed GoZen theme, import external `.tres` or `.gzmodule` theme packs, preview every change live on GoZen's UI, and save or export self-contained `.tres` files and shareable `.gzmodule` theme modules right inside GoZen.

![GoZen Theme Maker](screenshots/theme_maker_panel.png)

## Features

- **Live Preview & Undo/Redo**
  - Watch GoZen's panels, buttons, timeline, and SVG icons update in real time as you tweak colors, radius, or font size.
  - 30-step Undo/Redo history and one-click **Revert** to restore your saved GoZen theme.
- **Palette Tab (Quick Builder)**
  - 10 curated starter presets: **GoZen Default**, **Midnight OLED**, **Clean Light**, **Godot Modern**, **Catppuccin Mocha**, **Nord Frost**, **Dracula**, **Gruvbox Dark**, **Solarized Dark**, and **Rose Pine**.
  - Edit core tokens (**Accent**, **Background**, **Panels / Surface**, **Buttons / Controls**, **Primary Text**, **Secondary Text**, **Icons**, **Borders & Dividers**, **Warning / Error**) with automatic hover, pressed, and contrast derivation.
  - Adjust **Corner Radius**, **Base Font Size**, and **Panel Padding**.
- **Timeline Tab (GoZen-Specific)**
  - Customize clip colors for **Video**, **Audio**, **Image**, **Color**, **Text**, **Scene**, **Drag Preview**, and **Invalid Drop**, plus **Selected Clip Border** and **Clip Corner Radius**.
  - Fine-tune timeline & ruler backgrounds, playhead, waveforms, render region, split/fade overlays, keyframes, and effect drop indicators.
- **Advanced Tab (Full Inspector)**
  - Filter and inspect every control type and variation in the `Theme` resource.
  - Edit or remove any Color, `StyleBoxFlat` (fill, border, radius, padding), `StyleBoxLine`, Constant, or Font Size, or add new overrides.
- **Import, Save & Export**
  - **Save & Apply** writes a self-contained `.tres` directly into GoZen's `themes/` folder, registers it in Preferences, and applies it immediately.
  - **Import** opens any `.tres` Godot Theme or `.gzmodule` theme pack without affecting installed modules.
  - **Export** saves a standalone `.tres` file or packs a ready-to-install `.gzmodule` theme module.

## Screenshots

### Timeline Clip & Element Colors
![GoZen Theme Timeline](screenshots/theme_maker_timeline.png)

## Installation

1. Download `gozen_theme.gzmodule` from Releases (or build it below).
2. In GoZen, open **Preferences > Module Manager** and install `gozen_theme.gzmodule` (or copy it into `~/.config/gozen/modules/`).
3. Restart GoZen. Open **Preferences > Theme maker** (or run **Open theme maker** from the Command Bar) whenever you want to create or edit a theme.

## Usage

1. Open **Preferences > Theme maker** in the top menu bar to show Theme Maker in the center video viewport (leaving all surrounding panels and the timeline visible).
2. Pick an installed theme to edit, or use **File** to create a new Dark/Light theme or import a `.tres` / `.gzmodule`.
3. Customize colors in **Palette**, **Timeline**, or **Advanced** with **Live** enabled (use `Ctrl+Z` / `Ctrl+Y` to undo/redo).
4. Enter a theme name and click **Save** to install and apply it in GoZen, or use **File > Export** to share it as `.tres` or `.gzmodule`.
5. Click **Close** (or **Preferences > Theme maker** again) to return to the video preview.

## Building from Source

```bash
godot --headless --script export_module.gd
```

This outputs `gozen_theme.gzmodule` in this directory.

## License

MIT License (compatible with GoZen's GPLv3). No external binaries or downloads required.
