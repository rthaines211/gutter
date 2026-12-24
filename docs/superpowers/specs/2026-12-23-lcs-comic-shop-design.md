# LCS for Mac: the comic shop look

Date: 2026-12-23. Status: Ryan picked this look (C) from three drawn directions, asked for Settings in the same colours as the rest, saw them, and said to build it.

It changes how the server-first window (`2026-12-22-lcs-server-first-layout-design.md`) looks and is laid out inside each page. What the window is for, which pages it has and what each state means stay as they were.

## The look

The Mac runs a small comic shop. Ink walls (the sidebar), a paper floor (the page), a hanging sign that says whether it's open, and comics standing on wooden shelves.

- **Ink sidebar in both themes.** The title bar carries on the colours below it: ink above the sidebar, paper above the page.
- **One loud thing per page:** the sign on Server, the covers everywhere else. Cards, labels and buttons stay quiet.
- **Sora** (the wordmark's face) for page and card headings and the sign; the system font for the rest.
- **The accent** colours the open sign, the selected Settings tab, buttons and progress. It is darkened on paper and lightened on ink until text reads at 4.5:1, for every preset.
- **Dark theme: Ink**, not pure black, so wood and paper labels still look like wood and paper. SpinRack keeps OLED Black.
- **Covers are whole**, never cropped, and stand on the shelf at their own height.

## Pages

| Page | What changed |
|---|---|
| Sidebar | The house mark, then Server, Inbox (when matching is on), Series, In Progress and Unread with counts, collections, smart lists. The views were a row of pills on the page. |
| Server | The sign (Open, Opening, Closed) with the count, the last scan and its buttons; Needs attention under it when there is any; Read on your iPad beside Folders, which gains Scan Now and series per folder; a Just in shelf. |
| Series | Shelves in one run, a sort pop-up, Filter…, search. No A–Z index or letter groups. |
| A series | Cover, credits, progress, Read #n and Show in Finder on the left; its issues on shelves, or as files in the table, on the right. |
| Settings | A panel over the window with a tab per section and form rows. |

## Choices made while building

- **Settings is a panel in the window, not a second window.** Flutter's multi-window support on the Mac is still experimental.
- **"New Smart List…" is in the File menu**, and a smart list's Edit and Delete are on its right-click menu. Deleting now asks first.
- **Selecting several issues** is in the Files view. On the shelves a click reads the issue.
- **NEW badges and grid density** don't show on the Mac. Just in and the window's width do those jobs.
- **First run and Inbox** keep their layout; they only pick up the theme.
