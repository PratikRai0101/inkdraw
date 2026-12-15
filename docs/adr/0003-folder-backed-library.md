# Folder-backed Library over real filesystem files

We will build a custom in-app visual Library (thumbnails, nested folders, recents, favorites, search, multi-tab browsing) backed directly by real `.excalidraw` and `.inkbook` files in iCloud Drive and user-mounted external folders via security-scoped bookmarks and `NSFileCoordinator`, rather than using stock `DocumentGroup` or an opaque app-internal database.

## Considered Options

- **Stock iPadOS `DocumentGroup`:** Minimal UI code, but lacks a GoodNotes-class visual shelf, cross-document search, and fast tab switching between Boards and Notebooks.
- **App-internal database (SQLite / CloudKit):** Fast querying and conflict resolution, but locks Boards inside a proprietary store so external tools (web Excalidraw, desktop editors, Obsidian) cannot edit them in place.
- **Folder-backed Library over real files (chosen):** Combines GoodNotes-grade organization with zero lock-in and direct in-place editing of external folders.

## Consequences

- File reads and writes must coordinate through `NSFileCoordinator` / `NSFilePresenter` with atomic temp-file swaps to stay safe alongside iCloud Drive or third-party sync.
- Thumbnail previews, favorites, and search indexes live in a rebuildable local side-cache so the filesystem remains the single source of truth.
