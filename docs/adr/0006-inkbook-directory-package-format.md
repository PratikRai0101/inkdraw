# `.inkbook` directory package with per-page JSON and content-addressed assets

Notebooks will be stored as iPadOS/macOS directory packages (`LSTypeIsPackage = YES`) containing `manifest.json`, per-page `pages/<page-uuid>.json` files using the shared Excalidraw-compatible Element schema, and deduplicated `assets/<sha256>.pdf` / image files, rather than a monolithic ZIP archive or SQLite database.

## Considered Options

- **Monolithic ZIP archive:** Easy to share as a raw blob, but editing one stroke on a large PDF notebook forces full archive repacking and multi-megabyte iCloud re-uploads (or complex unpacked shadow caches).
- **Single SQLite file per Notebook:** Fast local atomic commits, but prone to WAL corruption and unmergeable whole-file conflicts over iCloud Drive.
- **Directory package with per-page JSON + content-addressed assets (chosen):** Appears as a single file in Files/Finder while keeping autosaves incremental (~KB per edited Page), avoiding PDF re-uploads, isolating sync conflicts to individual pages, and reusing the Board Element codec.

## Consequences

- Sharing a raw `.inkbook` over non-package-aware channels (e.g., chat apps) goes through an explicit Share/Export action that emits a standard PDF or zipped archive on demand.
- External modifications to an open Board or Notebook auto-reload when clean locally, or surface a non-destructive conflict banner (`Keep Local / Load External / Duplicate Both`).
