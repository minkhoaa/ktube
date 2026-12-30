#!/usr/bin/env bash
set -euo pipefail

print_usage() {
  cat <<'EOF'
KTuber versioned release & in-place update builder.

Usage:
  ./tool/release.sh [options]

Options:
  --bump <build|patch|minor|major>  Version bump mode (default: build)
  --version <X.Y.Z>                 Set explicit versionName (always bumps versionCode)
  --no-bump                         Keep pubspec.yaml version unchanged
  --changelog "<text>"              Release notes written to dist/version.json
  --update-url "<url>"              Bake default KTUBER_UPDATE_URL into the APK
  --base-download-url "<url>"       Base URL prefix written for APK download links in version.json
  --remote-config-url "<url>"       Optional remote config URL written to version.json
  --engine-config "<path>"          Optional engine_config.json path uploaded with --publish-github
  --min-version-code <N>            Optional minSupportedVersionCode written to version.json
  --publish-github                  Publish dist/version.json and split APKs with gh release create
  --github-repo "<owner/repo>"      Target GitHub repository for --publish-github
  --install                         Install matching ABI APK in-place (adb install -r) on connected devices
  --device <serial>                 Restrict --install to a single adb device serial
  --skip-analyze                    Skip `flutter analyze` before building
  -h, --help                        Show this help message
EOF
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PUBSPEC="$APP_DIR/pubspec.yaml"
DIST_DIR="$APP_DIR/dist"

BUMP_MODE="build"
EXPLICIT_VERSION=""
CHANGELOG=""
UPDATE_URL="${KTUBER_UPDATE_URL:-}"
BASE_DOWNLOAD_URL=""
REMOTE_CONFIG_URL=""
ENGINE_CONFIG_PATH=""
MIN_VERSION_CODE=""
DO_BUMP=true
DO_INSTALL=false
PUBLISH_GITHUB=false
GITHUB_REPO=""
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
    --changelog)
      CHANGELOG="${2:-}"
      shift 2
      ;;
    --update-url)
      UPDATE_URL="${2:-}"
      shift 2
      ;;
    --base-download-url)
      BASE_DOWNLOAD_URL="${2:-}"
      shift 2
      ;;
    --remote-config-url)
      REMOTE_CONFIG_URL="${2:-}"
      shift 2
      ;;
    --engine-config)
      ENGINE_CONFIG_PATH="${2:-}"
      shift 2
      ;;
    --min-version-code)
      MIN_VERSION_CODE="${2:-}"
      shift 2
      ;;
    --publish-github)
      PUBLISH_GITHUB=true
      shift
      ;;
    --github-repo)
      GITHUB_REPO="${2:-}"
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
      print_usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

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

BUILD_ARGS=(build apk --release --split-per-abi)
if [[ -n "$UPDATE_URL" ]]; then
  BUILD_ARGS+=("--dart-define=KTUBER_UPDATE_URL=${UPDATE_URL}")
fi

echo "Building split-per-abi release APKs (JAVA_HOME=${JAVA_HOME:-default})..."
"$FLUTTER" "${BUILD_ARGS[@]}"

mkdir -p "$DIST_DIR"
APK_OUT="$APP_DIR/build/app/outputs/flutter-apk"
BUILT_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

RELEASE_TAG="v${NEW_NAME}-b${NEW_CODE}"

declare -A ABI_APKS=()
for abi in arm64-v8a armeabi-v7a x86_64; do
  SRC="$APK_OUT/app-${abi}-release.apk"
  if [[ -f "$SRC" ]]; then
    DEST="$DIST_DIR/KTuber-${RELEASE_TAG}-${abi}.apk"
    cp -f "$SRC" "$DEST"
    ln -sf "$(basename "$DEST")" "$DIST_DIR/KTuber-latest-${abi}.apk"
    ABI_APKS["$abi"]="$DEST"
    SIZE="$(du -h "$DEST" | cut -f1)"
    echo "  -> $DEST ($SIZE)"
  fi
done

python3 - "$DIST_DIR/version.json" "$NEW_NAME" "$NEW_CODE" "$NEW_FULL" "$BUILT_AT" "$CHANGELOG" "$BASE_DOWNLOAD_URL" "$REMOTE_CONFIG_URL" "$MIN_VERSION_CODE" \
  "${ABI_APKS[arm64-v8a]:-}" "${ABI_APKS[armeabi-v7a]:-}" "${ABI_APKS[x86_64]:-}" <<'PY'
import hashlib, json, os, sys

out_path, ver_name, ver_code, ver_full, built_at, changelog, base_url, remote_config_url, min_code, arm64, armv7, x64 = sys.argv[1:13]
apks = {}
for abi, path in [("arm64-v8a", arm64), ("armeabi-v7a", armv7), ("x86_64", x64)]:
    if not path or not os.path.isfile(path):
        continue
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    fname = os.path.basename(path)
    entry = {
        "file": fname,
        "sha256": h.hexdigest(),
        "sizeBytes": os.path.getsize(path),
    }
    if base_url:
        entry["url"] = base_url.rstrip("/") + "/" + fname
    apks[abi] = entry

manifest = {
    "versionName": ver_name,
    "versionCode": int(ver_code),
    "version": ver_full,
    "builtAt": built_at,
    "apks": apks,
}
if changelog:
    manifest["changelog"] = changelog
if base_url:
    manifest["baseDownloadUrl"] = base_url
if remote_config_url:
    manifest["remoteConfigUrl"] = remote_config_url
if min_code:
    manifest["minSupportedVersionCode"] = int(min_code)

with open(out_path, "w", encoding="utf-8") as f:
    json.dump(manifest, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY
echo "  -> $DIST_DIR/version.json"

if [[ "$PUBLISH_GITHUB" == true ]]; then
  if ! command -v gh >/dev/null 2>&1; then
    echo "Error: gh CLI not found for --publish-github" >&2
    exit 1
  fi
  GH_ASSETS=("$DIST_DIR/version.json")
  if [[ -n "$ENGINE_CONFIG_PATH" && -f "$ENGINE_CONFIG_PATH" ]]; then
    GH_ASSETS+=("$ENGINE_CONFIG_PATH")
  fi
  for abi in arm64-v8a armeabi-v7a x86_64; do
    if [[ -n "${ABI_APKS[$abi]:-}" ]]; then
      GH_ASSETS+=("${ABI_APKS[$abi]}")
    fi
  done
  GH_NOTES="${CHANGELOG:-KTuber ${RELEASE_TAG}}"
  GH_ARGS=(release create "$RELEASE_TAG" "${GH_ASSETS[@]}" --title "KTuber ${RELEASE_TAG}" --notes "$GH_NOTES")
  if [[ -n "$GITHUB_REPO" ]]; then
    GH_ARGS+=(--repo "$GITHUB_REPO")
  fi
  echo "Publishing GitHub release ${RELEASE_TAG}..."
  gh "${GH_ARGS[@]}"
fi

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
