#!/bin/zsh
# Exercise the actual zsh packaging flow without invoking Apple, GitHub, or Git.
set -euo pipefail
root=${0:A:h:h}
sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
cd "$sandbox"
mkdir scripts assets bin tmp
cp "$root"/scripts/{bundle-app,release}.sh scripts/
touch DevCommand.entitlements scripts/worktree-setup.cjs assets/MenuTemplate.png
print '## [1.2.3] Test release' > CHANGELOG.md
print 'test binary' > DevCommand
chmod +x DevCommand

# Only files created in this disposable fixture are used. Never read a developer's .env.
cat > bin/mock <<'MOCK'
#!/bin/zsh
set -eu
cmd=${0:t}
print -r -- "$cmd $*" >> "$TRACE"
case "$cmd $*" in
  'swift build '*'--show-bin-path') pwd ;;
  'security find-identity '*) print -r -- "  1) ABCDEF \"$SIGN_IDENTITY\"" ;;
  'git rev-list --count HEAD') print 42 ;;
  'git rev-parse HEAD') print revision ;;
  'git rev-parse '*refs/tags/*)
    [[ "$CASE" != missing || -f .tag ]] || exit 1
    if [[ "$CASE" == conflict ]]; then print old; else print revision; fi ;;
  'git show-ref '*) [[ "$CASE" != missing ]] || exit 1 ;;
  'git tag '*) touch .tag ;;
  'gh release create '*) [[ "$CASE" != published ]] || exit 1 ;;
  'lipo '*) [[ "$CASE" != wrong-arch ]] || exit 1 ;;
  'hdiutil attach '*) print '/Volumes/test-only' ;;
  'hdiutil create '*|'hdiutil convert '*) touch DevCommand.dmg ;;
  'hdiutil verify '*) [[ "$CASE" != damaged ]] || exit 1 ;;
  'xcrun notarytool submit '*)
    if [[ "$*" != *'--output-format json'* || "$CASE" == missing-status ]]; then
      print '{}'
    elif [[ "$CASE" == timeout ]]; then
      print -ru2 -- "fixture-credential"
      exit 1
    elif [[ "$CASE" == rejected-app && "$3" == *.zip || "$CASE" == rejected-dmg && "$3" == *.dmg ]]; then
      print '{"status":"Invalid"}'
    else
      print '{"status":"Accepted"}'
    fi ;;
  'xcrun stapler validate '*) [[ "$CASE" != bad-ticket ]] || exit 1 ;;
  'spctl '*) [[ "$CASE" != gatekeeper ]] || exit 1 ;;
esac
MOCK
chmod +x bin/mock
for tool in swift strip lipo security codesign xcrun hdiutil ditto osascript sync spctl git gh; do
  ln -s mock "bin/$tool"
done

fail() { print -ru2 -- "FAIL: $scenario - $*"; exit 1; }
expect() { grep -Eq -- "$1" trace || fail "missing $1"; }
avoid() { if grep -Eq -- "$1" trace; then fail "unexpected $1"; fi; }
run() {
  scenario=$1
  local expected=$2 result=pass
  shift 2
  : > trace
  env -i PATH="$sandbox/bin:/bin:/usr/bin:/usr/sbin" HOME="$sandbox" TMPDIR="$sandbox/tmp" \
    TRACE="$sandbox/trace" CASE="$scenario" SIGN_IDENTITY="Developer ID Application: Fixture (TEST)" \
    ASC_KEY_ID=fixture-credential ASC_ISSUER_ID=fixture-credential ASC_KEY_PATH="$sandbox/fixture.p8" \
    "$@" > output 2>&1 || result=fail
  [[ "$result" == "$expected" ]] || fail "expected $expected, got $result"
  if grep -q fixture-credential output; then fail "credential in log"; fi
  avoid '(^git (tag|push) .*-[^ ]*f|--force-with-lease|--clobber|^hdiutil detach /Volumes/DevCommand$)'
  [[ "$expected" == pass || "$scenario" == published ]] || avoid '^gh release (create|upload)|^git push '
}
touch fixture.p8
run assemble pass DEVCOMMAND_ARCH=arm64 DEVCOMMAND_VERSION=1.2.3 DEVCOMMAND_BUILD=42 zsh scripts/bundle-app.sh release
[[ $(grep -c '^swift build .*--arch arm64' trace) == 2 ]] || fail 'both Swift invocations must target arm64'
expect '^lipo .*verify_arch arm64'

print 'exit 88' > .env
ci=(GITHUB_ACTIONS=true DEVCOMMAND_PREBUILT=1 zsh scripts/release.sh 1.2.3)
run signed pass "${ci[@]}" --no-publish
avoid '^(gh |swift |osascript |hdiutil (attach|detach) )'
expect '^xcrun notarytool submit .*--key .*--key-id .*--issuer '
expect '^lipo .*verify_arch arm64'
[[ $(grep -c '^xcrun notarytool submit .*--wait' trace) == 2 ]] || fail 'both submissions must wait'
[[ $(grep -c '^xcrun notarytool submit .*--timeout ' trace) == 2 ]] || fail 'both submissions need timeouts'
for item in app dmg; do
  expect "^xcrun stapler staple DevCommand.$item"
  expect "^xcrun stapler validate DevCommand.$item"
  expect "^codesign --verify .*DevCommand.$item"
  expect "^spctl .*DevCommand.$item"
done
expect '^hdiutil verify DevCommand.dmg'
run ci-publish fail "${ci[@]}"
avoid '^codesign '
run wrong-version fail GITHUB_ACTIONS=true DEVCOMMAND_PREBUILT=1 zsh scripts/release.sh 1.2.4 --no-publish
avoid '^codesign '
plutil -replace CFBundleVersion -string 41 DevCommand.app/Contents/Info.plist
run wrong-build fail "${ci[@]}" --no-publish
avoid '^codesign '
plutil -replace CFBundleVersion -string 42 DevCommand.app/Contents/Info.plist
run wrong-arch fail "${ci[@]}" --no-publish
avoid '^codesign '
for scenario in rejected-app rejected-dmg missing-status timeout bad-ticket gatekeeper damaged; do
  run "$scenario" fail "${ci[@]}" --no-publish
  expect '^xcrun notarytool submit '
done

print 'NOTARY_PROFILE=fixture-credential' > .env
run local-prebuilt fail DEVCOMMAND_PREBUILT=1 zsh scripts/release.sh 1.2.3 --no-publish
run conflict fail zsh scripts/release.sh 1.2.3
avoid '^git tag '
run published fail zsh scripts/release.sh 1.2.3
expect '^gh release create .*--verify-tag'
avoid '^gh release (upload|delete|edit)'
for scenario in matching missing; do
  run "$scenario" pass zsh scripts/release.sh 1.2.3
  expect '^xcrun notarytool submit .*--keychain-profile '
  expect '^git push origin refs/tags/v1.2.3'
  expect '^gh release create .*--verify-tag'
  if [[ "$scenario" == matching ]]; then avoid '^git tag '; else expect '^git tag v1.2.3'; fi
done
print 'Package tests passed'
