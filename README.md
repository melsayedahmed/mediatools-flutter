# MediaTools for Android

The MediaTools website as a phone app, in Arabic (right-to-left) and English, light and dark. Made to be fast and small: the work is done on the phone, by its own video chip.

## Download

Every push to `main` is checked, built and published by GitHub ([the workflow](.github/workflows/android.yml)). The newest APK is always at [Releases → latest](https://github.com/melsayedahmed/mediatools-flutter/releases/latest), open to everyone.

Take `MediaTools.apk` ([direct link](https://github.com/melsayedahmed/mediatools-flutter/releases/latest/download/MediaTools.apk)). It is on the page of each run under Actions too. `MediaTools-old-phones.apk` is for the few 32-bit phones that refuse the first one.

## What runs where

| On the phone, offline | On a MediaTools server |
|---|---|
| Video editor (trim, cut, join, crop, rotate, resize, speed, mute in one go), converter, compressor | Downloading from TikTok, Instagram and Facebook links |
| Audio converter and extractor, noise reduction, volume | Video to text, automatic subtitles, subtitle translation |
| GIFs, thumbnails, media information | Writing MKV and AVI files (reading them works on the phone) |
| WhatsApp stickers: moving, with sound, added straight to WhatsApp | |
| Public YouTube videos and playlists (needs the internet, not a server) | |

The server is the website's API. The builds on GitHub start with the address in `SERVER` at the top of [the workflow](.github/workflows/android.yml); your own builds start without one unless you add `--dart-define=SERVER=https://…/api/v1`. Anyone can choose another in the app under Settings. Nothing is uploaded unless one of those features is used. To try it with the website running on your computer:

- **Phone on USB:** `adb reverse tcp:4000 tcp:4000`, then use `http://localhost:4000` as the address.
- **Emulator:** `http://10.0.2.2:4000`.
- **Phone on the same Wi-Fi:** set `API_HOST=0.0.0.0` in the website's `.env` and use the computer's address, such as `http://192.168.1.10:4000`. Everyone on that network can then reach the API.

Plain `http` is accepted for private addresses only. A public server needs `https`.

## Build

Flutter 3.50 or newer, JDK 17, and the Android SDK with NDK 28.2 and CMake 3.22.1. Android 10 (API 29) or newer runs it.

```bash
flutter pub get
flutter run

# Release: one small APK per processor type
flutter build apk --release --split-per-abi --obfuscate --split-debug-info=symbols
# For Google Play
flutter build appbundle --release --obfuscate --split-debug-info=symbols
```

Keep the `symbols` folder of every version you publish: crash reports can't be read without it. GitHub keeps those of its builds for 90 days, under the run's artifacts, as `developers-only-crash-symbols`.

**Signing.** Without a key, release builds are signed with Android's debug key: fine for trying, refused by stores. Make a key once, keep it and its passwords somewhere safe outside the repository, and describe it in `android/key.properties`:

```properties
storeFile=D:/keys/mediatools.jks
storePassword=…
keyAlias=mediatools
keyPassword=…
```

The builds on GitHub use the same key, from two repository secrets: `ANDROID_KEYSTORE_BASE64` (the `.jks` file in Base64) and `ANDROID_KEYSTORE_PASSWORD`. The alias there is `mediatools`. An app signed with another key can't update an installed one: it has to be removed first, with its stickers and settings.

The application id is `app.mediatools.mobile` (`android/app/build.gradle.kts`). It can't be changed once the app is in a store.

## How it is made

```
lib/core       texts, settings, theme, formats, the bridge to Android
lib/data       tools and their options, files, jobs, stickers, the server
lib/features   screens
lib/widgets    shared parts: options form, preview player, progress and results
android/app/src/main/kotlin   the engine: editing, audio, pictures, stickers, transfers
android/app/src/main/cpp      LAME (MP3), GIF, noise reduction and loudness
```

**No Flutter plugins and no FFmpeg.** FFmpeg alone would be several times the size of this app. Video goes through Android's codecs with Jetpack Media3, what Android can't write (MP3, GIF, moving WebP) is done by about 0.4 MB of native code, and choosing files, playing, saving and sharing use Android directly.

**Tools and texts come from the website.** `assets/registry.json` and most of `assets/i18n` are generated, so both offer the same options with the same words. After changing them there, run this in the website's folder:

```bash
npx tsx ../mediatools-flutter/tool/sync.ts
```

Texts only the app has are in `tool/strings`.

**YouTube** is asked by the phone itself (`lib/data/youtube.dart`), because it turns down most servers. Only public videos: no account, no cookies, and when YouTube refuses, the app says so. YouTube changes now and then; if every video stops working, compare the client names and versions in that file with yt-dlp's.

**OGG** files are written with Opus here; the website uses Vorbis.

## Tests

```bash
flutter analyze
flutter test                      # texts, forms, links, numbers

cd android && ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest && cd ..
python tool/device_check.py       # every tool, on a connected phone or emulator
```

`device_check.py` makes its own clips, runs every tool on the device and judges the results on the computer with FFprobe: sizes, lengths, colours in the corners, pitch, loudness and WhatsApp's sticker rules. It needs FFmpeg, NumPy and Pillow.

## Licences

LAME (LGPL) is compiled into `libmt.so`; its source, unchanged, is in `android/app/src/main/cpp/lame`. Fonts: IBM Plex Sans Arabic (OFL), cut down and renamed. Icons: Lucide (ISC). All licences are in the app under Settings → About.
