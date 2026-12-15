<div align="center">

  <h1>InkDraw</h1>

  <p><strong>Native iPadOS Excalidraw boards and GoodNotes notebooks, powered by one 120Hz Metal ink engine.</strong></p>
  <p>
    Built for the 12.9" M2 iPad Pro and Apple Pencil 2.<br />
    Lossless <code>.excalidraw</code> v2 boards side by side with paginated notebooks and interactive PDF markup—stored as real files on disk.
  </p>

  <p>
    <a href="#what-it-does">Features</a> ·
    <a href="#architecture">Architecture</a> ·
    <a href="#build--run">Build &amp; run</a> ·
    <a href="https://github.com/PratikRai0101/inkdraw/issues">Issues</a> ·
    <a href="#contributing">Contribute</a>
  </p>

  <p>
    <a href="#requirements"><img src="https://img.shields.io/badge/iPadOS-18%2B-19191B?logo=apple&amp;logoColor=white" alt="iPadOS 18 or later" /></a>
    <a href="#architecture"><img src="https://img.shields.io/badge/Swift-6-E2774F?logo=swift&amp;logoColor=white" alt="Swift 6" /></a>
    <a href="docs/adr/0002-hybrid-metal-rendering-pipeline.md"><img src="https://img.shields.io/badge/Metal-120Hz-4D6BFE" alt="Metal 120Hz" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-3A3160.svg" alt="MIT License" /></a>
    <a href="https://github.com/PratikRai0101/inkdraw/stargazers"><img src="https://img.shields.io/github/stars/PratikRai0101/inkdraw?style=flat&amp;color=E6AA5A" alt="GitHub stars" /></a>
  </p>

</div>

> [!NOTE]
> **InkDraw V1 is feature-complete across Phases 1–3** (120Hz Hybrid Metal ink engine, lossless `.excalidraw` v2 parity, `.inkbook` incremental notebooks, interactive `PDFKit` layer, folder-backed Library, Vision OCR + SQLite FTS5 search, Snippets, and keyboard/trackpad multi-window support). Open `InkDraw.xcodeproj` in Xcode, pick your signing team, and deploy to your iPad Pro.

## Why InkDraw?

On an iPad Pro, note-taking and diagramming are split across two worlds that don't talk to each other:
- **Excalidraw** runs in a browser, lacks Apple Pencil 240Hz coalesced/predicted ink latency, and isn't built for annotating 100-page PDFs or taking structured notes.
- **GoodNotes** nails paginated notebooks and PDF markup, but traps your files in a proprietary database with no infinite vector boards and no `.excalidraw` round-tripping with your Mac.

InkDraw merges both on a single custom 120Hz Metal engine. Every **Board** is a real `.excalidraw` v2 JSON file you can open on `excalidraw.com` or VS Code with zero data loss; every **Notebook** is an incremental `.inkbook` package with live PDF layers and paper templates. Elements copy and paste losslessly between the two.

## What it does

### 120Hz Metal ink & Apple Pencil 2

- **240Hz touch capture at 120Hz display lock**: reads `UIEvent.coalescedTouches`, `predictedTouches`, and `estimatedPropertiesExpectingUpdates` via `CADisplayLink` over a cached committed-scene texture (`< 8.33ms` frame budget)
- **Full pen kit everywhere**: Ballpoint, Fountain, Brush, and an under-ink Highlighter that never washes out black ink
- **Vector-split Precision Eraser**: erases parts of a stroke by geometrically splitting it into valid vector sub-strokes (plus whole-stroke eraser and a Highlighter-only toggle)
- **Smart Pencil-First routing**: Apple Pencil operates the active tool with hardware palm rejection; one finger pans/scrolls while drawing, two fingers pinch-zoom, two-finger tap undoes, three-finger tap redoes
- **M2 Pro hardware polish**: 12mm Hover live brush/eraser ring and magnetic snap target dots, Pencil 2 double-tap toggle, and draw-and-hold shape snapping

### Lossless `.excalidraw` v2 Boards

- **Exact v2 JSON round-trip**: preserves unknown fields so files edited on iPad reopen cleanly on desktop Excalidraw
- **Deterministic `rough.js` rendering**: Swift port of the Park-Miller PRNG and wobble/hachure/cross-hatch/solid/zigzag fill generators
- **Diagramming primitives**: rectangles, diamonds, ellipses, bound container text, sharp/curved/elbowed arrows with magnetic bindings, frames, groups, and embedded images
- **Perceptual Dark Mode**: stores canonical light-mode hex colors on Boards and renders Excalidraw's exact `invert(93%) hue-rotate(180deg)` Metal shader (leaving images uninverted)

### Paginated Notebooks & Interactive PDFs

