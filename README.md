# Dotfiles

## Installation

The macOS setup prints an install/update/current/failure summary; the target total is the sum of those four
counts. Homebrew checks run in a batch (current packages reported in two lines); if a batch check fails or jq is
missing, setup checks packages one by one.

**What the summary means**

- **Installed** - newly installed version-managed target.
- **Updated** - an existing target's version changed during setup.
- **Current** - version check found no update, or the version stayed the same
  after the target's updater ran.
- **Failed** - setup or verification failed for a version-managed target.

The macOS, WSL and Windows summaries name each failure, so you do not have to scroll back for the
warning.

The macOS target total includes Homebrew formulas and casks, selected Mac App Store apps, Node LTS, Rust stable,
npm globals, uv tools, Claude Code CLI, Hermes Agent, and Oh My Pi. It excludes transitive dependencies, plugins and
skills, browser runtimes, dotfile links, and other unversioned setup actions. App Store checks need an interactive
terminal. `scripts/hermes-update.sh` (macOS and WSL) updates Hermes: it skips the update when the install has local
changes, follows the `stable` channel (`HERMES_CHANNEL=main` for the branch tip), and runs `hermes update --yes`.
It does not force Hermes's pre-update backup, which zips several GB; enable `updates.pre_update_backup` in Hermes's
config if you want one.

Windows and WSL keep their platform-specific package-manager update behavior;
use `winget upgrade`, `scoop update *`, or `apt upgrade` for packages outside
their setup manifests. What a rerun updates:

- WSL: apt packages in the base list, the apt-repo tools (`gh`, `ngrok`, `gcloud`, `crush`), npm
  globals, Rust stable, Zellij, Helix, kubectl, kind, k3d, uv tools and Hermes. Anything else that is
  already on `PATH` is skipped.
- Windows: npm globals (including npm and corepack), Rust stable, the cargo crates (`atlassian-cli`,
  `cargo-update`, `cargo-binstall`), pip and graphify (uv). winget and Scoop apps in the setup lists
  are installed when missing and upgraded when a newer version exists (the summary counts them as
  Updated); the Java matrix is upgraded too, and any other outdated Scoop app is upgraded after the
  lists. Held Scoop apps and `app@version` pins are never upgraded. An app that is running can fail
  to upgrade; close it and re-run. Winget packages outside the list are left to `winget upgrade` /
  UniGetUI.

Windows setup only prepares the WSL *host* (distro + user); run the Linux stack
separately inside Ubuntu.

### macOS

```bash
curl -fsSL https://raw.githubusercontent.com/petrademia/dotfiles/main/setup.sh | bash
```

The dispatcher fetches the current platform script. When run from a pipe, it
reconnects to the terminal for interactive checks such as Mac App Store apps.

Alacritty and qBittorrent are not installed by setup: their macOS builds are unsigned, so
Homebrew disabled both casks (2026-09-01) and a Gatekeeper-blocked install would fail every run.
Install Alacritty by building it (`git checkout v0.17.0 && make app`) or from the release DMG, and
qBittorrent from the DMG on qbittorrent.org. Then clear the quarantine flag with
`xattr -dr com.apple.quarantine /Applications/<App>.app`.

Apply macOS defaults and login items with:

```bash
curl -fsSL https://raw.githubusercontent.com/petrademia/dotfiles/main/bootstrap/macos.sh | zsh
```


The Claude and Codex plugin updates and the Hermes update check run at most once every 12
hours, because each one is a network round trip that is almost always a no-op (about 16 seconds
together). A check is only recorded as done when it succeeded, so a failure is retried on the next run.
`SETUP_FORCE=1` runs them all, and `SETUP_UPDATE_INTERVAL_HOURS=N` changes the interval (`0` turns the
skip off). The timestamps live in `~/.local/state/dotfiles-setup/`; delete a `last-*` file to force one
check. A throttled check counts as current in the summary; Skipped is left for a Hermes install with local
changes. Homebrew, npm, Rust, Node and the other version checks still run every time.

The macOS bootstrap applies a small login-item allowlist for installed apps:

- 1Password
- Rectangle
- MonitorControl
- Scroll Reverser
- Google Drive
- OneDrive
- Deskflow
- Alfred
- Raycast

Apps that are not installed are skipped.

To make Raycast replace Spotlight for `⌘Space`:

