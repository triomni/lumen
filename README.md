<p align="center">
  <img src="docs/icon.png" width="128" alt="Lumen icon">
</p>

<h1 align="center">Lumen</h1>

<p align="center">
  <b>A fast 3D viewer for macOS and Windows: almost every 3D format, realistic HDR lighting, and the native look of each system.</b>
</p>

<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-black?logo=apple">
  <img alt="Windows 10 | 11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?logo=windows&logoColor=white">
  <img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-green">
</p>

<table>
  <tr>
    <th>macOS – Liquid Glass</th>
    <th>Windows – Fluent / Mica</th>
  </tr>
  <tr>
    <td><img src="docs/viewer.png" alt="Lumen on macOS with an open model and the inspector"></td>
    <td><img src="docs/windows.png" alt="Lumen on Windows with an open model and the inspector"></td>
  </tr>
</table>

## Download

| System | File | Requirements |
|---|---|---|
| **macOS** | `Lumen.dmg` from [Releases](../../releases) | macOS 26 (Tahoe) or later, Apple Silicon or Intel |
| **Windows** | `Lumen.exe` from [Releases](../../releases) | Windows 10 or 11, 64-bit, with WebView2 (built into Windows 11) |

Both apps are free, open source and work fully offline. Installation notes are [below](#installation).

## Features

Both versions share the same idea and the same tools:

- **Many formats without extra software:** glTF/GLB, USDZ/USD, FBX, OBJ, STL, PLY, COLLADA, 3MF, 3DS, OFF and more ([full list](#supported-formats)).
- **Realistic lighting:** six built-in HDR environments (Studio, Softbox, Daylight, Sunset, Neon, Overcast) or your own `.hdr`/`.exr` panorama, with intensity and rotation.
- **Light controls:** key light with strength, direction, height and colour temperature in Kelvin, soft shadows on the floor and a fill light.
- **Camera and exposure:** exposure in EV, bloom, ambient occlusion, vignette, contrast, saturation and field of view.
- **View modes:** shaded, clay, shaded with wireframe, wireframe, normals and UV checker.
- **Animation:** node and skeletal animation with play/pause.
- **Convenience:** drag and drop, "Open with", recent files, turntable, grid, floor shadow, Z-up switch.
- **Snapshots:** high-resolution PNG export.
- **Model info:** meshes, vertices, triangles, materials, textures and dimensions.

<p align="center">
  <img src="docs/lighting.png" alt="The same model in the Daylight, Sunset, Neon and Softbox environments" width="800">
</p>

### macOS and Windows compared

| | macOS | Windows |
|---|---|---|
| Design | Liquid Glass (macOS 26) | Fluent 2 with Mica (Windows 11) |
| Built with | Swift, SwiftUI, SceneKit | Rust ([Tauri 2](https://tauri.app)), [three.js](https://threejs.org), WebGL via WebView2 |
| Language | German | German or English, following the system |
| Download size | about 1 MB (DMG) | about 4.6 MB (single exe) |
| Only here | Alembic, SceneKit, command-line renderer | Draco/Meshopt/KTX2-compressed glTF, FBX animation, VRML, AMF, VTK, point clouds (PCD, XYZ), LightWave, KMZ |

## Supported formats

| Format | Extensions | macOS | Windows |
|---|---|:---:|:---:|
| glTF 2.0 | `.gltf` `.glb` | ✓ | ✓ |
| ↳ Draco, Meshopt and KTX2 compression | | – | ✓ |
| Universal Scene Description | `.usdz` `.usd` `.usda` `.usdc` | ✓ | ✓ |
| Autodesk FBX | `.fbx` (binary and ASCII) | ✓ | ✓ |
| ↳ FBX animation | | – | ✓ |
| Wavefront OBJ | `.obj` (+ `.mtl`) | ✓ | ✓ |
| STL | `.stl` | ✓ | ✓ |
| Stanford PLY | `.ply` (also point clouds) | ✓ | ✓ |
| COLLADA | `.dae` | ✓ | ✓ |
| 3D Manufacturing Format | `.3mf` | ✓ | ✓ |
| 3D Studio | `.3ds` | ✓ | ✓ |
| Object File Format | `.off` (incl. COFF colours) | ✓ | ✓ |
| Alembic | `.abc` | ✓ | – |
| SceneKit | `.scn` | ✓ | – |
| VRML | `.wrl` `.vrml` | – | ✓ |
| Additive Manufacturing File | `.amf` | – | ✓ |
| VTK | `.vtk` `.vtp` | – | ✓ |
| Point clouds | `.pcd` `.xyz` | – | ✓ |
| LightWave | `.lwo` | – | ✓ |
| KMZ | `.kmz` | – | ✓ |

Proprietary formats such as `.blend`, `.max` or `.c4d` are not supported. Export them to glTF, FBX or OBJ first.

## Installation

### macOS

1. Download `Lumen.dmg` from [Releases](../../releases).
2. Open the DMG and drag **Lumen** into the **Applications** folder.
3. The app is not notarized, so the first time you open it, **right-click → Open**.

If macOS says Lumen is "damaged" or cannot be opened, run these two commands in Terminal:

```bash
codesign --force --deep --sign - /Applications/Lumen.app
```

```bash
xattr -cr /Applications/Lumen.app
```

The first adds a free, local ("ad hoc") signature. The second removes the quarantine flag. If the app is somewhere else, replace `/Applications/Lumen.app` with its path.

### Windows

1. Download `Lumen.exe` from [Releases](../../releases).
2. Double-click it. Nothing needs to be installed: the exe is the whole app, and you can keep it anywhere.
3. The exe is not code-signed, so Windows SmartScreen may warn you the first time. Click **More info → Run anyway**.

Lumen draws its window with Microsoft WebView2. It is part of Windows 11 and of every up-to-date Windows 10. If it is missing, install the free [WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/) from Microsoft.

## Keyboard shortcuts

| Action | macOS | Windows |
|---|---|---|
| Open model | ⌘O | Ctrl+O |
| Save snapshot | ⇧⌘S | Ctrl+Shift+S |
| View modes | ⌘1 – ⌘6 | Ctrl+1 – Ctrl+6 |
| Reset view | ⌘0 | Ctrl+0 |
| Turntable | ⌥⌘T | T |
| Grid | ⌥⌘G | G |
| Inspector | ⌥⌘I | Ctrl+I |
| Play / pause animation | – | Space |

In the Windows app, the left mouse button orbits, the right button (or Shift + drag) pans and the wheel zooms. Double-clicking a slider resets it to its default.

## Building from source

```bash
git clone https://github.com/triomni/lumen.git
cd lumen
```

### macOS app

Needs Xcode 26 or later (macOS 26 SDK). No Xcode project is required, the script calls `swiftc` directly.

```bash
./build.sh
```

This produces `build/Lumen.app` (universal binary for arm64 and x86_64, ad hoc signed) and `build/Lumen.dmg`.

The app can also render a model straight to a PNG file, which is handy for testing the loaders:

```bash
build/Lumen.app/Contents/MacOS/Lumen --render model.glb output.png --env sunset --mode clay --size 1600x1000
```

Options: `--env` (`studio`, `softbox`, `daylight`, `sunset`, `neon`, `overcast`), `--mode` (`shaded`, `clay`, `normals`, `uv`), `--exposure <EV>`, `--size <W>x<H>`.

### Windows app

The Windows app lives in [`windows/`](windows) and needs [Node.js](https://nodejs.org) 22 or later and [Rust](https://rustup.rs). There are three ways to build it:

**On Windows (installers):** install the [Tauri prerequisites](https://tauri.app/start/prerequisites/) (Microsoft C++ Build Tools), then:

```bash
cd windows
npm install
npx tauri build
```

The NSIS installer (`setup.exe`) and the `.msi` end up in `windows/src-tauri/target/release/bundle/`.

**On macOS or Linux (single exe):** install [llvm-mingw](https://github.com/mstorsjo/llvm-mingw/releases) (the "ucrt" build for your system), then:

```bash
cd windows
npm install
LLVM_MINGW=/path/to/llvm-mingw ./cross/build-exe.sh
```

The result is `windows/dist-windows/Lumen.exe`, a single file with the WebView2 loader built in.

**On GitHub:** the workflow [`.github/workflows/windows.yml`](.github/workflows/windows.yml) builds the installers on every push that changes `windows/`, and attaches them to the release when you push a `v*` tag.

To work on the interface without Rust, `npm run dev` (in `windows/`) starts the viewer in a normal browser at http://localhost:1420.

## How the Windows app stays fast

- Frames are only drawn when something changes, so an idle window uses no GPU time.
- While you orbit a heavy model, the resolution drops for a moment and comes back as soon as the view rests.
- Shadow maps are redrawn only when the model or the light moves.
- Every file loader and all post effects are loaded on first use, which keeps start-up quick.
- Ambient occlusion runs at half resolution.
- Models and textures stream straight from disk instead of passing through the app's IPC bridge.

## Project structure

| Path | Contents |
|---|---|
| **macOS** | |
| `Sources/App.swift` | app entry point, menu commands, command-line renderer |
| `Sources/Views.swift` | SwiftUI interface with Liquid Glass panels |
| `Sources/ViewerModel.swift` | scene graph, camera, lights, view modes, snapshots |
| `Sources/Environment.swift` | procedural HDR environments (Radiance `.hdr`) |
| `Sources/SceneLoader.swift` | format selection, post-processing, statistics |
| `Sources/GLTFLoader.swift`, `FBXLoader.swift`, `OtherLoaders.swift` | custom loaders for glTF, FBX, 3MF, OFF and 3DS |
| `Sources/Formats.swift` | shared helpers (mesh building, textures, decompression) |
| `Resources/Info.plist`, `build.sh` | app metadata; build, signing and DMG |
| **Windows** | |
| `windows/src/viewer.js` | renderer, scene, lights, view modes, on-demand render loop |
| `windows/src/loaders.js` | format detection and the three.js loaders |
| `windows/src/environments.js` | procedural HDR environments |
| `windows/src/main.js`, `ui.js`, `styles.css` | Fluent interface |
| `windows/src-tauri/` | Rust shell (file access, dialogs, single instance) and installer settings |
| `windows/cross/` | script for building `Lumen.exe` on macOS or Linux |
| **Shared** | |
| `Scripts/make_icon.swift` | draws the app icon for both systems |
| `docs/` | screenshots and icon for this README |
| `.github/workflows/` | automatic builds for macOS and Windows |

## License

[MIT](LICENSE)
