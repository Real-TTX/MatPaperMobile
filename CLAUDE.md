# CLAUDE.md

Guidance for working in this repository. Keep it in sync with the code. The commands and the paths of code below are relative to `ios/` (`cd ios`);
`docs/` is at the root of the repository.

## What this is

MatPaper for iOS (native SwiftUI, iOS 17+, iPhone and iPad) in `ios/` – the phone and tablet app of [MatPaper](https://github.com/Real-TTX/MatPaper); `android/`
is the same app for Android (Kotlin, Jetpack Compose, Android 9+, `android/README.md`; MatKit's Android part is built along from its checkout beside this repository). It talks to its server through the server's API for apps with a token of the device sign-in; nothing here has its own backend.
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
4 → 8 upright, 11 across). A narrow window keeps exactly the phone's layout. Sheets are form sheets on the iPad by themselves.
Every page pushed onto a stack beside the sidebar says `.matPushedPage()` (`ground: nil` where it
stands on white): else iPadOS may lay it out as if the keyboard that was up last were still there, above all once the iPad was turned – it ended in the middle of the
screen, white below (23.12.2026; not seen in the frames XCUITest gives, only in the picture). **Texts that name the
iPhone** say "iPad" there: `node scripts/device-strings.mjs` writes for every key of a German table whose English text names the iPhone a variant per
device into the stringsdicts of en.lproj and de.lproj (`NSStringDeviceSpecificRuleType`, between `<!-- device: begin/end -->`; format specifiers
work; the folder "iPhone" of a phone's backup is kept) – the code keeps its one key; `check-strings.mjs` says when they are stale. A page that loads in
`.task` must take a cancelled load quietly: the split view makes a detail page anew when it is chosen (on the phone the `TabView` kept it).

## MatPaper (`ios/`)

The phone app of MatPaper, the self-hosted DMS (as the MatPhoto app is MatPhoto's); the desktop app is MatPaper Desktop. That one was called ThixPaper until
11.12.2026: `.thixpaper/`, `ThixPaper.Core` and the `generator` of older libraries keep the name, and so do the notes here below. The app itself says "MatPaper on your computer | MatPaper auf deinem
Computer" (`check-strings.mjs` names a text that still says Thix…). Server
contract: MatPaper's `/api/v1` (MatPaper `docs/API.md`; ThixPaper's `MatPaperClient` is the desktop client of the same contract) – refusals are
`{"errors": {"<field>": "<message>"}}`, which `MatAPIError.from` reads since 10.12.2026. Bundle `info.schmoldt.matpaper` (+ `.share`, `.widgets`), app
group `group.info.schmoldt.matpaper` (also the keychain access group), device client `matpaper-ios` (MatPaper names it "MatPaper (iOS)" since its branch
`feature/matpaper-ios`; an older MatPaper shows the raw client). User agent `MatPaper/<version> (ios)`. Accent MatPaper green: `MatTheme.paperGreen`
#268538 only as a FILL (scan button, swipe "Confirm"), `paperGreenText` (#1b6b2d light / #7fd98f dark) for text, symbols and the tint; the asset
AccentColor the same, `LaunchBackground` #268538. iOS 17 (the widgets 18).

- **Connections** (`Shared/Account.swift`): one or more MatPapers (name, address, account – never a secret) and libraries on a NAS (below) in the app group's defaults, the key of the
  device (`mp_…`, `token.<id>`) in the keychain; `Connections.currentID` = the MatPaper shown (`ConnectionSwitcher` top left with two or more, on the iPad only in the sidebar: `isBesideSidebar`).
  Sign-in in the browser: `SignInView` on MatKit's blocks as in every app of the family (`MatServer.reach` = the address as typed, else its root; `MatSignInButton` = the filled "Verbinden" below it; `MatSignInWaiting` = the
  code; `.matSignInPage` = the page full screen, never a sheet of its own round Safari; a server without https in the own network is offered "Ohne Verschlüsselung
  verbinden"; the device is called `MatDevice.label()`, which carries a mark of this iPhone, for MatPaper keeps one key per account and name);
  a sign-in of the same server (`MatServer.same`) and account only replaces the key (`AppModel.connected`). Removing forgets key, snapshot, files, pictures, `features.<id>`
  and what arrived through it in the queue (what waits stays; the question names how many and offers "Scans zuerst teilen"); an answer still on its way is thrown away (`isForgotten` of the store), and every start removes what belongs to
  no connection any more (`Leftovers.clear`: what is named by the id of a connection – a new kind has to be listed there).
  **iOS may start the app before the iPhone was unlocked for the first time** (it warms apps up after a restart): `Connections.read()` is nil while nobody can
  tell – that is no empty list –, `Connections.isLocked` = the key cannot be read yet, which is not signed out. `AppModel.isLoaded` stays false until then:
  nothing is chosen anew, written for the widgets or cleaned up, and `ensureLoaded` reads once more (the data is there, or the app is opened). A list this
  version cannot decode is kept as `connections.unreadable` when a new one takes its place.
- **API** (`Shared/PaperAPI.swift`): `PaperMe` (`features` decide every function: `filing` + `canWrite` = `canFile` – an older MatPaper is read-only
  here; `delete`, `block`, `inbox`, `trash`, `share`, `thumbnail`, `upload-filing`, `web-view`), `PaperDocument` (every field of a newer MatPaper
  optional), `DocumentFilter` (ids, never names: `correspondent`, `type`, `tag` + `tagMatch=all`, `project`, `from`/`to`, `sort`; `view=web` = the lists
  of the browser), `DocumentChange` (a `PATCH` of only the fields set, `.null` clears), names, storage locations, suggestions, share links, the next
  archive number, `uploadRequest`. **Recipients** (feature `recipients`: for whom a document is, the companies and persons of the archive; made and edited only in the
  browser): `PaperDocument.recipient`, `NameList.recipients`, `DocumentFilter.recipients` + `withoutRecipient` (`recipient=none`, one or the other). MatPaper takes a
  recipient as confirmed **only when the `PATCH` with `review: reviewed` names it**, so `PaperStore.confirm` always does – and says nothing where there is none (it may
  have been recognised meanwhile). While a document waits, another recipient brings the tags, the project and the storage location set up for it and takes those of the
  one before away: `setRecipient` sends it at once, and its answer is what counts. **Reasons** (feature `reasons`, with the suggestions): `FieldReason`; the sentences are
  `App/DocumentReasons.swift`, word for word those of the browser (MatPaper `Services/Recognition/FieldReasons.cs`, `SharedResource.de.resx`). `DocumentReasons` leaves out
  what a person entered or confirmed, and a reason is none for another value than the one it came with. **Number ranges** (`Shared/ArchiveNumber.swift`; MatPaper's "Nummernkreise", feature `number-ranges`): `NumberRange`
  (letters, name, digits; `PaperMe.numberRanges`, the default one first, an older MatPaper's one prefix), `ArchiveNumber` = letters + number – without
  letters it is meant in any range. `DocumentChange.set(_:)` sends number and letters together; the editor shows the range only when there are several, and its
  field takes a whole label: letters of a range choose it, others are refused (`FilingDraft.archiveNumber`). **A document's date is a day, kept as text**
  (`PaperDate`; `DocumentFilter` and `FilingDraft` hold the text too): a `Date` is its midnight in the time zone of the moment, another day after a flight.
  Parameters go through `query:` of `MatClient`, never into the path (a "?" there becomes `%3F`). iOS keeps no answers (`PaperAPI.session` without a
  `urlCache`; `forgetKeptAnswers` throws away once what earlier versions left there). **How long the app waits** (`PaperAPI.limit`): 30 s, but 300 s for what
  MatPaper works on before it answers – a change of a document (it may move the file into a cloud), an analysis, a dry run –, in a session of its own
  (`patientSession`: the limit of a session is the stricter one); a new call of that kind goes through `ask` and into `limit`. **`addTags` and `removeTags`
  take only texts**, the number of a tag too (`"7"`): MatPaper refuses the whole change for a JSON number there.
- **Store** (`App/PaperStore.swift`, one per connection): `snapshot.json` in Application Support/MatPaper/<id> (`PaperShelf`, an actor: the newest state
  stays, and nothing is written once the connection is gone) – `me`, the names, the storage
  locations, the inbox (`review=pending`), the ignored, the newest 200 of the archive – so the app opens with the last state and works offline
  (`Status.offline` shows "Offline – Stand …"; 401 = `signedOut`). Every change goes to MatPaper first, its answer into the lists (`take`); `changed`
  makes open lists load again; `createNames` loads the names again. **A list that was on its way while somebody decided is older than the decision**: every
  change of the lists raises `revision`, and `current` asks MatPaper once more, for the names too (three times at most, then the lists of the app stay) – a
  new way to change them has to raise it too. **MatPaper hands out 500 documents at once** and a storage search puts thousands into the inbox: the store has the
  first page of what waits and of what was ignored (`Pile`), and the next one when somebody gets there (`loadMore`; a list MatPaper changed meanwhile is read
  anew, or a document would be left out). Every number shown is `total(of:)`, never the count of `inbox`; only the first page is kept on the device. A cancelled
  load changes nothing and says nothing (`fail`). `pictureRound` rises when MatPaper is back: the thumbnails that
  could not be had are asked for again. `DocumentQuery`: the list of a filter page by page (50, more on scrolling);
  offline the kept newest filtered on the device (`filtered`). `FileCache`: opened files in Caches/Files/<connection>/<id>-<hash of contentHash>/<file
  name> (≤ 400 MB, oldest opened go first; every file goes in through `keep`, those of a NAS too) – an opened document opens again offline;
  `Thumbnails` (WebP of `/thumbnail`, memory + Caches).
- **Views** (`App/Views`): tabs Dokumente · Eingang · Scannen · Aufgaben (only an administrator of a MatPaper with `tasks`) · Einstellungen. `DocumentsView` (search always shown – text, title, a number is an
  archive number –, `FilterSheet` with `NamePicker`s, `ActiveFilters` chips, sort menu; documents still in the inbox are marked "Im Eingang" as in
  the web – not in the inbox's own rows, `DocumentRow(marksInbox:)`), `DocumentView` (the first page, a tap = QuickLook (`quickLookPreview`, PDF pages, search, markup); inbox: MatPaper's suggestions as
  buttons, "Prüfen und übernehmen", Ignorieren; filing, invoice, details, `RecognizedTextView`; Bearbeiten; its model `App/ShownDocument.swift` takes over
  document and suggestions together and asks again every 3 s while MatPaper still reads the text (`Reading.follow`), the inbox every 5 s (`followInbox`); "…": share the original (its "Save Image" needs `NSPhotoLibraryAddUsageDescription`, else iOS ends the app),
  a public link for 30 days (MatPaper makes it before the share sheet opens: closed without a choice, or when the page was left before it came
  (`ShownDocument.publicLink`), it is withdrawn, `PaperStore.sheetEnded`; `ShareSheet`
  lets UIKit present the sheet, inside a `.sheet` iOS says nothing when it is closed by a tap beside it), analyse again
  (empty fields / everything), delete (trash, or delete and block)). What the page says about the file, the text and the analysis is in `DocumentText`.
  **A file a storage search found** (`isInPlace` = `isStaged` false) lies in its location already: confirming leaves it there, unless the editor's "Nach Vorlage
  neu ablegen" is chosen (`confirm(refile:)` → `filingMode`); MatPaper reads it only on demand (`isUnread`: "Jetzt analysieren", `process`), and until then has
  no checksum to block it by (`canBeBlocked`). `FilingEditor` (`FilingDraft.changes` =
  the fields the person changed, against the document as it was when the editor opened – never against what MatPaper entered meanwhile; new correspondents and tags by name with `createNames`, types only for an administrator, projects never; the archive
  number with "Nächste freie"; confirming picks the storage location. MatPaper saves the fields before it files: after a refusal the document is read anew,
  and the draft goes on from there with what the person typed – `reread`, `FilingDraft.moved`), `InboxView` (Wartet | Ignoriert; swipe right = confirm into the location it is
  meant for, left = ignore / delete – a red button without the destructive role, the question first), `ScanView`, `SettingsView` (MatKit's
  `MatAppHeader` at the very top: logo, "MatPaper", the version – never a server or its address), `ConnectionView`, `AboutView` ("Über": the one place that says
  "MatPaper iOS", the maker, where the documents are, the pages on matthix.de), `WelcomeView` (MatKit's `MatWelcomeHeader`). The tab Aufgaben is left with
  the connection or the right that has it (`AppModel.leaveTasksIfGone`).
- **What a page says** (`App/PageState.swift`, `App/Views/ListPlaceholder.swift`): every list has a `ListState` – loading, failed (the reason and
  "Erneut versuchen": `FailedPage`, also for a page that is no list), signed out ("Neu verbinden"), empty, filled. Empty is said only once somebody has looked (`isAnswered`, `isKnown`, `isLoaded`); an
  answer from before stays while the server is away, and the `StatusBanner` (MatKit's `MatBanner`) says so: offline, "Abgemeldet." with "Neu verbinden", a failure.
  A page that asks MatPaper for something of its own tells the store of a 401 (`noticeSignOut`), and `FailedPage` and `LoadFailure` offer "Neu verbinden" in place of "Erneut
  versuchen" then. A sign-in makes a new store, and every page with it (`RootView`).
  **Every "Neu verbinden" sets `AppModel.reconnecting`**, whose sheet hangs on the root (`ReconnectSheet`: the sign-in, or the page of a NAS with the field for its
  password) – on the banner it would close with the next answer of the server, in the middle of the sign-in. `ConnectionState` is the same for a connection, in the rows of the
  settings and on its page. **What a button could not do** never goes to the end of a list: an alert (`actionError`, inside the `NavigationStack` on every page of it: around the stack
  it never comes on the iPad while a page is pushed), or – on the page of a document –
  `ErrorSection` below the preview, which is scrolled to. Its text is `ErrorText.of` / `NASError.text`, nil for something that was cancelled; the button is
  off while it works. Tags in a page wrap (`FlowLayout`), in a row of a list they stay on one line; chips, dots and small buttons have 44 pt (`chipTarget`), and rows of chips scroll to the edges of the list (`chipRow`).
- **Buttons never lie over one another** (26.12.2026, user, first in MatDo: "teilweise sind die buttons in der ios app übereinander oder an der falschen stelle").
  Since iOS 26 the buttons of a bar are glass that floats over the rows. *The bar has a ground* (`App/Views/PageBars.swift`): every form, sheet and page with a small title
  gets `.solidBar()` in the colour of the page (`Color(.systemBackground)` for a plain list), every page with a large one `.pageBar()` (iOS's hard edge, on the iPad too – a
  ground would cover that title). *The review has a bar of its own at the bottom* (`DocumentView.reviewBar`), never `.bottomBar`: with all four decisions iOS put "Übernehmen"
  into a "…". *Nothing wide in a bar*: the switcher of the connections is a symbol, never their name, and the title of a sheet between two words
  (`sheetTitle`) gets smaller before it is cut off; with large letters iOS may still leave one out between two wide buttons ("Bearbeiten" on the iPhone). *Large letters rearrange, they are not cut off*: the archive number stands above its two buttons, the page editor's tools in two rows,
  the choices of a label one below the other, a menu of names wraps (`NameMenu` – iOS's own menu picker measures that wrongly); only the scanner's buttons over the picture and the
  review's bar with its notice stop growing at `.xxxLarge`, as iOS's own. On an iPhone held across the card of a label takes the place of the scanner's hint: there is no room for both. *A question is an `.alert`* with its own "Cancel": a `confirmationDialog` is a popover at the view it hangs on, without a way back,
  and with large letters it cuts off its answers. *The field of a search is always there* (`pageSearch`). `UITests/LayoutCheck.swift` measures it (the file is the same in every app of the
  family), `LayoutTests` goes through every page at its top, scrolled and at its end, with usual and large letters, on the iPhone and the iPad, and fails on two controls over one
  another and on one off the screen; what only shows through under a bar is seen on the pictures (`<name>.layout.txt` beside each says what lies over what).
- **iPad** (`App/Views/PaperSplitView.swift`): wide, `MainView` shows `PaperSplitView` – for Dokumente and Eingang a three-column `NavigationSplitView`
  (`PaperSidebar`, with MatKit's `.matSidebar` right behind the `List` | `DocumentsView(selection:)` / `InboxView(selection:reviewAll:)` – `List(selection:)`, rows tagged by id, `.chosenRowFill()` behind the list (white on the light green of the dark appearance cannot be read; cut off at the column: its green shone through the sidebar), no stack of their own
  | the detail in a `NavigationStack`: `DocumentLoader`, the review `InboxReviewView(onShow:)` of a waiting document – `InboxChoice` (`App/InboxChoice.swift`): every tap in the list begins a review of its own, the
  one it shows is the one marked, and decided by a swipe in the list (`decided`) it makes room for the next one – or `DocumentView` of an ignored one), for Scannen, Aufgaben,
  Einstellungen a two-column one. The columns are set, not iPadOS's `.automatic` (it showed only the empty detail across): `.all` from 1100 points,
  else `.doubleColumn` (with the accessibility sizes of the text the sidebar is 320 – 390 points wide, `SidebarWidth`, and its words are never broken); "Einzeln durchgehen" = `.detailOnly` (the review has the width; the sidebar button brings the rest back). A sidebar row's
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
  `searchSuggestions` would hide the results of the text; `NameMatch`, whose id has the kind in it: a tag and a project may have the same number): a tap
  makes it a filter and empties the field; `BrowseBar` above the list while nothing is
  searched – Schlagwörter · Korrespondenten · Dokumenttypen · Projekte (`NameBrowser`: every name with its colour and number of documents, by number
  or name, searchable) and the twelve most used tags one tap each; on a document's page `FilingLinks`: its correspondent, type, project and every tag
  open the documents that have it (`DocumentResultsView` with a `DocumentQuery` of its own, `LibraryResultsView`). `DocumentFilter.add`/`only`.
- **The review of the inbox** (`App/Views/InboxReview.swift`, user 10.12.2026 "Wenn man eins abhakt, sollte das nächste kommen"): a document
  waiting opens `InboxReviewView` (also "Einzeln durchgehen" at the top right of the inbox): `DocumentView(flow: InboxFlow)` – the first page larger
  (470 pt; 420 outside the review; the rows' thumbnails 56 × 76), "2 von 7" and up/down in the bar at the top, the tab bar hidden, the decisions in a
  bar of its own at the bottom (`reviewBar`): Löschen und sperren (or Löschen), Ignorieren, Bearbeiten (the confirm editor), **Übernehmen** at once (into the location it is meant
  for). **Delete and block / Delete** (`HoldButton`, user 11.12.2026 "mit einem Longpress … dass beides geht"): a tap asks
  (an alert, which says the long press), a long press (0.6 s, a warning haptic) does it at once;
  gestures, not a `Button` (in a toolbar iOS makes a bar button item and drops an added gesture); VoiceOver: the action asks, "Sofort löschen und
  sperren" is an action of its own. Ignorieren only where MatPaper allows it: `PaperDocument.isStaged` (MatPaper 1.0.207, 10.12.2026: a file still in the staging area – an upload, a scan, an import – is confirmed or deleted, never ignored; nil from an older MatPaper = offered as before, its 409 shown) → `mayBeIgnored`, also for the swipe. Every decision shows the next document (the one that moved up into its place; `PaperStore.take` keeps a document changed in the inbox at its
  place) with a line for 4 s (with VoiceOver it is read out and stays until the next decision; with "Reduce Motion" nothing slides) – ignoring and deleting a filed document into the trash can be undone (back at its place: `moveInInbox`); the last one leads
  to "Alles erledigt". What comes next is up to `InboxRound` (`App/InboxRound.swift`, without a view, so the tests walk it): it fetches the next page of a long
  inbox 20 documents before the end, and it is done only when nothing waits in MatPaper either – else it says why the next one did not come. A haptic per
  decision. **A document that was never filed has no trash**: MatPaper deletes a staged file with its document, for good
  (`PaperDocument.losesFile` = `isStaged`, of an older MatPaper: pending) – every question and button says so (`DeleteText`: "Endgültig löschen"), and
  there is nothing to undo.
  **For whom it is** stands first under "Übernehmen legt es so ab" (only when the archive has recipients, `PaperStore.showsRecipient`): `RecipientPicker`, a menu whose choice is sent
  at once; tags, project and location below it follow. The same menu in the editor: a waiting document takes the choice at once there too (`FilingEditor.choose`, the
  draft goes on from the answer, tag by tag), and "Abbrechen" puts the recipient back; a filed one takes it with "Sichern". `ReasonLine` (`App/Views/ReasonViews.swift`) below a field =
  why it has its value: at once for a guess ("Bitte prüfen: …"), the recipient, the correspondent and what a recipient brought, the others behind a tap on the row (✦, `ReasonedFact`).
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
  and target. An export: backup or the filters and the target. Everything asked again every 3 s while something waits or runs; the lists are the model
  `App/Tasks/TaskBoard.swift` (`actionError` stays through a refresh; another filter of the history empties it at once, and an answer that comes too late is
  dropped; a quiet reload keeps the further pages of the history that are here, `renew`, and leaves the history alone while its next page is on the way: the end of a
  list asks for that only once, when it comes in sight – so `loadMoreRuns` and `DocumentQuery.reload` ask again for a page a new list has overtaken), the three pages share `App/Tasks/TaskPage.swift`. **A page that follows MatPaper takes everything over at once**, after the last answer: SwiftUI ends a
  `.task(id: isBusy)` the moment the page shows the end, and what it still asks for then never comes. Making and changing
  rules, mailboxes, shares and passwords stays in MatPaper in the browser ("In MatPaper bearbeiten" opens the form of the task, `Connection.editPage`). The phone
  never shows a password (MatPaper sends none). The sentences are in `TaskTexts`: a dry run shows everything that matches, also what the rule brought in long
  ago, and only a part of a large source – it says nothing about the next run; a backup counts its one archive, so no number of documents is shown for it.
- **Scan and upload** (user 10.12.2026: "schneller, live Dokumenterkennung und Ausschnitt erkennen – später anpassen"): MatPaper's own scanner
  (`App/Scan`, no VisionKit camera). `ScanCamera`: AVFoundation (`.photo`, a video output for the analysis, a photo output for the pages, the torch);
  about eight frames a second go through `DocumentDetector` (Vision's `VNDetectDocumentSegmentationRequest`, else `VNDetectRectanglesRequest` – the
  simulator has only the latter; frames read `.right` = upright portrait) → `Quad` (normalised corners, top-left origin; sorted, convex, area,
  distance, blended for a smooth outline). `AutoCapture` takes a page once the outline held still 0.8 s (corners within 2 %) and the next one only after
  another page lay there (the outline lost or moved > 8 %, or the coarse picture `Fingerprint` – 16 × 16 grey – changed > 10 %); the ring around
  the shutter shows the hold. The photo (full resolution, made upright ≤ 3000 px, `PageRenderer.upright`) is searched again, else the live outline
  counts, else the whole photo. `ScanPage` = its picture on the disk, its `Settings` (the quad, the quarter turns, the look – `PageFilter`: document = Core
  Image's document enhancer, the default, Settings › Scan –, photo, gray, black and white) and a small preview; the page itself is drawn from the picture
  whenever it is needed (`rendered()`, `PageRenderer.render`: perspective correction, the filter, the turn, ≤ 1800 px), one at a time – thirty of them
  would not fit into the memory.
  **No scan gets lost** (`App/Scan/ScanDraft.swift`): a `ScanDraft` is on the disk from its first page on – `Application Support/Drafts/<id>/` with
  `0001.jpg` … and `draft.json` (order, edges, turns, looks; a picture without an entry is still a page) –, because iOS may end the app at any moment.
  It goes only when it is in the queue or the person gives it up, and that is always asked. `ScanDrafts.left` are those begun and not uploaded: offered
  once per start ("Scan fortsetzen?", `LeftScanOffer`) and on top of the page Scannen (`DraftRow`). A page that cannot be written is no page (the scanner
  says it and goes on), one being taken counts already (closing the scanner waits for it and then asks), `ScanPDF.make` throws rather than leave one
  out, `PhotoPages` counts the photos that could not be loaded.
  `ScannerView`: the outline over the picture (`QuadShape`, `PictureMapping` aspect fill/fit), hints (a page that was not taken is said for 5 s; a camera
  that iOS took away says why – `ScanCamera.interruption` – with the shutter off; one that may not be used has the way to the settings), torch (only where the camera has one, `hasTorch`), Auto/Manuell
  (`scan.automatic`), the last page with the count, Fertig. **The page Scannen** (user 11.12.2026: "Es öffnet direkt Dokument Scannen … Gibt aber noch
  Barcode Scannen? … fühlt sich komisch an"): the ways in, each with what it does (`ScanWayRow`) – Dokument scannen, Aus Fotos, Aus Dateien under
  "In den Eingang", and "Papieroriginal finden › Barcode scannen" while the MatPaper has archive numbers; the camera opens on a tap
  (`scan.openWithTab`, Settings › Scan › "Kamera sofort öffnen", OFF by default), the widget, the control and `matpaper://scan` still open it at once.
  **Labels** (`App/Scan/LabelReader.swift`, `LabelViews.swift`; MatPaper README "Scanning a label with the phone"): `ScanCamera.mode` document |
  label – in label mode the frames go through `LabelDetector` (Vision's `VNDetectBarcodesRequest`: QR, Code 128 …; the simulator runs only revision 1 –
  3 and 4 find nothing there) instead of the outline; `ArchiveLabel.number` = MatPaper's `ParseAsnLoosely` (the letters of the number ranges of `/me`, a bare number, the
  default `ASN`; in the editor a bare number is meant in the range chosen); `LabelReader` as MatPaper's web scanner: a label read is shown and WAITS (`LabelResultCard`: the number, the document –
  `PaperStore.document(archiveNumber:)`: `q=RE <n>&review=any&sort=asn`, only the exact number and range – `q` also finds the number in the text of any
  document, so it reads on (pages of 500) until the number is there or those without one begin; a bare number = the first range that has it –, offline the
  kept ones –, Öffnen / Nochmal scannen; the one turned down is not offered again while it stays in the picture, and a lookup broken off counts as that; a
  code that is no label is said, not looked up). `ScannerView(mode:labels:)` with a
  `LabelSetup` (purpose `find` or `pick(documentID:)`): the switch Dokument | Barcode at the bottom (not for `pick`), the codes framed (`CodeBox`,
  green = a label). Opened from Scannen, the scan menu at the top right of Dokumente (`scanMenu`, user 11.12.2026 "ein Dropdown … Document / Barcode": Dokument =
  `route(.scan)`, the camera of the tab Scannen; Barcode = `scanLabel`, only with archive numbers; the label mode is called "Barcode" in German) and the editor's archive number (`scanArchiveLabel`: `pick` – a number
  another document has is not offered); "Öffnen" with pages taken asks to discard them first; the route follows when the cover is gone (`onDismiss`).
  Pages taken after switching to Dokument in the scanner of the page Dokumente go up on the page Scannen (`AppRoute.scanned`, the draft's id).
  Only a MatPaper with `archiveNumbers.enabled` (a NAS library has none). DEBUG: the simulated camera in label mode holds a letter with the label
  `MATPAPER_FAKE_LABEL` (default `ASN00003`, a QR made by Core Image). Tests `LabelReaderTests`, tour `test7Labels` (32–32e, light and dark). `UploadSheet`
  (with pages no swipe closes it, Abbrechen asks): the pages as tiles – a tap opens `PageEditorView` (the four corners dragged on the
  original with a loupe, or moved by VoiceOver's actions left, right, up and down, kept convex; turn, look, "Neu erkennen", "Ganzes Foto"; `PageEdit`: turning and a look show the result, the outline the original),
  the menu of a tile turns, moves, deletes;
  "Weitere Seiten" opens the scanner with the pages; the title read on the device (`TitleSuggestion`: Vision, the tallest line of the upper half that
  is no date/mail/address – sent with `upload-filing` and into a library's sidecar), for whom it is ("Automatisch" = MatPaper finds out; the names are kept per connection, `ConnectionFeatures.recipients`;
  `OutboxItem.recipient`, dropped when the item is sent elsewhere or MatPaper has it no longer), the MatPaper. Photos are cut and straightened as scans; Files
  go as they are, but for pictures MatPaper does not read, or not upright (HEIC and GIF → JPEG; a JPEG with an EXIF orientation, which MatPaper passes over, is
  turned; a TIFF stays, for its other pages: `Shared/UploadFile.swift`, also of the share extension, which also names every file
  that could not be taken and refuses for a library what it cannot show: archives). Names and titles go to MatPaper in NFC (`Outbox.whole`): its search takes
  an umlaut in two pieces for other letters. `ScanPDF`: ≤ 1240 px wide, JPEG pages, 150 dots an inch – a page has the size of the paper. DEBUG `MATPAPER_FAKE_CAMERA=1` =
  `FakeCamera` (`denied` = without the right to the camera, `interrupted` = beside another app): a drawn desk with the invented letter askew,
  the empty desk 0.7 s after each page (a hand takes the sheet away), then the next sheet – the real detection, auto capture and straightening run on
  it in the simulator; `MATPAPER_FAKE_SCAN=1` still skips the camera (two drawn pages); `MATPAPER_DRAFTS=clear` starts without the scans and the queue an earlier run left, `MATPAPER_SHELF=clear`
  without the lists it kept.
  The **outbox**: `Outbox/outbox.json` + the files in the app group (`OutboxFolder`; file coordinator: app and share extension write it), done items keep
  no file, 40 stay as history. A file goes only after the list was written, and back to its place when it could not be (`add`, `update` throw
  `OutboxError`); entries are read one by one and leniently (new fields of `OutboxItem` into its `init(from:)`), a list with a broken one is kept as
  `outbox.broken-<date>.json`; files without an entry come back at the start, refused as "Wiedergefunden" (`recover`); a list that cannot be read now
  (before the first unlock) is an error, never an empty queue. `UploadService`: the background `URLSession` `info.schmoldt.matpaper.upload` (multipart
  body file next to the item; waits for network by itself, goes on after the app was left; `handleEventsForBackgroundURLSession`).
  **An item is sent once at a time**: each time is an `UploadAttempt` (id and number, also the `taskDescription`), taken in the process (`UploadClaims`) and
  booked in the list (`Outbox.begin`) before anything goes, with a body file of its own (`<id>.<n>.body`); only the last one says what becomes of the item
  (`Outbox.finish`), and an item that arrived is never changed again. Files chosen together are all added first, then one `resume()` sends them.
  `Outbox.outcome` = what an answer makes of the item: **done only by MatPaper's own answer and only as a whole** (`created`, `duplicate`, `blocked`);
  a 200 that is none of MatPaper's (a Wi-Fi's sign-in page) leaves it waiting; an archive that is empty or arrived in part, `nostorage` and a word of a
  later MatPaper this app does not know are refused with their reasons and keep the file, 4xx with MatPaper's message; 401 = waiting with `needsSignIn`: nobody
  tries again, the row offers "Neu verbinden", and the next sign-in sends it; a lost connection = waiting, again after a minute or on return. **An answer that decided nothing** (`Outbox.answer`: 408, 429, 5xx, none of
  MatPaper's) = waiting with a pause that grows (1, 2, 4 … 30 minutes, or what `Retry-After` asks for; `delays`, `notBefore`), and the tenth 5xx is a refusal:
  a document MatPaper fails at every time does not go up for ever. Pulling the queue down (`resume(asked:)`) and "Try again" (`startOver`) wait for nothing.
  An item whose key cannot be read yet waits without an attempt. `OutboxTarget` = the place behind a connection (address and account, or share and folder): a connection
  removed and added again takes over what waited for it (`Outbox.adopted`); else its row offers "Senden an" another one and "Datei teilen". What the
  session holds (it waits for the network by itself, for days if it has to; the row says "Wartet auf die Verbindung" until something of it went) stays in the
  hands of the person, and comes back into the queue when its connection goes or gets a new key (`takeBack`). Deleting what has not arrived always asks. `ErrorText` = what went wrong with a server in a sentence, never the text of iOS or of HTTP.
- **Share extension** (`ShareExtension/`): PDFs, pictures (HEIC → JPEG), XML, ZIP from any app. `Shared/ShareIntake.swift` (there, so the tests reach it) puts
  **all of them into the outbox first**, then sends one after the other with the sheet open (`byShare` + `handedAt`: the app leaves such an item alone 10
  minutes, `performExpiringActivity` lets it finish); closing the sheet gives the rest to the app at once (`close`), what cannot go now waits for the app, what
  was refused stays in its queue. An extension has about 120 MB of memory: files are moved, never read as a whole, pictures drawn at 3000 px at most. The names
  other apps give are made file names (`UploadFile.name`: no slash, no point in front, the extension of what it is). An app may hand over a picture and no
  file of it (the editor of a screenshot): iOS writes an archive of its own into the "file" then, so the picture is asked for itself and goes as a JPEG.
- **Widgets** (`Widgets/`, `WidgetShared/` also in the app; flag `MATPAPER_WIDGETS`): "Eingang" (small/medium with the newest titles and a scan
  button, lock screen circular/rectangular/inline; titles `.privacySensitive()`), "Scannen" (small, circular) and the control "Scannen" (iOS 18,
  `OpenScanIntent`, `openAppWhenRun` → `AppModel.route(.scan)`). They read `Widgets/summary.json` (`InboxSummary`, written by `WidgetSummary.publish`
  after every change of the inbox or the queue – not before the connections could be read –; reloaded only when it changed). Links `matpaper://scan|inbox|documents`,
  `matpaper://document/<id>?connection=<id>`. `WidgetGallery` (DEBUG, `MATPAPER_WIDGET_GALLERY=1`) draws them for the screenshots.
- **Libraries on a NAS** (as ThixPaper, no server; user 10.12.2026 "dann wäre es wie bei ThixPaper?"): a connection of kind `nas` (host with port –
  `NASAccount.split`, nil for one that cannot be: SMBClient ends the app on it –, share, folder of the library, user; the password in the keychain
  `password.<id>`) is a folder of ThixPaper's format (ThixPaper `docs/FORMAT.md`):
  `Shared/LibraryFormat.swift` reads it – `LibraryMeta` = MatPaper's `.matpaper.json` (names, never ids; read loosely), `LibraryManifest`,
  `LibraryCatalog`, `LibraryRecipients` (`recipients.json`, only its names are read; agreed with MatPaper Desktop 23.12.2026; the sidecar has `"recipient": "<name>"`, a saved search
  `recipient` or `withoutRecipient`; sidecars an app without recipients has read are read once more, those since 23.12.2026: `LibraryFile.isComplete`), `LibraryNumberRanges` (`number-ranges.json`, only read; a sidecar with a number and no letters means ASN), `LibrarySearch` (the saved searches:
  their `scope` becomes `DocumentFilter.part`, one this app does not know is not offered, every tag counts, a name that is gone finds nothing), `LibraryFile` → `PaperDocument` (the number = FNV-1a of the path, `LibraryID`; `path` set;
  `canEdit`/`isOwner` false), `LibraryLayout` (Eingang, `.thixpaper/cache/<xx>/<hash>.png|.text.json`, ThixPaper's document types, what a walk skips).
  `NAS/NASShare.swift` (SMBClient, app + share extension): paths of the library, `scan(known:)` walks every folder and reads a sidecar only when its
  time changed (one that cannot be read alone keeps what is known, with the time of then, so the next walk asks again; a folder this account may not open costs
  no other one, and what is known of it stays; a connection that breaks off ends the
  walk; a file without a sidecar waits in the inbox, wherever it lies, `LibraryFile.isPending`), `putIntoInbox` = the file under a free name in `Eingang/` (written as
  `.part`, renamed) plus a sidecar with `version`, `token`, the
  title, the `recipient` chosen, `reviewed: false`, `contentHash` (SHA-256), `generator` "MatPaper iOS <version>" – no date, correspondent or type, so ThixPaper still fills it
  from the text (it fills only an untouched inbox document); `token` = the id of the queue's item, so an attempt that broke off is completed, never made
  a second document (`again`). `NASProbe` lists shares and folders and reads `library.json` for the setup; the first contact is tried again for 10 s while
  iOS asks about the local network and keeps the app out (`firstContact`). **What it writes is whole or not at all** – a
  connection may break off after every step, and other computers read along: SMB puts nothing in the place of another file, so `write` moves the old one
  aside (`.<name>.old`) and back when the new one does not get there (`putBack`: at the latest with the next refresh); the blocklist and the journal are
  changed only when they were read (`textForChange`, the pure `LibraryTexts`; only `.notFound` of a `NASError` means that there is no file); `move` takes the
  sidecar along or puts the file back. `NASFiles` is the share below it (`SMBConnection`; `FakeShare` of the tests breaks off, refuses or hangs where it is told to). Names are made NFC (SMBClient
  composes only the new ones). **Nothing waits for a NAS for ever** (SMBClient has no timeout of its own): `PatientFiles` around the share gives up after
  `Patience` (10 s to connect, 40 s without an answer – progress counts as one –, 3 s to close). A NAS moves up to 8 MB per answer, a minute and more over a
  slow line: `SMBConnection` reads a file 1 MB at a time (not with SMBClient's `download`, which also ends the app when the iPhone is full), and a file
  written gets time by its size (`answer(to:)`). `NASError` = what went wrong by its type and its status, in
  a sentence; `.unreachable` alone is one for later (`isTransient`: the queue waits), `.other` keeps the raw text to itself. An account that is refused while the
  app only looked (`onLooking`) may not open the folder; only a write says that it may not write.
  `App/NASStore.swift` (one per library): files, manifest, catalog, searches, number ranges (`snapshot.json`; a refresh reads the walk last, so a connection
  that breaks off takes nothing away) and the texts of ThixPaper's cache (`texts.json`; by content
  hash, ≤ 400 per refresh, behind the refresh – `RecognisedTexts` knows which were read and which wait), both in Application Support/Libraries/<id> through
  `LibraryShelf` (an actor; nothing is written once the library is gone; exact dates, or every sidecar is read anew after a start). One SMB connection used
  one call at a time (`run`): `NASLine` lets what the person asked for go first, then pictures, then texts, and lets go of who left the page. A connection
  that failed is not tried again for 30 s (`NASStore.pause`) but by a refresh, only `.unreachable`, `.signIn` and `.other` close it; it closes behind the
  running work when the app is left (`BackgroundTime` = `beginBackgroundTask` around a delete and an upload), and only the return to the app starts the walk
  anew. The search (`query`, also in the recognised text)
  runs off the main thread in a `LibraryIndex`; pages show it with `lookingUp` (a pause of 200 ms while somebody types). Thumbnails: ThixPaper's PNG of the
  content, else drawn here with PDFKit from the file (fetched up to 4 MB); files in `FileCache`. Views (`App/Views/LibraryViews.swift`): `LibraryMainView` (the same four tabs), `LibraryDocumentsView` (search, `FilterSheet`
  with the library's names, order, the saved searches of the library), `LibraryInboxView` (Eingang and not reviewed), `LibraryDocumentView`
  (QuickLook, the sidecar's fields, folder, text, share; Löschen und sperren / Löschen), `LibrarySetupView` (NAS, account, "Freigaben zeigen" – a NAS that shows none (hidden ones) asks for the name –, the folders
  browsed – a folder with `library.json` says "Die MatPaper-Bibliothek „…“" –, added only once the folder was looked into). Settings and the welcome add one; `ConnectionView` changes its
  password: the NAS is asked first, and one it refuses leaves the old one in the keychain (`AppModel.changePassword`). The
  queue sends a library's items over SMB while the app is open (`UploadService.putIntoLibrary`, no background session for SMB; the network failing = waiting
  and again after a minute); the share extension too. **Delete and block** as ThixPaper (`NASStore.delete`, its inbox swipes as MatPaper's): the file with its
  sidecar into `.thixpaper/trash/<yyyy-MM-dd HHmmss>/<its path>`, with block first its SHA-256 onto `.thixpaper/blocklist.json` (`LibraryBlock`: id =
  hash, contentHash, name, originalFileName, blockedDate, blockedBy; the file's other fields kept), a `Trashed` line in this iPhone's own journal
  `.thixpaper/journal/<LibraryDevice.id>.jsonl` (`iphone-<8 hex>`, device name "MatPaper iOS") – ThixPaper's scans and imports leave a blocked content
  out. A document moved or removed meanwhile is said and not blocked; folders left empty go, as on the computer (`removeEmptyFolders`). A library of a **newer
  format** (`LibraryManifest.isNewerFormat`) is only read: no scan goes in, nothing is deleted.
  Filing and editing stay with ThixPaper for now (the template and the sidecar must stay ThixPaper's/MatPaper's `PathTemplate` and
  `DocumentSidecar` exactly).
- No notes and no saved views in MatPaper: it has neither (10.12.2026); a library has its saved searches. The trash (`review=deleted`, restore) is in the store but has no page yet.
- Strings: English keys, `Resources/de.lproj` (app; `WidgetShared` in both tables), `ShareExtension/de.lproj`, `Widgets/de.lproj`, plurals in the
  stringsdicts; "du". Every bundle has an `en.lproj` too, however empty (`BundleTests`, `check-strings.mjs`).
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
  three recipients with a tag each, eleven drawn letters – eight filed, three in the inbox (the Quittung's letterhead and web address make MatPaper suggest two new names – once the
  tour made "Bäckerei Sonnenschein GmbH", MatPaper enters it by itself (1.0.228) and suggests only the other name –; the Abschlagsplan gets the Stadtwerke by itself; a letter missing by its file name is uploaded again, so a changed letter is deleted on the test MatPaper and seeded anew) – and, for an administrator with `tasks`, two import rules ("Scanner Flur" on `/data/scanner`, "Rechnungen Postfach" switched off on an invented server) and the backup "Nachts sichern", each run once) and prints the key of a device sign-in – keep it in the scratchpad, never print or commit it.
  DEBUG hooks (`Shared/Account.swift`, `App/Scanner.swift`): `MATPAPER_SERVER` + `MATPAPER_TOKEN` = the connection `test-matpaper` (`MATPAPER_KEEP=1`
  saves it for the extensions; a start that names its connections leaves out those of the tests an earlier one kept), `MATPAPER_RESET=1` (nothing connected; a sign-in kept in memory), `MATPAPER_APPEARANCE=dark|light`,
  `MATPAPER_FAKE_CAMERA=1` (the simulated camera of the scanner; `slow`: a page takes five seconds; `MATPAPER_FAKE_PAGE=<file>`: it sees that page, for the pictures of the App Store), `MATPAPER_FAKE_SCAN=1` (Scan gives two drawn pages
  without the camera), `MATPAPER_NO_BROWSER=1` (the sign-in opens no page),
  `MATPAPER_DRAFTS=clear` (nothing left behind of an earlier run: every tour starts so), `MATPAPER_WIDGET_GALLERY=1`. `test` hands them to the unit tests: `LiveMatPaperTests`
  (the store, search, thumbnail, file; a scan uploaded, filed with
  new names, changed, into the trash, back, away; ignore and back) – skipped without. The tour (`UITests/ScreenshotTests.swift`): `test1SignIn` (welcome,
  address, code – the test allows it on the test MatPaper as the test account, then the documents), `test2Tour` (documents, search, filter, a
  document, QuickLook, the editor, a tag found by typing (11b, 11c) and by browsing (12a), the inbox and its review (21: "1 von 3", down to the next; writing: 21a the bakery suggested, 21b taken – checked, named under "Übernehmen legt es so ab" –, tapped again = put back), the tab Scannen → the scanner takes two sheets by itself → the upload sheet
  with the title read → the page editor and its preview → upload → the queue → the confirm editor → a swipe "Löschen und sperren" → the question (cancelled) → the review of the scan: no Ignorieren (it is staged), Löschen und sperren in the bar → the next document with its line (22) →
  gone: it WRITES – a blocked scan stays on the test MatPaper's blocklist), then the tab Aufgaben (70 rules, 71 a rule – run now when writing –, 72 the history, 73 a log, 74 the exports); `test3TourDark` (the same without writing), `test4Widgets` (the gallery light and dark). Screenshots in `docs/images/` (none that shows the address of a server: the sign-in code and the settings stay out of the docs).
  `SCREENSHOT_CLASS=RecipientScreenshotTests` (r01 – r35, both devices, German or English) walks through everything about recipients on the seeded test MatPaper – two companies and a
  family, one letter with the address, one with only a name (a guess), one without – and puts back what it chooses; `test5Library` does the same in a library whose documents have recipients (the folder `Empfaenger` of the test NAS, a
  copy of `Familienablage`) and leaves a scan in its Eingang. Logic: `RecipientTests`, live: `testAScanAndItsRecipient`.
  `SCREENSHOT_CLASS=ScanSafetyTests` (80 – 92, on an iPhone and on an iPad) needs no server (a NAS nobody can reach, the drawn pages, the simulated
  camera): the upload sheet and the queue ask before anything goes, a scan outlives the end of the app – also in the middle of the scanner – and its
  connection. Its logic in the unit tests: `ScanDraftTests`, `OutboxFolderTests`, `UploadFileTests`, `LibraryShareTests`.
  `SCREENSHOT_CLASS=StatesTests` (a1 – j2, both devices) needs no server either: `UITests/SmallPaper.swift` answers from inside the test and refuses what
  `failing` names – long names, many tags, large text, a page without an answer, an action that fails, the connections, "Über", a camera that cannot be used; `isAllowed` and
  `isSignedOut` for the sign-in and the way back in (`test0SignIn`); `test8ReviewBesideTheList` (iPad only) what a tap in the inbox opens.
  `SCREENSHOT_CLASS=LayoutTests` (a10 – a127 usual, b10 – b127 large letters, both devices; `MATPAPER_APPEARANCE=dark` for the dark pictures) needs no server: `UITests/FullPaper.swift` fills
  `SmallPaper(more:)` with invented documents, names, rules and runs, `MATPAPER_NAS_SNAPSHOT=<JSON>` (DEBUG) is what a library on a NAS nobody can reach opens with.
  Every UI test starts the app with `launch(for: self)` (`UITests/QuickLaunch.swift`; a test that waited for iOS's crash reports took five minutes more) and never ends it itself.
  **Unit tests without a server**: `Tests/StubServer.swift` is a MatPaper in the test (a `URLProtocol`; its `answer` can wait at a `Gate`, `StubPaper` hands
  documents out in pages and decides about them; as MatPaper, it refuses a tag that is no text) – `PaperStore(connection:api:pageSize:)` and
  `UploadService(configuration:)` take it (`PaperStoreTests`, `LongInboxTests`, `FollowingPagesTests`, `UploadTests`);
  `Tests/FakeShare.swift` is a NAS in the memory (`NASStoreTests`, `NASErrorTests`, `LibraryShareTests`, `SavedSearchTests`); `ShareIntakeTests` the files other apps share, `ShareSheetTests` how the app shows the sheet of iOS.
  `Connections.memory` = connections nobody writes down (empty in the app that runs the unit tests: they neither use nor change the list of the simulator), `isListLocked` / `isKeychainLocked` the iPhone before it was unlocked (`ConnectionsTests`);
  `PageStateTests` what a page says, `InboxChoiceTests` the inbox on the iPad, `TaskBoardTests`, `UploadPauseTests`, `FileCacheTests`, `JourneyTests` (another time zone), `BundleTests` (reasons and languages of every bundle).
  The test NAS: Samba `matpaper-test-nas` on ve-docker-2 (`dockurr/samba`, 10.10.238.204:14446, share `Ablage`, user `matpaper`, its password in the
  scratchpad of the session, `matpaper-nas.env`), the folder `Familienablage` = ThixPaper's own `SampleDocuments` (15 invented letters, the catalog, two
  saved searches) with thumbnails and texts in `.thixpaper/cache` (made by a small console program over ThixPaper.Core, `~/matpaper-mobile-test/nas`).
  `MATPAPER_NAS_HOST` + `_SHARE` + `_FOLDER` + `_USER` + `_PASSWORD` = the connection `test-nas`, `MATPAPER_NAS_SHOW=1` shows it; `LiveLibraryTests`
  (the walk, names, a saved search, the text search, both kinds of thumbnails, a file; a scan into Eingang with its sidecar, " (2)", deleted and
  blocked: trash, blocklist, journal) and
  the tour `test5Library` (documents, the text search, a saved search, a document, QuickLook, the inbox, a scan into Eingang, deleted and
  blocked by a swipe, settings, the setup) / `test6LibraryDark`.
- CI: `.github/workflows/ios.yml` (macos-26 – the iOS 26 SDK –, dispatch and pull requests, in `ios/`; GitHub's macOS runners sometimes get no machine – dispatch again).
- **Release** (`docs/RELEASE.md`): `scripts/mac.sh archive` = an unsigned Release archive checked (every bundle – the app, `MatPaperShare.appex`, `MatPaperWidgets.appex` – with `PrivacyInfo.xcprivacy`, one build
  number, no `MATPAPER_*` of the DEBUG hooks in the binary) – run it after a change of `project.yml` or of a DEBUG hook; `scripts/mac.sh testflight` = signed
  (automatic signing with the team key of App Store Connect, `-allowProvisioningUpdates`) and uploaded (`scripts/testflight.sh`). Over SSH the login
  keychain is locked: the script uses `matmobile-build.keychain` (its own password in `~/.appstoreconnect/keychain-password`) as the default while it
  runs. The key (`~/.appstoreconnect/private_keys/AuthKey_<id>.p8`) lies only there (chmod 600) – never in the repo, a log or a chat, never print it; `matmobile.env` holds TEAM_ID and
  ASC_ISSUER_ID. A new use of an API with a required reason (UserDefaults, free space, file times, uptime …) goes into the privacy manifests.
- **TestFlight lock**: `scripts/testflight.sh` takes `~/.appstoreconnect/testflight.lock` on the Mac (a folder with the pid), so only one upload runs at a
  time – for every app repository (they share the keychain of the builds and the key). A lock whose process is gone is taken over.
