# Vector-split erasing and `customData` pen metadata for `.excalidraw` compatibility

All pen styles (Ballpoint, Fountain, Brush, Highlighter) save on Boards as standard Excalidraw `freedraw` elements with pen-style hints stored under the official `customData` field, and Precision Erasing splits strokes geometrically into valid vector sub-strokes rather than applying raster eraser masks.

## Considered Options

- **Mode-specific pen sets (Excalidraw-only on Boards, full pens on Notebooks):** Avoids any `customData` hints on Boards, but breaks tool consistency across the app and blocks highlighting or precision erasing on Boards.
- **Raster erase masks:** Easier to implement for partial erasing, but degrades under infinite zoom and cannot serialize into valid `.excalidraw` vector elements.
- **Standard `freedraw` + `customData` hints + geometric stroke splitting (chosen):** Keeps every Board 100% openable and lossless in web Excalidraw while giving InkDraw full GoodNotes pen physics, under-ink highlighting, and infinite-zoom precision erasing everywhere.

## Consequences

- Highlighters render in a dedicated pass beneath opaque ink in InkDraw while degrading gracefully to translucent `freedraw` strokes in web Excalidraw.
- Precision Eraser operations emit atomic undo entries replacing one parent Stroke with zero, one, or more sub-strokes.
