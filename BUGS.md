# Known bugs

Bugs that exist in the code right now. Newest first. Remove a bug once its fix is confirmed.

<!-- Copy this for each bug:

## Short name of the bug
- Found: YYYY-MM-DD
- What happens:
- How to make it happen:
- Where: file or part of the app
- Likely cause: (say "guess" if not proven)
- Related bugs:

-->

## The app can hang if a disk tool prints a lot of errors
- Found: 2026-12-27, from a note in the code; not seen happening yet
- What happens: The step never finishes.
- How to make it happen: A tool started by the app prints more than about 64 KB of errors before it ends.
- Where: `Sources/StickCore/Shell.swift`, `Shell.run`
- Likely cause: errors are read only after normal output ends, so the tool gets stuck waiting for room.
- Related bugs: none known
