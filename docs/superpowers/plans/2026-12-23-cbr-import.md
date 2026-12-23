# CBR Import Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Import `.cbr` files from Files on iPhone and iPad, exactly as `.cbz` works today.

**Architecture:** A new `lib/services/rar_unpack.dart` unpacks a RAR into the same `pages/<n>.<ext>` layout as `unpackCbzSync`. `importCbz` looks at the file's first bytes and calls one or the other. Everything after unpacking (cover, `metadata.json`, cleanup, sync) is shared and unchanged.

**Tech Stack:** Flutter, `koni_archive` 0.9 (pure Dart), Swift (`UIDocumentPickerViewController`).

**Spec:** `docs/superpowers/specs/2026-12-23-cbr-import-design.md`

## Global Constraints

- One new dependency: `koni_archive: ^0.9.0`. No native code.
- Limits: `maxUnpackedBytes` (4 GB) for all files; `maxSolidRarBytes = 512 * 1024 * 1024` for solid RAR.
- Importing is free: no `requirePro`, never `DownloadManager.enqueue`.
- `opds_client.dart` and `download_manager.dart` don't change: catalog downloads stay CBZ only.
- Unpacking runs in the import's isolate, never on the UI isolate.
- Don't `dart format` whole files. Don't commit `ios/Podfile.lock` unless this work changed it.

## Review Focus

1. A `.cbr` that is really a ZIP imports normally. → Task 2
2. A truncated `.cbr` gives a message and leaves no partial comic. → Task 2
3. A solid file over the limit is refused before anything is unpacked. → Task 2
4. `Saga 001.cbr` after `Saga 001.cbz` says "Already imported." → Task 2
5. One bad CBR in a batch doesn't stop the others. → Task 3

---

### Task 1: Prove the library on real files

A throwaway check in the session scratchpad. Nothing here is committed.

- [ ] **Step 1:** Create a scratch Dart project with `koni_archive: ^0.9.0`. Write `bench.dart <files…>`: for each file, open it with `openArchiveFile`, read every image entry with `readBytes`, and print the RAR version, solid or not, page count, unpacked MB, seconds and `ProcessInfo.maxRss`. Compile it with `dart compile exe`, and run it once per file so `maxRss` belongs to that file.
- [ ] **Step 2:** Run it on Ryan's sample CBRs. Unpack the same files with `unar` and compare the SHA-256 of every page.
- [ ] **Step 3:** Decide. Keep `koni_archive` only if all of these hold:
  - every page matches `unar`
  - at least 10 MB/s unpacked on this Mac
  - peak memory under 300 MB for non-solid files, and under 3× the unpacked size for solid ones

  Otherwise stop, report the numbers, and revise Task 2 for `unrar`. With no sample files, stop and ask for them: the library's own fixtures are too small to judge speed or memory.

### Task 2: Unpack RAR in the import

**Files:**
- Modify: `pubspec.yaml`, `pubspec.lock`
- Create: `lib/services/rar_unpack.dart`
- Modify: `lib/services/local_import.dart` (enum, `importCbz`, `importCbzSync`), `lib/providers/local_import_provider.dart` (`importProblem`)
- Create: `test/fixtures/rar/` with `synthetic_comic.cbr`, `encrypted.rar`, `encrypted_headers.rar`, `best_solid.rar`, `solid_rar4.rar` from `koni_rar/test/fixtures` in github.com/zenbaku/koni_archive (MIT), and its `LICENSE`
- Test: `test/services/local_import_test.dart`

**Interfaces, produced:**
- `LocalImportError` gains `encrypted` and `unsupported`.
- `bool isRar(List<int> head)`: true for the `Rar!\x1a\x07` signature.
- `bool isSolidRar(List<int> head)`: RAR4 is flag `0x0008` of the little-endian `u16` at byte 10. RAR5: from byte 12, read variable-length ints (7 bits per byte, low first) for header size, type and header flags, then the extra size only if header flag `1` is set, then archive flags. Solid is archive flag `4`, and only when type is `1`. Short input returns false.
- `Future<({int pageCount, int size, String firstPage})> unpackRar(String path, String pagesDir, {int maxBytes = maxUnpackedBytes, int maxSolidBytes = maxSolidRarBytes, String? fileName})`: the same record and exceptions as `unpackCbzSync`.
- `importCbzSync` becomes `Future<ImportedComic> importCbzFile(…)` with the same parameters. `importCbz` keeps its name and signature, so its callers don't change.

- [ ] **Step 1: Write the failing tests**

