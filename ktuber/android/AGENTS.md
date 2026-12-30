# Android Host & Gradle (`ktuber/android/`)

- **Toolchain:** Always use JDK 21 for Gradle 8.14 (never JDK 27); keep `minSdk 24`, `targetSdk 35`, JVM target 17.
- **Signing & ABIs:** Never add `splits.abi` or `ndk.abiFilters` in `app/build.gradle.kts` (Flutter Gradle Plugin manages `--split-per-abi` and `appbundle`). Keep the release signing key consistent for in-place `adb install -r` (falls back to `debug` key when `key.properties` is absent).
- **R8 / ProGuard:** Keep rules narrow; preserve `@JavascriptInterface` bridges and platform-channel entrypoints without broad wildcard keeps.
- **Threading & lifecycle:** Confine Activity/UI/surface/channel callbacks to Main thread, run heavy IO off Main thread, and release services/receivers/surfaces cleanly on teardown.
- **Security:** Validate file paths (canonical containment) and package signatures before dispatching APK installs.
- **Verify:** `cd ktuber/android && JAVA_HOME=/usr/lib/jvm/java-21-openjdk ./gradlew :app:testDebugUnitTest :app:compileDebugKotlin`
