# Unified custom ink engine across Boards and Notebooks

We will build one custom 120Hz vector and ink engine that powers both infinite Boards (`.excalidraw` v2 JSON) and paginated Notebooks (native document bundle), rather than using Apple's PencilKit for Notebooks.

## Considered Options

- **Split engines (`PencilKit` + `PDFKit` for Notebooks, custom engine for Boards):** Faster to reach an Apple-Notes-like Notebook MVP, but splits the app into two mismatched toolbars, gesture systems, and stroke formats, blocks Excalidraw rough shapes and bound arrows inside Notebooks, and breaks lossless copy-paste between Notebooks and Boards.
- **Unified custom engine, two file formats (chosen):** Requires building pen/highlighter physics, selection, and eraser tooling ourselves, but delivers identical 120Hz ink feel, shared muscle memory, full diagramming on Notebook Pages, and lossless Element interoperability across both modes.

## Consequences

- Boards preserve strict `.excalidraw` v2 JSON compatibility.
- Notebooks use a native bundle format capable of storing source PDFs, page templates, and vector Elements alongside optional OCR/search data.
- Ink latency and feel must be engineered deliberately using `coalescedTouches`, `predictedTouches`, and `estimatedPropertiesExpectingUpdates`.
