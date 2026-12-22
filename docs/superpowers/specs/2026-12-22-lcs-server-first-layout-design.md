# LCS for Mac: a server-first layout

Date: 2026-12-22. Status: decisions agreed with Ryan in a grilling session; this write-up was accepted by Ryan, who asked for it to be built.

Replaces the layout parts of `2026-12-14-spinrack-mac-app-design.md` (listed at the end). Why: `docs/adr/0001-lcs-is-server-first.md`. Terms: `GLOSSARY.md`.

## Intent

The Mac app looks like the iPad app on a Mac. It should look like what it is: the app that runs your comic server.

It's for people who keep comics on a Mac and read them in SpinRack on an iPad or iPhone. The window answers, in this order:

1. Is my server working, and can my devices reach it?
2. Does anything in my library need fixing?
3. What's in my library?

Success: someone opens LCS and can tell within seconds whether comics are being served, what address to use, and what needs attention.

## Where it stands today

- The window opens on Home, with Continue Reading first.
- The only server item in the window's navigation is the sidebar's "This Mac" footer. It opens the iPad's Servers list, which switches sources and signs out.
- After first run, no screen removes a comics folder or sets the ComicVine key. No screen at all sets the password, port or launch at login. The `app.spinrack/server` channel already supports all of these.
- Matching is off unless `localcv_db_path` is added to `config.yaml` by hand. Without it the Inbox shows "matching is disabled: set localcv_db_path".
- One offline comics folder stops the whole server (`ServerSupervisor.swift`), so the server can't prune the missing folder's series.

## Decisions

### Window and sidebar

The window opens on **Server**.

```
● Server          ← dot shows its state
  Inbox (12)      ← only with matching data
── Library ──
  Series
── Collections ──
── Smart Lists ──
```

- Home, Arcs, Creators and Queues are removed from the Mac. The iPad and iPhone keep them.
- The "This Mac" footer is removed.
- The Go menu lists only Server, Inbox (when shown) and Series, with matching shortcuts.
- LCS connects only to its own server. The Servers list, "Add server" and the Komga, Kavita and OPDS options are removed from the Mac. The iPad keeps them.

### Server page

One page, not tabs, in this order:

1. **Status:** running, scanning, starting, offline or stopped; Start, Stop and Restart; scan progress.
2. **Needs attention:** offline folders, a port conflict, a crash, series to review. Hidden when empty. Each row has the action that fixes it (Retry, use the suggested port, Show Logs, Review).
3. **Connect a device:** address, QR code, password with Show and Copy. It never claims that a device is connected.
4. **Folders:** each comics folder with online, offline or read-only status; Add and Remove.

### Series

- The series page keeps its issues table, files tab and "Not matched yet" banner.
- The large Continue button becomes a small **Read** button.
- Double-clicking an issue still opens the reader. The reader itself doesn't change.

### Inbox

- Shown only when matching is on.
- Settings gets **Choose matching data…** for people who have the file.
- LCS doesn't offer the data as a download until ComicVine's terms are checked (the gate in the December 14 spec).

### Settings

Rebuilt for the Mac with only these sections:

| Section | Contents |
|---|---|
| General | Launch at login, appearance |
| Server | Password, port |
| Metadata | ComicVine key, matching data, scan schedule |
| Reader | Page layout and direction |
| Advanced | Logs, copy diagnostics |

### Menu bar

- It's the everyday surface: copy address, start or stop, add folder. The window is for fixing or changing something.
- The icon shows a warning only when comics can't be served: an offline folder, a port conflict or a crash. Series to review never trigger it.
- It still dims when the user stops the server.

### First run

Finishing setup lands on the Server page. The last step has a **Start LCS when I log in** checkbox, ticked by default. It applies whether the user saves a ComicVine key or skips.

### Offline folders

The server keeps serving the folders that are online. An offline folder's series stay listed, but their issues don't open until it's back. Nothing is pruned because a folder is offline.

## Not in this version

- Anything that renames, moves or writes into comic files. Writeback stays disabled.
- A list of connected devices. It needs device tracking in `gutter-server`.
- Changes to SpinRack on iPad or iPhone.

## Claude's calls, open to correction

These weren't asked in the session:

- **Other servers already saved on a Mac** are ignored, not deleted. LCS uses its own server.
- **Changing the password** warns first that every connected device must be updated. **Changing the port** warns about the address in the same way.
- **Removing a folder** asks first, and says that its series leave the library but the files aren't touched.
- **Stopped or offline server:** Series still browses from the local mirror, with a banner that links to Server.
- **About, Privacy and licenses** move to the LCS menu, since the new Settings has no place for them.
- **Copy diagnostics** never includes the password or the ComicVine key.

## Build order

Five pull requests in two waves. Details: `docs/superpowers/plans/2026-12-22-lcs-server-first-layout.md`.

1. **Server page and sidebar** (wave 1).
2. **Mac Settings and Inbox gating** (wave 2, after 1 and 3).
3. **Swift plumbing, menu bar warning and the end of first run** (wave 1).
4. **`gutter-server` keeps an offline folder's series** (wave 1).
5. **Serve while a folder is offline** (wave 2, after 3 and 4). It removes the protection that stops series being deleted today, so 4 must be in first.

Until 5 ships, an offline folder still stops the server. The Server page and menu bar must say so plainly.

## Checks

- **PR 1:** widget tests that the Mac opens on Server, that removed pages can't be reached from the sidebar or menus, and that each Needs attention row appears for its state. The iPad and phone suites pass unchanged.
- **PR 2:** widget tests that Inbox hides when matching is off and that Settings has only its five sections.
- **PR 3:** Swift tests for which states show the warning; a widget test that the login checkbox is applied on both Save and Skip.
- **PRs 4 and 5:** `gutter-server` tests with two folders, one unavailable: at start, during a scan, and when a share leaves its empty mount point behind. Each must keep the offline folder's series and reading progress, and keep serving the other folder. Then a run against a throwaway library with a share really unmounted.
- Every PR is looked at in the running Mac app, on a test port and library, never the real LCS.

## What this replaces in the December 14 spec

- Replaced: the claim that most people mainly read, **Window and navigation**, the tabs in **Server area**, Komga, Kavita, OPDS and local sources on the Mac, and the Home, Arcs, Creators and Recap parts of the v1 screens.
- Changed: **First run** (where it ends), **Series detail** (the Read button), **Inbox** (hidden without matching data).
- Still stands: **Reader (Mac)**, **Architecture**, **Server work**, distribution, and the ComicVine terms gate. ⌘K was not discussed.
