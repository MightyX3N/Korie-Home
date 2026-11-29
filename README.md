# Korie

A home screen (launcher) for Android TV and Google TV, made to look and work like Apple's tvOS
Home Screen. Written in Flutter; car head units, phones and desktop come later.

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
- **Browser**: a tile on Home with tabs, a new-tab page with search and favourites, and a
  pointer moved with the arrows (OK clicks; Up at the top of a page reaches the bar). It uses
  the TV's own web engine.

The remote works with Flutter's own focus (arrow keys and OK).

## Updating

Korie checks `update.json` in this repository; when a newer version is there, "Update ready"
shows in the top-right corner. Korie 1.8 finds Korie 2 the same way.

## Releases

Change the version in `pubspec.yaml` (`2.0.0+20`: name and build number) and `VERSION`, and push
to `main`. The Release workflow builds the APK, signs it with the repository secret
`KORIE_KEYSTORE_B64` (the keystore, base64), publishes a GitHub release and then updates
`update.json`.

## Build

    flutter build apk --release

Release builds are signed with `android/korie.keystore` (not in git) or the file named by
`KORIE_KEYSTORE`.

## Licence

Korie's own code is released into the public domain under the Unlicense (see LICENSE).

Parts made by others keep their own licences:
- Inter font: SIL Open Font License 1.1 (assets/fonts/Inter-OFL.txt)
- Flutter and its packages: BSD-3-Clause; just_audio: MIT (with ExoPlayer: Apache-2.0);
  material_ui, path_provider and shared_preferences: BSD-3-Clause
- Radio stations: Radio Browser (public, free directory)
- City search: Open-Meteo geocoding (GeoNames data, CC BY 4.0)
