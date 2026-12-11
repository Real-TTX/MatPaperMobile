# Releasing MatPaper for iOS

The steps are the same for every app of the family (MatPhotoMobile, MatPaperMobile, MatDoMobile); the commands run in `ios/`. Where the text names MatPhoto, read MatPaper.

TestFlight first: the app on the person's iPhone and on up to 100 testers of the team, without App Review. The App Store later (the list at the end).

## Once: the account (the person, nobody else)

1. **Apple Developer Program** (99 € a year): fastest in the app "Apple Developer" on the iPhone; the Apple ID needs two-factor authentication.
   As a person the store names that person as the seller; a company needs a D-U-N-S number. Apple confirms within about two days.
2. **Identifiers** (developer.apple.com → Certificates, Identifiers & Profiles, the team chosen at the top right – an Apple ID may be in several):
   - the App ID `info.schmoldt.matphoto` (Identifiers → "+" → App IDs → App, explicit) with the capability App Groups;
   - the App Group `group.info.schmoldt.matphoto` (Identifiers → "+" → App Groups; the field puts `group.` in front itself), then in every App ID –
     the app's, `info.schmoldt.matphoto.share` and `info.schmoldt.matphoto.widgets` (the widgets, since 10.12.2026), which the first `testflight` registers
     (or made by hand beforehand: App IDs → App, explicit, capability App Groups) – App Groups → Configure → tick it → Save. The key cannot:
     without it the profiles lack the group ("doesn't match the entitlements file's value for … application-groups");
     MatDo the same: `info.schmoldt.matdo` and its widgets `info.schmoldt.matdo.widgets` (the first `testflight` with the widgets registers the App
     ID; then tick `group.info.schmoldt.matdo` under App Groups of `info.schmoldt.matdo.widgets` by hand – or make that App ID first, with the group);
     MatPaper: `info.schmoldt.matpaper` with `group.info.schmoldt.matpaper` (both made 10.12.2026), and its two extensions
     `info.schmoldt.matpaper.share` and `info.schmoldt.matpaper.widgets` – each an explicit App ID with App Groups and that group ticked;
   - **a device**: automatic signing archives for development first and wants a device of the team ("Your team has no devices"). The Mac mini
     itself is one (Devices → "+", platform macOS, its Provisioning UDID from `system_profiler SPHardwareDataType`): an Apple silicon Mac counts for
     iOS profiles. (`CODE_SIGN_IDENTITY="Apple Distribution"` with automatic signing is refused as "conflicting provisioning settings".)
3. **The app in App Store Connect**: Apps → "+" → New App: iOS, the name (unique in the whole store – when "MatPhoto" is taken, e.g.
   "MatPhoto – Fotos"; the home screen still says MatPhoto), primary language German, bundle ID `info.schmoldt.matphoto`, SKU e.g. `matphoto-ios`,
   full access. The maker is **Matthias Schmoldt** (the app's Settings and `NSHumanReadableCopyright` say so, the version's Copyright is
   `2026 Matthias Schmoldt`); matthix.de comes later – the App Store needs a Support URL and a privacy policy before a release. TestFlight → Test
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
scripts/mac.sh archive      # MatPhoto as it ships, unsigned: compiles in Release, checks the bundle – no account needed
scripts/mac.sh testflight   # the same signed and uploaded
```

`scripts/testflight.sh` (through `build.sh`) archives in Release with automatic signing through the key (`-allowProvisioningUpdates`), exports with
`scripts/ExportOptions.plist` (app-store-connect, upload) and checks what ships: both bundles with their `PrivacyInfo.xcprivacy`, one build number,
none of the DEBUG hooks of the tests (`MATPHOTO_*`). The build number is the time in UTC (`20261209.1530`; `BUILD_NUMBER` sets another), the version
`MARKETING_VERSION` of `project.yml` – raise it for a release with new features. Logs: `build/archive.log`, `build/upload.log` on the Mac.

Over SSH the login keychain of the Mac is locked (nobody is signed in there), and Xcode keeps the certificates it makes in the default keychain: the script
makes a keychain of its own (`matmobile-build.keychain`, its password in `~/.appstoreconnect/keychain-password`, made by the script – never the Mac's),
unlocks it and makes it the default while it runs; the default and the search list of before come back at the end.

App Store Connect processes a build for some 5–15 minutes; then it is in TestFlight. A build of TestFlight runs out after 90 days.

## The privacy manifests

`ios/Resources/PrivacyInfo.xcprivacy` (the app), `ios/ShareExtension/PrivacyInfo.xcprivacy` and `ios/Widgets/PrivacyInfo.xcprivacy`: no tracking, no data collected (the
photos go only to the person's own MatPhoto or NAS, never to the maker), and the reasons of the APIs with a required reason it uses – UserDefaults
(`CA92.1`, the app group `1C8F.1`), the free space (`E174.1`), the time of a file in the container (`C617.1`). A new use of such an API goes in there,
else App Store Connect warns or refuses.

## Later: the App Store

- A privacy policy URL and a support URL (e.g. pages of this public repository).
- App Privacy in App Store Connect: "Data Not Collected" (as the manifests say); the age rating; the trader status of the EU (DSA).
- Texts and screenshots in German and English (6.9" iPhone: the iPhone 18 Pro Max of `scripts/mac.sh screenshots`). The app is for iPhone and iPad
  (`TARGETED_DEVICE_FAMILY` 1,2): the iPad needs screenshots of its own and is reviewed too – or the first release is for the iPhone alone.
- **A demo for App Review**: the app does nothing without a MatPhoto. A MatPhoto reachable from the internet with sample photos only (like the test stack,
  `tools/SampleData`) and an account for the reviewers, with the steps of the device sign-in in the notes for the review.
