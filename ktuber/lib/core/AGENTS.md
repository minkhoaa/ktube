# Core Dart (`ktuber/lib/core/`)

- **Layer boundary:** Keep `core/` independent of `features/` (do not introduce new `core/` -> `features/` imports). Keep non-theme modules free of Flutter UI widgets.
- **Single-owner platform channels:** Never register a second `setMethodCallHandler` on a channel already owned by another class.
- **Safe persistence:** Route JSON persistence through atomic temp-file/rename writes; never silently overwrite unreadable/corrupt user files with defaults; never persist sensitive/ephemeral state unintentionally.
- **Resilient networking & parsing:** Keep external response parsing defensive against missing or changed schemas; isolate per-item failures; never attach auth cookies/headers to anonymous or cross-origin requests.
- **Verify:** `cd ktuber && flutter analyze && flutter test test/core/`
