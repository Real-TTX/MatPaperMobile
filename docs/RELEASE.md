# Releasing MatPaper for iOS

The steps are the same for every app of the family (MatPhotoMobile, MatPaperMobile, MatDoMobile …); the commands run in `ios/`.

TestFlight first: the app on the person's iPhone and on up to 100 testers of the team, without App Review. The App Store later (the list at the end).

## Once: the account (the person, nobody else)

1. **Apple Developer Program** (99 € a year): fastest in the app "Apple Developer" on the iPhone; the Apple ID needs two-factor authentication.
   As a person the store names that person as the seller; a company needs a D-U-N-S number. Apple confirms within about two days.
2. **Identifiers** (developer.apple.com → Certificates, Identifiers & Profiles, the team chosen at the top right – an Apple ID may be in several):
   - the App ID `info.schmoldt.matpaper` (Identifiers → "+" → App IDs → App, explicit) with the capability App Groups, and the App Group
     `group.info.schmoldt.matpaper` (Identifiers → "+" → App Groups; the field puts `group.` in front itself), both made 10.12.2026;
   - the App IDs of the two extensions, `info.schmoldt.matpaper.share` and `info.schmoldt.matpaper.widgets`, which the first `testflight` registers (or made by
     hand beforehand: App IDs → App, explicit, capability App Groups). In all three: App Groups → Configure → tick the group → Save. The key cannot: without it
     the profiles lack the group ("doesn't match the entitlements file's value for … application-groups");
   - **a device**: automatic signing archives for development first and wants a device of the team ("Your team has no devices"). The Mac mini
     itself is one (Devices → "+", platform macOS, its Provisioning UDID from `system_profiler SPHardwareDataType`): an Apple silicon Mac counts for
     iOS profiles. (`CODE_SIGN_IDENTITY="Apple Distribution"` with automatic signing is refused as "conflicting provisioning settings".)
3. **The app in App Store Connect**: Apps → "+" → New App: iOS, the name (unique in the whole store – when "MatPaper" is taken, e.g.
   "MatPaper – Dokumente"; the home screen still says MatPaper), primary language German, bundle ID `info.schmoldt.matpaper`, SKU e.g. `matpaper-ios`,
   full access. The maker is **Matthias Schmoldt** (Settings › *Über* and `NSHumanReadableCopyright` say so, the version's Copyright is
   `2026 Matthias Schmoldt`). The pages the store asks for are on matthix.de, the same ones *Über* links to (`AboutView`): the privacy policy
   https://matthix.de/datenschutz, support https://matthix.de/app-support, the imprint https://matthix.de/impressum. TestFlight → Test
   Information keeps feedback `hi@matthix.de` and marketing URL `https://matthix.de` (once set it cannot be empty; only the testers see it). The
   seller of an individual's account is the person's legal name.
4. **A team key of the App Store Connect API**: Users and Access → Integrations → App Store Connect API (the first time: request access, agreeing to
   its terms) → Team Keys → "+", role **Admin** (it makes the certificates, registers the share extension and the widgets and makes the profiles). The `.p8` downloads only once (Brave keeps it as
   an unconfirmed `….tmp` in Downloads until "Keep" is clicked: that file is the key). It goes onto the Mac and nowhere else (not into the repo, a
   log or a chat), from the PC:

   ```powershell
   scp $HOME\Downloads\AuthKey_XXXXXXXXXX.p8 mac-mini:.appstoreconnect/private_keys/
   ```

5. **`~/.appstoreconnect/matmobile.env` on the Mac** – ids, no secret (the Team ID: developer.apple.com → Account → Membership; the Issuer ID: above the
   list of keys):

   ```
   TEAM_ID=XXXXXXXXXX
   ASC_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
   ASC_KEY_ID=XXXXXXXXXX
   ```

6. **TestFlight** on the iPhone (App Store). The holder of the account is an internal tester of every build; others: App Store Connect → the app →
   TestFlight → Internal Testing (people of the team) or External Testing (anybody with a link, after a short Beta App Review).

