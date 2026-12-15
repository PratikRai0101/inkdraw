# InkDraw

A native iPadOS visual thinking and note-taking app combining infinite vector boards with paginated notebooks.

## Language

**Board**:
An infinite vector canvas for diagramming and freeform visual thinking, compatible with the Excalidraw format.
_Avoid_: Whiteboard, drawing, excalidraw file

**Notebook**:
A paginated document made up of ordered Pages for linear note-taking and PDF annotation.
_Avoid_: Pad, PDF, doc

**Page**:
A fixed-size, bounded canvas inside a Notebook backed by a paper template or an imported PDF page.
_Avoid_: Sheet, slide, frame

**Element**:
Any vector item—such as a Stroke, shape, arrow, text block, or image—that can live on either a Board or a Page and be copied losslessly between them.
_Avoid_: Object, item, node, layer

**Stroke**:
A freehand Element drawn with a Pen (Ballpoint, Fountain, Brush, or Highlighter), represented as vector points that can be split into sub-strokes by partial erasing.
_Avoid_: Path, freedraw, ink mark

**Snippet**:
A reusable group of Elements saved by the user or imported from an `.excalidrawlib` pack, ready to drop onto any Board or Page.
_Avoid_: Sticker, library item, saved element, stamp

**Library**:
The visual document browser organizing folders, Boards, and Notebooks across all Locations.
_Avoid_: Shelf, home screen, workspace

**Location**:
A real directory on disk—either the app's default iCloud Drive root or a user-mounted external folder—whose files the Library opens and edits in place.
_Avoid_: Mount, vault, bucket, source