- **Incremental `.inkbook` packages**: directory bundles (`manifest.json`, per-page JSON reusing the Element schema, and content-addressed PDFs/images) so editing one page never re-uploads an 80MB PDF over iCloud Drive
- **Interactive PDF layer**: live `PDFPage` backing with crisp zoom at any scale, Table of Contents sidebar, tappable links, selectable/searchable text, and a highlighter that snaps to PDF text lines
- **Paper templates & Night Reading**: insert blank, ruled, grid, dotted, or Cornell pages anywhere between PDF pages, with an optional non-destructive Night Reading Invert shader

### Local-first Library, Search & Multi-Window

- **Folder-backed Library**: visual thumbnail shelf over real files in iCloud Drive plus user-mounted external folders (security-scoped bookmarks + `NSFileCoordinator` atomic saves and non-destructive conflict resolution)
- **On-device Handwriting Search & OCR**: background Apple Vision (`VNRecognizeTextRequest`) indexes handwriting alongside PDF and typed text into a rebuildable local SQLite FTS5 cache, plus Lasso "Convert to Text"
- **Snippets & Laser Pointer**: import `.excalidrawlib` packs or save any selection as a reusable Snippet across Boards and Notebooks
- **Keyboard, Trackpad & Split View**: full Excalidraw single-key shortcuts (`R`, `D`, `O`, `A`, `L`, `P`, `T`, `E`, `Space+drag`, `Cmd+K`), trackpad pan/zoom/context menus, and multi-window Split View / Stage Manager backed by a shared per-URL Document Store

## Architecture

| Part | What it owns |
| --- | --- |
| [`CONTEXT.md`](CONTEXT.md) | Canonical domain glossary (**Board**, **Notebook**, **Page**, **Element**, **Stroke**, **Snippet**, **Library**, **Location**) |
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | System blueprint, invariants, and phase verification gates |
| [`docs/adr/`](docs/adr/) | Architecture Decision Records ([`0001`](docs/adr/0001-unified-custom-ink-engine.md) – [`0006`](docs/adr/0006-inkbook-directory-package-format.md)) |
| `Packages/InkCore` | Pure SwiftPM core: domain models, R-tree spatial index, `perfect-freehand`, vector `StrokeSplitter`, `RoughSwift`, lossless `.excalidraw` codec, `ShapeSnapper`, `.inkbook` package I/O |
| `App/Sources/Engine` | Hybrid Metal 120Hz renderer, shaders, offscreen committed-layer cache, CoreText/PDFKit texture cache, and 240Hz Apple Pencil input view |
| `App/Sources/PDF` | Interactive `PDFPage` controller, outline sidebar, link/text hit-testing, and vector PDF/PNG/SVG export |
| `App/Sources/Storage` | `NSFileCoordinator` store, iCloud + external Location bookmarks, conflict resolver, SQLite FTS5 cache, Vision OCR indexer, Snippet store |
| `App/Sources/UI` | Minimalist monochrome floating dock, inline pen quick-slots, inspector popover, collapsible tab bar, and folder-backed Library |

## Build & run

### Requirements

- macOS with Xcode 16+ (iPadOS 18+ SDK)
- [`xcodegen`](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- Paid Apple Developer account for on-device iCloud Drive container & TestFlight deployment (Simulator builds work without signing)

### Commands

```bash
# Run pure Swift core & geometry unit tests
cd Packages/InkCore && swift test

# Generate the Xcode project
cd ../.. && xcodegen generate

# Build for iPadOS Simulator (unsigned)
xcodebuild \
  -project InkDraw.xcodeproj \
  -scheme InkDraw \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

Open `InkDraw.xcodeproj` in Xcode, pick your signing team, and run on your iPad Pro.

## Project status

- [x] Domain model, glossary (`CONTEXT.md`), ADRs (`0001`–`0006`), and architecture blueprint
- [x] **Phase 1**: `InkCore`, 120Hz Hybrid Metal ink engine, Ballpoint/Fountain/Brush/Highlighter, Stroke & Precision Erasers, Smart Pencil-First routing, adaptive floating dock
- [x] **Phase 2**: `RoughSwift` deterministic PRNG, lossless `.excalidraw` v2 codec, shapes/bound text/magnetic arrows, Dark Mode shader, M2 Hover, draw-and-hold snapping, PNG/SVG export
- [x] **Phase 3**: `.inkbook` directory packages, interactive PDF layer, folder-backed Library & iCloud/mounted Locations, multi-window shared Document Store, Vision OCR + FTS5 search, Snippets, keyboard/trackpad shortcuts

## Contributing

Issues and focused pull requests are welcome.

1. Read [CONTEXT.md](CONTEXT.md) and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) so terminology and invariants stay consistent.
2. Keep pure geometry, codec, and spatial logic inside `Packages/InkCore` with unit tests that pass under `swift test`.
3. Never block the 120Hz Metal render loop with CPU rasterization, OCR, or disk I/O.

## License

InkDraw is available under the [MIT License](LICENSE).

## Support the project

If InkDraw replaces your iPad whiteboard and note-taking stack, [star the repository](https://github.com/PratikRai0101/inkdraw).
