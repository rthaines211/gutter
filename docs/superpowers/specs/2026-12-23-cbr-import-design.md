# CBR import on iPhone and iPad

Approved by Ryan, 2026-12-23.

**Intent:** people whose comics are CBR files can import them the way they import CBZ. Panels opens CBR; SpinRack's import is CBZ only.

## Goals
- `.cbr` files can be picked in "Import comics" and open like any imported comic. Importing stays free.
- The file's contents decide how it is read, not its extension: a `.cbr` that is really a ZIP works, and so does a `.cbz` that is really a RAR.
- RAR4 and RAR5, solid or not.
- Password-protected and multi-part files are refused with a message that says why.
- The CBZ rules carry over: the 4 GB limit, natural page order, unsafe names refused, nothing left behind after a failure.

## Non-goals
CB7, PDF, CBR downloads from OPDS catalogs, asking for a password, joining multi-part files, import on Mac or Android.

## Approaches
| | For | Against |
|---|---|---|
| **`koni_archive` 0.9 (picked)** | Pure Dart, MIT, RAR4 and RAR5, could add CB7 later | Young; speed on iPad unknown |
| `unrar` 0.2 (backup) | Official UnRAR code | Few users, C++ build, extra license terms |
| Apple's libarchive | Adds nothing to the app | No public header in the iOS SDK: App Review risk |

Switch to `unrar` if Task 1 of the plan misses its limits.

## Constraint found while planning
`koni_archive` keeps every page of a *solid* RAR in memory until it closes. Solid files are therefore limited to 512 MB unpacked. That number is Claude's call. Other RAR files keep the 4 GB limit and are read one page at a time.

## Left to the builder
Internal names, and the exact place of the RAR code.
