#!/usr/bin/env bash
set -euo pipefail

# KTuber versioned release & in-place update builder.
#
# Usage:
#   ./tool/release.sh [options]
#
# Options:
#   --bump <build|patch|minor|major>  Version bump mode (default: build)
#   --version <X.Y.Z>                 Set explicit versionName (always bumps versionCode)
#   --no-bump                         Keep pubspec.yaml version unchanged
#   --install                         Install matching ABI APK in-place (adb install -r) on connected devices
#   --device <serial>                 Restrict --install to a single adb device serial
#   --skip-analyze                    Skip `flutter analyze` before building
#   -h, --help                        Show this help message

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PUBSPEC="$APP_DIR/pubspec.yaml"
DIST_DIR="$APP_DIR/dist"

BUMP_MODE="build"
EXPLICIT_VERSION=""
DO_BUMP=true
DO_INSTALL=false
TARGET_DEVICE=""
SKIP_ANALYZE=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --bump)
      BUMP_MODE="${2:-}"
      shift 2
      ;;
    --version)
      EXPLICIT_VERSION="${2:-}"
      shift 2
      ;;
    --no-bump)
      DO_BUMP=false
      shift
      ;;
    --install)
      DO_INSTALL=true
      shift
      ;;
    --device)
      TARGET_DEVICE="${2:-}"
      shift 2
      ;;
    --skip-analyze)
      SKIP_ANALYZE=true
      shift
      ;;
    -h|--help)
      sed -n '3,16p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

# Locate Flutter SDK.
if [[ -z "${FLUTTER:-}" ]]; then
  if command -v flutter >/dev/null 2>&1; then
    FLUTTER="$(command -v flutter)"
  elif [[ -x "/home/khoa/.cache/twj-wod-check.fxAXVykb/flutter/bin/flutter" ]]; then
    FLUTTER="/home/khoa/.cache/twj-wod-check.fxAXVykb/flutter/bin/flutter"
  else
    echo "Error: flutter binary not found. Set FLUTTER=/path/to/flutter" >&2
    exit 1
  fi
fi

# Ensure a Gradle-compatible JDK (prefer JDK 21 or 17).
if [[ -z "${JAVA_HOME:-}" ]]; then
  for jdk in /usr/lib/jvm/java-21-openjdk /usr/lib/jvm/java-17-openjdk; do
    if [[ -d "$jdk" ]]; then
      export JAVA_HOME="$jdk"
      export PATH="$JAVA_HOME/bin:$PATH"
      break
    fi
  done
fi

if [[ ! -f "$PUBSPEC" ]]; then
  echo "Error: $PUBSPEC not found" >&2
  exit 1
fi

CURRENT_LINE="$(grep -E '^version:[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+' "$PUBSPEC" | head -n1)"
if [[ -z "$CURRENT_LINE" ]]; then
  echo "Error: could not parse version line in $PUBSPEC (expected X.Y.Z+BUILD)" >&2
  exit 1
fi

CURRENT_FULL="${CURRENT_LINE#version:}"
CURRENT_FULL="$(echo "$CURRENT_FULL" | xargs)"
CURRENT_NAME="${CURRENT_FULL%+*}"
CURRENT_CODE="${CURRENT_FULL#*+}"
IFS='.' read -r MAJOR MINOR PATCH <<< "$CURRENT_NAME"

NEW_NAME="$CURRENT_NAME"
NEW_CODE="$CURRENT_CODE"

if [[ "$DO_BUMP" == true ]]; then
  NEW_CODE=$((CURRENT_CODE + 1))
  if [[ -n "$EXPLICIT_VERSION" ]]; then
    if [[ ! "$EXPLICIT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
      echo "Error: --version must match X.Y.Z (got: $EXPLICIT_VERSION)" >&2
      exit 1
    fi
    NEW_NAME="$EXPLICIT_VERSION"
  else
    case "$BUMP_MODE" in
      build)
        ;;
      patch)
        PATCH=$((PATCH + 1))
        NEW_NAME="${MAJOR}.${MINOR}.${PATCH}"
        ;;
      minor)
        MINOR=$((MINOR + 1))
        PATCH=0
        NEW_NAME="${MAJOR}.${MINOR}.${PATCH}"
        ;;
      major)
        MAJOR=$((MAJOR + 1))
        MINOR=0
        PATCH=0
        NEW_NAME="${MAJOR}.${MINOR}.${PATCH}"
        ;;
      *)
        echo "Error: invalid --bump mode '$BUMP_MODE' (use build|patch|minor|major)" >&2
        exit 1
        ;;
    esac
  fi

  NEW_FULL="${NEW_NAME}+${NEW_CODE}"
  sed -i -E "s|^version:[[:space:]]*${CURRENT_NAME}\+${CURRENT_CODE}|version: ${NEW_FULL}|" "$PUBSPEC"
  echo "Bumped version: ${CURRENT_FULL} -> ${NEW_FULL}"
