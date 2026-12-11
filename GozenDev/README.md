# GoZen Dev

A flexible, data-driven Game Dev, Programming, CS, and Math visualizer module for [GoZen](https://github.com/VoylinsGamedevJourney/gozen).

Create animated code blocks, before/after code diffs, 2D function & vector/matrix plots, custom node graphs, step-by-step memory/data-structure diagrams, custom 2D vector canvases, charts, and live custom `.gdshader` / GLSL compute shader effects directly on GoZen's timeline, completely offline with zero external dependencies.

![Code & Diff](screenshots/code_diff_panel.png)

## Features

- **Code & Diff**
  - Syntax highlighting for **GDScript, C#, C++, Python, Rust, GLSL, JavaScript/TS**, and plain text.
  - **Single Code Mode** with Line-by-Line reveal, Typing Cursor animation, line numbers, and Focus Line spotlighting (keyframeable in Effects).
  - **Animated Before / After Diff** with LCS line diffing, red `-` strikethroughs, green `+` insertions, and optional collapsed-removed transition.
- **Math & Vectors**
  - **2D Function Plotter** powered by Godot's `Expression` evaluator (plot up to 4 curves with `x`, `t`, `sin`, `cos`, `pow`, `sqrt`, `lerp`, `PI`).
  - **2D Vectors & Linear Algebra** with custom vectors, optional tip-to-tail `A + B`, live dot product readout, and customizable animated 2×2 matrix transforms (`a, b, c, d`).
  - **Formula / Equation Cards** with automatic Unicode math formatting (`^2`, `sqrt`, `pi`, `theta`, `->`, `<=`, `>=`, `!=`).
- **Diagrams (Data-Driven)**
  - **Node Graph / Flowchart**: define any graph with `From -> To : label` lines, choose **Flow (Left to Right)**, **Hierarchy (Top to Down)**, or **Circle** layout, and optionally animate any custom active path.
  - **Memory & Data Structures**: script any step-by-step **Array / Memory Cells**, **Linked List**, or **Vertical Stack** animation using simple lines (`[10, 24, 38] | hi=0,2 | ptr=0:L | Caption`).
  - **Custom 2D Grid / Tilemap**: draw any ASCII grid (`.` empty, `#` wall, `S` start, `G` goal, `~` water, `X` highlight) with optional **A\***, **BFS**, or **Static/Reveal** playback.
- **Overlays & Charts (Data-Driven)**
  - **Keycap / Shortcut Callouts** with animated 3D press-down (set `Background Opacity` to `0` in Effects for transparent footage overlays).
  - **2D Shape & Vector Canvas**: place and animate any custom `rect`, `circle`, `arrow`, `line`, or `label` on a 12×7 grid using `kind Name | start_coords -> end_coords | color` (supports theme colors or `#hex`).
  - **Data Chart**: **Horizontal Bars**, **Vertical Bars**, or **Line / Trend Chart** from any `Label : Value` rows and custom unit.
- **Shaders (Live `.gdshader` & GLSL Compute)**
  - Write Godot `canvas_item` `.gdshader` or raw GoZen GLSL compute shaders with syntax highlighting and 7 starter presets (**CRT Scanlines**, **Chromatic Glitch**, **Pixelate & Posterize**, **Color Tint & Grade**, **Vignette Pulse**, plus blank templates).
  - Automatic uniform extraction into keyframeable GoZen **Effects** parameters (`float`, `int`, `bool`, `vec2`, `ivec2`, `vec3`, `vec4`, `source_color`, `hint_range`).
  - Attach multiple shaders to any visual clip, drag to reorder, hot-reload on **Recompile** without losing keyframes, toggle **Orig** to sample the un-processed clip, and enable **Watch** for automatic reload on disk changes.
  - Import and export `.gdshader` / `.glsl` source files or pack compiled shaders into standalone, shareable `.gzmodule` effect modules.
- **Native GoZen Integration**
  - Auto-docks as the **DevSuite** tab next to **EffectsPanel** on startup.
  - Native `Type.SCENE` clips with keyframeable **Scene Parameters** (`Manual Progress`, `Progress`, `Background Opacity`, `Content Zoom`, `Focus Line`), full Transform/Effects/Transitions support, and project-local `.gozen_dev.json` persistence next to your project file.
  - 5 built-in color themes: **VS Code Dark+ (Recommended)**, **Catppuccin Mocha**, **Dracula**, **Monokai**, and **Solarized Light**.

## Screenshots

### 2D Function Plot
![Math Plot](screenshots/math_plot_panel.png)

### Node Graph / Flowchart
![Node Graph](screenshots/diagrams_graph_panel.png)

### Memory & Data Structures Stepper
![Memory Stepper](screenshots/diagrams_memory_panel.png)

### Custom 2D Shape & Vector Canvas
![2D Shape Canvas](screenshots/overlays_canvas_panel.png)

### Live Shader Editor (.gdshader / GLSL)
![Shaders Tab](screenshots/shaders_panel.png)

## Installation

1. Download `gozen_dev.gzmodule` from Releases (or build it below).
2. In GoZen, open **Preferences > Module Manager** and install `gozen_dev.gzmodule` (or copy it into `~/.config/gozen/modules/`).
3. Restart GoZen. The **DevSuite** tab automatically docks in the right-side panel next to **EffectsPanel**.

## Usage

1. Open the **DevSuite** tab in the right-side panel.
2. Pick a **Theme**, **Duration (Sec)**, and category tab (**Code & Diff**, **Math & Vectors**, **Diagrams**, or **Overlays**).
3. Click **+ Add to Timeline** to insert an animated clip at the playhead.
4. Select any GoZen Dev clip on the timeline to edit it live and click **Update Selected** to apply changes.
5. Open **EffectsPanel** on a selected clip to keyframe `Progress`, `Background Opacity`, `Content Zoom`, or `Focus Line`.
6. Switch to the **Shaders** tab with any visual clip selected to apply, recompile, stack, watch, or export custom `.gdshader` / GLSL compute effects.

## Building from Source

```bash
godot --headless --script export_module.gd
```

This outputs `gozen_dev.gzmodule` in the repository root.

## License

MIT License (compatible with GoZen's GPLv3). No external binaries or downloads required.
