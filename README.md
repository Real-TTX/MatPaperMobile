<p align="center"><img src="ios/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="MatPaper" width="96"></p>

# MatPaperMobile

The mobile apps of [MatPaper](https://github.com/Real-TTX/MatPaper): **`ios/`** – native SwiftUI for iPhone and iPad, talking to MatPaper through its API for
apps – and **[`android/`](android/README.md)** – Kotlin and Jetpack Compose for
phones and tablets. What they share is [MatKit](https://github.com/Real-TTX/MatKit). Until 11.12.2026 the app lived in
[MatMobile](https://github.com/Real-TTX/MatMobile).

## Varianten

| | Repo |
|---|---|
| Web (Server, PWA) – das Haupt-Repo | [MatPaper](https://github.com/Real-TTX/MatPaper) |
| Desktop (Windows, macOS) | [MatPaperDesktop](https://github.com/Real-TTX/MatPaperDesktop) |
| iOS, Android | **MatPaperMobile** (dieses Repo: `ios/`, `android/`) |

MatPaper runs on the iPhone and the **iPad**. On the iPad (full screen, a large window, two thirds of a split) a **sidebar** takes the place of the tabs,
as in Photos, Reminders and Files; grids get more columns, forms and settings stay the width of a page, the texts say "iPad". Slide Over, a third of the
screen and an iPhone held across keep the layout of the phone.

## MatPaper for iOS

<p align="center">
  <img src="docs/images/10-documents.png" width="190" alt="The documents: first page, correspondent, day, tags, amount">
  <img src="docs/images/14-document.png" width="190" alt="A document: its first page and its filing">
  <img src="docs/images/20-inbox.png" width="190" alt="The inbox: what waits to be confirmed">
  <img src="docs/images/33-confirm.png" width="190" alt="Confirming: the filing and the storage location">
</p>

<p align="center">
  <img src="docs/images/29-scan-page.png" width="190" alt="Scan: the ways into the inbox and the barcode of a paper original">
  <img src="docs/images/30-scanner.png" width="190" alt="The scanner: the document outlined live, taken once it holds still">
  <img src="docs/images/36-label-found.png" width="190" alt="A label read: its archive number and the document that has it">
  <img src="docs/images/31b-page-editor.png" width="190" alt="A page: its corners, its look">
  <img src="docs/images/31-upload.png" width="190" alt="The pages and the title read on the iPhone">
  <img src="docs/images/34-swipe-block.png" width="190" alt="The inbox: delete and block in one swipe">
</p>

<p align="center">
  <img src="docs/images/21-inbox-review.png" width="190" alt="The review of the inbox: one document after the other, the decisions at the bottom">
  <img src="docs/images/11b-search-names.png" width="190" alt="Typing offers the tags of that name as filters">
  <img src="docs/images/70-tasks.png" width="190" alt="MatPaper's import rules and exports">
  <img src="docs/images/15-quicklook.png" width="190" alt="The PDF in QuickLook">
  <img src="docs/images/16-edit.png" width="190" alt="Editing the filing">
  <img src="docs/images/50-widgets.png" width="190" alt="The widgets: the inbox and Scan">
</p>

<p align="center">
  <img src="docs/images/60-library.png" width="190" alt="A library on a NAS">
  <img src="docs/images/61-library-search.png" width="190" alt="The search finds a word of the recognised text">
  <img src="docs/images/67-library-inbox-scan.png" width="190" alt="A scan in Eingang of the library, with its title">
  <img src="docs/images/69-library-setup.png" width="190" alt="Adding a library on a NAS">
</p>

The phone app of [MatPaper](https://github.com/Real-TTX/MatPaper), the self-hosted document archive – on Windows and macOS there is MatPaper Desktop.

| | |
|---|---|
| **Connections** | One or more servers (*Server verbinden*): the address, then a code you allow in the browser (signed in there as always, also through MatIdentity); the iPhone appears under *Account → Connected apps* as "MatPaper (iOS)". When the server no longer knows the iPhone, a line above the lists says so and connects it again, and what waited for it goes up then. Before a connection goes, the scans that still wait for it can be shared. |
| **Documents** | Search over text and title (a number finds the archive number); typing offers the tags, correspondents, recipients, types and projects of that name as filters, a bar above the list browses all of them with their numbers and holds the most used tags; filters as in the web (correspondents, recipients – or none –, type, tags – any or all –, project, a span of days), the order (added, date, title, amount, archive number). A document: its first page – a tap opens the file in QuickLook –, the filing – its recipient, correspondent, type, project and each tag open the documents that have it –, the invoice facts, the recognised text; edit the filing (new correspondents and tags made on the way), share the original or a public link, analyse again, delete (or delete and block). |
| **Inbox** | One document after the other: a tap starts the review – a larger first page, MatPaper's filing and suggestions, and at the bottom *Confirm*, *Edit*, *Ignore*, *Delete and block*; each decision brings the next document at once (ignoring can be undone for a few seconds, deleting too once a document was filed – before that MatPaper keeps no file of it, and the question says so). What waits, with MatPaper's suggestions (a correspondent found in the text, a new one, the archive number on the label) – a tapped one is checked and shows under *Confirming files it as*, a second tap puts it back; with **recipients** set up in MatPaper (your companies, the family) it says for whom a document is and why – "IBAN … found", or *Please check* for a guess –, and another one is chosen in a menu: MatPaper puts in the tags, the project and the location set up for it at once; *Check and confirm* files it into a storage location; a swipe confirms, ignores, deletes – or **deletes and blocks**, so an import never brings the same file in again; the ignored ones and back. A document whose text MatPaper still reads fills in by itself once that is done. A file a storage search found stays where it is, unless you have it filed anew by the template of a location; *Analyse now* has MatPaper read it before that. An inbox of thousands is loaded as you get there. |
| **Scan** | The tab shows the ways in – *Dokument scannen*, from Photos, from Files – and, while the MatPaper has archive numbers, *Barcode scannen*; the camera opens on a tap (or right away: Settings › Scan › *Kamera sofort öffnen*). MatPaper's own scanner finds the document live, outlines it and takes the page by itself once it holds still – then the next sheet; each page straightened, as a document, photo, gray or black and white. Before the upload every page can be cut by its corners, turned, moved or deleted, more pages added. Photos (one PDF) and files of Files too – into the inbox, the title read from the first page on the iPhone, the recipient chosen or left to MatPaper. Uploads go through a queue: offline they wait, and they go on after the app was left. **No scan gets lost**: every page is kept from the moment it is taken – if the app ends before the upload, the next start offers to go on –, a file leaves the iPhone only once MatPaper said it has it, and nothing is thrown away without a question. |
| **Labels** | The label of a paper original (MatPaper's archive numbers, QR or Code 128, `ASN00017`) read with the camera – from *Scannen*, the bar of *Dokumente*, or the scanner's switch *Dokument / Barcode*: it shows the number and the document that has it and waits – *Öffnen* or *Nochmal scannen*, as the scanner of MatPaper's web. In the editor of a document the label fills in its archive number; one that another document has is not offered. |
| **Share** | *MatPaper* in the share sheet of every app: PDFs and pictures into the inbox. All of them go into the queue of the app first: what cannot go now, or is left when the sheet is closed, the app sends. |
| **Offline** | The lists and every document opened stay on the iPhone (Settings › *Zwischenspeicher leeren* removes the documents, not the lists). |
| **Library on a NAS** | A library of MatPaper Desktop in a folder of your NAS (SMB), no server (*NAS verbinden*): the documents with their `.matpaper.json`, the search also in the text recognised on the computer, its saved searches and thumbnails; the recipient of a document and the filter by it; scans go into its `Eingang/` with their title and recipient, and MatPaper on your computer takes them over; delete and block as there (its trash and blocklist). Filing stays with the computer. |
| **Widgets** | The inbox (how many wait, the newest), *Scan* on the home screen and in Control Center. |
| **iPad** | A sidebar (Dokumente, Eingang, Scannen, Aufgaben, Einstellungen) and, for the documents and the inbox, three columns as in Mail: the list and the document beside it. A document waiting opens its review there; *Einzeln durchgehen* puts the sidebar and the list aside, so the file itself (a PDF to scroll and zoom) stands large beside MatPaper's suggestions and the decisions. Held upright the list and the document; the sidebar comes in by its button. The scanner follows the iPad's orientation (the camera's picture, the outline and the page are turned with it). Settings and tasks a page wide. A library on a NAS gets the sidebar too. |

What changes anything needs a MatPaper whose `/me` lists `filing` (an older one is shown read-only) and a key that may write – the device key may.
The screenshots come from the UI test against a test MatPaper with invented letters (`scripts/mac.sh screenshots`).

| | |
|---|---|
| Bundle | `info.schmoldt.matpaper`, share extension `info.schmoldt.matpaper.share`, widgets `info.schmoldt.matpaper.widgets`, app group `group.info.schmoldt.matpaper` |
| Sign-in | MatPaper's `/api/v1/device/start` + `poll`, client `matpaper-ios` |

On the iPad (`IPadScreenshotTests` against the test MatPaper):

<p align="center">
  <img src="docs/images/ipad/matpaper-01-documents-across-light.jpg" width="400" alt="iPad across: the sidebar, the documents and the one chosen">
  <img src="docs/images/ipad/matpaper-06-review-across-light.jpg" width="400" alt="The review one by one: the file large, the facts and decisions beside it">
</p>
<p align="center">
  <img src="docs/images/ipad/matpaper-05-inbox-across-dark.jpg" width="400" alt="The inbox with its review beside the list, dark">
  <img src="docs/images/ipad/matpaper-03-tasks-across-light.jpg" width="400" alt="MatPaper's tasks, a page wide">
</p>
<p align="center">
  <img src="docs/images/ipad/matpaper-02-documents-upright-dark.jpg" width="190" alt="Upright: the list and the document, dark">
  <img src="docs/images/ipad/matpaper-07-review-upright-light.jpg" width="190" alt="The review upright">
  <img src="docs/images/ipad/matpaper-30-narrow.jpg" width="190" alt="A narrow window: the tabs of the phone">
</p>

## Building

The Xcode project is generated from `ios/project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen); it is not committed. MatKit comes by its tag
from GitHub; `MATKIT_LOCAL=1` builds with the checkout `../MatKit` beside this repository instead.

```bash
cd ios
brew install xcodegen
bash scripts/build.sh test          # on the Mac: MatPaper's unit tests in the simulator
bash scripts/build.sh run           # builds, installs and starts MatPaper in the simulator
```

From the PC (Git Bash) on the Mac mini in the network (`ssh mac-mini`), into `~/Development/MatPaperMobile/ios` there:

```bash
cd ios
scripts/mac.sh test
MATPAPER_SERVER=http://… MATPAPER_TOKEN=… scripts/mac.sh screenshots && scripts/mac.sh fetch-screenshots
```

TestFlight: `scripts/mac.sh archive` checks MatPaper as it ships (Release, unsigned), `scripts/mac.sh testflight` signs and uploads it – the account,
the API key of App Store Connect and every step: [docs/RELEASE.md](docs/RELEASE.md). One upload at a time on the Mac, across all app repositories.
