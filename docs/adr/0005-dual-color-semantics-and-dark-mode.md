# Dual color semantics: perceptual inversion on Boards, literal themes on Notebooks

Boards store canonical light-mode Excalidraw hex colors and apply Excalidraw's perceptual Dark Mode transform (`invert(93%) hue-rotate(180deg)`, excluding embedded images) in a Metal shader, whereas Notebooks store literal WYSIWYG ink and paper-template colors with an optional non-destructive Night Reading Invert shader for light pages and PDFs.

## Considered Options

- **Excalidraw perceptual inversion everywhere:** Preserves one color path, but prevents literal dark-paper Notebook templates and makes PDF exports diverge from what the user sees in Dark Mode.
- **Literal WYSIWYG colors everywhere:** Simplest mental model, but breaks `.excalidraw` round-tripping because white ink drawn on a dark Board becomes invisible on light-mode `excalidraw.com`.
- **Mode-appropriate color semantics (chosen):** Guarantees 100% visual parity with web Excalidraw on Boards while preserving GoodNotes-style paper templates, accurate PDF exports, and optional late-night PDF reading inversion on Notebooks.

## Consequences

- Copying Elements between a dark-mode Board and a Notebook Page converts displayed colors cleanly at the clipboard boundary so pasted content remains legible.
- Night Reading Invert on Notebooks is purely a viewport shader state and never mutates stored Element colors or exported PDFs.
