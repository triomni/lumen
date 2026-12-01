<p align="center">
  <img src="docs/icon.png" width="128" alt="Lumen icon">
</p>

<h1 align="center">Lumen</h1>

<p align="center">
  <b>A 3D viewer for macOS and Windows: almost every 3D format, HDR lighting, native look on each system.</b>
</p>

<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-black?logo=apple">
  <img alt="Windows 10/11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?logo=windows&logoColor=white">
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

> The macOS app's interface is in German. The Windows app follows the system language (German or English).

## Lumen for Windows

The Windows version lives in [`windows/`](windows). It is a separate app with the same feature set, built for Windows 11:

- **Windows 11 design:** Mica window background, Fluent controls (command bar, expanders, sliders, toggle switches), Segoe UI, light and dark mode following the system.
- **Built with** [Tauri 2](https://tauri.app) and [three.js](https://threejs.org): a small native shell that renders with WebGL through the WebView2 engine that ships with Windows.
- **More formats:** everything the Mac app reads except Alembic and SceneKit, plus Draco-, Meshopt- and KTX2-compressed glTF, FBX animations, VRML, AMF, VTK, PCD, XYZ, LightWave and KMZ.
- **Performance:**
  - Frames are only rendered when something changes, so an idle window uses no GPU time.
  - While you orbit a heavy model, the resolution drops temporarily and comes back once the view rests.
  - Shadow maps are redrawn only when the model or light moves.
  - Post effects and every file loader are loaded on first use, and ambient occlusion runs at half resolution.
  - Models and textures stream from disk without going through the IPC bridge.
- **Windows integration:** "Open with", double-click on model files (handled by the running window), drag and drop, recent files, keyboard shortcuts (Ctrl+O, Ctrl+1–6, Ctrl+0, Ctrl+Shift+S, Ctrl+I).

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

**Not supported yet on macOS:** Draco- and Meshopt-compressed glTF and FBX animations (the Windows app reads both). Proprietary formats such as `.blend`, `.max` or `.c4d` are not supported on either system; export them to an open format first.

## Installation

### macOS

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

### Windows

1. Download `Lumen_x.y.z_x64-setup.exe` (or the `.msi`) from [Releases](../../releases).
2. Run it. The `setup.exe` installs for the current user and needs no administrator rights.
3. The installer is not code-signed, so SmartScreen may warn you. Click **More info → Run anyway**.

**Requirements:** Windows 10 or 11 (64-bit) with the WebView2 runtime, which is part of Windows 11 and is installed automatically on Windows 10 if it is missing.

## Building from source

### macOS

You need Xcode 26 or later (macOS 26 SDK). No Xcode project is needed: the script calls `swiftc` directly.

```bash
git clone https://github.com/triomni/lumen.git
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

### Windows

You need [Node.js](https://nodejs.org) 22 or later, [Rust](https://rustup.rs) and the [Tauri prerequisites for Windows](https://tauri.app/start/prerequisites/) (Microsoft C++ Build Tools).

```bash
cd windows
npm install
npx tauri build
```

The installers end up in `windows/src-tauri/target/release/bundle/` (`nsis/` and `msi/`). The GitHub workflow `.github/workflows/windows.yml` builds them automatically on every push that touches `windows/` and attaches them to releases for `v*` tags.

To build a single self-contained `Lumen.exe` on macOS or Linux instead, install [llvm-mingw](https://github.com/mstorsjo/llvm-mingw/releases) and run `LLVM_MINGW=/path/to/llvm-mingw ./cross/build-exe.sh` in `windows/`. The exe ends up in `windows/dist-windows/`.

For working on the interface without Rust, `npm run dev` starts the viewer in a normal browser at http://localhost:1420. Models can then be opened with the file dialog or by drag and drop (select or drop the textures together with the model).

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
| `windows/src/viewer.js` | Windows app: renderer, scene, lights, view modes, on-demand render loop |
| `windows/src/loaders.js` | Windows app: format detection and the three.js loaders |
| `windows/src/environments.js` | Windows app: procedural HDR environments |
| `windows/src/main.js`, `ui.js`, `styles.css` | Windows app: Fluent interface |
| `windows/src-tauri/` | Windows app: Rust shell (file access, dialogs, single instance), installer settings |

## License

[MIT](LICENSE)