else
  NEW_FULL="$CURRENT_FULL"
  echo "Building version: ${NEW_FULL} (no bump)"
fi

cd "$APP_DIR"

if [[ "$SKIP_ANALYZE" == false ]]; then
  echo "Running flutter analyze..."
  "$FLUTTER" analyze
fi

echo "Building split-per-abi release APKs (JAVA_HOME=${JAVA_HOME:-default})..."
"$FLUTTER" build apk --release --split-per-abi

mkdir -p "$DIST_DIR"
APK_OUT="$APP_DIR/build/app/outputs/flutter-apk"
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

declare -A ABI_APKS=()
for abi in arm64-v8a armeabi-v7a x86_64; do
  SRC="$APK_OUT/app-${abi}-release.apk"
  if [[ -f "$SRC" ]]; then
    DEST="$DIST_DIR/KTuber-v${NEW_FULL}-${abi}.apk"
    cp -f "$SRC" "$DEST"
    ln -sf "$(basename "$DEST")" "$DIST_DIR/KTuber-latest-${abi}.apk"
    ABI_APKS["$abi"]="$DEST"
    SIZE="$(du -h "$DEST" | cut -f1)"
    echo "  -> $DEST ($SIZE)"
  fi
done

# Write version.json metadata for future OTA update checks.
{
  echo "{"
  echo "  \"versionName\": \"${NEW_NAME}\","
  echo "  \"versionCode\": ${NEW_CODE},"
  echo "  \"version\": \"${NEW_FULL}\","
  echo "  \"builtAt\": \"${BUILT_AT}\","
  echo "  \"apks\": {"
  FIRST=true
  for abi in arm64-v8a armeabi-v7a x86_64; do
    if [[ -n "${ABI_APKS[$abi]:-}" ]]; then
      FILE="$(basename "${ABI_APKS[$abi]}")"
      SHA="$(sha256sum "${ABI_APKS[$abi]}" | awk '{print $1}')"
      if [[ "$FIRST" == false ]]; then echo ","; fi
      FIRST=false
      printf '    "%s": { "file": "%s", "sha256": "%s" }' "$abi" "$FILE" "$SHA"
    fi
  done
  echo ""
  echo "  }"
  echo "}"
} > "$DIST_DIR/version.json"
echo "  -> $DIST_DIR/version.json"

if [[ "$DO_INSTALL" == true ]]; then
  if ! command -v adb >/dev/null 2>&1; then
    echo "Error: adb not found" >&2
    exit 1
  fi

  if [[ -n "$TARGET_DEVICE" ]]; then
    DEVICES=("$TARGET_DEVICE")
  else
    mapfile -t DEVICES < <(adb devices | awk 'NR>1 && $2=="device" {print $1}')
  fi

  if [[ ${#DEVICES[@]} -eq 0 ]]; then
    echo "No connected adb devices found to install onto."
    exit 0
  fi

  for serial in "${DEVICES[@]}"; do
    ABI="$(adb -s "$serial" shell getprop ro.product.cpu.abi | tr -d '\r\n')"
    APK="${ABI_APKS[$ABI]:-}"
    if [[ -z "$APK" ]]; then
      echo "Skipping $serial: no APK built for ABI '$ABI'" >&2
      continue
    fi
    echo "Installing $(basename "$APK") onto $serial ($ABI) in-place (-r)..."
    adb -s "$serial" install -r "$APK"
    adb -s "$serial" shell monkey -p com.ktuber.ktuber -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
    echo "  -> Installed & launched on $serial"
  done
fi

echo "Done: KTuber v${NEW_FULL}"
