#!/usr/bin/env bash
# Builds the signed release APKs and collects them for a GitHub release.
#
#   tool/release.sh
#
# Before running: raise `version:` in app/pubspec.yaml and write
# release-notes/v<version>.md (copy the previous one). See RELEASING.md.
#
# This script never changes the version and never publishes anything.
set -euo pipefail

APP_NAME="wireless-remote"
ARCHES=(arm64-v8a armeabi-v7a x86_64 universal)

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/app"
PUBSPEC="$APP/pubspec.yaml"
KEY_PROPS="$APP/android/key.properties"
BUILD_OUT="$APP/build/app/outputs/flutter-apk"

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# Flutter's output name for each arch.
built_apk() {
  case "$1" in
    universal) echo "$BUILD_OUT/app-release.apk" ;;
    *) echo "$BUILD_OUT/app-$1-release.apk" ;;
  esac
}

# Newest installed Android build-tools (for apksigner / aapt2), may be empty.
find_build_tools() {
  local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
  ls -d "$sdk"/build-tools/*/ 2>/dev/null | sort -V | tail -1 || true
}

# ------------------------------------------------------------------ 1. checks
step "Checking"

command -v flutter >/dev/null || die "flutter not found in PATH"
command -v sha256sum >/dev/null || die "sha256sum not found"

[[ -f "$PUBSPEC" ]] || die "$PUBSPEC not found"
version_full="$(sed -nE 's/^version:[[:space:]]*([^[:space:]#]+).*/\1/p' "$PUBSPEC" | head -1)"
[[ "$version_full" =~ ^([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$ ]] ||
  die "version in pubspec.yaml must look like 1.2.3+4, got '$version_full'"
VERSION="${BASH_REMATCH[1]}"
BUILD_NUMBER="${BASH_REMATCH[2]}"
TAG="v$VERSION"
NOTES="$ROOT/release-notes/$TAG.md"
DEST="$ROOT/apks-for-upload/$TAG"

echo "version: $VERSION (build $BUILD_NUMBER), tag $TAG"

[[ -f "$NOTES" ]] ||
  die "release notes missing: release-notes/$TAG.md (copy the previous version's file and edit it)"
echo "release notes: release-notes/$TAG.md"
# Download links must point at this version, e.g. .../download/v1.2.3/wireless-remote-1.2.3-...
stale_links="$(grep -oE "releases/download/[^)/[:space:]]+/[^)[:space:]]+" "$NOTES" |
  grep -vE "^releases/download/$TAG/$APP_NAME-$VERSION-|^releases/download/$TAG/SHA256SUMS\.txt$" || true)"
if [[ -n "$stale_links" ]]; then
  warn "release notes link to files of another version (copied from an older release?):"
  echo "$stale_links" | sed 's/^/  /' >&2
fi

[[ -f "$KEY_PROPS" ]] ||
  die "app/android/key.properties missing: release builds must be signed with your release key (see RELEASING.md)"
store_file="$(sed -nE 's/^storeFile=(.*)$/\1/p' "$KEY_PROPS" | head -1)"
[[ -n "$store_file" ]] || die "storeFile not set in app/android/key.properties"
[[ -f "$store_file" ]] ||
  die "keystore '$store_file' (storeFile in key.properties) not found; it must be a full path, e.g. /home/you/keys/wireless-remote.jks"
echo "keystore: $store_file"

if git -C "$ROOT" rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  warn "git tag $TAG already exists: did you forget to raise the version?"
fi
# The version bump and new release notes are expected to be uncommitted.
other_changes="$(git -C "$ROOT" status --porcelain 2>/dev/null |
  grep -vE '^.. (app/pubspec\.yaml|release-notes/)' || true)"
if [[ -n "$other_changes" ]]; then
  warn "uncommitted changes besides the version bump and release notes:"
  echo "$other_changes" >&2
fi

BUILD_TOOLS="$(find_build_tools)"
APKSIGNER="${BUILD_TOOLS:+${BUILD_TOOLS}apksigner}"
AAPT2="${BUILD_TOOLS:+${BUILD_TOOLS}aapt2}"
if [[ -z "$APKSIGNER" || ! -x "$APKSIGNER" ]]; then
  APKSIGNER=""
  command -v keytool >/dev/null ||
    die "neither apksigner (Android build-tools) nor keytool found; can't verify signatures"
fi

