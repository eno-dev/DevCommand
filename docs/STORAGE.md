# Storage

Click the free-space indicator and choose **Scan storage**. A manual scan never starts cleanup.
It measures registered Git worktrees from the configured Projects folders, including linked
checkouts outside those roots. Set the main repository folder in Settings if it is missing.
Detached directories that Git no longer knows about are outside the scan. Missing Git entries
are shown for review. DevCommand does not prune them.

## Reviewing space

- Overview shows home-volume free space, measured usage and up to 30 local scan summaries.
  The chart measures worktree usage. APFS clones and hard links can share storage, so totals
  can overstate reclaimable space. The post-cleanup free-space change includes other disk activity.
- The summary separates items eligible for Trash, permanent Git removal and protected data.
  Partial measurements are excluded. Linked checkouts are deduplicated by device and inode.
  Expand **Worktrees by agent and project** for totals and repeated installs with matching npm
  metadata. Nested node_modules, Pods and build folders through four levels are included in each
  worktree size. Those figures are for diagnosis only and never added a second time.
- Installs lists worktrees by size. Search by repository, branch or path. Filter by agent or
  eligible installations. Agent labels come from path conventions. The pin protects the path in
  DevCommand only. Pinned chats in Codex and agent activity invisible to macOS are not detectable.
  Pin those paths here too. Close any sessions first.
- Worktrees is available as the Git page, or as its own panel when enabled in Settings.
  Permanent removal requires a clean, unlocked, idle checkout with its HEAD contained in
  the default branch. Local and remote-tracking refs are checked without fetching. Diverged
  refs block removal. Patch equivalence and merged PRs are hints only. Manual and scheduled scans use local
  Git data. **Check GitHub** asks before sending repository and branch names through GitHub CLI
  for that scan. External clean filters block inspection. LFS driver execution is disabled.
  Removal never uses force and bypasses Trash. Keep the branch to recreate the checkout.
- Open files and working directories visible to lsof for the current user block cleanup.
  Missing activity data, local edits, untracked files, hidden index flags and ignored files
  outside the dependency folder protect worktrees. Rechecks reduce races but cannot stop
  another process starting during a filesystem operation.
- Dependency cleanup moves only selected local node_modules directories to Trash. It requires
  tracked npm manifests, lock metadata and an unchanged install identity. Shared links, tracked
  dependencies, workspaces and unknown installations are excluded. Restore from Trash or
  run npm ci in the trusted checkout. Trash still occupies disk space until emptied.
- Projects → Review build caches checks Git ignore and tracked status, then moves approved
  outputs to Trash. Review contents before confirming.
- Build and cache review shows paths and sizes before moving selected folders to Trash.
  Only dedicated Xcode Build directories, module caches, recognized Claude simulator builds,
  CocoaPods caches, npm downloads, DevCommand seeds and Homebrew downloads are eligible.
  Restore via Finder’s Put Back before emptying Trash. Archives, indexes, logs, device data,
  Docker volumes and agent history are protected. The pnpm store is excluded.

## Rules

Manual only is the default. Optional timers run while the app is running, every 6, 24 or 168 hours.
Daily growth defaults to 5 GB. DevCommand compares the latest complete worktree measurement
to the oldest complete one within the last day for the same root folders, allowing ten minutes
of daily timer drift. Notifications need macOS permission. Worktree folder modification times are reminders, never
deletion criteria. A separate confirmation enables automatic removal of the npm download
cache only on scheduled scans below the critical threshold. Manual scans never trigger it.

## Agent setup for trusted npm projects

Automatic dependency setup is opt-in, with approval separate from running project commands.
Use a trusted Node and npm installation in the agent's PATH. The helper also needs Apple's
Git tools and APFS clone support. DevCommand never edits your agent or project settings.

1. From the **main checkout**, open the directory containing the tracked `package.json` and
   `package-lock.json`. Review both files. Run the command copied from **Storage → Rules**
   with the `--trust` flag. This records approval for that repository identity, relative package
   path and dependency inputs. Approve again when those inputs change. JSON whitespace is ignored.
2. From the **linked checkout**, run the same helper without flags in the matching directory.
   This supports standalone nested packages as well as root packages. Workspaces, local links,
   install hooks, project npm configuration, patches and ambiguous lockfiles are skipped.
3. To disable future setup, run the helper with `--revoke` from the same main package directory.
   Existing installs, including shared links, are left untouched.

For **Codex**, use **Copy Codex setup** in the local environment setup script in place of
an unconditional install. For **Claude Code**, merge **Copy Claude hook** into the trusted
project's local settings. Preserve your other hooks. The hook runs on startup only, validates
the event's working directory against `CLAUDE_PROJECT_DIR`, and skips mismatches. If you enter
a worktree later, run the helper manually from its package directory.

On a cache miss the helper runs `npm ci --ignore-scripts` in private staging. Only the approved
manifests are copied there. Registry access may be needed. The cache under
`~/Library/Caches/DevCommand/npm` is keyed by the approval, Node and ABI, npm configuration,
platform and architecture. The helper verifies an isolated clone against a content digest before
reuse. Unsafe links and native modules are excluded from caching. A damaged seed triggers a
fresh install and is left untouched. Clear the seed cache through Overview to rebuild it.

Approval and digest records live under `~/Library/Application Support/DevCommand/InstallTrust`.
These detect stale inputs and cache changes. They do not protect against an actor able to rewrite
the approval records themselves. The final APFS clone refuses existing destinations, including
symlinks. If cloning is unavailable, setup stops and you can use your normal installation workflow.

## Verification

Run `swift test`, then `DEVCOMMAND_BINARY="$(swift build --show-bin-path)/DevCommand" node scripts/test-worktree-setup.cjs`.
The offline integration fixture uses an isolated home, package tarball, npm cache and Git worktrees.
It covers approval, revocation, Claude session identity, changed lockfiles, modified cache contents,
APFS isolation, standalone nested packages, workspace exclusions and symlink preservation.
