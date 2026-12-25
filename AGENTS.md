# AGENTS.md

## Project Overview

KTuber (`ktuber/`) is a Flutter Android YouTube client (`minSdk 24+`, `targetSdk 35`) backed by a native Kotlin `:media-engine` module and direct InnerTube `WEB` API integration.

- **Auth model:** Single WebView-based Google login (`youtube.com`) extracting `Cookie` + `SAPISID` (fallback `__Secure-3PAPISID`), signing requests with `SAPISIDHASH`.
- **Silent refresh & Brand Accounts:** `SilentCookieRefresher` retries once on `SessionExpired`; Brand Account switching uses `X-Goog-PageId` and `context.user.onBehalfOfUser` backed by `auth_page_id` in `SecureAuthStore`.
- **Personalization:** Two-way Watch History (`FEhistory` + `PlaybackHistoryReporter`), Watch Later (`VLWL`), Liked Videos (`VLLL`), custom playlists (`FEplaylist_aggregation` / `FElibrary` + `privacyStatus`), Subscriptions (`FEchannels`), Home Feed feedback (`notInterested` / `dontRecommendChannel`), Shorts, and comments.
- **State & storage:** Riverpod (`StateNotifierProvider`), `flutter_secure_storage` for auth credentials, atomic JSON stores in `lib/core/storage/` for local/synced state.

## Directory Layout

- `ktuber/lib/core/innertube/` — InnerTube client, context/headers, models, and endpoint parsers (`account`, `channel`, `comments`, `discovery`, `history`, `live_chat`, `next`, `playlist`, `shorts`, `user_library`).
- `ktuber/lib/core/storage/` — `SecureAuthStore`, `SapisidHasher`, `WatchHistoryStore`, `LocalPlaylistsStore`, atomic JSON persistence.
- `ktuber/lib/features/` — Feature modules (`auth`, `channel`, `comments`, `feed`, `history`, `library`, `player`, `playlist`, `search`, `settings`, `shorts`, `sound_effects`, `subscriptions`, `trending`).
- `ktuber/android/media-engine/` — Native Android Media3 playback engine module.
- `ktuber/tool/release.sh` — Versioned split-per-ABI release builder and in-place `adb install -r` helper.
- `ktuber/test/` — Unit and widget tests.
- `docs/` — Architecture plans and design notes.

## Environment & Commands

Run commands from `ktuber/`.

- **Flutter SDK:** `/home/khoa/.cache/twj-wod-check.fxAXVykb/flutter/bin/flutter` (or `flutter` if on `PATH`).
- **Java for Gradle:** Gradle 8.14 requires JDK 21 (not JDK 27):
  ```bash
  export JAVA_HOME=/usr/lib/jvm/java-21-openjdk
  export PATH="$JAVA_HOME/bin:$PATH"
  ```
- **Analyze & test:**
  ```bash
  flutter analyze && flutter test
  ```
- **Versioned release & in-place update:**
  ```bash
  ./tool/release.sh --install                        # Bump build (+1), build split-per-abi, install matching ABI on connected adb devices
  ./tool/release.sh --bump patch --device <serial>   # Bump patch version and install on a specific device
  ./tool/release.sh --version 1.1.0                  # Explicit versionName, output APKs to ktuber/dist/
  ```

## Conventions & Gotchas

- **In-place updates:** Keep the same signing key across builds. Add `ktuber/android/key.properties` for a custom release keystore; without it, `build.gradle.kts` falls back to the local `debug` key. Always match device ABI (`arm64-v8a` for physical phones, `x86_64` for emulators).
- **Never commit secrets or artifacts:** `key.properties`, `*.jks`, `*.keystore`, and `ktuber/dist/` are gitignored.
- **Test mocks:** Use `http.Response.bytes(utf8.encode(jsonEncode(...)), 200)` in HTTP tests containing Vietnamese/non-ASCII text to avoid latin1 encoding errors. Guard optional `InnertubeClient` hooks with `try/catch` when called from providers so minimal test doubles do not fail.
- **Optional UI / scope:** Check plan notes in `docs/superpowers/plans/` before changing auth or optional UI features; preserve existing behavior and keep changes minimal.