# ------------------------------------------------------------------ 2. build
# Marker so we can tell fresh APKs from leftovers of an older build.
marker="$(mktemp)"
trap 'rm -f "$marker"' EXIT
sleep 1 # make sure fresh files are strictly newer than the marker

cd "$APP"

step "Building split APKs (arm64-v8a, armeabi-v7a, x86_64)"
flutter build apk --release --split-per-abi

step "Building universal APK"
flutter build apk --release

for arch in "${ARCHES[@]}"; do
  apk="$(built_apk "$arch")"
  [[ -f "$apk" ]] || die "expected APK not found: $apk"
  [[ "$apk" -nt "$marker" ]] || die "$apk was not rebuilt by this run"
done

step "Stopping Gradle daemons (frees memory)"
if [[ -x "$APP/android/gradlew" ]]; then
  (cd "$APP/android" && ./gradlew --stop) || warn "gradlew --stop failed"
else
  warn "app/android/gradlew not found; skipping"
fi

# ------------------------------------------------------------------ 3. collect
step "Collecting APKs in apks-for-upload/$TAG/"
rm -rf "$DEST"
mkdir -p "$DEST"
files=()
for arch in "${ARCHES[@]}"; do
  name="$APP_NAME-$VERSION-$arch.apk"
  cp "$(built_apk "$arch")" "$DEST/$name"
  files+=("$name")
done

# ------------------------------------------------------------------ 4. checksums
(cd "$DEST" && sha256sum "${files[@]}" > SHA256SUMS.txt)

# ------------------------------------------------------------------ 5. verify
step "Verifying signatures and version codes"
first_cert=""
for name in "${files[@]}"; do
  apk="$DEST/$name"
  if [[ -n "$APKSIGNER" ]]; then
    certs="$("$APKSIGNER" verify --print-certs "$apk" 2>&1)" ||
      die "$name: signature verification failed:"$'\n'"$certs"
    # Matches both "Signer #1 certificate DN: ..." and "V2 Signer: certificate DN: ...".
    dn="$(sed -nE 's/^.*[Ss]igner[^:]*:? ?certificate DN: (.*)$/\1/p' <<<"$certs" | head -1)"
    sha="$(sed -nE 's/^.*[Ss]igner[^:]*:? ?certificate SHA-256 digest: (.*)$/\1/p' <<<"$certs" | head -1)"
  else
    certs="$(keytool -printcert -jarfile "$apk" 2>&1)" || die "$name: cannot read certificate"
    dn="$(sed -nE 's/^Owner: (.*)$/\1/p' <<<"$certs" | head -1)"
    sha="$(sed -nE 's/^[[:space:]]*SHA256: (.*)$/\1/p' <<<"$certs" | head -1)"
  fi
  [[ -n "$dn" && -n "$sha" ]] || die "$name: could not read the signing certificate"
  [[ "$dn" != *"Android Debug"* ]] || die "$name is signed with the DEBUG key ($dn). Check key.properties."
  if [[ -z "$first_cert" ]]; then
    first_cert="$sha"
  elif [[ "$sha" != "$first_cert" ]]; then
    die "$name is signed with a different certificate than the other APKs"
  fi

  if [[ -n "$AAPT2" && -x "$AAPT2" ]]; then
    vc="$("$AAPT2" dump badging "$apk" 2>/dev/null | sed -nE "s/.*versionCode='([0-9]+)'.*/\1/p" | head -1)"
    [[ "$vc" == "$BUILD_NUMBER" ]] ||
      die "$name has versionCode '$vc', expected $BUILD_NUMBER (is force-version-code-ignoring-abi set in android/gradle.properties?)"
  fi
  echo "ok  $name"
done
echo
echo "signed by: $dn"
echo "cert SHA-256: $first_cert"

# ------------------------------------------------------------------ 6. summary
step "Done"
echo "Files in apks-for-upload/$TAG/:"
(cd "$DEST" && for f in "${files[@]}" SHA256SUMS.txt; do
  printf '  %-45s %s\n' "$f" "$(du -h "$f" | cut -f1)"
done)

echo
bold "To publish (nothing has been published yet):"
cat <<EOF
  1. Commit everything (incl. release-notes/$TAG.md and the version bump):
       git add -A && git commit -m "Release $TAG"
  2. Tag and push:
       git tag $TAG
       git push && git push origin $TAG
  3. On GitHub: Releases > Draft a new release > tag $TAG, title $TAG
     - paste release-notes/$TAG.md as the description
     - attach every file in apks-for-upload/$TAG/
     - tick "Set as a pre-release" if it is one, then Publish
EOF
