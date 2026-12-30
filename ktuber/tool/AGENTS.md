# Tooling (`ktuber/tool/`)

- **Release safety:** `release.sh` mutates `pubspec.yaml` in-place unless `--no-bump` is passed; match device ABI (`arm64-v8a` phones, `x86_64` emulators) and keep signing keys consistent for `adb install -r` and in-app rolling updates (`apksigner` SHA-256 continuity).
- **Rolling updates:** Always include `--base-download-url`, `--remote-config-url`, `dist/version.json`, `dist/engine_config.json`, and all 3 split APKs when publishing a GitHub Release; see root `AGENTS.md` for the full release & verification flow.
- **Device safety:** Never run destructive `adb` / `pm clear` benchmark scripts against a non-disposable device.
- **Testability:** Keep Python tool unit tests offline (no `adb` or network calls) and stdlib-only.
- **Verify:** `python -B -m unittest discover -s ktuber/tool`