## Every upload

```bash
scripts/mac.sh archive      # MatPaper as it ships, unsigned: compiles in Release, checks the bundle – no account needed
scripts/mac.sh testflight   # the same signed and uploaded
```

`scripts/testflight.sh` (through `build.sh`) archives in Release with automatic signing through the key (`-allowProvisioningUpdates`), exports with
`scripts/ExportOptions.plist` (app-store-connect, upload) and checks what ships: the app, the share extension and the widgets, each with its `PrivacyInfo.xcprivacy`, one build number,
none of the DEBUG hooks of the tests (`MATPAPER_*`). The build number is the time in UTC (`20261209.1530`; `BUILD_NUMBER` sets another), the version
`MARKETING_VERSION` of `project.yml` – raise it for a release with new features. Logs: `build/archive.log`, `build/upload.log` on the Mac.

Over SSH the login keychain of the Mac is locked (nobody is signed in there), and Xcode keeps the certificates it makes in the default keychain: the script
makes a keychain of its own (`matmobile-build.keychain`, its password in `~/.appstoreconnect/keychain-password`, made by the script – never the Mac's),
unlocks it and makes it the default while it runs; the default and the search list of before come back at the end.

App Store Connect processes a build for some 5–15 minutes; then it is in TestFlight. A build of TestFlight runs out after 90 days.

## The privacy manifests

`ios/Resources/PrivacyInfo.xcprivacy` (the app), `ios/ShareExtension/PrivacyInfo.xcprivacy` and `ios/Widgets/PrivacyInfo.xcprivacy`: no tracking, no data collected (the
documents go only to the server or NAS the person connects, never to the maker), and the reasons of the APIs with a required reason it uses – UserDefaults
(`CA92.1`, the app group `1C8F.1`), the free space (`E174.1`), the time of a file in the container (`C617.1`). A new use of such an API goes in there,
else App Store Connect warns or refuses.

## The App Store

The texts, the pictures and the account for App Review stand in App Store Connect as a **draft** of version 1.0. Submitting is a step of its own, on the word of the owner.

| | |
|---|---|
| `store/texts.mjs` | name, subtitle, promotional text, keywords, description, the headings of the pictures, the categories and the notes for App Review – German (primary) and English (UK). `node store/texts.mjs` checks Apple's limits and prints them. A change is made here first |
| `store/render.mjs` | puts the headings above the raw pictures (Playwright's headless shell) |
| `store/shots/<language>/` | the pictures as they are uploaded: `iphone63-*` (1206 × 2622) and `ipad13-*` (2752 × 2064); Apple fits them to the other devices |
| `ios/scripts/store-shots.sh` | takes the raw pictures: `UITests/StoreScreenshotTests` against the demo server, on the Mac |
| `Development/Tools/DemoServers` | the demo server `demo-matpaper.schmoldt.it` (invented data), its account for the reviewers, `shoot.sh` (pictures) and `asc-draft.sh` (enters the draft) |

New pictures: in `DemoServers` `bash reset.sh matpaper <de|en>`, `bash shoot.sh matpaper <de|en>`, here `node store/render.mjs`, then `bash asc-draft.sh matpaper pictures`.

- Privacy policy and support: pages of the maker, each language its own (`urls` in `store/texts.mjs`): `https://matthix.de/datenschutz#matpaper-app` and `https://matthix.de/app-support#matpaper`, in English `https://matthix.de/app-privacy#matpaper` and
  `https://matthix.de/app-support-en#matpaper`.
- Still to be answered by the owner before a submission: the age rating, App Privacy ("Data Not Collected", as the manifests say), the content rights, price and countries;
  the trader status of the EU (DSA) holds for the whole account. And the build of the version has to be chosen.
- The version of the build (`MARKETING_VERSION`) is the one of the draft: 1.0 since 26.12.2026. Apple wants both to be the same.
