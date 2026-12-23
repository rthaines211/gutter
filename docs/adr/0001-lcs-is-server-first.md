# LCS is server-first

LCS is for people who keep comics on a Mac and read them in SpinRack on an iPad or iPhone, so its window is about running the server and looking after the library, not choosing what to read. It opens on a Server page, drops Home, Arcs, Creators and Queues, and connects to no server but its own. The Mac reader stays, opened from a series or issue, but doesn't shape the layout.

## Considered Options

- **Reading-first**, as designed in `docs/superpowers/specs/2026-12-14-spinrack-mac-app-design.md` and built first, on the assumption that most people who download the app mainly read. We dropped it because the result looked like the iPad app on a Mac and left running the server with almost no screen of its own.
- **Removing the Mac reader.** Rejected: it's already built, and useful for checking a file.

## Note, 2026-12-22

One narrow exception to "connects to no server but its own": LCS connects to a **reading server**, only so Claude can read from it. Its window still shows only this Mac's server. See the [design](../superpowers/specs/2026-12-22-claude-reading-suggestions-design.md).

The exception now covers one change: with a switch that starts off, Claude can add a series to a queue on the reading server, after the person says yes in Claude. See the [design](../superpowers/specs/2026-12-22-claude-reading-queue-design.md). Saving a match for a series works the same way, with its own switch ([design](../superpowers/specs/2026-12-23-claude-match-metadata-design.md)).