1. Open Raycast settings with `⌘,`.
2. Select **General**.
3. Set **Raycast Hotkey** to `⌘Space`.
4. If macOS reports a conflict, disable **Show Spotlight search** under
   **System Settings → Keyboard → Keyboard Shortcuts → Spotlight**.

### Windows

**Recommended: run from an elevated PowerShell** for the Windows setup.
The bootstrap runs the admin phase first (almost all Winget minus denylist, HKLM,
WSL host, firewall), then auto-chains a short non-elevated user phase for
denylist IDs, runtime deferrals, Store apps, and Scoop. **WSL Linux setup**
(`bash ~/dotfiles/setup.sh`) stays a separate step after reboot if needed.

```powershell
# PowerShell as Administrator (recommended - walk away after this)
curl.exe -fsSL https://raw.githubusercontent.com/petrademia/dotfiles/main/setup/windows.ps1 -o $env:TEMP\windows.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File $env:TEMP\windows.ps1
```

One UAC when you open the admin window. Winget uses a single `$WingetApps` list;
admin installs every ID except `$WingetDenylist` (empty by default). Installers
that refuse elevation are written to `%TEMP%\dotfiles-winget-user-phase.txt` and
retried in the chained user phase. Add known refusers to `$WingetDenylist` in
`setup/windows.ps1` to skip them up front.

Alternatively (user phase first, then one UAC for admin):

```powershell
# Normal PowerShell
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/petrademia/dotfiles/main/setup/windows.ps1 | iex"
```

This runs the user phase first (denylist/deferred only) and then elevates for
the admin phase.

| How you start | What happens |
|---------------|--------------|
| Elevated PS, no flags | Admin phase (all Winget minus denylist) → **auto** user phase (denylist + deferred) |
| Normal PS, no flags | User phase (denylist/deferred) → **one UAC** → admin phase |
| Re-run when done | Mostly Skipped, no UAC |

Then **reboot** if WSL reported a pending feature change, and run Linux setup in Ubuntu:

```bash
bash ~/dotfiles/setup.sh
```

Opt out of auto-chaining with `-SkipAutoAdmin`. Run one phase only with `-UserPhase` or `-AdminPhase`.

The bootstrap uses process-scoped `Bypass` for the running session. After the user
phase installs the PowerShell profile, it sets `CurrentUser` to `RemoteSigned`
when needed so profile scripts load in new sessions. Fresh machines often block
`& $env:TEMP\windows.ps1` until policy is relaxed; use `-ExecutionPolicy Bypass`
on the first run (see commands above). To set policy manually instead:

```powershell
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser -Force
```

`setup/windows.ps1` applies these Windows-specific preferences and host
integrations:

- **Files and input:** show file extensions and hidden files, open File
  Explorer to This PC (not Home), enable End Task on the taskbar, create
  `~/Screenshots`, enable faster key repeat and tap-to-click, disable Sticky
  Keys (Shift five times), and disable Windows three-finger swipe/tap so
  ThreeFingerDrag can own the gesture.
- **File Explorer layout:** Libraries pinned at the top above OneDrive (with a Downloads library added next to
  Documents, Music, Pictures and Videos), Gallery and Home hidden (Show all folders stays off, since it would override both),
  expanded to the current folder, compact view without item check boxes, Quick Access without frequent folders or recent files (`~/dotfiles`
  and `~/code` pinned when they exist), OneDrive sync notifications off, empty drives and the full path shown,
  one process per window, and the classic right-click menu (delete HKCU
  `Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}` to revert). Restart Explorer to see the changes.
- **Windows Terminal:** adds a **Git Bash** profile that runs Scoop's Git
  `bash.exe`. Windows Terminal only auto-detects Git for Windows in Program
  Files. Skipped when Scoop `git` or Terminal's `settings.json` is missing
  (open Terminal once, then re-run setup).
- **Wallpaper and lock screen:** Windows Spotlight (daily Bing image) for both
  the desktop background and the lock screen. Hide the **Learn about this
  picture** desktop icon; wallpaper still rotates.
- **Desktop:** delete installer `.lnk` files from the user Desktop and Public
  Desktop after package install (Recycle Bin stays). Apps live in Start.
- **Power and navigation:** enable hibernation and add Hibernate to the power
  menu, enable NTFS long paths, and configure Alt+Tab to show windows only
  (not Edge tabs).
- **Start and Search:** more pins than recommendations, hide the Recommended
  section and Store tips, turn off account nags, disable Bing web results, and
  hide the Settings home page plus suggested content inside Settings.
