<p align="center"><img src="assets/icon-1024.png" alt="DevCommand" width="120"></p>

# DevCommand

**A tiny macOS menu-bar app for React, React Native, web, and backend developers.**

Everything you reach for during the day — open ports, simulators, dev servers, projects,
and a few handy tools — one click away in your menu bar. No Dock icon or background daemon. Storage schedules are optional.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-6.0-orange)

<p align="center"><img src="docs/screenshot.png" alt="DevCommand menu-bar panel" width="420"></p>


## Why?

A normal dev day means jumping between `lsof` to find a stuck port, `simctl` to boot a
simulator, a terminal to start Metro, and Finder to open a project. DevCommand puts all of that
one click away — and stays out of your way the rest of the time.

## What you can do

- **Ports** — see what's listening and which project owns it, kill a stuck port, or open/copy its URL.
- **Sims** — boot any iOS or tvOS simulator and run a project on it, open a deep link, flip dark
  mode, copy its UDID, or erase it.
- **Projects** — your dev folder at a glance, with each project's git branch: start/stop/restart
  each dev server inline (Metro / Expo / npm / yarn / pnpm / bun) with a live `:port` badge, run any
  `package.json` script, install deps, clean build caches, Prebuild, `pod install`, or open in
  Xcode / your editor / Terminal / GitHub.
- **Doctor** — environment health checks, plus a **Shell** card showing which Node and version
  manager (nvm / fnm / volta / mise / asdf) your launched commands will actually use, with quick
  access to edit `~/.zshrc`.
- **Tools** — UUID, Unix timestamp (now, or convert one to a date), secret token, Base64, URL
  encode, SHA-256, JSON format and JWT decode. Cache actions open Storage for review.
  Resetting Watchman and stopping Node across projects require confirmation.
- **Storage** — review Claude, Codex and Git worktrees, local npm installations and developer caches.
  The disk shortcut opens Storage. [Storage rules and setup](docs/STORAGE.md) covers recovery,
  opt-in scans and APFS copies for new worktrees.
- **Always visible** — your LAN IP (click to copy), an optional public IP you reveal with a tap, and a
  QR button to open a dev server on your phone (an Expo/Browser toggle opens it straight in the Expo dev client).

## Install

**Download the app** (easiest): grab the signed, notarized [`.dmg` from the latest release](https://github.com/eno-dev/DevCommand/releases/latest), open it, and drag DevCommand to your Applications folder. No Apple account, no build, no Gatekeeper warning.

**Or build from source** (about 10 seconds):

```sh
git clone https://github.com/eno-dev/DevCommand.git
cd DevCommand
zsh scripts/install.sh
```

Then look for the stacked terminal icon in your menu bar. Done.

## Updating & uninstalling

- **Update** — **Settings → About → Check for Updates** asks GitHub for the latest release and offers it:
  source installs pull and rebuild in place, downloaded builds get the new dmg
  (or run `zsh scripts/update.sh`).
- **Uninstall** — **Settings → About → Uninstall DevCommand** moves the app to the Trash and clears its
  preferences and login item (or run `zsh scripts/uninstall.sh`).

## Using it

- **Open it** — click the menu-bar icon, or record a global shortcut in Settings to open it from
  any app. Esc closes it.
- **Home** shows servers, agents, simulators and free space. Click Project, CPU, Memory or
  Disk to sort, then click the same heading to reverse the order. Expand a project to see
  its checkout, branch, CPU history, process groups and PIDs. DevCommand measures visible
  folders one at a time and caches sizes for five minutes. Sorting by Disk also measures
  matching folders below the fold. Unknown sizes stay last. Folder totals may overlap.
  100% CPU is one core.
- **Command palette** — press ⌘K inside the popover to search panels, tools and projects. Use ↑ and ↓ to select a result, Return to open it and Esc to go back.
- **Switch panels** — use the tabs across the top or ⌘1 through ⌘7 in the default order (Home, Ports, Sims, Projects, Tools, Doctor, Storage). Shortcuts follow the visible order configured in Settings.
  ⌘R refreshes the panel you are on, and in Ports, Projects and Tools you can just start typing to
  filter the list.
- **Projects** — star a project to pin it to the top; running ones sort first, then alphabetical.
  Drag favorites to reorder. The first project command offers one-time or persistent approval.
  Revoke folder trust from the project menu under **Command permissions**.
- **Settings** — click the gear or press Command–comma in the menu. Drag panels and tools to reorder them,
  or right-click a row to move it up or down. The Panels page shows each visible panel’s shortcut.
  Blue switches are on and grey switches are off, even when the window loses focus.
  Press ⌘F in Settings to find an option, panel or tool. Press Return to jump to the first match.
  After reordering, **Restore Order** returns that list to its original order and keeps your switches as they are.
  **General** lets you follow the system appearance or choose Light or Dark for DevCommand.
  It also controls launch at login, the global shortcut and public IP lookup.
  In **Menu bar**, choose Compact or Comfortable spacing and open to the last panel or a specific visible one.
  **Remember filters** saves Include idle, Hide system, Agent and Eligible only. Search text and cleanup
  selections are excluded.
  **Workspace** manages project folders, the editor and the terminal. Export a preferences file there
  and review it on another Mac before importing. Layout, appearance, remembered filters and supported
  installed apps transfer. Paths, trust permissions, login, shortcuts, privacy and storage rules stay local.
- **Quit** — the power button (top right). It's a menu-bar app, so that's how you fully close it.

## Building & contributing

It's a plain Swift package with no dependencies — open the folder in Xcode and press ⌘R, or:

```sh
swift build     # debug build
swift run       # run from the terminal (the menu-bar icon appears)
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the project layout and conventions.

## How it stays light

No daemon, no background service, no bundled browser, no third-party libraries. Live panels run commands while visible. Storage scans can finish after closing the menu. Recurring scans are off by default.

## License

[MIT](LICENSE) © [Eno Saliu](https://eno-sa.netlify.app) — use it, fork it, ship it.
