#!/bin/zsh
# DevCommand release pipeline — one command does the lot:
#   build → sign (Developer ID + hardened runtime) → .dmg → notarize → staple
#         → GitHub Release → Homebrew tap bump.
#
#   zsh scripts/release.sh 0.2.0               # full release
#   zsh scripts/release.sh 0.2.0 --no-publish  # build + sign + notarize only (no GitHub / brew)
#
# Config is read from .env (gitignored) — copy .env.example and fill it in. See docs/RELEASING.md.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

info()    { print -P "%F{cyan}▶%f $*"; }
success() { print -P "%F{green}✓%f $*"; }
warn()    { print -P "%F{yellow}⚠%f $*"; }
die()     { print -P "%F{red}✗ $*%f" >&2; exit 1; }

print_cask() {   # $1 version  $2 sha256
  cat <<EOF
cask "devcommand" do
  version "$1"
  sha256 "$2"

  url "https://github.com/eno-dev/DevCommand/releases/download/v#{version}/DevCommand.dmg"
  name "DevCommand"
  desc "Menu-bar cockpit for React, React Native, web, and backend developers"
  homepage "https://github.com/eno-dev/DevCommand"

  depends_on macos: ">= :sonoma"
  app "DevCommand.app"

  zap trash: ["~/Library/Preferences/com.eno.devcommand.plist"]
end
EOF
}

