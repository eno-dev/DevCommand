#!/bin/zsh
# Exercise the bootstrap in isolation. No keychain, Apple, or GitHub access.
emulate -LR zsh
set -euo pipefail
setup="${0:A:h}/setup-release-secrets.sh"
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export TRACE="$fixture/actions"
export PATH="$fixture:$PATH" TMPDIR="$fixture"
print -rn 'FAKE cert' > "$fixture/test cert.p12"
print -rn 'FAKE key' > "$fixture/AuthKey_123ABC456D.p8"
cp "$fixture/AuthKey_123ABC456D.p8" "$fixture/renamed.p8"

cat > "$fixture/security" <<'END'
#!/bin/zsh
case $1 in
  create-keychain) touch "${@[-1]}" ;;
  unlock-keychain) ;;
  import) [[ $CASE != badcert && "$*" == *'dummy password'* ]] ;;
  find-identity)
    [[ $CASE != wrongteam ]] || exit 0
    echo '  1) AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA "Developer ID Application: Example (PZ3DBS52XD)"'
    if [[ $CASE == duplicate ]]; then
      echo '  2) BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB "Developer ID Application: Example (PZ3DBS52XD)"'
    elif [[ $CASE == mixed ]]; then
      echo '  2) BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB "Developer ID Application: Other (OTHERTEAM1)"'
    fi ;;
  delete-keychain) rm -f -- "$2" ;;
  *) exit 1 ;;
esac
END
cat > "$fixture/xcrun" <<'END'
#!/bin/zsh
[[ $1 == notarytool && $2 == history && "$*" == *'--issuer 00000000-0000-0000-0000-000000000000'* && $CASE != badkey ]]
END
cat > "$fixture/gh" <<'END'
#!/bin/zsh
set -eu
[[ "$GH_HOST" == github.com && "$*" == *'eno-dev/DevCommand'* ]] || exit 1
case $1 in
  api)
    if [[ "$*" == *PUT* ]]; then
      [[ "$*" == *custom_branch_policies* && "$*" == *protected_branches* ]] || exit 1
      echo PUT >> "$TRACE"
    elif [[ "$*" == *POST* ]]; then
      echo "POST ${*}" >> "$TRACE"
    elif [[ "$*" == *deployment-branch-policies* ]]; then
      count=2
      [[ $CASE != broad ]] || count=3
      echo '{"total_count":'$count',"branch_policies":[{"name":"main","type":"branch"},{"name":"v*","type":"tag"}]}'
    elif [[ "$*" == *'/environments'* ]]; then
      spec='"deployment_branch_policy":{"custom_branch_policies":true,"protected_branches":false}'
      if ! grep -q '^PUT' "$TRACE"; then
        case $CASE in
          fresh|cancel) echo '[{"environments":[]}]'; exit 0 ;;
          default) spec='"protection_rules":[],"deployment_branch_policy":null' ;;
          protected) spec='"protection_rules":[{"type":"required_reviewers"}],"deployment_branch_policy":null' ;;
          offline) exit 1 ;;
          changed) if [[ -e "$TMPDIR/first" ]]; then spec='"protection_rules":[],"deployment_branch_policy":null'; fi; touch "$TMPDIR/first" ;;
        esac
      fi
      echo '[{"environments":[{"name":"release",'$spec'}]}]'
    else exit 1; fi ;;
  secret)
    [[ "$*" == "secret set $3 --repo eno-dev/DevCommand --env release" ]] || exit 1
    value=$(cat)
    case "$3" in
      MACOS_CERT_P12_BASE64) [[ $value == RkFLRSBjZXJ0 ]] ;;
      MACOS_CERT_PASSWORD) [[ $value == 'dummy password' ]] ;;
      ASC_KEY_P8_BASE64) [[ $value == RkFLRSBrZXk= ]] ;;
      ASC_KEY_ID) [[ $value == 123ABC456D ]] ;;
      ASC_ISSUER_ID) [[ $value == 00000000-0000-0000-0000-000000000000 ]] ;;
      *) exit 1 ;;
    esac
    echo "secret $3" >> "$TRACE"
    [[ $CASE != uploadfail ]] ;;
  workflow) [[ "$*" == *'run release.yml'* && "$*" == *'--ref main'* ]]; echo dispatch >> "$TRACE" ;;
  *) exit 1 ;;
esac
END
chmod +x "$fixture"/{gh,xcrun,security}

run_setup() {
  export CASE="$1"
  : > "$TRACE"
  local reply=release result=pass cert="$fixture/test cert.p12" key="$fixture/AuthKey_123ABC456D.p8"
  [[ $CASE != cancel ]] || reply=no
  if [[ $CASE == renamed ]]; then
    cert="$fixture/test\\ cert.p12 "
    key="$fixture/renamed.p8"$'\n123ABC456D'
  fi
  /bin/zsh -f "$setup" > "$fixture/output" 2>&1 <<INPUT || result=fail
$cert
dummy password
$key
00000000-0000-0000-0000-000000000000
$reply
INPUT
  if [[ $result != "$2" ]] || grep -Eq 'dummy password|123ABC456D|00000000-0000|RkFLRS' "$fixture/output"; then
    print -u2 "Unexpected outcome or leaked fixture in $CASE"
    cat "$fixture/output" >&2
    exit 1
  fi
  if [[ $result == pass ]]; then
    [[ $(grep '^secret ' "$TRACE" | sort -u | wc -l) -eq 5 && $(tail -1 "$TRACE") == dispatch ]]
    if [[ $CASE == existing || $CASE == renamed ]]; then
      ! grep -Eq '^(PUT|POST)' "$TRACE" || exit 1
    else
      grep -q '^PUT' "$TRACE"
      grep -q '^POST .*name=main.*type=branch' "$TRACE"
      grep -F 'name=v*' "$TRACE" | grep -q 'type=tag'
    fi
  elif [[ $CASE == uploadfail ]]; then
    [[ $(wc -l < "$TRACE") -eq 1 && $(cat "$TRACE") == secret* ]]
  else
    [[ ! -s "$TRACE" ]]
  fi
  print "Passed: $CASE"
}

for scenario in existing fresh default renamed; do run_setup "$scenario" pass; done
for scenario in cancel badcert badkey wrongteam duplicate mixed protected broad changed offline uploadfail; do run_setup "$scenario" fail; done
