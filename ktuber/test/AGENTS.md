# Flutter Tests (`ktuber/test/`)

- **Read owning guide:** Also read the nearest `AGENTS.md` for the source directory under test.
- **Test doubles:** Do not add `mockito`/`mocktail`; use minimal hand-written fakes/stubs, `MockClient`, and existing shared fixtures.
- **UTF-8 HTTP mocks:** Always return `http.Response.bytes(utf8.encode(jsonEncode(...)), 200)` instead of `http.Response(...)` so Vietnamese/non-ASCII text never fails latin1 encoding.
- **Isolation & cleanup:** Dispose `ProviderContainer`/controllers, reset custom `MethodChannel` mocks and overridden `tester.view` size/DPR in `addTearDown`, and delete temp directories in `tearDown`.
- **Widget tests:** Keep fixtures offline (empty image URLs), wrap real disk I/O with `tester.runAsync`, and avoid `pumpAndSettle()` when indeterminate animations are mounted.
- **Verify:** `cd ktuber && flutter analyze && flutter test` (or `flutter test <file>`)
