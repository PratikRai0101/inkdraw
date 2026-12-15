# InkDraw Architecture & Implementation Blueprint

> See [CONTEXT.md](../CONTEXT.md) for canonical domain terms (**Board**, **Notebook**, **Page**, **Element**, **Stroke**, **Snippet**, **Library**, **Location**) and [docs/adr/](adr/) for all architectural decisions (`0001`–`0006`).

## 1. Platform & Build Configuration

- **Target:** iPadOS 18.0+ (optimized for 12.9" M2 iPad Pro, ProMotion 120Hz, Apple Pencil 2 + M2 Hover, Magic Keyboard & Trackpad, Split View / Stage Manager multi-window).
- **Project Generation:** `project.yml` via `xcodegen` producing `InkDraw.xcodeproj`.
- **Signing & Entitlements:** Paid Apple Developer profile for physical deploy/TestFlight (`iCloud.com.inkdraw.app` ubiquity container). Keep Debug/Simulator builds working cleanly without requiring signing (`CODE_SIGNING_ALLOWED=NO` in simulator builds) and gracefully fall back to local `Documents/` if the iCloud container is unavailable on Simulator.
- **UTIs:**
  - `.excalidraw` (`com.excalidraw.scene`, conforms to `public.json`)
  - `.excalidrawlib` (`com.excalidraw.library`, conforms to `public.json`)
  - `.inkbook` (`com.inkdraw.inkbook`, conforms to `com.apple.package`, `LSTypeIsPackage = true`)

## 2. Module Layout

```text
├── CONTEXT.md
├── docs/
│   ├── ARCHITECTURE.md
│   └── adr/0001..0006
├── project.yml
├── Packages/
│   └── InkCore/                       # Pure SwiftPM package (.iOS(.v18), .macOS(.v15))
│       ├── Package.swift
│       ├── Sources/
│       │   ├── InkCore/               # Domain models, R-tree, Freehand, StrokeSplitter,
│       │   │                          # Excalidraw v2 lossless codec, ColorMath, ShapeSnapper,
│       │   │                          # InkbookPackage, UndoHistory, Camera2D
│       │   └── RoughSwift/            # Deterministic rough.js PRNG + geometry & fill generators
│       └── Tests/
│           ├── InkCoreTests/
│           └── RoughSwiftTests/
└── App/
    ├── Info.plist
    ├── InkDraw.entitlements
    └── Sources/
        ├── App/                       # InkDrawApp, WindowGroup multi-window, SharedDocumentStore
        ├── Engine/
        │   ├── Metal/                 # Shaders.metal, MetalCanvasRenderer, StrokeTessellator,
        │   │                          # CommittedLayerCache, TextureCache (CoreText/PDFKit LOD)
        │   └── Input/                 # InkCanvasView (240Hz touches, Smart Pencil-First, Hover,
        │                              # Pencil 2 double-tap, Keyboard/Trackpad, CADisplayLink)
        ├── PDF/                       # InteractivePDFController, PDFTileRasterizer, Exporter
        ├── Storage/                   # FileCoordinatorStore, LocationManager, ConflictResolver,
        │                              # LocalSearchDB (SQLite FTS5), VisionOCRIndexer, SnippetStore
        └── UI/
            ├── Library/               # LibraryView, DocumentGrid, LocationSidebar, GlobalSearch
            ├── Workspace/             # WorkspaceView, DocumentTabBar, FloatingDock, PenQuickSlots,
            │                          # InspectorPopover, NotebookPageRail, PDFOutlinePopover,
            │                          # SnippetPicker, ConflictBanner, TextEditorOverlay, ExportSheet
            └── Theme/                 # MonochromeTheme
```

## 3. Core Invariants (Non-Negotiable)

1. **Unified Engine (`ADR-0001`):** Boards and Notebook Pages render through the exact same `MetalCanvasRenderer` and `InkCanvasView`. A Notebook Page is a bounded frame with a paper template or `PDFPage` backing; Elements copy-paste losslessly between Boards and Pages.
2. **120Hz Frame Budget (`ADR-0002`):** Active strokes render incrementally in Metal over a cached committed-scene offscreen texture (`< 8.33ms` frame budget). Capture `UIEvent.coalescedTouches`, `predictedTouches`, and `estimatedPropertiesExpectingUpdates` via `CADisplayLink` at `preferredFrameRateRange = (80...120, preferred: 120)`. CoreText text runs and `PDFPage` tiles rasterize asynchronously on background queues into LOD Metal textures.
3. **Zero-Lock-In Files (`ADR-0003`):** Real `.excalidraw` and `.inkbook` files on disk are the single source of truth across iCloud Drive and user-mounted external Locations (security-scoped bookmarks + `NSFileCoordinator` atomic temp-file swaps). Thumbnails and FTS5 search indexes live in a rebuildable local app cache.
4. **Vector Pen & Precision Eraser (`ADR-0004`):** `Ballpoint`, `Fountain`, `Brush`, and `Highlighter` (rendered in a dedicated under-ink pass) serialize on Boards as standard Excalidraw `freedraw` elements with `customData.inkDraw.penStyle`. Precision Eraser splits strokes geometrically into valid vector sub-strokes (zero raster masks) and emits one atomic undo entry.
5. **Dual Color Semantics (`ADR-0005`):** Boards store canonical light-mode Excalidraw hex colors and apply Excalidraw's perceptual Dark Mode Metal shader (`invert(93%) hue-rotate(180deg)`, uninverted images). Notebooks store literal WYSIWYG colors for light/cream/dark paper templates and offer a non-destructive Night Reading Invert viewport shader. Cross-mode clipboard copy maps displayed colors cleanly.
6. **Incremental `.inkbook` Package (`ADR-0006`):** Directory bundle containing `manifest.json`, `pages/<page-uuid>.json` (reusing the Excalidraw Element JSON schema), and content-addressed `assets/<sha256>.pdf|png`. Only dirty pages write on autosave. External edits auto-reload if clean locally or display a non-destructive conflict banner (`Keep Local / Load External / Duplicate Both`).
7. **Multi-Window Consistency:** Open documents live in a shared per-URL `@MainActor` `SharedDocumentStore` so Split View / Stage Manager windows viewing the same file stay live-synced.

## 4. Phase Breakdown & Verification Gates

### Phase 1 — Foundation & 120Hz Metal Ink
- `Packages/InkCore` (`InkCore` target): Domain models (`CanvasElement`, `StrokeElement`, `PenStyle`, `BoardDocument`, `NotebookDocument`, `NotebookPage`, `PaperTemplate`), `Camera2D`, R-tree `SpatialIndex`, `PerfectFreehand` pressure/velocity variable-width polygon generator (tuned curves for Ballpoint, Fountain, Brush, Highlighter), `StrokeSplitter` (geometric Precision Eraser + Highlighter-only filter), `UndoHistory` (atomic command ring buffer), and `ColorMath`.
- `project.yml` + `App/` scaffolding with `InkDrawApp`, `MonochromeTheme`.
- `App/Sources/Engine/Metal/`: `Shaders.metal` (2D vector fill/stroke, under-ink highlighter pass, textured quad pass, committed layer compositing), `StrokeTessellator`, `CommittedLayerCache`, `MetalCanvasRenderer`.
- `App/Sources/Engine/Input/`: `InkCanvasView` (240Hz `coalescedTouches` + `predictedTouches` + `estimatedPropertiesExpectingUpdates`, `CADisplayLink` 120Hz, Smart Pencil-First touch routing with hardware palm rejection, 1-finger pan in drawing tools, 2-finger pinch/pan, 2-finger tap undo / 3-finger tap redo, Pencil 2 double-tap toggle).
- `App/Sources/UI/Workspace/`: Adaptive floating monochrome dock (repositionable top/bottom/left/right), inline 4-color & 3-width quick-slots, Zen Mode, basic canvas host.
- **Gate:** `swift test` passes all `InkCoreTests`; `xcodegen generate` + `xcodebuild` succeeds with 0 errors for iPadOS Simulator.

### Phase 2 — Full `.excalidraw` v2 Parity, `RoughSwift`, Shapes, Hover & Export
- `Packages/InkCore` (`RoughSwift` target): Deterministic Park-Miller LCG PRNG (`seed = (seed * 48271) % 2147483647`) + exact `rough.js` generators for rectangle, diamond, ellipse, line, arrow, curve, sharp/rounded corners, dashed/dotted strokes, roughness levels (0/1/2), and fills (hachure, cross-hatch, solid, zigzag).
- `Packages/InkCore` (`InkCore`):
  - Full lossless `.excalidraw` v2 JSON codec (`elements`, `appState`, `files`, unknown-field preservation via raw JSON bag so web round-trips lose zero data).
  - `ShapeSnapper`: draw-and-hold shape recognizer (rectangle, ellipse, diamond, triangle, line, arrow; defaults to `roughness: 1` on Boards, `0` on Notebooks) + magnetic arrow `startBinding`/`endBinding` (sharp, curved, elbowed routing, arrowheads, live re-routing when bound shapes move).
  - Bound container text geometry, Frames, Groups, Rotation, Z-order, Images, Lasso & Box selection hit-testing via R-tree.
- `App/Sources/Engine/`:
  - Render all Excalidraw elements in `MetalCanvasRenderer` (rough shapes, arrows, frames, images, CoreText LOD glyph textures with bundled/fallback Excalidraw font styles).
  - Excalidraw Dark Mode perceptual inversion Metal shader (`invert(93%) hue-rotate(180deg)`, uninverted images).
  - M2 Apple Pencil Hover (`UIHoverGestureRecognizer`: live brush/eraser ring, magnetic snap target dots, hover preview).
  - Laser Pointer GPU fading trail pass.
- `App/Sources/UI/Workspace/`: Compact `InspectorPopoverView` (stroke, fill, roughness, hachure, arrowheads, opacity, font, layer order, lock/group), `TextEditorOverlay` (inline double-tap & Scribble text editing inside canvas/shapes), PNG/SVG/Clipboard export.
- **Gate:** `swift test` passes `InkCoreTests` + `RoughSwiftTests` (including lossless `.excalidraw` v2 fixture round-trip & deterministic seed tests); `xcodebuild` succeeds with 0 errors.

### Phase 3 — Notebooks (`.inkbook`), Interactive PDF, Library, Search/OCR & Keyboard/Trackpad
- `Packages/InkCore`: `.inkbook` directory package model (`manifest.json`, dirty-only per-page `pages/<uuid>.json`, content-addressed `assets/<sha256>`), `.excalidrawlib` Snippet pack codec, cross-mode color-converting clipboard serializer.
- `App/Sources/Storage/`:
  - `FileCoordinatorStore` (`NSFileCoordinator` / `NSFilePresenter` atomic temp-file swap saves + non-destructive conflict detector).
  - `LocationManager` (iCloud Drive Ubiquity container with graceful local fallback + security-scoped external folder bookmarks).
  - `SharedDocumentStore` (per-URL live document registry for multi-window Split View / Stage Manager).
  - `LocalSearchDB` (SQLite3 FTS5 rebuildable cache for thumbnails, PDF text, typed text, and OCR bounding boxes).
  - `VisionOCRIndexer` (background `VNRecognizeTextRequest` indexing + Lasso "Convert Handwriting to Text").
  - `SnippetStore` (`.excalidrawlib` import + save/drop user Snippets across Boards & Notebooks).
- `App/Sources/PDF/`: `InteractivePDFController` (live `PDFDocument`/`PDFPage` backing, async LOD tile textures, TOC `PDFOutline` sidebar, tappable `PDFAnnotation` links, `PDFPage` text selection & text-line-snapping highlighter, insert/reorder/delete paper template pages between PDF pages, Night Reading Invert shader, clean vector PDF export).
- `App/Sources/UI/`:
  - Folder-backed `LibraryView` (visual thumbnail grid, nested folders, recents, favorites, mounted Locations sidebar, global FTS5 search jumping straight to highlighted matches, New Board / New Notebook / Import PDF sheets).
  - Slim collapsible `DocumentTabBar`, `NotebookPageRailView` (page thumbnails, add/duplicate/reorder/delete/template picker), `PDFOutlinePopover`, `SnippetPickerPopover`, `ConflictBannerView`.
  - Full Excalidraw keyboard shortcuts (`R/D/O/A/L/P/T/E`, `Space+drag`, `Cmd+Z/Shift+Cmd+Z/D/G/K`), trackpad two-finger scroll pan / pinch zoom / right-click context menu.
- **Gate:** Full `swift test` suite passes; full `xcodebuild` for iPadOS Simulator succeeds with 0 errors; app launches cleanly and passes end-to-end verification.
