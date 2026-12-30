# Native Media Engine (`ktuber/android/media-engine/`)

- **Module isolation:** Keep `:media-engine` a pure Android library with zero Flutter imports.
- **Threading:** Confine all Media3/ExoPlayer interactions to the Main looper; run extraction, network IO, disk/cache work, and muxing off Main thread.
- **Client & URL safety:** Never attach cookies or client-specific tokens across incompatible client profiles; preserve signed query parameters byte-for-byte when rewriting URLs.
- **Bounded resources:** Stream large payloads instead of buffering on heap, bound caches and retry loops, and fail fast on terminal errors.
- **Testing:** Use JUnit 4 + Robolectric + `MockWebServer` + `runBlocking` (no JUnit 5); drain Main looper callbacks and clear shared prefs between tests.
- **Verify:** `cd ktuber/android && JAVA_HOME=/usr/lib/jvm/java-21-openjdk ./gradlew :media-engine:testDebugUnitTest`