- **Taskbar:** small icons (`TaskbarSi=0`); disable the 2-in-1 tablet-optimized
  bar (`ExpandableTaskbar=0`); show battery percent; hide Search, Task View,
  Widgets, Chat, Copilot, and Resume; unpin default apps such as Edge, Store,
  File Explorer, Copilot, Mail, Teams, and Xbox.
- **Security:** enable Windows Security SmartScreen and PUA protection, and
  disable Smart App Control.
- **Startup:** default-deny. Enabled at login: 1Password, ThreeFingerDrag, Windows Security, NetSpeedTray,
  TrafficMonitor, and window-switcher. Start on demand: Surfshark, Google Drive, OneDrive, Everything, and FDM. Everything else is
  disabled at startup, including DisplayLink's tray UI, browser helpers, game launchers, UniGetUI, chat apps,
  Warp, OpenVPN Connect, Ollama, Spotify, OEM helpers, Copilot, Teams, and ChatGPT.
- **Drivers and WSL:** keep the DisplayLink driver installed for dock support
  and leave the Riot Vanguard service enabled.

Some settings need elevation and are applied in the admin phase:

- Hibernation, NTFS long paths, Smart App Control off
- HKLM startup and Widgets/Start policies
- WSL host (Virtual Machine Platform, Ubuntu registration)
- Almost all Winget packages (single list minus `$WingetDenylist`)
- Visual Studio Build Tools (for `atlassian-cli` / Rust)
- Deskflow firewall rule

Alt+Tab and some taskbar changes may need a logoff or Explorer restart. On
some Windows 11 builds, Widgets (`TaskbarDa`) is ACL-locked; the Feeds policy
is the fallback.

After `windows.ps1`, sign into 1Password and run:

```powershell
irm https://raw.githubusercontent.com/petrademia/dotfiles/main/bootstrap/post-setup.ps1 | iex
```

This configures `gh` from 1Password when a token exists.

Windows directory-backed dotfiles are merged without deleting extra user files.

### WSL

The Windows **admin phase** attempts to install or reconcile Ubuntu 24.04 with
Winget `Canonical.Ubuntu.2404` and `ubuntu2404.exe install --root`, then creates
a normal WSL user matching the Windows username. It does **not** run the Linux
package/AI stack; that stays a separate step.

Run `.\setup\windows.ps1 -AdminPhase` (elevated) on a fresh machine. Reboot
and re-run `-UserPhase` if Windows reports a pending feature change. If `wsl`
reports `REGDB_E_CLASSNOTREG`, the admin phase downloads the official
`wsl.msi` and repairs the host inline (no nested UAC prompts).

Inside Ubuntu, run the Linux stack:

```bash
# Prefer the local clone when you have unpushed setup fixes:
bash ~/dotfiles/setup.sh
# Or from GitHub main:
curl -fsSL https://raw.githubusercontent.com/petrademia/dotfiles/main/setup.sh | bash
```

On repeat runs, repo-managed items are skipped when already installed. Setup uses Homebrew, Scoop, Winget, npm,
apt, Rustup, SDKMAN!, and uv. Version-aware checks also update direct-download tools such as WSL Zellij, Helix,
kubectl, kind, k3d, Windows Warp, and EjectLens. Other vendor installers remain guarded when they do not expose a
safe version check.

## Updating

The setup command handles cloning on a new machine. For an existing clone,
run:

```bash
cd ~/dotfiles
git pull
```

Then run the platform-specific setup again:

- macOS: `./setup.sh` and `zsh bootstrap/macos.sh`; `./setup.sh --versions` prints each tool's active version without installing (macOS only)
- WSL: `./setup.sh`
- Windows: `.\setup\windows.ps1 -UserPhase` (and `-AdminPhase` when the script says admin work is pending)

## Java

Java setup uses platform-specific package sources and availability:

- macOS: Temurin, Zulu, Corretto, and Liberica versions 8, 11, 17, 21, and 25;
  Microsoft versions 11, 17, 21, and 25.
- WSL: SDKMAN builds for those vendor/version combinations when available;
  Microsoft Java 8 is skipped because the script excludes it.
- Windows: Temurin, Zulu, Corretto, and Liberica versions 8, 11, 17, 21, and
  25; Microsoft versions 11, 17, and 21, plus Scoop's `microsoft-jdk` package.

