#!/bin/zsh
# One-time provisioning. Never pass credentials on the command line to this script.
emulate -LR zsh
set -euo pipefail
umask 077
unset GH_DEBUG
export GH_HOST=github.com
readonly repo=eno-dev/DevCommand envs=repos/eno-dev/DevCommand/environments
readonly policies="$envs/release/deployment-branch-policies"
fail() { print -ru2 -- "$1"; exit 1; }
for tool in gh jq security xcrun openssl; do
  command -v "$tool" >/dev/null || fail "Missing $tool."
done

# Never replace custom protection rules, including required reviewers or timers.
environment_state() {
  gh api "$envs?per_page=100" --paginate --slurp | jq -er '
    if length == 0 or any(.[]; (.environments | type) != "array") then error("Cannot read environments") else . end |
    [.[].environments[] | select((.name | ascii_downcase) == "release")] |
    if length == 0 then "create"
    elif length != 1 then "custom"
    elif .[0].deployment_branch_policy.custom_branch_policies == true
      and .[0].deployment_branch_policy.protected_branches == false then "selected"
    elif .[0].deployment_branch_policy == null and .[0].protection_rules == []
      and .[0].can_admins_bypass != false then "restrict"
    else "custom" end'
}
check_policies() {
  gh api "$policies" | jq -e '
    .total_count == 2 and
    ([.branch_policies[] | [.type,.name]] | sort) == [["branch","main"],["tag","v*"]]
  ' >/dev/null || fail "$policy_help"
}
policy_help='In GitHub Settings → Environments → release, select only branch main and tag v* for deployments. Keep all other protections, then rerun.'
state=$(environment_state) || fail "Cannot read $repo environments. Check gh auth status and repository access."
case $state in
  create) change='Create the release environment, limited to branch main and tags v*.' ;;
  restrict) change='Restrict the existing open release environment to branch main and tags v*.' ;;
  selected) check_policies; change='Keep the existing release environment restrictions.' ;;
  *) fail "$policy_help" ;;
esac

tmp=$(mktemp -d)
kc="$tmp/check.keychain-db"
cleanup() {
  if [[ -f "$kc" ]]; then security delete-keychain "$kc" >/dev/null 2>&1 || true; fi
  rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT HUP TERM

print -nu2 'Developer ID Application .p12 path: '
read -r cert
[[ -f "$cert" ]] || cert=${(Q)cert}
[[ -f "$cert" && "$cert" == *.p12 ]] || fail "Expected an exported .p12 file."
print -nu2 'Certificate password: '
IFS= read -rs password
print -u2
[[ -n "$password" ]] || fail "Use a password-protected .p12 export."
print -nu2 'App Store Connect team API .p8 path: '
read -r key
[[ -f "$key" ]] || key=${(Q)key}
[[ -f "$key" && "$key" == *.p8 ]] || fail "Expected a team API .p8 file."
if [[ ${key:t} =~ '^AuthKey_([A-Za-z0-9]{10,})\.p8$' ]]; then
  key_id=$match[1]
else
  print -nu2 'API key ID: '
  IFS= read -rs key_id
  print -u2
fi
print -nu2 'Issuer UUID: '
IFS= read -rs issuer
print -u2
[[ $key_id =~ '^[A-Za-z0-9]{10,}$' && $issuer =~ '^[A-Fa-f0-9]{8}(-[A-Fa-f0-9]{4}){3}-[A-Fa-f0-9]{12}$' ]] ||
  fail "Invalid key ID or issuer UUID."

# Upload the exact files validated here. Never modify the login keychain.
cat < "$cert" > "$tmp/cert.p12"
cat < "$key" > "$tmp/AuthKey.p8"
kc_password=$(openssl rand -hex 32)
security create-keychain -p "$kc_password" "$kc" >/dev/null
security unlock-keychain -p "$kc_password" "$kc"
security import "$tmp/cert.p12" -f pkcs12 -k "$kc" -P "$password" -T /usr/bin/codesign >/dev/null 2>&1 ||
  fail "Certificate import failed. Check the .p12 export and password."
security find-identity -v -p codesigning "$kc" |
  awk '/^[[:space:]]*[0-9]+\)/ {total++} /"Developer ID Application: .* \(PZ3DBS52XD\)"/ {n++}
       END {exit total != 1 || n != 1}' ||
  fail "Export exactly one valid DevCommand Developer ID Application identity with its private key."
xcrun notarytool history --key "$tmp/AuthKey.p8" --key-id "$key_id" --issuer "$issuer" >/dev/null 2>&1 ||
  fail "Apple could not validate the team API credentials. Check the key, issuer and network."

print -ru2 -- "Validated. Target: https://github.com/$repo"
print -ru2 -- "$change"
print -u2 'Set or replace five release environment secrets (certificate and key, password, API key, key ID, issuer).'
print -u2 'Then start a signing and notarization check on main without publishing.'
print -nu2 'Type release to proceed: '
IFS= read -r reply
[[ "$reply" == release ]] || fail "Cancelled. No GitHub changes made."
[[ "$(environment_state)" == "$state" ]] || fail "Environment changed. Review settings and rerun."
if [[ "$state" != selected ]]; then
  gh api "$envs/release" --method PUT -F 'deployment_branch_policy[protected_branches]=false' \
    -F 'deployment_branch_policy[custom_branch_policies]=true' >/dev/null
  gh api "$policies" --method POST -f name=main -f type=branch >/dev/null
  gh api "$policies" --method POST -f 'name=v*' -f type=tag >/dev/null
  [[ "$(environment_state)" == selected ]] || fail "$policy_help"
fi
check_policies
store_secret() {
  gh secret set "$1" --repo "$repo" --env release >/dev/null 2>&1 ||
    fail "Could not set $1. Some secrets may already be stored. Fix access and rerun."
}
base64 < "$tmp/cert.p12" | tr -d '\r\n' | store_secret MACOS_CERT_P12_BASE64
print -rn -- "$password" | store_secret MACOS_CERT_PASSWORD
base64 < "$tmp/AuthKey.p8" | tr -d '\r\n' | store_secret ASC_KEY_P8_BASE64
print -rn -- "$key_id" | store_secret ASC_KEY_ID
print -rn -- "$issuer" | store_secret ASC_ISSUER_ID
gh workflow run release.yml --repo "$repo" --ref main ||
  fail "Secrets saved. Start the Release validation on main from GitHub Actions."
print "Validation requested. Check https://github.com/$repo/actions/workflows/release.yml"
