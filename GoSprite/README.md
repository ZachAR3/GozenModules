# GoSprite

A native Aseprite importer module for [GoZen](https://codeberg.org/gozen/gozen) — supports `.ase`, `.aseprite`, Aseprite sprite sheet `.json` / `.aseprite-data`, and `.fli` / `.flc` files without needing the Aseprite CLI installed.

![Media import properties](screenshots/media_import_properties.png)

## How to Install

1. Download `gosprite.gzmodule` from Releases (or build it yourself below).
2. In GoZen, open **Preferences > Module Manager** and install `gosprite.gzmodule`.
3. Restart GoZen if updating an existing version.

### Building from source

Requires Godot 4 on your `PATH`:

```bash
godot --headless --script export_module.gd
```

This outputs `gosprite.gzmodule` in the repo root.

## How to Use

1. **Import sprites:** Drag and drop any `.ase`, `.aseprite`, sprite sheet `.json`/`.aseprite-data`, `.fli`/`.flc` file (or an entire folder) into GoZen, or use **+ > Add files** / **+ > Import Aseprite ...** in the Media panel.
2. **Edit file import settings:** Click an Aseprite item in the left Media panel to open **Aseprite Import Properties** on the right side — change the animation tag, single frame, direction, loop mode, speed, pixel filtering, scale mode, background, slice crop, or visible layers. Settings are remembered per project.
3. **Edit per-clip settings:** Drag the item onto the timeline and click the clip to adjust **Aseprite Parameters** on the right side (e.g. set one clip to Single Frame `0` and another clip of the same file to Single Frame `1`, override the animation tag, flip, tint, or keyframe properties).

![Per-clip Aseprite parameters](screenshots/clip_parameters.png)