```dart
String rar(String name, {String? as}) => File('test/fixtures/rar/$name')
    .copySync(p.join(tmp.path, as ?? name)).path;

test('a CBR imports its pages in order', () async {
  final got = await importCbz(
      cbzPath: rar('synthetic_comic.cbr', as: 'Saga 001.cbr'), docsDir: docs, sourceId: 'local');
  expect((got.seriesName, got.number, got.pageCount), ('Saga', '1', 3));
  // pages/ holds exactly 001.png, 002.png, 003.png, each starting with the PNG signature.
});
test('a CBR that is really a ZIP imports', …);        // writeZip(tmp, 'Saga 001.cbr', …), pageCount 1
test('a CBZ that is really a RAR imports', …);        // as: 'Saga 001.cbz', pageCount 3
test('the same comic as CBZ then CBR is already imported', …);  // alreadyImported
test('password-protected files say so', …);           // both encrypted fixtures: encrypted
test('a RAR with no images', …);                      // best_solid.rar: noImages, no comic directory left
test('a truncated CBR fails and leaves nothing behind', …);  // first 600 bytes: notAZip, no comic directory
test('a CBR over the ceiling is too large', …);       // importCbzFile(…, maxBytes: 3): tooLarge
test('isSolidRar', () {
  // true: best_solid.rar (RAR5), solid_rar4.rar (RAR4). false: synthetic_comic.cbr, encrypted_headers.rar, [].
});
```

  Also set the limit on a solid file: `unpackRar(rar('best_solid.rar'), dir, maxSolidBytes: 1)` throws `tooLarge`, and `dir` is never created. In the existing "not a zip" test, the fake RAR header still expects `notAZip`. Await the three existing `importCbzSync` calls under their new name.

- [ ] **Step 2:** Run `flutter test test/services/local_import_test.dart`. Expected: the new tests fail to compile (`isSolidRar`, `encrypted` undefined).
- [ ] **Step 3: Implement.** In `unpackRar`:
  - If any file entry `isEncrypted`, fail with `encrypted` before every other check: `encrypted.rar` has no images, and must not report `noImages`.
  - For a solid file, check the total size of **all** entries against `maxSolidBytes` first, because skipped entries are decoded too. That check comes before the no-images check.
  - Keep entries that are files, aren't `pathEscapedRoot`, and pass `isPageEntry(path)`. Sort them with `compareNatural`. Then apply the no-images and `maxBytes` checks, as the ZIP path does.
  - Write each page from `openRead` to `<pageFileName(i)><ext>`, counting bytes against `maxBytes` as they arrive. Close the archive and the open file in `finally`.
  - Map errors: `EncryptedArchiveException` → `encrypted`; `UnsupportedFeatureException` → `unsupported`; `SizeLimitExceededException` → `tooLarge`; any other `ArchiveException` → `notAZip`. Let `FileSystemException` through, since a full disk isn't the file's fault.
- [ ] **Step 4:** Add the messages to `importProblem`:
  - `notAZip` → `'Not a CBZ or CBR file.'`
  - `encrypted` → `'Password-protected. Remove the password and try again.'`
  - `unsupported` → `'This kind of RAR file isn\'t supported (it may be one part of a set).'`
- [ ] **Step 5:** Run `flutter test test/services/local_import_test.dart test/services/download_whole_file_test.dart test/services/free_shelf_test.dart`. Expected: all pass.
- [ ] **Step 6:** Commit: `feat(import): unpack CBR files`

### Task 3: Let people pick a CBR

**Files:**
- Modify: `ios/Runner/AppDelegate.swift` (`ComicPicker.pick`), `ios/Runner/Info.plist` (`UTImportedTypeDeclarations`)
- Modify: `lib/screens/library_screen.dart` (the empty Library text), `CLAUDE.md` (Local source entry)
- Modify: `fastlane/metadata/en-US/description.txt`: the lines about importing files, not the OPDS line
- Test: `test/screens/local_source_test.dart`

- [ ] **Step 1:** Update the test's expected copy: `'Import CBZ files'` → `'Import CBZ or CBR files'`, and `'Not a CBZ file.'` → `'Not a CBZ or CBR file.'`. Add a test that picks `[good.cbz, encrypted.cbr, synthetic.cbr]` and expects `Imported 2 of 3` with the password message on screen.
- [ ] **Step 2:** Run `flutter test test/screens/local_source_test.dart`. Expected: the copy tests fail.
- [ ] **Step 3:** Change the Library text to `Import CBZ or CBR files to read them here.`
- [ ] **Step 4:** Add an imported type `com.ryanhaines.gutter.cbr` (description `Comic Book Archive (RAR)`, conforms to `public.data` and `public.archive`, extension `cbr`). In `pick`, add `UTType(filenameExtension:)` for both `cbz` and `cbr`. Plain `.rar` files stay unpickable.
- [ ] **Step 5:** Update `CLAUDE.md` and the description. The French, Spanish, Portuguese and German descriptions are a separate translation job before release.
- [ ] **Step 6:** Run `flutter analyze --no-fatal-infos && flutter test`. Expected: no errors, all pass.
- [ ] **Step 7:** Commit: `feat(import): pick CBR files in Files`

### Task 4: Check it on the iPad

- [ ] **Step 1:** Install the store build: `make -o check -o unlock store-ipad IPAD_DEVICE_ID=<iPad id>`.
- [ ] **Step 2:** Ryan imports the sample CBRs together with one CBZ. Check that the picker offers `.cbr`, the pages are in order, the cover shows, and the app stays usable during the largest import.
- [ ] **Step 3:** Push the branch and open a pull request with the Task 1 numbers and the result of the iPad check.
