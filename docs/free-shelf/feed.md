# Free classics feed

The app's "Free classics" shelf reads one JSON file:

- Live: `https://getgutter.app/free-classics.json` (served by the site repo).
- Bundled fallback: `assets/free_shelf/free-classics.json` (also the sample feed).

The app uses its cached copy for 24 hours, then refetches (pull to refresh
forces it). If the fetch fails, or the feed's `schema` is newer than the app
reads, it shows the cached copy, else the bundled one. Editing the hosted file
updates every install within a day, no app release needed.

## Format (schema 1)

| Field | Type | Notes |
|---|---|---|
| `schema` | int | 1. Bump only for breaking changes; new optional fields don't need one. |
| `updated` | ISO date | For editors; the app ignores it. |
| `title` | string | Shelf title, "Free classics". |
| `blurb` | string | One line under the title. |
| `sections[]` | array | `id`, `title`, `items[]` (book ids in shelf order). A book can sit in more than one section. Empty sections are hidden. |
| `items[].id` | string | Stable slug, unique. |
| `items[].series` | string | Series name as it should appear in the Library. |
| `items[].number` | string or null | Issue number as text. Null for a one-shot. |
| `items[].year` | int | Cover year. |
| `items[].publisher` | string | Shown on the book and saved as the issue's publisher. |
| `items[].blurb` | string or null | One line ("Wally Wood cover"). |
| `items[].cover` | https URL | Cover image, about 400 px wide JPEG. Optional; the title shows without one. |
| `items[].download` | https URL | The CBZ. Books without an https download are hidden. |
| `items[].size_bytes`, `pages` | int or null | Optional, shown on the book. |
| `items[].credits[]` | array | `{ "role": "scan", "name": "Geo" }`. Roles in use: `scan`, `edits`, `upload`, `collection`, `scan and edits`, `book and scan`. |
| `items[].source` | object | `{ "name": "Digital Comic Museum", "url": "<the book's DCM page>" }`. |
| `items[].active` | bool | Off switch for one book without deleting it. |

The app saves the download as `<series> <number>.cbz` and imports it into the
"On this device" library, so `series` and `number` decide where it lands. Each
book's credits and source are written into the comic's `metadata.json` and show
in the reader's Credits sheet.

## Hosting the files

Covers at `https://getgutter.app/free/covers/<id>.jpg` and books at
`https://getgutter.app/free/<id>.cbz` are placeholders in the sample feed;
nothing is hosted yet. Any https host works (the feed carries full URLs). The
download is capped at 500 MB.

## Before a book goes in the live feed

1. Look through the cover and every page (no one has yet).
2. Check the issue's copyright renewal in the Catalog of Copyright Entries.
   DCM's public-domain claim is a starting point, not proof.
3. Strip DCM's added pages and scanner tag pages; rebuild as a clean CBZ.
4. Keep the scanner credit exactly as DCM lists it.

## Turning the shelf on

The app hides the shelf while `freeShelfReady`
(`lib/providers/free_shelf_provider.dart`) is false. Once the feed, covers and
books load from their real addresses:

1. Update the bundled feed to those addresses, with only the checked books.
2. Set `freeShelfReady` to true.
3. Change every line that says the app talks only to the servers you add (the
   store descriptions, `PRIVACY.md`, `privacy_sheet.dart` and the review
   notes): the shelf also loads from getgutter.app.
