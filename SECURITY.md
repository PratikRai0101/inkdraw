# Security policy

InkDraw runs entirely on-device and opens local files, iCloud Drive containers, and user-mounted external folders (via iPadOS security-scoped bookmarks). It has no backend server and never uploads your drawings, PDFs, or handwriting OCR data. Bugs in file handling, bookmark sandboxing, or `.excalidraw` / PDF parsing still matter, so please report them privately.

## Reporting a vulnerability

Use **[Report a vulnerability](https://github.com/PratikRai0101/inkdraw/security/advisories/new)** on GitHub. Please don't open a public issue for security problems.

Include what you found, how to reproduce it (a minimal `.excalidraw`, `.inkbook`, or PDF sample helps), and the commit or version you tested. You'll get a reply within a few days, and a fix or a plan soon after.

## What's in scope

- Malformed `.excalidraw`, `.excalidrawlib`, `.inkbook`, or PDF inputs causing crashes, memory corruption, or path traversal during import or package reads
- Security-scoped bookmark handling or `NSFileCoordinator` writes escaping a user-selected Location
- Unintended data exposure in exported PNG, SVG, or PDF files

## Supported versions

Only `main` and the latest release receive fixes.
