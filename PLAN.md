# One Drop

A drag-and-drop shelf for macOS, in the spirit of Dropzone's Drop Bar, Yoink and Dropover.
Start dragging anything (files, folders, images, links, text) and a small floating shelf appears.
Drop it there, carry on, and drag it out into any other app later.

## Research (2026-12-04)

| App | How the shelf appears | Notes |
|---|---|---|
| Dropzone 4/5 (Drop Bar) | Drop onto the Drop Bar icon in its grid; later versions add a floating window | Drop Bar is one feature of a bigger actions app; Dropzone 5 adds several Drop Bars |
| Yoink | Slides in at the screen edge when a drag starts | Quick Look, clear-all, stack drag-out |
| Dropover | Shake the cursor while dragging to open a floating shelf | Files, folders, images, URLs, text snippets |

How such apps detect a drag in another app: macOS has no "drag started" notification. The usual trick is
watching the system drag pasteboard (`NSPasteboard(name: .drag)`): its `changeCount` goes up when any app
starts a drag. A global `leftMouseDown` monitor (mouse monitors need no Accessibility permission) starts a
short timer while the button is held; if the drag pasteboard changed, a drag is under way. Button up = drag over.

## Stack

Native Swift (AppKit + SwiftUI, SwiftPM), not Flutter: this laptop has only the Command Line Tools and no full
Xcode, which Flutter needs for macOS builds, and the shelf needs AppKit anyway (non-activating floating panel,
global mouse monitor, `NSDraggingSource` for drag-out, file promises). Same build setup as One Lock:
`./build.sh install` makes a universal, ad-hoc signed `One Drop.app` in ~/Applications. Local only: nothing
leaves the Mac.

## v1 (now)

- Menu bar app, no Dock icon. Menu: show/hide shelf, clear, show on every drag, remove after dragging out,
  open at login, quit.
- Auto-shows on any drag at the right edge of the screen the cursor is on (remembers where you move it).
  Hides again when the drag ends if nothing was dropped and it was hidden before.
- Accepts: files and folders (kept by reference with a bookmark, so renames/moves still resolve), file
  promises (e.g. images from Safari/Chrome, saved into the app's folder), raw image data, links (with page
  title when the browser gives one), plain text.
- Drag out: one item per row, or "Drag all" as a stack. Finder gets a copy, never a move.
- Row actions: double-click opens, right-click menu (Open, Show in Finder, Copy, Remove), remove button.
- Persists across restarts (`~/Library/Application Support/One Drop/`).
- `--selftest` (store and ingest checks) and `--render <dir>` (light/dark PNGs of each state).

## v2 (built 2026-12-04)

- Global shortcut ⌃⌥D toggles the shelf (Carbon hot key, no Accessibility permission).
- Drop onto the menu bar icon.
- "Open the shelf: on every drag / when I shake a drag" (3 direction changes of 40 pt+ within 0.8 s).
- Quick Look from the right-click menu (Space on a row needs a key window or Accessibility; not done).
- Shelf hides itself when empty; picture drags carry image data as well as the file.

## v3 ideas

- Favicons for links; several shelves.

## Later

- Actions on drop (zip, resize image, AirDrop, share), like Dropzone's grid.
