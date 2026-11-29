# Korie

A home screen (launcher) for Android TV and Google TV, made to look and work like Apple's tvOS
Home Screen. Written in Flutter; car head units and phones come later. On Windows, Linux and Mac,
Korie desktop sets up the TVs on your network.

- **Home**: the carousel at the top (what you are watching, from your apps), the dock as the
  first row of apps, every other app below it. Hold OK on an app to move, hide or uninstall it.
- **Setup**: your Korie profile (with an optional PIN), a look, permissions, location, Korie as
  Home.
- **Top-right island**: time, Settings and the profile; what plays (Radio, or music in other
  apps) and updates.
- **Store**: apps made for Korie, such as Korie TV (Jellyfin for films and series), with
  Discover, Apps, Updates and Search. Apps install and update from here.
- **Radio**: a tile on Home. Stations near you, the most listened in your country and rows by
  genre, from [Radio Browser](https://www.radio-browser.info). The station playing is at the top;
  it keeps playing while you use other apps. Country and Start Last Station are in the top bar.
- **Permissions** (Settings): what Korie needs from Android and whether it has it. Allow
  Everything sets it all up once through the TV's own debugging connection, the way ADB TV does,
  because Android blocks some of it for apps not installed from the Play Store: USB debugging
  (Network debugging on a Shield), or Wireless debugging with a pairing code as the backup.
  Afterwards Korie switches its accessibility and notification access back on by itself if
  Android turns them off.
- **Your TVs** (Settings): the other TVs on the network. With the remote Korie pairs with one
  (the code that TV shows), installs itself on it and allows everything there.
- **Browser**: a tile on Home with tabs, a new-tab page with search and favourites, and a
  pointer moved with the arrows (OK clicks; Up at the top of a page reaches the bar). It uses
  the TV's own web engine.

The remote works with Flutter's own focus (arrow keys and OK).

## Korie desktop

Korie for Windows, Linux and Mac (the zips in each release) is **Your TVs**: it finds the TVs on
your network that have Wireless, USB or Network debugging on (or add one by its address), pairs
with the code the TV shows, installs or updates Korie on it and allows everything. It reaches the
TVs with `korie-adb` (tools/korie-adb), a small helper built on libadb, next to the program; no
copy of Google's adb is needed.

## Updating

Korie checks `update.json` in this repository; when a newer version is there, "Update ready"
shows in the top-right corner. Korie 1.8 finds Korie 2 the same way.

## Releases

Change the version in `pubspec.yaml` (`2.0.0+20`: name and build number) and `VERSION`, and push
to `main`. The Release workflow builds the APK, signs it with the repository secret
`KORIE_KEYSTORE_B64` (the keystore, base64), publishes a GitHub release and then updates
`update.json`. Korie desktop for Windows, Linux and Mac is built in the same run and added to the
release as zips.

## Build

    flutter build apk --release
    flutter build windows|linux|macos --release      # Korie desktop
    cargo build --release --manifest-path tools/korie-adb/Cargo.toml   # its helper; copy it next to the program

Release builds are signed with `android/korie.keystore` (not in git) or the file named by
`KORIE_KEYSTORE`.

## Licence

Korie's own code is released into the public domain under the Unlicense (see LICENSE).

Parts made by others keep their own licences:
- Inter font: SIL Open Font License 1.1 (assets/fonts/Inter-OFL.txt)
- Flutter and its packages: BSD-3-Clause; just_audio: MIT (with ExoPlayer: Apache-2.0);
  material_ui, path_provider and shared_preferences: BSD-3-Clause
- Setup (Allow Everything) on Android: libadb-android (Apache-2.0, dual licensed with GPL-3.0),
  spake2-java (LGPL-3.0; Korie can be rebuilt from source with a changed copy), Conscrypt
  (Apache-2.0), Bouncy Castle (MIT-style). Texts in assets/licenses and Korie's licences screen.
- Korie desktop's helper korie-adb: libadb (MIT) and the Rust crates it is built from (MIT,
  Apache-2.0, BSD, ISC, Unicode); each crate's licence ships in korie-adb-NOTICES.txt in the zips
  (written by tools/korie-adb/notices.py).
- Radio stations: Radio Browser (public, free directory)
- City search: Open-Meteo geocoding (GeoNames data, CC BY 4.0)