# ---- args & config ---------------------------------------------------------
VERSION="${1:-}"
[[ -n "$VERSION" ]] || die "Usage: zsh scripts/release.sh <version> [--no-publish]   (e.g. 0.2.0)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Version must be X.Y.Z (got '$VERSION')"
[[ $# == 1 || ( $# == 2 && "$2" == --no-publish ) ]] || die "Only --no-publish is supported."
PUBLISH=1
[[ "${2:-}" == "--no-publish" ]] && PUBLISH=0

if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
  (( ! PUBLISH )) || die "GitHub Actions must use --no-publish. Publication runs separately."
elif [[ -f .env ]]; then
  set -a; source ./.env; set +a
fi
if [[ "${DEVCOMMAND_PREBUILT:-}" == 1 && "${GITHUB_ACTIONS:-}" != true ]]; then
  die "Prebuilt bundles are accepted only in GitHub Actions."
fi

: "${SIGN_IDENTITY:?Set SIGN_IDENTITY — see docs/RELEASING.md}"
ENTITLEMENTS="${ENTITLEMENTS:-DevCommand.entitlements}"
APP="DevCommand.app"
DMG="DevCommand.dmg"
TAG="v$VERSION"
BUILD_NUMBER="$(git rev-list --count HEAD)"

notary=()
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  notary=(--keychain-profile "$NOTARY_PROFILE")
elif [[ -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" && -n "${ASC_KEY_PATH:-}" ]]; then
  notary=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
else
  die "No notary credentials — set NOTARY_PROFILE, or ASC_KEY_ID/ASC_ISSUER_ID/ASC_KEY_PATH (see .env.example)"
fi

# ---- preflight -------------------------------------------------------------
info "Preflight…"
for t in swift codesign hdiutil xcrun shasum plutil spctl; do command -v "$t" >/dev/null || die "missing tool: $t"; done
security find-identity -v -p codesigning | grep -F -- "$SIGN_IDENTITY" >/dev/null \
  || die "Configured signing identity not found in keychain."
[[ -f "$ENTITLEMENTS" ]] || die "entitlements file missing: $ENTITLEMENTS"
if (( PUBLISH )); then
  commit=$(git rev-parse HEAD)
  if git show-ref --verify --quiet "refs/tags/$TAG"; then
    [[ "$(git rev-parse "refs/tags/$TAG^{commit}")" == "$commit" ]] || die "$TAG already points to a different commit."
  fi
fi
success "tools + identity OK"

# ---- build & assemble ------------------------------------------------------
if [[ "${DEVCOMMAND_PREBUILT:-}" != 1 ]]; then
  info "Building DevCommand $VERSION (build $BUILD_NUMBER)…"
  DEVCOMMAND_VERSION="$VERSION" DEVCOMMAND_BUILD="$BUILD_NUMBER" zsh scripts/bundle-app.sh release >/dev/null
fi
plist="$APP/Contents/Info.plist"
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$VERSION" &&
   "$(plutil -extract CFBundleVersion raw "$plist")" == "$BUILD_NUMBER" &&
   "$(plutil -extract CFBundleIdentifier raw "$plist")" == com.eno.devcommand ]] \
  || die "Unexpected app version, build number or bundle ID."
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
  lipo "$APP/Contents/MacOS/DevCommand" -verify_arch arm64 || die "Expected an arm64 app."
fi
success "verified $APP ($VERSION build $BUILD_NUMBER)"

# A successful submission alone doesn't mean Apple accepted the binary.
notarize() {
  local submission="$1" target="$2" response result
  response=$(xcrun notarytool submit "$submission" "${notary[@]}" --wait --timeout 30m --output-format json 2>/dev/null) \
    || die "$target notarization failed or timed out. Check Apple credentials and submission history."
  result=$(print -r -- "$response" | plutil -extract status raw -o - - 2>/dev/null) \
    || die "Missing notarization status for $target."
  [[ "$result" == Accepted ]] || die "Apple did not accept $target. Check the notary log."
  xcrun stapler staple "$target" || die "Could not staple $target."
  xcrun stapler validate "$target" || die "Invalid ticket for $target."
  codesign --verify --strict --verbose=2 "$target" || die "Invalid signature on $target."
}

# ---- sign the app ----------------------------------------------------------
info "Signing the app (Developer ID + hardened runtime)…"
codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" \
  --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP" || die "codesign verify failed"
success "app signed & verified"

# ---- notarize + staple the APP (pass 1) ------------------------------------
# Notarize the app via a zip so we can staple the app itself. A dmg whose
# contained app has no stapled ticket can read as "damaged" on download.
info "Notarizing the app (a few minutes)…"
rm -f DevCommand-app.zip
ditto -c -k --keepParent "$APP" DevCommand-app.zip
notarize DevCommand-app.zip "$APP"
spctl --assess --type execute "$APP" || die "Gatekeeper rejected $APP."
rm -f DevCommand-app.zip
success "app notarized & stapled"

# ---- package the dmg (drag-to-Applications layout) from the stapled app -----
info "Packaging + signing $DMG…"
rm -f "$DMG"
STAGE="$(mktemp -d)"; RWDIR="$(mktemp -d)"; RW="$RWDIR/rw.dmg"
ditto "$APP" "$STAGE/$APP"                  # the stapled app
ln -s /Applications "$STAGE/Applications"   # the drag-to-install target
# Best-effort Finder layout: icon view, app on the left, the Applications folder on the right.
if [[ "${GITHUB_ACTIONS:-}" == true || -e /Volumes/DevCommand ]]; then
  # Headless runners and Macs already displaying a DevCommand installer need no mount.
  hdiutil create -volname DevCommand -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
else
  hdiutil create -volname DevCommand -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW" >/dev/null
  MOUNT="$(hdiutil attach "$RW" -nobrowse -noverify -noautoopen | grep -o '/Volumes/.*' | head -1)"
  osascript >/dev/null 2>&1 <<'OSA' || warn "skipped the Finder layout (the dmg is still valid)"
tell application "Finder"
  tell disk "DevCommand"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 760, 480}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 104
    set position of item "DevCommand.app" of container window to {150, 190}
    set position of item "Applications" of container window to {410, 190}
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
  sync
  hdiutil detach "$MOUNT" >/dev/null || die "Could not detach the temporary disk image."
  hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -ov -o "$DMG" >/dev/null
fi
rm -rf "$STAGE" "$RWDIR"
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
codesign --verify --verbose=2 "$DMG" || die "dmg codesign verify failed"
success "dmg built & signed (drag-to-Applications)"

# ---- notarize + staple the DMG (pass 2) ------------------------------------
info "Notarizing the dmg…"
notarize "$DMG" "$DMG"
spctl --assess --type open --context context:primary-signature "$DMG" || die "Gatekeeper rejected $DMG."
hdiutil verify "$DMG" >/dev/null || die "Disk image verification failed."
SHA="$(shasum -a 256 "$DMG" | awk '{print $1}')"
success "dmg notarized & stapled — sha256 $SHA"

if (( ! PUBLISH )); then
  print ""
  success "Done (--no-publish). Artifact: $ROOT/$DMG"
  exit 0
fi

# ---- GitHub release --------------------------------------------------------
command -v gh >/dev/null || die "gh not installed — brew install gh (or re-run with --no-publish)"
gh auth status >/dev/null 2>&1 || die "gh not authenticated — run: gh auth login"
git remote get-url origin >/dev/null 2>&1 || die "no 'origin' remote — push the repo to GitHub first"

info "Publishing GitHub release $TAG…"
notes="$(mktemp)"
awk -v v="$VERSION" '$0 ~ "^## \\[" v "\\]" {f=1;next} /^## \[/{f=0} f' CHANGELOG.md > "$notes"
[[ -s "$notes" ]] || awk '/^## \[Unreleased\]/{f=1;next} /^## \[/{f=0} f' CHANGELOG.md > "$notes"
[[ -s "$notes" ]] || printf 'DevCommand %s\n' "$VERSION" > "$notes"   # never publish an empty release body

[[ "$(git rev-parse HEAD)" == "$commit" ]] || die "HEAD changed during the build."
if ! git show-ref --verify --quiet "refs/tags/$TAG"; then
  git tag "$TAG" "$commit"
fi
[[ "$(git rev-parse "refs/tags/$TAG^{commit}")" == "$commit" ]] || die "Release tag changed during the build."
git push origin "refs/tags/$TAG"
gh release create "$TAG" "$DMG" --verify-tag --title "DevCommand $VERSION" --notes-file "$notes"
rm -f "$notes"
URL="$(gh release view "$TAG" --json url -q .url 2>/dev/null || echo "")"
success "published ${URL:-$TAG}"

# ---- Homebrew tap ----------------------------------------------------------
if [[ -n "${HOMEBREW_TAP_DIR:-}" && -d "$HOMEBREW_TAP_DIR" ]]; then
  cask="$HOMEBREW_TAP_DIR/Casks/devcommand.rb"
  info "Updating tap cask $cask…"
  mkdir -p "$(dirname "$cask")"
  print_cask "$VERSION" "$SHA" > "$cask"
  ( cd "$HOMEBREW_TAP_DIR" && git add Casks/devcommand.rb && git commit -m "devcommand $VERSION" && git push )
  success "tap updated → users run: brew upgrade --cask devcommand"
else
  print ""
  warn "HOMEBREW_TAP_DIR not set — paste this into your tap's Casks/devcommand.rb:"
  print ""
  print_cask "$VERSION" "$SHA"
fi

print ""
print -P "%F{green}━━ released DevCommand $VERSION (build $BUILD_NUMBER) ━━%f"
print "  dmg      $ROOT/$DMG"
print "  sha256   $SHA"
print "  release  ${URL:-n/a}"
