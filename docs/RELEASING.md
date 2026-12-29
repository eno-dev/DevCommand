# Releasing DevCommand

## Publish from GitHub

1. Merge the release changes to `main`. Give the newest section of [CHANGELOG.md](../CHANGELOG.md) a version heading like `## [0.6.0] - 2027-01-12` and include release notes. Keep the default version in `scripts/bundle-app.sh` in sync for development builds.
2. In [Actions → Release](https://github.com/eno-dev/DevCommand/actions/workflows/release.yml), select **Run workflow**, choose **main** and enter the version without the `v`. This creates the tag after verification. Alternatively, pushing a new `vX.Y.Z` tag on a commit in main's history starts the same release.
3. A successful run produces a public, signed and notarized Apple Silicon `DevCommand.dmg`. Check the [latest release](https://github.com/eno-dev/DevCommand/releases/latest). App installation on your Mac is separate.

**Test without publishing** by leaving the version empty on main. Main pushes that touch the release workflow or packaging code also run this check. It performs real Apple signing and notarization, skips artifact upload and cannot create a tag or release. Other main pushes run CI only.

## One-time credentials

Use the GitHub Actions environment named `release` for this repository. Restrict it to selected deployment branch **main** and tag **v***. Restrict who can push version tags and change workflows. Anyone able to run arbitrary workflow code with these secrets could sign software as your team. For unattended runs, the environment must allow deployment without a manual review.

If credentials are missing, invalid or due for rotation, prepare the following locally.

- In Keychain Access, export just the **Developer ID Application** signing identity for team `PZ3DBS52XD`, including its private key, as a password-protected `.p12`.
- Obtain an App Store Connect **team** API key with access to notarization, its `AuthKey_<ID>.p8` file and issuer UUID. A local notarytool profile stays on your Mac.
- On a trusted Mac with Xcode tools, GitHub CLI signed in as a repository admin and jq installed, run this once from the repository.

```sh
zsh scripts/setup-release-secrets.sh
```

It prompts locally, validates the exported identity in a temporary keychain and checks Apple access. Review the destination and protection changes before confirming. The helper sends values to `gh secret set` over stdin, restricts the environment and requests a validation run. It never needs these files in the repository. Keep the original key files and password private. If the helper encounters custom deployment policies, review them in Settings → Environments. It preserves existing restrictions.

| Environment secret | Value |
| --- | --- |
| `MACOS_CERT_P12_BASE64` | Base64 of the exported identity |
| `MACOS_CERT_PASSWORD` | Password for that export |
| `ASC_KEY_P8_BASE64` | Base64 of the team API key |
| `ASC_KEY_ID` | API key ID |
| `ASC_ISSUER_ID` | Issuer UUID |

The runner generates its own keychain password and finds the identity by team. It no longer uses `KEYCHAIN_PASSWORD` or `MACOS_SIGN_IDENTITY`. Environment secrets take precedence over same-named repository secrets. After validation, review any legacy repository-level copies and retire them separately. Never paste private keys into issues, logs or chat.

## Checks and recovery

- The macOS job runs native tests on Intel and cross-compiles for arm64. It checks the architecture, bundle ID, version and build number before signing. Only the signing step receives Apple credentials. Both the app and DMG must be accepted by Apple, stapled and validated. The workflow also checks Gatekeeper and disk image integrity.
- The publication job has repository write permission and no Apple secrets. It checks the downloaded SHA-256 against the signing job, verifies the tag, creates a draft and compares GitHub's asset digest before publishing. It refuses old versions, moved tags and existing drafts or releases. Review any failed draft before retrying.
- For transient capacity or service failures use **Re-run jobs** in Actions. For a certificate import error check that the export includes the private key and that the password belongs to that export. For Apple authorization errors confirm the team key and issuer. Run validation again after changing credentials.
- Run `node --test scripts/test-release-ci.cjs`, `zsh scripts/test-setup-release-secrets.sh` and `zsh scripts/test-package.sh` on macOS to exercise the release safeguards with fixtures. These tests use no Apple credentials or live GitHub writes.

## Optional local packaging

For a local build, use the ignored `.env` described in [.env.example](../.env.example) with `SIGN_IDENTITY` and either `NOTARY_PROFILE` or App Store Connect team credentials. Run `zsh scripts/release.sh X.Y.Z --no-publish` to sign, notarize and validate locally. This still submits to Apple. Local publication without that flag is a legacy fallback for when Actions is disabled. It also pushes a tag, which otherwise starts the hosted workflow. A separate Homebrew tap, if configured, is only updated by the local publication path.
