# GoZen Key

A self-contained [CorridorKey 2.0](https://github.com/nikopueringer/CorridorKey2.0) AI keying & rotoscoping module for [GoZen](https://codeberg.org/gozen/gozen) that adds rough hint painting, multi-frame sparse hints, single-frame test previews, and transparent RGBA ProRes 4444 cutout output directly inside a right-side GoZen panel.

![CorridorKey panel](screenshots/corridorkey_panel.png)

## How to Install

1. Download `gozen_key.gzmodule` from Releases (or build it yourself below).
2. In GoZen, open **Preferences > Module Manager** and install `gozen_key.gzmodule`.
3. Restart GoZen. The **CorridorKey** tab docks automatically next to **Effects** on the right side.

### Building from source

Requires Godot 4 on your `PATH`:

```bash
godot --headless --script export_module.gd
```

This outputs `gozen_key.gzmodule` in the folder root.

## How to Use

1. **One-click setup:** Open **CorridorKey** and click **Install CorridorKey 2.0 & Weights**. Everything installs into an isolated `user://gozen_key/` environment (`uv`, Python 3.12, CUDA or ROCm PyTorch, bundled `ffmpeg`, CorridorKey 2.0, and model weights) without touching system Python. Requires an NVIDIA CUDA GPU or AMD ROCm GPU (Linux ROCm 6.4 or Windows 11 ROCm 7.2 for RX 7000/9000; see [Supported Resolutions](#supported-resolutions)). You can force CUDA/ROCm or set `HSA_OVERRIDE_GFX_VERSION` (for older AMD cards on Linux) in **Module Settings**.
2. **Pick source & In/Out range:** Select any video clip on the timeline (or pick a file from **Source**), then optionally set **In** / **Out** source frames (or click **Set** at the current painter frame) to key specific ranges of the same clip separately.
3. **Paint rough hints (optional):** Scrub frames or click **Playhead** to sync with GoZen, then roughly paint over your subject (`Left-click`: paint, `Right-click`: erase, `Wheel` / `[` `]`: brush size, `Ctrl + Wheel`: zoom with finer brush scaling, `Middle-drag`: pan, `0`: reset view, `Ctrl+Z`: undo). Click **Expand** to paint in a large fullscreen window.
4. **Multi-frame hints:** Paint rough hints on multiple frames throughout changing shots. **Onion** faintly shows the previous hint, **Copy Prev** copies it for quick touch-ups, and clickable frame chips (`f10`, `f14`, ...) let you jump between hints. Hints save per-project beside your `.gozen` file. Your first hint does not need to be on the first frame: **Bidirectional Hint Propagation** (on by default in **Module Settings**) carries it back to the start of the clip, and painted hints always override carried predictions so later corrective hints stick.
5. **Preview & key:** Click **Test Frame** to inspect a 1-frame **Checker**, **Alpha**, or **Cutout** preview right in the canvas, tune **Trust** and **Despill**, pick an **Output** (transparent cutout `.mov`, alpha matte, foreground, or checkerboard), and click **Key Clip** to import it directly above your clip. If a job fails, click the error under the progress bar to copy the full error log to your clipboard.
6. **Cleanup:** Use the **Clean** menu in the header to clear job caches, remove model weights, or uninstall the isolated environment.

## Supported Resolutions

GoZen Key checks your clip resolution against your GPU VRAM and blocks **Test Frame** / **Key Clip** when the clip is too large for your card.

| Clip resolution | Minimum GPU VRAM |
| --- | --- |
| Up to 1440p (2560x1440) | 4 GB |
| Up to 4K (3840x2160) | 6 GB |
| Above 4K | 8 GB |

Low-VRAM mode turns on automatically when a clip needs it. For larger clips on smaller cards, key a lower resolution copy of the clip.

## Third-Party Tools & Licenses

- [CorridorKey 2.0](https://github.com/nikopueringer/CorridorKey2.0) (see upstream repository license)
- Foundation models: C-RADIOv4-SO400M, MoGe-2, RVM small (fetched directly from their publishers under their respective licenses)
- [uv](https://github.com/astral-sh/uv) & [imageio-ffmpeg](https://github.com/imageio/imageio-ffmpeg) (MIT / Apache-2.0 / BSD)
