# Hybrid Metal rendering pipeline with offscreen CoreText and PDFKit textures

We will render the interactive 120Hz canvas in Metal (`CAMetalLayer` / `MTKView`) while asynchronously rasterizing static text runs via CoreText and PDF page tiles via PDFKit into Metal textures at the active zoom level.

## Considered Options

- **CoreGraphics + `CALayer` tiling:** Lower initial complexity and native `CGPath`/`CGPDFPage` drawing, but CPU rasterization on a 12.9" Retina display (2732×2048 @ 120Hz, 8.33ms budget) causes tile pop-in during rapid zoom, higher thermal load, and makes GPU blend modes (such as highlighters under ink) slower.
- **Pure Metal (custom glyph/PDF rasterizers):** Maximum GPU control, but re-implementing font shaping, bidirectional text, and the PDF spec is prohibitively complex and error-prone.
- **Hybrid Metal + offscreen CoreText/PDFKit textures (chosen):** Keeps the live ink stroke, vector tessellation, pan/zoom camera, and compositing 100% GPU-bound under 8.3ms while delegating font shaping and PDF fidelity to Apple's mature frameworks off the main render loop.

## Consequences

- Active ink strokes render in a dedicated pass over cached committed-scene textures for sub-2ms incremental frame times.
- Text and PDF textures re-rasterize on background threads when zoom crosses LOD thresholds, avoiding frame drops while staying razor-sharp.
