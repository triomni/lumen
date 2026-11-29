<p align="center">
  <img src="docs/icon.png" width="128" alt="Lumen icon">
</p>

<h1 align="center">Lumen</h1>

<p align="center">
  <b>A native 3D viewer for macOS: almost every 3D format, HDR lighting, Liquid Glass design.</b>
</p>

<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-black?logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20SceneKit-F05138?logo=swift&logoColor=white">
  <img alt="Universal" src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-Universal-blue">
  <img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-green">
</p>

<p align="center">
  <img src="docs/viewer.png" alt="Lumen with an open model and the inspector" width="900">
</p>

## Features

- **Many formats, no extra software:** USDZ, USD, glTF/GLB, FBX, OBJ, STL, PLY, COLLADA, 3MF, 3DS, OFF, Alembic and SceneKit (full list below).
- **Realistic lighting:** six built-in HDR environments (Studio, Softbox, Daylight, Sunset, Neon, Overcast) or your own `.hdr`/`.exr` files, with intensity and rotation.
- **Light controls:** key light with strength, direction, height and colour temperature (Kelvin), soft shadows and a fill light.
- **Camera and exposure:** exposure in EV, bloom, ambient occlusion (SSAO), vignette, contrast, saturation and field of view.
- **View modes:** shaded, clay, shaded with wireframe, wireframe, normals and UV checker (⌘1–⌘6).
- **Animation:** glTF node animation, skeletal rigs (skinning) and animations from USDZ and COLLADA.
- **Liquid Glass:** floating glass panels, control bar and welcome screen built with the macOS 26 glass APIs.
- **Convenience:** drag and drop, "Open With" in Finder, recent files, turntable, grid, floor shadow and a Z-up toggle.
- **Snapshots:** high-resolution PNG export (⇧⌘S).
- **Model info:** vertices, polygons, meshes, materials, textures and dimensions.

<p align="center">
  <img src="docs/lighting.png" alt="The same model in the Daylight, Sunset, Neon and Softbox environments" width="800">
</p>

<p align="center">
  <img src="docs/welcome.png" alt="Lumen's welcome screen in the Liquid Glass design" width="700">
</p>

> The app's interface is in German.

## Supported formats

| Format | Extensions | Implementation |
|---|---|---|
| Universal Scene Description | `.usdz` `.usd` `.usda` `.usdc` | SceneKit / Model I/O |
| glTF 2.0 | `.gltf` `.glb` | custom loader (PBR, textures, skinning, animation, `KHR_texture_transform`, `KHR_materials_*`) |
| Autodesk FBX | `.fbx` (binary and ASCII) | custom parser (meshes, materials, embedded and external textures, hierarchy) |
| Wavefront OBJ | `.obj` (+ `.mtl`) | SceneKit / Model I/O |
| STL | `.stl` | Model I/O |
| Stanford PLY | `.ply` (including point clouds) | Model I/O |
| COLLADA | `.dae` | SceneKit |
| 3D Manufacturing Format | `.3mf` | custom loader (ZIP + XML, colours, components) |
| 3D Studio | `.3ds` | custom loader |
| Object File Format | `.off` (including COFF colours) | custom loader |
| Alembic | `.abc` | Model I/O |
| SceneKit | `.scn` | SceneKit |

**Not supported yet:** Draco- and Meshopt-compressed glTF, FBX animations, and proprietary formats such as `.blend`, `.max` or `.c4d` (export them to an open format first).

## Installation

1. Download the latest `Lumen.dmg` from [Releases](../../releases).
2. Open the DMG and drag **Lumen** into the **Applications** folder.
3. The app is not notarized, so the first time you open it, **right-click → Open**.

### If macOS blocks the app

If macOS says Lumen is "damaged" or cannot be opened, run these two commands in Terminal:

1. **Add an ad hoc signature:**

   ```bash
   codesign --force --deep --sign - /Applications/Lumen.app
   ```

   The dash after `--sign` means a free, local signature that needs no developer certificate.

2. **Remove the quarantine flag (if needed):**

   ```bash
   xattr -cr /Applications/Lumen.app
   ```

If the app is somewhere else, replace `/Applications/Lumen.app` with its path.

**Requirements:** macOS 26 (Tahoe) or later, Apple Silicon or Intel.

## Building from source

You need Xcode 26 or later (macOS 26 SDK). No Xcode project is needed: the script calls `swiftc` directly.

```bash
git clone https://github.com/<your-name>/lumen.git
cd lumen
./build.sh
```

The script produces:

- `build/Lumen.app`: universal binary (arm64 + x86_64), ad hoc signed
- `build/Lumen.dmg`: disk image with a shortcut to the Applications folder

### Rendering models without the UI

To test the loaders, Lumen can render a model straight to a PNG file:

```bash
build/Lumen.app/Contents/MacOS/Lumen --render model.glb output.png --env sunset --mode clay --size 1600x1000
```

Options: `--env` (`studio`, `softbox`, `daylight`, `sunset`, `neon`, `overcast`), `--mode` (`shaded`, `clay`, `normals`, `uv`), `--exposure <EV>`, `--size <W>x<H>`.

## Project structure

| File | Contents |
|---|---|
| `Sources/App.swift` | app entry point, menu commands, command-line renderer |
| `Sources/Views.swift` | SwiftUI interface with Liquid Glass panels |
| `Sources/ViewerModel.swift` | scene graph, camera, lights, view modes, snapshots |
| `Sources/Environment.swift` | procedural HDR environments (Radiance `.hdr`) |
| `Sources/SceneLoader.swift` | format selection, post-processing, statistics |
| `Sources/GLTFLoader.swift` | glTF/GLB loader |
| `Sources/FBXLoader.swift` | FBX parser (binary and ASCII) |
| `Sources/OtherLoaders.swift` | 3MF (including ZIP), OFF, 3DS |
| `Sources/Formats.swift` | shared helpers (mesh building, textures, decompression) |
| `Scripts/make_icon.swift` | draws the app icon |
| `build.sh` | build, signing and DMG |

## License

[MIT](LICENSE)
