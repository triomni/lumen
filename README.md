<p align="center">
  <img src="docs/icon.png" width="128" alt="Lumen-Icon">
</p>

<h1 align="center">Lumen</h1>

<p align="center">
  <b>Ein nativer 3D-Viewer für macOS – fast jedes 3D-Format, mit HDR-Beleuchtung, im Liquid-Glass-Design.</b><br>
  <sub><a href="#english">English summary below</a></sub>
</p>

<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-black?logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20SceneKit-F05138?logo=swift&logoColor=white">
  <img alt="Universal" src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-Universal-blue">
  <img alt="Lizenz: MIT" src="https://img.shields.io/badge/Lizenz-MIT-green">
</p>

<p align="center">
  <img src="docs/viewer.png" alt="Lumen mit geöffnetem Modell und Inspektor" width="900">
</p>

## Funktionen

- **Viele Formate ohne Zusatzsoftware:** USDZ, USD, glTF/GLB, FBX, OBJ, STL, PLY, COLLADA, 3MF, 3DS, OFF, Alembic und SceneKit (vollständige Liste unten).
- **Realistische Beleuchtung:** Sechs eingebaute HDR-Umgebungen (Studio, Lichtbox, Tageslicht, Abendrot, Neon, Bewölkt) oder eigene `.hdr`/`.exr`-Dateien, mit Intensität und Drehung.
- **Lichtsteuerung:** Hauptlicht mit Stärke, Richtung, Höhe und Farbtemperatur (Kelvin), weiche Schatten, Aufhelllicht.
- **Kamera und Belichtung:** Belichtung in EV, Bloom, Umgebungsverdeckung (SSAO), Vignette, Kontrast, Sättigung, Sichtfeld.
- **Ansichtsmodi:** schattiert, Ton (Clay), schattiert mit Drahtgitter, Drahtgitter, Normalen, UV-Prüfmuster (⌘1–⌘6).
- **Animationen:** glTF-Knotenanimationen, Skelett-Rigs (Skinning) sowie Animationen aus USDZ und COLLADA.
- **Liquid Glass:** schwebende Glas-Panels, Steuerleiste und Willkommensbildschirm mit der Glass-API von macOS 26.
- **Komfort:** Drag & Drop, „Öffnen mit“ im Finder, zuletzt geöffnete Dateien, Drehteller, Raster, Bodenschatten, Z-Achse-oben-Umschalter.
- **Schnappschuss:** PNG-Export in hoher Auflösung (⇧⌘S).
- **Modellinfo:** Vertices, Polygone, Meshes, Materialien, Texturen, Abmessungen.

<p align="center">
  <img src="docs/lighting.png" alt="Dasselbe Modell in den Umgebungen Tageslicht, Abendrot, Neon und Lichtbox" width="800">
</p>

## Unterstützte Formate

| Format | Endungen | Umsetzung |
|---|---|---|
| Universal Scene Description | `.usdz` `.usd` `.usda` `.usdc` | SceneKit / Model I/O |
| glTF 2.0 | `.gltf` `.glb` | eigener Loader (PBR, Texturen, Skinning, Animation, `KHR_texture_transform`, `KHR_materials_*`) |
| Autodesk FBX | `.fbx` (binär und ASCII) | eigener Parser (Meshes, Materialien, eingebettete und externe Texturen, Hierarchie) |
| Wavefront OBJ | `.obj` (+ `.mtl`) | SceneKit / Model I/O |
| STL | `.stl` | Model I/O |
| Stanford PLY | `.ply` (auch Punktwolken) | Model I/O |
| COLLADA | `.dae` | SceneKit |
| 3D Manufacturing Format | `.3mf` | eigener Loader (ZIP + XML, Farben, Komponenten) |
| 3D Studio | `.3ds` | eigener Loader |
| Object File Format | `.off` (inkl. COFF-Farben) | eigener Loader |
| Alembic | `.abc` | Model I/O |
| SceneKit | `.scn` | SceneKit |

**Noch nicht unterstützt:** Draco- und Meshopt-komprimiertes glTF, FBX-Animationen, sowie proprietäre Formate wie `.blend`, `.max` oder `.c4d` (bitte vorher in ein offenes Format exportieren).

## Installation

