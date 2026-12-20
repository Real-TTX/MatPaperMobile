# CLAUDE.md

Guidance for working in this repository. Keep it in sync with the code. The commands and the paths of code below are relative to `ios/` (`cd ios`);
`docs/` is at the root of the repository.

## What this is

MatPaper for iOS (native SwiftUI, iOS 17+, iPhone and iPad) in `ios/` – the phone and tablet app of [MatPaper](https://github.com/Real-TTX/MatPaper); `android/`
is a placeholder. It talks to its server through the server's API for apps with a token of the device sign-in; nothing here has its own backend.
Until 11.12.2026 the app lived in [MatMobile](https://github.com/Real-TTX/MatMobile) (`Apps/MatPaper`, history kept). Shared code is the Swift package
**MatKit** ([github.com/Real-TTX/MatKit](https://github.com/Real-TTX/MatKit), its CLAUDE.md says what is in it), taken by its tag in `ios/project.yml`;
`MATKIT_LOCAL=1 scripts/mac.sh …` builds with the checkout of MatKit beside this repository (`Development/MatKit`) instead – for changing both together
(then tag MatKit and raise `from:` here). The UI tests' base `IPadScreenshotCase` is MatKit's product `MatTestSupport`.

Bundle IDs, the app group, App Store Connect and TestFlight are those of before (the repository plays no part in them).

**iPhone and iPad** (user 11.12.2026: "dass die apps auch mobile und tablet funktionieren"): every screen is built for both. MatKit's `MatLayout`
(`Sources/MatKit/MatLayout.swift`): `@WideLayout var wide` = horizontal AND vertical size class regular – an iPad in full screen, a large window, two
thirds of a split; an iPhone held across is wide but low and stays the phone, so do Slide Over and a third of the iPad. Wide: a `NavigationSplitView`
with a sidebar instead of the `TabView` (the pages are the tabs' views, each with its own `NavigationStack`; held upright iPadOS 26 keeps the sidebar
beside the page too), forms and lists of settings no wider than a page (`.matReadableWidth()` after a `Form`/`List`: `MatLayout.readableWidth` 680
centred by `safeAreaPadding` – NOT `contentMargins`: on iPadOS 26 the page reaches under the floating sidebar, whose safe area swallowed the leading
margin; the width measured is `size.width`, which already leaves the sidebar out), grids more columns of the phone's tile size (`MatLayout.columns`:
4 → 8 upright, 11 across). A narrow window keeps exactly the phone's layout. Sheets are form sheets on the iPad by themselves. **Texts that name the
iPhone** say "iPad" there: `node scripts/device-strings.mjs` writes for every key of a German table whose English text names the iPhone a variant per
device into the stringsdicts of en.lproj and de.lproj (`NSStringDeviceSpecificRuleType`, between `<!-- device: begin/end -->`; format specifiers
work; the folder "iPhone" of a phone's backup is kept) – the code keeps its one key; `check-strings.mjs` says when they are stale. A page that loads in
`.task` must take a cancelled load quietly: the split view makes a detail page anew when it is chosen (on the phone the `TabView` kept it).

## MatPaper (`ios/`)

The phone app of MatPaper, the self-hosted DMS (as the MatPhoto app is MatPhoto's); ThixPaper is the desktop app of the same paper family. Server
contract: MatPaper's `/api/v1` (MatPaper `docs/API.md`; ThixPaper's `MatPaperClient` is the desktop client of the same contract) – refusals are
`{"errors": {"<field>": "<message>"}}`, which `MatAPIError.from` reads since 10.12.2026. Bundle `info.schmoldt.matpaper` (+ `.share`, `.widgets`), app
group `group.info.schmoldt.matpaper` (also the keychain access group), device client `matpaper-ios` (MatPaper names it "MatPaper (iOS)" since its branch
`feature/matpaper-ios`; an older MatPaper shows the raw client). User agent `MatPaper/<version> (ios)`. Accent MatPaper green: `MatTheme.paperGreen`
#268538 only as a FILL (scan button, swipe "Confirm"), `paperGreenText` (#1b6b2d light / #7fd98f dark) for text, symbols and the tint; the asset
AccentColor the same, `LaunchBackground` #268538. iOS 17 (the widgets 18).

- **Connections** (`Shared/Account.swift`): one or more MatPapers (name, address, account – never a secret) and libraries on a NAS (below) in the app group's defaults, the key of the
  device (`mp_…`, `token.<id>`) in the keychain; `Connections.currentID` = the MatPaper shown (`ConnectionSwitcher` top left with two or more).
  Sign-in in the browser: `SignInView` → `DeviceSignIn` on `/api/v1/device/start|poll`, the page `/Account/Apps/Link` in an `SFSafariViewController`;
  a sign-in of the same server and account only replaces the key (`AppModel.connected`). Removing forgets key, snapshot and files.
- **API** (`Shared/PaperAPI.swift`): `PaperMe` (`features` decide every function: `filing` + `canWrite` = `canFile` – an older MatPaper is read-only
  here; `delete`, `block`, `inbox`, `trash`, `share`, `thumbnail`, `upload-filing`, `web-view`), `PaperDocument` (every field of a newer MatPaper
  optional), `DocumentFilter` (ids, never names: `correspondent`, `type`, `tag` + `tagMatch=all`, `project`, `from`/`to`, `sort`; `view=web` = the lists
  of the browser), `DocumentChange` (a `PATCH` of only the fields set, `.null` clears), names, storage locations, suggestions, share links, the next
  archive number, `uploadRequest`. **Number ranges** (`Shared/ArchiveNumber.swift`; MatPaper's "Nummernkreise", feature `number-ranges`): `NumberRange`
  (letters, name, digits; `PaperMe.numberRanges`, the default one first, an older MatPaper's one prefix), `ArchiveNumber` = letters + number – without
  letters it is meant in any range. `DocumentChange.set(_:)` sends number and letters together; the editor shows the range only when there are several.
- **Store** (`App/PaperStore.swift`, one per connection): `snapshot.json` in Application Support/MatPaper/<id> – `me`, the names, the storage
  locations, the inbox (`review=pending`), the ignored, the newest 200 of the archive – so the app opens with the last state and works offline
  (`Status.offline` shows "Offline – Stand …"; 401 = `signedOut`). Every change goes to MatPaper first, its answer into the lists (`take`); `changed`
  makes open lists load again; `createNames` loads the names again. `DocumentQuery`: the list of a filter page by page (50, more on scrolling);
  offline the kept newest filtered on the device (`filtered`). `FileCache`: opened files in Caches/Files/<connection>/<id>-<hash of contentHash>/<file
  name> (≤ 400 MB, oldest opened go first) – an opened document opens again offline; `Thumbnails` (WebP of `/thumbnail`, memory + Caches).
- **Views** (`App/Views`): tabs Dokumente · Eingang · Scannen · Aufgaben (only an administrator of a MatPaper with `tasks`) · Einstellungen. `DocumentsView` (search always shown – text, title, a number is an
  archive number –, `FilterSheet` with `NamePicker`s, `ActiveFilters` chips, sort menu; documents still in the inbox are marked "Im Eingang" as in
  the web – not in the inbox's own rows, `DocumentRow(marksInbox:)`), `DocumentView` (the first page, a tap = QuickLook (`quickLookPreview`, PDF pages, search, markup); inbox: MatPaper's suggestions as
  buttons, "Prüfen und übernehmen", Ignorieren; filing, invoice, details, `RecognizedTextView`; Bearbeiten; "…": share the original (`ActivityView`),
  a public link for 30 days, analyse again (empty fields / everything), delete (bin, or delete and block)), `FilingEditor` (`FilingDraft.change` =
  the changed fields only; new correspondents and tags by name with `createNames`, types only for an administrator, projects never; the archive
  number with "Nächste freie"; confirming picks the storage location), `InboxView` (Wartet | Ignoriert; swipe right = confirm into the location it is
  meant for, left = ignore / delete – a red button without the destructive role, the question first), `ScanView`, `SettingsView` (MatKit's
  `MatAppHeader` at the very top: logo, "MatPaper", the version – never a server or its address), `ConnectionView`, `WelcomeView`.
- **iPad** (`App/Views/PaperSplitView.swift`): wide, `MainView` shows `PaperSplitView` – for Dokumente and Eingang a three-column `NavigationSplitView`
  (`PaperSidebar` | `DocumentsView(selection:)` / `InboxView(selection:reviewAll:)` – `List(selection:)`, rows tagged by id, no stack of their own
  | the detail in a `NavigationStack`: `DocumentLoader`, the review `InboxReviewView(onShow:)` of a waiting document – made anew only when another one
  is chosen in the list (`reviewStart`; the one it shows marks the list, `reviewShown`) – or `DocumentView` of an ignored one), for Scannen, Aufgaben,
  Einstellungen a two-column one. The columns are set, not iPadOS's `.automatic` (it showed only the empty detail across): `.all` from 1100 points,
  else `.doubleColumn`; "Einzeln durchgehen" = `.detailOnly` (the review has the width; the sidebar button brings the rest back). A sidebar row's
  `.badge` goes BEFORE its `.tag` (after it the row could not be chosen – Eingang never opened). `closeDocument` (environment) clears the choice where
  a pushed page would `dismiss` (a delete, "Show the inbox"). `DocumentView` measures its width: wide and ≥ 760 points (the review alone, held across)
  = `LargeDocumentPreview` – the file itself (`FileCache`; a PDF in `PDFFileView` = PDFKit, a picture, else the thumbnail; ↗ opens QuickLook,
  `openFile`) – beside the facts (≤ 440 points); narrower but wide the first page up to 640 points. A library on a NAS: `LibrarySplitView` (the sidebar
  beside its pages, two columns). The **scanner** follows the device: `ScanCamera` keeps an `AVCaptureDevice.RotationCoordinator` (KVO of
  `videoRotationAngleForHorizonLevelCapture`) → `rotationAngle` for the preview (`CameraPreview(angle:)`) and the photo connection, and
  `frameOrientation` for Vision and the fingerprint (`orientation(of:)`: 90 → `.right` as before, 0 → `.up`, 180 → `.down`, 270 → `.left`; the
  frame size swapped only turned); the outline found is dropped when it turns. The simulated camera draws its desk upright (held across it is cut).
  Forms, the scan page, tasks, the name browsers `.matReadableWidth()`. Tour `IPadScreenshotTests` (`MATPAPER_NARROW=1`, `test4Sidebar` every
  page from every kind of page; it decides nothing in the inbox).
- **Searching by names** (`App/Views/NameSearch.swift`, user 10.12.2026 "Wo kann man nach Tags gut suchen?"; MatPaper and a NAS library alike):
  `NameSuggestions` – the tags, correspondents, types and projects whose name contains what is typed, as chips ABOVE the results (iOS's
  `searchSuggestions` would hide the results of the text): a tap makes it a filter and empties the field; `BrowseBar` above the list while nothing is
  searched – Schlagwörter · Korrespondenten · Dokumenttypen · Projekte (`NameBrowser`: every name with its colour and number of documents, by number
  or name, searchable) and the twelve most used tags one tap each; on a document's page `FilingLinks`: its correspondent, type, project and every tag
  open the documents that have it (`DocumentResultsView` with a `DocumentQuery` of its own, `LibraryResultsView`). `DocumentFilter.add`/`only`.
- **The review of the inbox** (`App/Views/InboxReview.swift`, user 10.12.2026 "Wenn man eins abhakt, sollte das nächste kommen"): a document
  waiting opens `InboxReviewView` (also "Einzeln durchgehen" at the top right of the inbox): `DocumentView(flow: InboxFlow)` – the first page larger
  (470 pt; 420 outside the review; the rows' thumbnails 56 × 76), "2 von 7" and up/down in the bar at the top, the tab bar hidden, the decisions in the
  bar at the bottom: Löschen und sperren (or Löschen), Ignorieren, Bearbeiten (the confirm editor), **Übernehmen** at once (into the location it is meant
  for). **Delete and block / Delete** (`HoldButton`, user 11.12.2026 "mit einem Longpress … dass beides geht"): a tap asks – at the button
  (`askingHere`, iOS 26's popover beside its source; the question says the long press) –, a long press (0.6 s, a warning haptic) does it at once;
  gestures, not a `Button` (in a toolbar iOS makes a bar button item and drops an added gesture); VoiceOver: the action asks, "Sofort löschen und
  sperren" is an action of its own. Ignorieren only where MatPaper allows it: `PaperDocument.isStaged` (MatPaper 1.0.207, 10.12.2026: a file still in the staging area – an upload, a scan, an import – is confirmed or deleted, never ignored; nil from an older MatPaper = offered as before, its 409 shown) → `mayBeIgnored`, also for the swipe. Every decision shows the next document (the one that moved up into its place; `PaperStore.take` keeps a document changed in the inbox at its
  place) with a line for 4 s – ignoring and deleting into the bin can be undone (back at its place: `moveInInbox`); the last one leads to "Alles
  erledigt". A haptic per decision.
  **MatPaper's suggestions** (`GET documents/{id}/suggestions`; user 11.12.2026: a tapped one must show it was chosen) are a section of their own
  ("Vorschläge von MatPaper", in the review and on the page of a document waiting): an existing correspondent, up to three new names, the archive
  number of the label – each a row with a circle; a tap sends it at once (`PATCH`, a new name with `createNames`) and the row is checked, green and
  "Gewählt" (the trait `isSelected`, a haptic); a second tap puts the field back to what the document had when it was opened (`original`; a new
  correspondent made stays in MatPaper's list). Listed are the suggestions that differ from that original value, so a taken one stays. In the review
  "Übernehmen legt es so ab" shows what confirming files – correspondent, type, archive number, storage location – and changes with every tap.
- **MatPaper's tasks** (`App/Tasks/PaperTasks.swift`, `App/Views/TasksView.swift`; MatPaper docs/API.md "Import, export and connections", as ThixPaper's
  page Aufgaben › In MatPaper): the tab Aufgaben with Import (groups with their rules, single rules), Export, Verlauf (all/failed/running, pages of 50).
  A row: kind, schedule in words (`CronText` = ThixPaper's `DescribeCron`), next run, how the last run went; swipe right = Jetzt ausführen / Stoppen
  (`runs/cancel`), left = aus/ein (`PATCH enabled`). A rule's page: on/off, run/stop, schedule, source, target, the dry run (`preview`, window 500),
  Neu beginnen (asks), its latest runs (→ the log, a running one stops), what it brought in (→ the document). A group: its rules in order, its source
  and target. An export: backup or the filters and the target. Everything asked again every 3 s while something waits or runs. Making and changing
  rules, mailboxes, shares and passwords stays in MatPaper's browser ("In MatPaper bearbeiten" opens `System/ImportTasks` …). The phone never
  shows a password (MatPaper sends none).
- **Scan and upload** (user 10.12.2026: "schneller, live Dokumenterkennung und Ausschnitt erkennen – später anpassen"): MatPaper's own scanner
  (`App/Scan`, no VisionKit camera). `ScanCamera`: AVFoundation (`.photo`, a video output for the analysis, a photo output for the pages, the torch);
  about eight frames a second go through `DocumentDetector` (Vision's `VNDetectDocumentSegmentationRequest`, else `VNDetectRectanglesRequest` – the
  simulator has only the latter; frames read `.right` = upright portrait) → `Quad` (normalised corners, top-left origin; sorted, convex, area,
  distance, blended for a smooth outline). `AutoCapture` takes a page once the outline held still 0.8 s (corners within 2 %) and the next one only after
  another page lay there (the outline lost or moved > 8 %, or the coarse picture `Fingerprint` – 16 × 16 grey – changed > 10 %); the ring around
  the shutter shows the hold. The photo (full resolution, made upright ≤ 3000 px, `PageRenderer.upright`) is searched again, else the live outline
  counts, else the whole photo. `ScanPage` keeps the original, the quad, the quarter turns and the look (`PageFilter`: document = Core Image's document
  enhancer – the default, Settings › Scan –, photo, gray, black and white) and the page drawn (`PageRenderer.render`: perspective correction, the
  filter, the turn, ≤ 1800 px). `ScannerView`: the outline over the picture (`QuadShape`, `PictureMapping` aspect fill/fit), hints, torch, Auto/Manuell
  (`scan.automatic`), the last page with the count, Fertig. **The page Scannen** (user 11.12.2026: "Es öffnet direkt Dokument Scannen … Gibt aber noch
  Barcode Scannen? … fühlt sich komisch an"): the ways in, each with what it does (`ScanWayRow`) – Dokument scannen, Aus Fotos, Aus Dateien under
  "In den Eingang", and "Papier-Original finden › Etikett scannen" while the MatPaper has archive numbers; the camera opens on a tap
  (`scan.openWithTab`, Settings › Scan, now OFF by default), the widget, the control and `matpaper://scan` still open it at once.
  **Labels** (`App/Scan/LabelReader.swift`, `LabelViews.swift`; MatPaper README "Scanning a label with the phone"): `ScanCamera.mode` document |
  label – in label mode the frames go through `LabelDetector` (Vision's `VNDetectBarcodesRequest`: QR, Code 128 …; the simulator runs only revision 1 –
  3 and 4 find nothing there) instead of the outline; `ArchiveLabel.number` = MatPaper's `ParseAsnLoosely` (the letters of the number ranges of `/me`, a bare number, the
  default `ASN`; in the editor a bare number is meant in the range chosen); `LabelReader` as MatPaper's web scanner: a label read is shown and WAITS (`LabelResultCard`: the number, the document –
  `PaperStore.document(archiveNumber:)`: `q=RE <n>&review=any`, only the exact number and range, offline the kept ones –, Öffnen / Nochmal scannen; the one
  turned down is not offered again while it stays in the picture; a code that is no label is said, not looked up). `ScannerView(mode:labels:)` with a
  `LabelSetup` (purpose `find` or `pick(documentID:)`): the switch Dokument | Etikett at the bottom (not for `pick`), the codes framed (`CodeBox`,
  green = a label). Opened from Scannen, the scan menu at the top right of Dokumente (`scanMenu`, user 11.12.2026 "ein Dropdown … Document / Barcode": Dokument =
  `route(.scan)`, the camera of the tab Scannen; Barcode = `scanLabel`, only with archive numbers; the label mode is called "Barcode" in German) and the editor's archive number (`scanArchiveLabel`: `pick` – a number
  another document has is not offered); "Öffnen" with pages taken asks to discard them first; the route follows when the cover is gone (`onDismiss`).
  Only a MatPaper with `archiveNumbers.enabled` (a NAS library has none). DEBUG: the simulated camera in label mode holds a letter with the label
  `MATPAPER_FAKE_LABEL` (default `ASN00003`, a QR made by Core Image). Tests `LabelReaderTests`, tour `test7Labels` (32–32e, light and dark). `UploadSheet`: the pages as tiles – a tap opens `PageEditorView` (the four corners dragged on the
  original with a loupe, kept convex; turn, look, "Neu erkennen", "Ganzes Foto", a preview of the result), the menu of a tile turns, moves, deletes;
  "Weitere Seiten" opens the scanner with the pages; the title read on the device (`TitleSuggestion`: Vision, the tallest line of the upper half that
  is no date/mail/address – sent with `upload-filing` and into a library's sidecar), the MatPaper. Photos are cut and straightened as scans; Files
  go as they are. `ScanPDF`: ≤ 1240 px wide, JPEG pages. DEBUG `MATPAPER_FAKE_CAMERA=1` = `FakeCamera`: a drawn desk with the invented letter askew,
  the empty desk 0.7 s after each page (a hand takes the sheet away), then the next sheet – the real detection, auto capture and straightening run on
  it in the simulator; `MATPAPER_FAKE_SCAN=1` still skips the camera (two drawn pages).
  The **outbox**: `Outbox/outbox.json` + the files in the app group (file coordinator: app and share extension write it), done items keep no file,
  40 stay as history. `UploadService`: the background `URLSession` `info.schmoldt.matpaper.upload` (multipart body file next to the item; waits for
  network by itself, goes on after the app was left; `handleEventsForBackgroundURLSession`); `Outbox.outcome` = MatPaper's answer (`created`,
  `duplicate`, `blocked`, `nostorage`; 4xx refused with the message; 408/429/5xx/lost connection = waiting, again after a minute or on return).
- **Share extension** (`ShareExtension/`): PDFs, pictures (HEIC → JPEG), XML, ZIP from any app into the outbox and sent at once with the sheet open
  (`byShare` + `handedAt`: the app leaves such an item alone 10 minutes); what cannot go now waits for the app.
- **Widgets** (`Widgets/`, `WidgetShared/` also in the app; flag `MATPAPER_WIDGETS`): "Eingang" (small/medium with the newest titles and a scan
  button, lock screen circular/rectangular/inline; titles `.privacySensitive()`), "Scannen" (small, circular) and the control "Scannen" (iOS 18,
  `OpenScanIntent`, `openAppWhenRun` → `AppModel.route(.scan)`). They read `Widgets/summary.json` (`InboxSummary`, written by `WidgetSummary.publish`
  after every change of the inbox or the queue; reloaded only when it changed). Links `matpaper://scan|inbox|documents`,
  `matpaper://document/<id>?connection=<id>`. `WidgetGallery` (DEBUG, `MATPAPER_WIDGET_GALLERY=1`) draws them for the screenshots.
- **Libraries on a NAS** (as ThixPaper, no server; user 10.12.2026 "dann wäre es wie bei ThixPaper?"): a connection of kind `nas` (host with port,
  share, folder of the library, user; the password in the keychain `password.<id>`) is a folder of ThixPaper's format (ThixPaper `docs/FORMAT.md`):
  `Shared/LibraryFormat.swift` reads it – `LibraryMeta` = MatPaper's `.matpaper.json` (names, never ids; read loosely), `LibraryManifest`,
  `LibraryCatalog`, `LibraryNumberRanges` (`number-ranges.json`, only read; a sidecar with a number and no letters means ASN), `LibrarySearch` (the saved searches), `LibraryFile` → `PaperDocument` (the number = FNV-1a of the path, `LibraryID`; `path` set;
  `canEdit`/`isOwner` false), `LibraryLayout` (Eingang, `.thixpaper/cache/<xx>/<hash>.png|.text.json`, ThixPaper's document types, what a walk skips).
  `NAS/NASShare.swift` (SMBClient, app + share extension): paths of the library, `scan(known:)` walks every folder and reads a sidecar only when its
  time changed, `putIntoInbox` = the file under a free name in `Eingang/` (written as `.part`, renamed) plus a sidecar with `version`, `token`, the
  title, `reviewed: false`, `contentHash` (SHA-256), `generator` "MatPaper iOS <version>" – no date, correspondent or type, so ThixPaper still fills it
  from the text (it fills only an untouched inbox document); `NASProbe` lists shares and folders and reads `library.json` for the setup.
  `App/NASStore.swift` (one per library; Application Support/Libraries/<id>/snapshot.json): files, manifest, catalog, searches and the texts of
  ThixPaper's cache (≤ 400 per refresh, by content hash); one SMB connection used one call at a time (`run`), closed in the background; the search
  (`query`) also in the recognised text; thumbnails: ThixPaper's PNG of the content, else drawn here with PDFKit from the file (fetched up to 4 MB);
  files in `FileCache`. Views (`App/Views/LibraryViews.swift`): `LibraryMainView` (the same four tabs), `LibraryDocumentsView` (search, `FilterSheet`
  with the library's names, order, the saved searches of the library), `LibraryInboxView` (Eingang and not reviewed), `LibraryDocumentView`
  (QuickLook, the sidecar's fields, folder, text, share; Löschen und sperren / Löschen), `LibrarySetupView` (NAS, account, "Freigaben anzeigen", the folders browsed – a
  folder with `library.json` says "Die Bibliothek … von ThixPaper"). Settings and the welcome add one; `ConnectionView` changes its password. The
  queue sends a library's items over SMB while the app is open (`UploadService.startNAS`, no background session for SMB; the network failing = waiting
  and again after a minute); the share extension too. **Delete and block** as ThixPaper (`NASStore.delete`, its inbox swipes as MatPaper's): the file with its
  sidecar into `.thixpaper/trash/<yyyy-MM-dd HHmmss>/<its path>`, with block first its SHA-256 onto `.thixpaper/blocklist.json` (`LibraryBlock`: id =
  hash, contentHash, name, originalFileName, blockedDate, blockedBy; the file's other fields kept), a `Trashed` line in this iPhone's own journal
  `.thixpaper/journal/<LibraryDevice.id>.jsonl` (`iphone-<8 hex>`, device name "MatPaper iOS") – ThixPaper's scans and imports leave a blocked content
  out. Filing and editing stay with ThixPaper for now (the template and the sidecar must stay ThixPaper's/MatPaper's `PathTemplate` and
  `DocumentSidecar` exactly).
- No notes and no saved views in MatPaper: it has neither (10.12.2026); a library has its saved searches. The trash (`review=deleted`, restore) is in the store but has no page yet.
- Strings: English keys, `Resources/de.lproj` (app; `WidgetShared` in both tables), `ShareExtension/de.lproj`, `Widgets/de.lproj`, plurals in the
  stringsdicts; "du".
- Icon: MatPaper's icon, the icon of the Matthix icon system (Matthix.Apps `docs/ICONS.md`, 11.12.2026: one main colour as the tile, the motif in white: a filed sheet with a paper clip on #268538) – the same icon on web, desktop and iOS. Source: `Matthix.Apps/proposals/icon-system/icons/MatPaper-bleed.svg` (full bleed; once the product's own repository has `branding/icon-bleed.svg`, that one), rendered with `node Matthix.Apps/tools/icon-system/render.mjs MatPaper --png bleed 1024 AppIcon.png --rgb` (1024 px, RGB without alpha) and `… --png bleed 256 Logo.png --rgb` (`Logo.imageset`, 256 px). Never drawn by hand here (no CoreGraphics, no own SVG): when the icon changes, render both again.

## Build / test

- The project is generated: `xcodegen generate` (`project.yml`); never commit `*.xcodeproj`.
- **On the Mac mini** (`ssh mac-mini`, key `~/.ssh/mac-mini`, user `administrator`): from the PC `scripts/mac.sh <build|test|run|screenshots>` copies
  `ios/` to `~/Development/MatPaperMobile/ios` and runs `scripts/build.sh` there; every `MATPAPER_*`, `SCREENSHOT_*`, `SIM_UDID`, `LAUNCH_ARGS` and `MATKIT_LOCAL` goes along.
  `run` opens the simulator on the Mac's screen (Xcode 27: DeviceHub, there is no Simulator.app any more). A second checkout (a worktree) builds in a
  folder of its own: `MAC_DIR=Development/MatPaperMobile-<name>/ios`.
- The Mac mini has no Homebrew: XcodeGen is its release in `~/opt/xcodegen` behind the wrapper `~/bin/xcodegen` (a symlink loses its setting presets);
  `build.sh` puts `~/bin` on the PATH. Without a simulator runtime `build.sh build` still compiles (`generic/platform=iOS Simulator`).
- **iPad**: the simulator "MatMobile iPad Pro 11 (iPad-Layouts)" (`SIM_UDID=FC26D5EB-E0CE-4DC2-924F-838D232841B7`, iPad Pro 11" M5, iOS 27.2; for
  the tests and screenshots of the iPad of every app – not the person's) and "MatMobile iPhone 18 Pro Max (iPad-Layouts)" (`BB1688DE-58D0-4E35-9FE7-B7ACACFF4559`)
  to check that the phone stayed as it was. `SCREENSHOT_CLASS=IPadScreenshotTests` (every app has one, on `IPadScreenshotCase` of MatKit's product `MatTestSupport` –
  linked into the UI-test target by project.yml –; skipped on an iPhone, the phone's tours do not
  run on an iPad – they tap the tab bar): across and upright (`XCUIDevice.orientation`), light and dark (`<APP>_APPEARANCE`), and a narrow window
  (`MATPHOTO_NARROW=1` / `MATDO_NARROW=1` / `MATPAPER_NARROW=1`, DEBUG: the horizontal size class compact – XCUITest cannot make Slide Over).
  XCUIScreen gives a device held across as the upright panel: `upright` turns the picture before it is written. `scripts/ipad-shots.sh <folder>
  <names…>` makes JPEGs (≤ 1400 px, sips on the Mac) in `../docs/images/ipad/` – never one with the address of a server (no settings, no sign-in).
- **MatPaper**: `scripts/mac.sh test|screenshots|run|archive`; its own simulator "MatPaper iPhone 18 Pro Max"
  (`SIM_UDID=80F3215E-BAFD-467A-94C4-C607965674FD`), a worktree builds in `MAC_DIR=Development/MatPaperMobile-<name>/ios`. The throwaway test MatPaper: ve-docker-2
  `~/matpaper-mobile-test` (`docker compose`, image `ghcr.io/real-ttx/matpaper:latest`, http://10.10.238.204:14840, invented letters only);
  `node scripts/test-token.mjs http://10.10.238.204:14840 --seed` sets it up (admin@example.com / Start12345, archive numbers on – the eight filed
  letters carry ASN 00001 – 00008 –, a storage location "Archiv",
  eleven drawn letters – eight filed, three in the inbox (the Quittung's letterhead and web address make MatPaper suggest two new names – once the
  tour made "Bäckerei Sonnenschein GmbH", it is the existing one –; the Abschlagsplan gets the Stadtwerke by itself; a letter missing by its file name is uploaded again, so a changed letter is deleted on the test MatPaper and seeded anew) – and, for an administrator with `tasks`, two import rules ("Scanner Flur" on `/data/scanner`, "Rechnungen Postfach" switched off on an invented server) and the backup "Nachts sichern", each run once) and prints the key of a device sign-in – keep it in the scratchpad, never print or commit it.
  DEBUG hooks (`Shared/Account.swift`, `App/Scanner.swift`): `MATPAPER_SERVER` + `MATPAPER_TOKEN` = the connection `test-matpaper` (`MATPAPER_KEEP=1`
  saves it for the extensions), `MATPAPER_RESET=1` (nothing connected; a sign-in kept in memory), `MATPAPER_APPEARANCE=dark|light`,
  `MATPAPER_FAKE_CAMERA=1` (the simulated camera of the scanner), `MATPAPER_FAKE_SCAN=1` (Scan gives two drawn pages without the camera), `MATPAPER_NO_BROWSER=1` (the sign-in opens no page),
  `MATPAPER_WIDGET_GALLERY=1`. `test` hands them to the unit tests: `LiveMatPaperTests` (the store, search, thumbnail, file; a scan uploaded, filed with
  new names, changed, into the bin, back, away; ignore and back) – skipped without. The tour (`UITests/ScreenshotTests.swift`): `test1SignIn` (welcome,
  address, code – the test allows it on the test MatPaper as the test account, then the documents), `test2Tour` (documents, search, filter, a
  document, QuickLook, the editor, a tag found by typing (11b, 11c) and by browsing (12a), the inbox and its review (21: "1 von 3", down to the next; writing: 21a the bakery suggested, 21b taken – checked, named under "Übernehmen legt es so ab" –, tapped again = put back), the tab Scannen → the scanner takes two sheets by itself → the upload sheet
  with the title read → the page editor and its preview → upload → the queue → the confirm editor → a swipe "Löschen und sperren" → the question (cancelled) → the review of the scan: no Ignorieren (it is staged), Löschen und sperren in the bar → the next document with its line (22) →
  gone: it WRITES – a blocked scan stays on the test MatPaper's blocklist), then the tab Aufgaben (70 rules, 71 a rule – run now when writing –, 72 the history, 73 a log, 74 the exports); `test3TourDark` (the same without writing), `test4Widgets` (the gallery light and dark). Screenshots in `docs/images/` (none that shows the address of a server: the sign-in code and the settings stay out of the docs).
  The test NAS: Samba `matpaper-test-nas` on ve-docker-2 (`dockurr/samba`, 10.10.238.204:14446, share `Ablage`, user `matpaper`, its password in the
  scratchpad of the session, `matpaper-nas.env`), the folder `Familienablage` = ThixPaper's own `SampleDocuments` (15 invented letters, the catalog, two
  saved searches) with thumbnails and texts in `.thixpaper/cache` (made by a small console program over ThixPaper.Core, `~/matpaper-mobile-test/nas`).
  `MATPAPER_NAS_HOST` + `_SHARE` + `_FOLDER` + `_USER` + `_PASSWORD` = the connection `test-nas`, `MATPAPER_NAS_SHOW=1` shows it; `LiveLibraryTests`
  (the walk, names, a saved search, the text search, both kinds of thumbnails, a file; a scan into Eingang with its sidecar, " (2)", deleted and
  blocked: trash, blocklist, journal) and
  the tour `test5Library` (documents, the text search, a saved search, a document, QuickLook, the inbox, a scan into Eingang, deleted and
  blocked by a swipe, settings, the setup) / `test6LibraryDark`.
- CI: `.github/workflows/ios.yml` (macos-26 – the iOS 26 SDK –, dispatch and pull requests, in `ios/`; GitHub's macOS runners sometimes get no machine – dispatch again).
- **Release** (`docs/RELEASE.md`): `scripts/mac.sh archive` = an unsigned Release archive checked (every bundle – MatPhoto: app, share extension, widgets; MatDo: app and `MatDoWidgets.appex`; MatPaper: app, `MatPaperShare.appex`, `MatPaperWidgets.appex` – with `PrivacyInfo.xcprivacy`, one build
  number, no `MATPHOTO_*` / `MATDO_*` of the DEBUG hooks in the binary) – run it after a change of `project.yml` or of a DEBUG hook; `scripts/mac.sh testflight` = signed
  (automatic signing with the team key of App Store Connect, `-allowProvisioningUpdates`) and uploaded (`scripts/testflight.sh`). Over SSH the login
  keychain is locked: the script uses `matmobile-build.keychain` (its own password in `~/.appstoreconnect/keychain-password`) as the default while it
  runs. The key (`~/.appstoreconnect/private_keys/AuthKey_<id>.p8`) lies only there (chmod 600) – never in the repo, a log or a chat, never print it; `matmobile.env` holds TEAM_ID and
  ASC_ISSUER_ID. A new use of an API with a required reason (UserDefaults, free space, file times, uptime …) goes into the privacy manifests.
- **TestFlight lock**: `scripts/testflight.sh` takes `~/.appstoreconnect/testflight.lock` on the Mac (a folder with the pid), so only one upload runs at a
  time – for every app repository (they share the keychain of the builds and the key). A lock whose process is gone is taken over.