The Windows setup invokes `bootstrap/java-windows.ps1`. macOS and WSL use
standalone scripts that are not part of `setup.sh`.

macOS (download then run; a TTY is needed for sudo `.pkg` passwords):

```bash
curl -fsSL https://raw.githubusercontent.com/petrademia/dotfiles/main/bootstrap/java-macos.sh -o /tmp/java-macos.sh
bash /tmp/java-macos.sh
```

```bash
# WSL
curl -fsSL https://raw.githubusercontent.com/petrademia/dotfiles/main/bootstrap/java-wsl.sh | bash

# Windows (already run by windows.ps1; safe to re-run, also upgrades outdated JDKs)
irm https://raw.githubusercontent.com/petrademia/dotfiles/main/bootstrap/java-windows.ps1 | iex
```

Switch versions with:

- macOS/WSL: `java-use 21-temurin`
- macOS per project: a `.java-version` (`17`, `21-temurin`) or a `java` line in `.tool-versions`
  (`java adoptopenjdk-17.0.12+7`) selects the JDK when you `cd` into the project, and the default
  (Temurin 25) returns when you leave. A bare version prefers Temurin. A manual `java-use` stays until
  you move to a different project.
- Windows: `jv temurin21-jdk`

## CLIs

Setup includes:

- `gh`
- `atlassian-cli`
- `wrangler` (Cloudflare Pages/Workers)
- `gcloud` (Google Cloud CLI: macOS cask `gcloud-cli`, WSL apt `google-cloud-cli`, Windows winget
  `Google.CloudSDK`) and `firebase` (npm `firebase-tools`, all platforms); sign in with
  `gcloud auth login` and `firebase login`
- `rclone` (cloud storage sync: macOS Homebrew, Windows Scoop, WSL apt). Create a remote with
  `rclone config`; the config holds OAuth tokens and is not tracked in this repo
- `pnpm` (installed globally through npm)
- `structurizr` (C4 architecture-model CLI; installed on macOS, Windows, and WSL)
- Kotlin (`kotlin`, `ktlint`, `detekt`, `kotlin-language-server`), `fvm` (Flutter version manager), `tectonic` and
  `typst` (typesetting), and `herdr` (terminal multiplexer for agents), on all three platforms

GitHub authentication through 1Password (after `op vault list` works) is `bootstrap/post-setup.ps1`, shown in the
Windows section. It uses the `GitHub CLI Token` item (`password`, `credential`, or `token` field). Git push uses
SSH (`SSH Key` in 1Password agent), not `gh`.

### Atlassian

On Windows, no GitHub binary is available for `atlassian-cli`. Setup compiles
it with MSVC `link.exe` when present, or with Scoop `gcc` and the GNU Rust
target otherwise. Visual Studio 2022 Build Tools (C++ workload) are installed
so `rustup-msvc` and UniGetUI Rust packages can link. Setup also installs
`scoop-search`, `cargo-update`, and `cargo-binstall` for UniGetUI's Scoop
search and Cargo managers.


## Git and SSH

Git uses SSH via the 1Password SSH agent (`global/AGENTS.md`). `setup/windows.ps1` sets System OpenSSH and syncs `config/1password/ssh-agent.toml`.
On Windows, Scoop's `git` package also provides Git Bash (`bash.exe` on PATH via the Scoop shim); no separate install is needed. `gh` is installed by Scoop too and authenticated by `bootstrap/post-setup.ps1`.
On macOS, setup routes GitHub SSH through port 443 for networks that block port 22.

| 1Password SSH item | Host |
|--------------------|------|
| `SSH Key` | GitHub (`ssh -T git@github.com`) |

## AI

Available commands:

- `/grammar`
- `/leetcode`
- `/handoff`

These are available in Cursor, Claude, Copilot, Gemini/Antigravity, and
Codex. Cursor uses shared skills for these commands; setup removes matching
legacy Cursor command files while preserving custom versions.

