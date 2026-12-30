# AGENTS.md

KTuber (`ktuber/`) is a Flutter Android client (`minSdk 24`, `targetSdk 35`) with a native Kotlin `:media-engine` module.

## Folder Guides

Read only the nearest `AGENTS.md` for directories you edit (for `ktuber/test/`, also read the owning layer's guide):

- `ktuber/lib/core/AGENTS.md` — Core Dart architecture & channel boundaries
- `ktuber/lib/features/AGENTS.md` — Feature UI & Riverpod conventions
- `ktuber/android/AGENTS.md` — Gradle, signing, R8, Android host bridge
- `ktuber/android/media-engine/AGENTS.md` — Native Kotlin media engine rules
- `ktuber/test/AGENTS.md` — Flutter unit & widget test rules
- `ktuber/tool/AGENTS.md` — Release & benchmark script rules

## Global Rules

- **No code comments:** Never write comments in code (`//`, `/* */`, `///`, KDoc, `#` explanations, docstrings, banners, TODOs). Allow only tool-required directives (`#!`, unavoidable `// ignore:`, `@Suppress`). Remove redundant/stale comments on lines you touch.
- **Concise, self-documenting code:** Keep code concise and free of boilerplate. Give every function a full, descriptive name that clearly states what it does; avoid vague or cryptic abbreviations.
- **Minimal, grounded edits:** Inspect existing code before changing it. Keep diffs tightly scoped; do not refactor unrelated files or invent unrequested scope.
- **Verify before done:** Run the relevant analyze/test commands after edits; never claim checks passed without executing them.
- **No secrets, docs, or artifacts in git:** Never commit `docs/`, `key.properties`, `*.jks`, `*.keystore`, `*.apk`, `ktuber/dist/`, debug logs, or stray screenshots.
- **Redact sensitive data:** Never log or expose cookies, auth headers, tokens, or signed URLs in errors or telemetry.

## Environment & Commands

- **Flutter:** `flutter` `3.41.9` (pinned in `.github/workflows/release-apk.yml`; local binary on `PATH` or `/home/khoa/.cache/twj-wod-check.fxAXVykb/flutter/bin/flutter`).
- **Java:** Gradle 8.14 requires JDK 21 (not JDK 27): `export JAVA_HOME=/usr/lib/jvm/java-21-openjdk && export PATH="$JAVA_HOME/bin:$PATH"`.
- **Flutter checks (from `ktuber/`):** `flutter analyze && flutter test`
- **Android tests (from `ktuber/android/`):** `./gradlew :media-engine:testDebugUnitTest :app:testDebugUnitTest`
- **Tool tests (from repo root):** `python -B -m unittest discover -s ktuber/tool`
- **Release (from `ktuber/`):** `./tool/release.sh --install`

## Rolling Update Release Flow

Installed devices check `https://github.com/minkhoaa/ktube/releases/latest/download/version.json` and require identical signing certificates (`ApkInstallValidator`) for in-place updates.

1. **Verify before release (must pass 100%):**
   - `python -B -m unittest discover -s ktuber/tool`
   - `cd ktuber && flutter analyze && flutter test`
   - `cd ktuber/android && JAVA_HOME=/usr/lib/jvm/java-21-openjdk ./gradlew :app:compileDebugKotlin && JAVA_HOME=/usr/lib/jvm/java-21-openjdk ./gradlew :app:testDebugUnitTest :media-engine:testDebugUnitTest --rerun-tasks`
2. **Build signed split APKs & `version.json` (from `ktuber/`):**
   - Confirm local signing files exist (`ktuber/android/key.properties`, `ktuber/android/app/release.jks`; never commit them).
   - Pick next build tag `v<X.Y.Z>-b<NEW_CODE>` (incrementing `versionCode` in `ktuber/pubspec.yaml`) and run:
     `./tool/release.sh --bump build --base-download-url "https://github.com/minkhoaa/ktube/releases/download/<TAG>" --remote-config-url "https://github.com/minkhoaa/ktube/releases/latest/download/engine_config.json" --changelog "<release notes>"`
   - Verify signing continuity with `apksigner verify --print-certs ktuber/dist/KTuber-<TAG>-arm64-v8a.apk` (SHA-256 must match previous release `e92300b78d9eeef39cf5d09fa935bcadfa99fd23dfa4a40e7543a9fcea89d216`).
3. **Commit & push branch:**
   - Confirm `git status` contains zero secrets or build artifacts (`key.properties`, `*.jks`, `*.apk`, `ktuber/dist/`).
   - Commit code + bumped `ktuber/pubspec.yaml` and push: `git push ktube <branch>`.
4. **Publish GitHub Release (marks `Latest` for rolling update):**
   - Run:
     `gh release create <TAG> ktuber/dist/version.json ktuber/dist/engine_config.json ktuber/dist/KTuber-<TAG>-arm64-v8a.apk ktuber/dist/KTuber-<TAG>-armeabi-v7a.apk ktuber/dist/KTuber-<TAG>-x86_64.apk --repo minkhoaa/ktube --target <branch> --title "KTuber v<X.Y.Z> (build <NEW_CODE>)" --notes "<release notes>"`
   - Alternatively, trigger `.github/workflows/release-apk.yml` via `workflow_dispatch` (or push an unpublished `v*` tag) using GitHub Secrets `KTUBER_KEYSTORE_*`.
5. **Verify live rolling-update endpoints:**
   - Fetch `https://github.com/minkhoaa/ktube/releases/latest/download/version.json` and verify `versionCode`, `sha256`, `sizeBytes > 0`, `remoteConfigUrl`, plus `HTTP 200` on `engine_config.json` and all 3 ABI APK download URLs.
   - Optional local device install: `./tool/release.sh --no-bump --skip-analyze --install`.