1. Lade die aktuelle `Lumen.dmg` unter [Releases](../../releases) herunter.
2. Öffne die DMG und ziehe **Lumen** in den Ordner **Programme**.
3. Die App ist nicht notarisiert. Beim ersten Start daher **Rechtsklick → Öffnen** wählen.

### Falls macOS die App blockiert

Meldet macOS, dass Lumen „beschädigt“ ist oder nicht geöffnet werden kann, helfen zwei Befehle im Terminal:

1. **Ad-hoc-Signatur hinzufügen:**

   ```bash
   codesign --force --deep --sign - /Applications/Lumen.app
   ```

   Das Minuszeichen nach `--sign` steht für eine kostenlose, lokale Signatur ohne Entwicklerzertifikat.

2. **Quarantäne-Flag entfernen (falls nötig):**

   ```bash
   xattr -cr /Applications/Lumen.app
   ```

Liegt die App woanders, ersetze `/Applications/Lumen.app` durch den passenden Pfad.

**Voraussetzung:** macOS 26 (Tahoe) oder neuer, Apple Silicon oder Intel.

## Selbst bauen

Benötigt wird Xcode 26 oder neuer (macOS-26-SDK). Ein Xcode-Projekt ist nicht nötig, das Skript ruft `swiftc` direkt auf.

```bash
git clone https://github.com/<dein-name>/lumen.git
cd lumen
./build.sh
```

Das Skript erzeugt:

- `build/Lumen.app`: Universal-Binary (arm64 + x86_64), ad hoc signiert
- `build/Lumen.dmg`: Installations-Image mit Verknüpfung zum Programme-Ordner

### Modelle ohne Oberfläche rendern

Zum Testen der Loader kann Lumen ein Modell direkt in eine PNG-Datei rendern:

```bash
build/Lumen.app/Contents/MacOS/Lumen --render modell.glb ausgabe.png --env sunset --mode clay --size 1600x1000
```

Optionen: `--env` (`studio`, `softbox`, `daylight`, `sunset`, `neon`, `overcast`), `--mode` (`shaded`, `clay`, `normals`, `uv`), `--exposure <EV>`, `--size <B>x<H>`.

## Aufbau

| Datei | Inhalt |
|---|---|
| `Sources/App.swift` | App-Einstieg, Menübefehle, Kommandozeilen-Renderer |
| `Sources/Views.swift` | SwiftUI-Oberfläche mit Liquid-Glass-Panels |
| `Sources/ViewerModel.swift` | Szenengraph, Kamera, Licht, Ansichtsmodi, Schnappschüsse |
| `Sources/Environment.swift` | prozedurale HDR-Umgebungen (Radiance `.hdr`) |
| `Sources/SceneLoader.swift` | Formatauswahl, Nachbearbeitung, Statistiken |
| `Sources/GLTFLoader.swift` | glTF-/GLB-Loader |
| `Sources/FBXLoader.swift` | FBX-Parser (binär und ASCII) |
| `Sources/OtherLoaders.swift` | 3MF (inkl. ZIP), OFF, 3DS |
| `Sources/Formats.swift` | gemeinsame Hilfen (Mesh-Aufbau, Texturen, Dekompression) |
| `Scripts/make_icon.swift` | zeichnet das App-Icon |
| `build.sh` | Build, Signatur und DMG |

## Lizenz

[MIT](LICENSE)

---

<a name="english"></a>
## English summary

**Lumen** is a native macOS 26+ 3D viewer built with SwiftUI and SceneKit, using the Liquid Glass design. It opens USDZ/USD, glTF/GLB, FBX (binary and ASCII), OBJ, STL, PLY, DAE, 3MF, 3DS, OFF, Alembic and SCN files.

- **Lighting:** HDR image-based lighting (six built-in environments or your own `.hdr`/`.exr`) plus a key light with direction, colour temperature and soft shadows.
- **Exposure:** exposure, bloom, SSAO, vignette, contrast and saturation.
- **View modes:** shaded, clay, wireframe, normals, UV checker.
- **Animation:** skinning and node animation.

Download the DMG from [Releases](../../releases), or build it yourself with `./build.sh` (requires Xcode 26). The UI is in German.

If macOS refuses to open the app, re-sign it ad hoc and clear the quarantine flag:

```bash
codesign --force --deep --sign - /Applications/Lumen.app
```

```bash
xattr -cr /Applications/Lumen.app
```