Setup also installs Caveman, ponytail, [Floorplan](https://github.com/haydenschmitty/floorplan), and [Impeccable](https://github.com/pbakaus/impeccable).
The Impeccable design skills are available globally for Claude, Codex, Cursor,
Gemini, OpenCode, and Pi.
Re-running setup updates both the Impeccable CLI and its installed skills.
It also updates Caveman, Ponytail and Floorplan through Claude Code's plugin updater and
refreshes only their Codex marketplace sources.

Setup installs the repository's Make Verifiable skill for Codex, Claude Code,
Cursor, and Gemini/Antigravity. Its Claude upload ZIP is refreshed with the
other skill archives; uploading it to Claude.ai remains manual.

Setup installs the Cursor pstack plugin (checkout in `~/.local/share/pstack-cursor`, plugin in
`~/.cursor/plugins/local/pstack`) and exposes every skill under its `skills/` directory in the global skill
directories for Cursor, Codex, ChatGPT desktop, Claude Code, Gemini, and Antigravity. Existing same-named skills
are preserved, and duplicate Cursor entries are omitted when the shared copy is identical. Windows tracks the
copies it installed and leaves unmanaged skill directories untouched. Nothing is published to ChatGPT web or
Claude.ai: setup refreshes individual Claude upload ZIPs in `~/.local/share/dotfiles/claude-skill-uploads`, and
you upload each one through Claude's Customize > Skills menu. Pstack's agent definitions, model routing, and
Cursor-specific tool integrations stay Cursor-specific, so some skill instructions may need adaptation elsewhere.

Setup also clones skill collections under `~/.local/share` and links each skill into the same global skill
directories: [Addy Osmani's agent-skills](https://github.com/addyosmani/agent-skills),
[Matt Pocock's skills](https://github.com/mattpocock/skills), and the UI collections
[Emil Kowalski](https://github.com/emilkowalski/skills), [jakubkrehel](https://github.com/jakubkrehel/skills),
[transitions.dev](https://github.com/Jakubantalik/transitions.dev) and
[UI UX Pro Max](https://github.com/nextlevelbuilder/ui-ux-pro-max-skill),
[beUI](https://github.com/starc007/ui-components) (free skill only), [Libraries.dev](https://github.com/Jakubantalik/Libraries.dev), plus Theo's PR-workflow skills
[tstack](https://github.com/t3dotgg/tstack) (`full-send`, `council`, `babysit-pr` and others). Full checkouts keep their shared
reference files reachable. Reruns refresh clean checkouts, preserve locally modified ones, and leave existing
same-named skill folders untouched. Windows uses directory junctions for all of them. The transitions.dev `transitions-agent` skill is not installed: it
calls a hosted service and needs a license key. Run `/setup-matt-pocock-skills` once per project to configure
Matt's workflows. None of these are also installed as plugins, to avoid duplicate skill entries.

Restart the relevant app if the skill does not appear. In Cursor, run
**Developer: Reload Window**.

Installed agent clients include:

- Hermes Agent
- Pi Coding Agent
- Oh My Pi (`omp`)
- [Reasonix](https://github.com/esengine/DeepSeek-Reasonix) (`reasonix`)
- [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) (`dsh`; needs Node 22.19+ or 24+)
- OpenClaw
- Antigravity CLI (`agy`)
- [Goose](https://github.com/aaif-goose/goose)

The GitHub Copilot desktop app is installed on macOS through the
`github-copilot-app` Homebrew cask. The separate GitHub Copilot CLI is also
installed: Homebrew on macOS, Winget on Windows, and npm in WSL.

The macOS and Windows setup scripts include Antigravity and Goose desktop
apps. WSL setup includes their CLI agents (`agy`, `goose`) and uses the Windows
desktop apps.

Antigravity skills are linked into `~/.gemini/config/skills/`, which works in
Desktop, CLI, and IDE. Product-specific roots (`antigravity/`,
`antigravity-cli/`) are also populated.

Invoke any installed pstack skill by its name: `/skill-name` in Cursor, Claude
Code, or Antigravity; `$skill-name` in Codex; or select it in ChatGPT desktop's
Skills sidebar. Skills marked `disable-model-invocation` require explicit
invocation.

## Local AI

Installed on macOS and Windows:

- Ollama
- LM Studio
- llama.cpp

WSL installs the llama.cpp CLI, maps `ollama` to the Windows CLI when
available, and reuses the Windows Ollama and LM Studio servers.

Models are not downloaded automatically. Start with:

```bash
ollama run llama3.2
```

Use `llama --help` for the WSL installer or `llama-cli --help` for
package-manager builds.

## Troubleshooting and manual steps

### Apps and drivers

- Velja: installed by setup from the App Store (needs an interactive terminal signed in to the App Store).
- JetBrains: install through Toolbox.
- [Wavlink drivers](https://www.wavlink.com/en_us/Drivers.html): install manually.
- Windows file managers to try, not in Winget or Scoop so setup skips them: [Arke](https://github.com/Koimsurai/Arke)
  (portable `arke.exe`, compare its `.sha256`) and [rustyfiles](https://github.com/gelenmedya/rustyfiles)
  (stable release, not the beta). Both started in November 2026, so keep Explorer and Everything, run them
  without admin rights, and do not make either the default handler yet.
- [Ardia](https://ardia.dev/downloads/) browser (Chromium with a sidebar, GPL-3.0): setup skips it. On
  Windows (x64 and Arm64) it is not in Winget and the builds on GitHub are nightlies
  (`Ardia-<version>-nightly.N-windows-x64-setup.exe`, about 171 MB, each with a `.sha256`), so take the
  installer from the downloads page and compare the hash. The project started in June 2026. Keep your other
  browsers and do not make it the default yet.
- [Aloha](https://alohabrowser.com/pc) browser (private browser with built-in VPN and ad blocker): installed by
  setup on macOS (`aloha-browser`) only. It is not in Winget or Scoop, so on Windows take
  `aloha_setup64.exe` (about 165 MB, Authenticode-signed by Aloha Mobile Ltd) from the site's PC page and run it;
  there is no documented silent switch. Sync uses an Aloha Profile account, and Windows sync reports are mixed.
  Keep your other browsers and do not make it the default yet.
- [Ecosia](https://support.ecosia.org/article/572-setting-up-the-ecosia-desktop-browser) browser (Chromium):
  installed by setup on Windows (`Ecosia.EcosiaBrowser`, Winget) only; there is no known Homebrew cask. Passwords
  sync with an Ecosia account, bookmarks do not. Keep your other browsers and do not make it the default yet.
- [Naver Whale](https://whale.naver.com/) browser (Chromium, sync through a Naver account): installed by setup on
  Windows (`NAVER.Whale`, Winget) and macOS (`naver-whale`). Keep your other browsers and do not make it the
  default yet.
- [Dia](https://www.diabrowser.com/) browser (The Browser Company, Chromium): installed by setup on macOS
  (`thebrowsercompany-dia`) only. It is not in Winget or Scoop; the Winget `gnome.Dia` and Scoop `dia` packages
  are the unrelated Dia diagram editor. On Windows take `DiaInstaller.exe` (about 2 MB, signed by The Browser
  Company of New York) from the [Windows page](https://www.diabrowser.com/windows). Dia for Windows syncs with
  the Mac version. Keep your other browsers and do not make it the default yet.
- [Crest](https://crestbrowser.com/) browser (MPL-2.0): installed by setup on macOS (`crest-browser`) only. The
  Windows build is an alpha that is not in Winget. It comes from the
  [development releases](https://github.com/crest-browser/Crest/releases?q=prerelease%3Atrue+%22for+Windows%22)
  (`Installer-Crest-<version>-development-<date>-windows-x64.exe`, about 150 MB, with a `.sha256`), so compare
  the hash. Keep your other browsers and do not make it the default yet.
- [Compass](https://compassbrowser.org/) browser (Arc-style sidebar on Chromium, BSD-3-Clause): installed by setup on
  macOS (`compass-browser/tap/compass`) only. On Windows it is not in Winget or Scoop (`Zype.Compass` and the
  MongoDB Compass packages are different apps). The GitHub releases are nightlies (`CompassSetup-<version>.exe`,
  about 136 MB, plus an Arm64 build), so take the installer from the site's Windows download. The project started
  in November 2026. Keep your other browsers and do not make it the default yet.
- [Dia](https://www.diabrowser.com/) browser (AI browser from The Browser Company): setup skips it. Winget and
  Scoop have no package for it (`gnome.Dia` and Scoop's `dia` are the GNOME diagram editor). Windows reports say
  v1.0 shipped in October 2026, so download `DiaInstaller.exe` from the official Windows page on diabrowser.com
  only, never a download portal. Keep your other browsers and do not make it the default yet.
- [Cap](https://cap.so) screen recorder (open-source Loom alternative): setup skips it. The Winget package
  `CapSoftware.Cap` is two minor versions behind GitHub (0.5.7 vs 0.7.1 in December 2026) and its installer
  comes from a CDN, so download the current build from cap.so instead.
- DisplayLink is included in setup on macOS and Windows; reboot after
  installation.
- If DisplayLink returns Winget error 1603 on Windows, reboot and re-run that
  package ID with elevation.
- Deskflow error 1603 usually means an old VC++ runtime. Setup upgrades
  `Microsoft.VCRedist.2015+.x64` and `.x86` before installing other packages.
- VC++ redists in setup: 2015+ x64/x86 and 2013 x64/x86, plus `Microsoft.DirectX`
  for legacy game prerequisites (e.g. UE4).

### macOS cask "Operation not permitted"

macOS blocks changes inside another developer's app bundle unless the terminal has App Management
access. A cask whose post-install step changes files inside its app (for example `netbird-ui`, which
runs `chmod` on its scripts) then fails with `Operation not permitted`, and Homebrew rolls the upgrade
back. Open System Settings > Privacy & Security > App Management, turn on your terminal, restart it and
run setup again. Setup prints this hint after any cask failure.

### NetBird

Setup manages both the `netbird` formula (the CLI and daemon) and the `netbird-ui` cask so their
versions stay together. The daemon runs as root and may keep running the old binary after an upgrade;
restart it with `sudo netbird service restart`, and reconnect with `netbird up` if it shows
`Management: Disconnected`.

### Windows utilities

- **Terminals:** WezTerm, Alacritty, Tabby, Hyper, and Windows Terminal (Winget).
  Kovid Goyal's **Kitty** has no native Windows build; use **kitty** in WSL
  (`apt`) or another terminal on the Windows host.
- NetSpeedTray and TrafficMonitor (Lite) both provide taskbar network speed; keep one or both.
- [ThreeFingerDragOnWindows](https://github.com/ClementGre/ThreeFingerDragOnWindows)
  (`9MSX91WQCM2V`) provides macOS-style three-finger drag. Windows three-finger
  Task View swipes are disabled so it can work.
- [G-Helper](https://github.com/seerge/g-helper) (`seerge.g-helper`) is installed
  for ROG Flow X13 as a lightweight Armoury Crate alternative. Setup installs
  .NET 10 Desktop Runtime first. Do not run G-Helper and Armoury Crate at the
  same time.
- Realtek Audio Control (`9P2B8MCSVPLN`) is the Store mixer for the OEM DCH
  audio driver. Other ASUS support-page apps (GlideX, Dolby) stay manual.
- **NVIDIA App** is installed in the admin phase from NVIDIA's official
  silent installer (`-s`), not the Microsoft Store. The Store package
  (`XP8CLZL93F5Z4P`) downloads the same EXE but winget reports
  `3825205280` (`0xE4000020`) without elevation. GeForce Experience is
  **not** in our Winget list; it arrives bundled inside NVIDIA's graphics
  driver (`Display.GFExperience`). Admin phase uninstalls GFE via NVIDIA
  NVI2 (`-silent -n`). That skip-reboot flag leaves NVI2 busy, so NVIDIA
  App is deferred until the next `-AdminPhase` after a reboot (same
  `0xE4000020` if you install in the same session). Update Game Ready /
  Studio drivers inside NVIDIA App; that is not Winget.
- Logitech C920 on this machine: disable **HD Pro Webcam C920** under Device
  Manager → Sound, video and game controllers, and leave **Cameras → HD Pro
  Webcam C920** enabled. The C920 USB mic crashes `Audiosrv` (`0xc0000005`);
  Settings then shows no input or output devices even though Realtek is still
  in Device Manager. Use the dedicated USB microphone instead. WAVLINK
  `TB4 USB Audio` is optional to disable if unused; it is not the crash.

### macOS containers

Podman uses the `applehv` provider through
`config/containers/containers.conf`. This avoids libkrun/
`krunkit --timesync` skew with Podman Desktop. The `[engine]` table also sets
`compose_warning_logs = false` and prefers Homebrew `podman-compose` so
`podman compose` does not loop through the `docker-compose` PATH shim.

New machines inherit that provider. If Podman Desktop keeps trying to start a
leftover libkrun machine, stop or remove that machine.

When Podman is installed, setup links PATH shims (`~/.local/bin/docker` and
`docker-compose`) so Make and other non-interactive tools resolve `docker
compose` without relying on shell aliases. Interactive shells still alias
`docker`/`docker-compose` to Podman. Setup also installs `podman-compose`
(Homebrew on macOS; `uv tool` on Windows/WSL) as the Compose provider behind
`podman compose`.

New machines are sized in the same file (`[machine]`: 6 CPUs, 12 GiB, 100 GiB disk).
Podman's default is far too small for the Temporal, Postgres and Kafka stacks that integration
tests start. An existing machine keeps its size; change it with
`podman machine set --cpus 6 --memory 12288` (it needs a stop and start).

Testcontainers' reaper (Ryuk) cannot run under Podman, so test containers are not removed when a
test run ends and a dozen runs fill the VM. Two interactive helpers in `config/zsh/podman.zsh`
deal with that:

- `podman-health`: VM memory and load, running containers by image, and how many
  `org.testcontainers` containers are running or dead.
- `tc-clean [--yes] [--dead]`: stops running Testcontainers containers older than 10 minutes
  after listing them and asking. `--dead` also deletes exited and created ones.

Do not set `TESTCONTAINERS_RYUK_DISABLED` globally: it is what makes every run leak. Disable it
per run, from a runner that cleans up after itself.

### Shell and Git defaults

- `config/zsh/options.zsh`: `interactive_comments` (so a pasted snippet with a `#` comment does not
  leave the terminal at `quote>`) and shared, long history.
- `git/gitconfig`: `rerere`, `rebase.autoSquash`/`autoStash`/`updateRefs`, `merge.conflictStyle = zdiff3`,
  `pull.ff = only` (a diverged pull fails instead of merging), `push.autoSetupRemote`, `fetch.prune`,
  `diff.algorithm = histogram`, newest-first `branch.sort`, and `git pushf`
  (`push --force-with-lease --force-if-includes`).
- `git/ignore`, linked to `~/.config/git/ignore` on macOS and WSL: `.DS_Store`, merge leftovers
  (`*.orig`, `*.rej`) and local tool state.
- macOS has no `timeout`; setup installs Homebrew `coreutils` and links a `~/.local/bin/timeout`
  shim to `gtimeout`. It also installs `golangci-lint` and `libpq` (`psql`, `pg_dump`). Temporal is not installed on the host: run its server in a container when needed.

### Kubernetes

`kubectl`, `kind`, and `k3d` are installed by setup on macOS, Windows, and WSL.
Clusters are not created automatically. When needed, run either:

```bash
kind create cluster
k3d cluster create
```

Podman or Docker must be running first.

## Layout

```
setup.sh setup/   installers (macos.sh, windows.ps1, wsl.sh)
install.sh        symlinks (macOS/WSL; Windows copies via windows.ps1)
bootstrap/        java-*, macos.sh (defaults and login items), post-setup.ps1
ai/ git/ cursor/ shell/ global/ config/ scripts/ tests/
bin/              docker and timeout shims
docs/             design notes

Neovim uses its built-in LSP client (`config/nvim/lua/lsp.lua`, no plugins) with `gopls`, `clangd`, `jdtls` and
`kotlin-language-server`; macOS setup installs the Go, Java and Kotlin servers, and a server is only enabled when its
binary is on `PATH`. `jdtls` pulls in Homebrew's `openjdk` and honours `JAVA_HOME`, so it follows the JDK `java.zsh`
selects. Helix finds the same servers by name.

### Separate Claude work account (macOS)

Setup creates `~/Applications/Claude Personal.app`, `~/Applications/Claude Work.app`,
and the `claude-work` terminal command. Use the named launchers in Finder to open
either profile, regardless of which is already running. Claude Personal uses the
existing personal data folder. Sign in with your company email in Claude Work
and `claude-work`. Claude Code uses
`~/.claude-work`; Desktop uses `~/.claude-profiles/work/desktop`. Personal login
and history stay in their existing locations. The terminal work profile shares
skills and global personal standards, while settings and plugins stay separate. Setup installs
Caveman, ponytail and Floorplan into both profiles, and updates both on a rerun.
The Desktop launcher uses the app's `--user-data-dir` option; recheck isolation
after major Claude updates because this is not a documented Desktop profile feature.

### Separate Codex CLI work account

Run `codex-work login` in a new terminal and sign in with your company account.
The command uses `~/.codex-work` for its login, configuration, and history.
Setup shares skills and global personal standards with the personal profile;
authentication, sessions, settings, and plugins remain separate. Run
`codex-work login status` to check the work login. Regular `codex` and the desktop
app continue using their existing profiles. Use `codex-personal` to explicitly
select the personal CLI profile, even in a terminal with a different `CODEX_HOME`.
