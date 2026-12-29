# MatPaper for Android

MatPaper on Android phones and tablets: Kotlin and Jetpack Compose, Android 9 or newer. Documents with search and filters, the inbox reviewed one by one, scanning (the document
scanner of Google Play services, photos, files), archive numbers by barcode, tasks for administrators, sharing into MatPaper from other apps. Lists and opened documents are
there without a connection; what is uploaded waits on the device until the server has it.

Not there yet, unlike iOS: a library on a NAS and widgets.

<p align="center">
  <img src="../docs/images/android-01-inbox.png" width="190" alt="The inbox: what waits to be filed">
  <img src="../docs/images/android-02-review.png" width="190" alt="One document after the other: check, correct, confirm">
  <img src="../docs/images/android-03-scan.png" width="190" alt="Scanning: camera, photos, files">
  <img src="../docs/images/android-04-tablet.png" width="480" alt="On a tablet: the list beside the document">
</p>

## Build and run

```bash
cd android
./gradlew :app:installDebug          # onto the emulator or phone that is connected (`…matpaper.debug`, beside a released app)
./gradlew :app:testDebugUnitTest :app:lintDebug
./gradlew :app:assembleRelease       # small and without debugging
```

JDK 17 and the Android SDK (platform 37.2, build-tools 36) are needed, `ANDROID_HOME` says where the SDK lies. [MatKit](https://github.com/Real-TTX/MatKit) is built
along from its checkout beside this repository (`../MatKit/android`); elsewhere: `matkit.dir` in `local.properties` or `MATKIT_DIR`.

Signing a release: `ANDROID_KEYSTORE`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. The key never lies in the repository. Without them the
release is signed with the debug key, to try it only. `VERSION_CODE` sets the number of the build.

The device signs in as the client `matpaper-android` with the code flow of the family: the app asks for the address only, the browser for the account.

## The code

| | |
|---|---|
| `PaperApi.kt` | the API (`/api/v1`) and its models |
| `PaperApp.kt`, `Outbox.kt` | the state of each connection; uploads that survive the end of the app |
| `DocumentsScreen`, `DocumentScreen`, `InboxScreen`, `ScanScreen`, `TasksScreen`, `SettingsScreen` | the pages |
