# SpinRack and LCS

SpinRack reads comics on iPad and iPhone. LCS serves comics from a Mac so SpinRack can read them.

## Language

**SpinRack**:
The iPad and iPhone app for reading comics.
_Avoid_: Longbox, Gutter

**LCS**:
Local Comic Server, the Mac app that runs a **Server** and looks after the comics it serves.
_Avoid_: SpinRack for Mac, Mac reader

**Server**:
In **LCS**, the one comic server that this Mac runs. LCS connects to no other, except a **Reading server**.
_Avoid_: Source, This Mac

**Reading server**:
The comic server that holds your reading history, which Claude reads through LCS. If you turn it on in Settings, Claude can also add series to its queues, or save matches for series that need one. Each has its own switch.
_Avoid_: Homelab, remote server

**Comics folder**:
A folder, on this Mac or a network share, whose comics the **Server** serves.
_Avoid_: Source, library, root

**Offline**:
Said of a **Comics folder** that this Mac can't reach right now. Its series still belong to the library.
_Avoid_: Missing, removed

**Matching**:
Deciding which published series a series in the library is.
_Avoid_: Enrichment, tagging

**Inbox**:
The series whose **Matching** needs a person to decide.
_Avoid_: Review, review queue
