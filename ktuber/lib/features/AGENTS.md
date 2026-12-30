# Features (`ktuber/lib/features/`)

- **Structure:** Organize modules into `presentation/` and `providers/`. Keep widgets thin and place business logic/state transitions in Riverpod notifiers.
- **Async safety:** Fence async operations against stale completions (generation counters / `mounted` checks) and clean up subscriptions/timers in `ref.onDispose`.
- **Test-double compatibility:** Guard optional client/service hooks called from providers with `try/catch` so minimal test doubles do not fail.
- **UI performance & consistency:** Reuse shared theme/icon/surface helpers from `core/theme/`. Isolate high-frequency rebuilds to leaf widgets and bound decoded image sizes for thumbnails.
- **Scope discipline:** Check `docs/superpowers/plans/` before changing auth flows or optional UI; preserve existing behavior.
- **Verify:** `cd ktuber && flutter analyze && flutter test test/features/`
