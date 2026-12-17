#!/bin/zsh

set -e -o pipefail
trap 'echo "Setup interrupted"; exit 130' INT
# Setup configures the personal Claude profile. A terminal opened from the Claude work profile
# exports CLAUDE_CONFIG_DIR=~/.claude-work, which sent every `claude plugin` command there instead.
unset CLAUDE_CONFIG_DIR
export PATH="$HOME/.local/bin:$PATH"
# Homebrew asks "Do you want to proceed?" when an install pulls in a dependency (ask mode). Setup runs unattended.
export HOMEBREW_NO_ASK=1

# Tools whose active version `--versions` reports, as "label|command". Add new tools here only.
VERSION_CHECKS=(
  'Homebrew|brew --version'
  'Node|node --version'
  'pnpm|pnpm --version'
  'Python|python3 --version'
  'Go|go version'
  'Rust|rustc --version'
  'Java|java --version'
  'Javac|javac --version'
  'Maven|mvn --version'
  'Gradle|gradle --version'
  'Git|git --version'
  'gh|gh --version'
  'Atlassian|atlassian-cli --version'
  '1Password|op --version'
  'Codex|codex --version'
  'Crush|crush --version'
  'Claude|claude --version'
  'Antigravity|agy --version'
  'OMP|omp --version'
  'Reasonix|reasonix --version'
  'DSH|dsh --version'
  'Wrangler|wrangler --version'
  'gcloud|gcloud --version'
  'rclone|rclone version'
  'Firebase|firebase --version'
  'Impeccable|impeccable --version'
  'Goose|goose --version'
  'kubectl|kubectl version --client'
  'kind|kind version'
  'k3d|k3d version'
  'tmux|tmux -V'
  'Zellij|zellij --version'
  'Helix|hx --version'
  'Zed|zed --version'
)

version_line() {
  local label=$1 output command_status first_line
  shift
  if output=$("$@" 2>&1); then
    first_line=$(printf '%s\n' "$output" | awk 'NF && $0 !~ /^[[:space:]-]+$/ { sub(/^[[:space:]]+/, ""); print; exit }')
    if [ -n "$first_line" ]; then
      printf '  %-13s %s\n' "$label" "$first_line"
    else
      printf '  %-13s unavailable\n' "$label"
    fi
  else
    command_status=$?
    printf '  %-13s failed (exit %s)\n' "$label" "$command_status"
    printf '%s\n' "$output" | sed 's/^/    /'
    return 1
  fi
}

# Prints the first version line of every tool as resolved on PATH; exits non-zero if any probe fails.
print_versions() {
  local entry failed=0
  [ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"
  echo "Versions"
  for entry in "${VERSION_CHECKS[@]}"; do
    # Split "label|command words" and run the command without eval.
    version_line "${entry%%|*}" ${=${entry#*|}} || failed=$((failed + 1))
  done
  [ "$failed" -eq 0 ]
}

case "${1:-}" in
  "") ;;
  --versions) print_versions; exit $? ;;
  -h|--help) echo "Usage: setup.sh [--versions]"; echo "  --versions  print the active version of each tool and exit (no install)"; exit 0 ;;
  *) echo "Unknown option: $1" >&2; echo "Usage: setup.sh [--versions]" >&2; exit 2 ;;
esac

INSTALLED_COUNT=0
UPDATED_COUNT=0
CURRENT_COUNT=0
SKIPPED_COUNT=0
FAILED_COUNT=0
TARGET_COUNT=0
# Name of the target being processed; record_result failed lists it in the closing summary.
TARGET_LABEL=""
FAILED_TARGETS=()

record_result() {
  TARGET_COUNT=$((TARGET_COUNT + 1))
  case "$1" in
    installed) INSTALLED_COUNT=$((INSTALLED_COUNT + 1)) ;;
    updated) UPDATED_COUNT=$((UPDATED_COUNT + 1)) ;;
    current) CURRENT_COUNT=$((CURRENT_COUNT + 1)) ;;
    skipped) SKIPPED_COUNT=$((SKIPPED_COUNT + 1)) ;;
    failed) FAILED_COUNT=$((FAILED_COUNT + 1)); FAILED_TARGETS+=("${TARGET_LABEL:-unnamed target}") ;;
    *) FAILED_COUNT=$((FAILED_COUNT + 1)); FAILED_TARGETS+=("${TARGET_LABEL:-unnamed target}"); echo "Warning: unknown setup result: $1" ;;
  esac
}

record_version_result() {
  local before=$1
  local after=$2
  if [ -z "$after" ]; then
    record_result failed
    return 1
  elif [ -z "$before" ]; then
    record_result installed
  elif [ "$before" = "$after" ]; then
    record_result current
  else
    record_result updated
  fi
}

record_update_result() {
  local before=$1
  local after=$2
  if [ -z "$before" ] || [ -z "$after" ]; then
    record_result failed
    return 1
  elif [ "$before" = "$after" ]; then
    record_result current
  else
    record_result updated
  fi
}

cli_version() {
  "$1" --version 2>/dev/null | sed -n '1p' || true
}

brew_package_state() {
  local kind=$1 pkg=$2
  if [ "${BREW_SNAPSHOT_READY:-0}" -eq 1 ]; then
    printf '%s\n' "$BREW_SNAPSHOT" | awk -F '\t' -v key="$kind/$pkg" '
      $1 == key { print $2; found=1; exit }
      END { if (!found) print "missing" }'
    return
  fi
  # First installs without jq, or failed batch checks, use individual checks.
  local short="${pkg##*/}"
  if ! brew list "--$kind" --versions "$pkg" >/dev/null 2>&1 \
    && ! { [ "$short" != "$pkg" ] && brew list "--$kind" --versions "$short" >/dev/null 2>&1; }; then
    echo missing
    return
  fi
  local outdated=""
  if ! outdated=$(brew outdated "--$kind" --quiet "$pkg") && [ -z "$outdated" ]; then
    echo failed
  elif [ -n "$outdated" ]; then
    echo outdated
  else
    echo current
  fi
}

load_brew_snapshot() {
  BREW_SNAPSHOT_READY=0
  command -v jq >/dev/null 2>&1 || return 0
  local inventory outdated
  if inventory=$(brew info --installed --json=v2) \
    && outdated=$(brew outdated --json=v2) \
    && BREW_SNAPSHOT=$(printf '%s\n%s\n' "$inventory" "$outdated" | jq -sr '
      .[0] as $installed | .[1] as $outdated |
      ($outdated.formulae | map({key: .name, value: true}) | from_entries) as $formulas |
      ($outdated.casks | map({key: .name, value: true}) | from_entries) as $casks |
      ($installed.formulae[] | . as $f |
        ([.name, .full_name] + .aliases + .oldnames | unique)[] |
        ["formula/" + ., (if $formulas[$f.full_name] then "outdated" else "current" end)] | @tsv),
      ($installed.casks[] | . as $c |
        ([.token, .full_token] + .old_tokens | unique)[] |
        ["cask/" + ., (if $casks[$c.token] then "outdated" else "current" end)] | @tsv)
    '); then
    local app_targets token app_target
    app_targets=$(printf '%s\n' "$inventory" | jq -r '
      .casks[] | . as $c | .artifacts[]? |
      select(has("app") and .target != null) | .target as $target |
      ([$c.token, $c.full_token] + $c.old_tokens | unique)[] | [., $target] | @tsv')
    while IFS=$'\t' read -r token app_target; do
      [ -n "$app_target" ] || continue
      if [ ! -e "$app_target" ]; then
        BREW_SNAPSHOT=$(printf '%s\n' "$BREW_SNAPSHOT" | awk -F '\t' -v key="cask/$token" '
          BEGIN { OFS="\t" } $1 == key { $2="broken" } { print }')
      fi
    done <<< "$app_targets"
    BREW_SNAPSHOT_READY=1
  else
    echo "Warning: Homebrew batch check failed; checking packages individually"
  fi
}

xcode-select -p >/dev/null 2>&1 || xcode-select --install

# Check translation support directly; oahd is not always running when Rosetta
# is installed.
if [ "$(uname -m)" = "arm64" ] && ! /usr/bin/arch -x86_64 /usr/bin/true >/dev/null 2>&1; then
  softwareupdate --install-rosetta --agree-to-license || true
fi

if ! command -v brew >/dev/null 2>&1; then
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi

eval "$(/opt/homebrew/bin/brew shellenv)"

# Route GitHub SSH through port 443 for networks that block port 22.
SSH_CONFIG="$HOME/.ssh/config"
SSH_CONFIG_INCLUDE="Include \"$HOME/dotfiles/config/ssh/github.conf\""
mkdir -p "$HOME/.ssh"
touch "$SSH_CONFIG"
if ! grep -Fqx "$SSH_CONFIG_INCLUDE" "$SSH_CONFIG"; then
  SSH_CONFIG_TMP=$(mktemp "$HOME/.ssh/config.XXXXXX")
  {
    printf '%s\n' "$SSH_CONFIG_INCLUDE"
    cat "$SSH_CONFIG"
  } > "$SSH_CONFIG_TMP"
  mv "$SSH_CONFIG_TMP" "$SSH_CONFIG"
fi

brew update

brew tap charmbracelet/tap
brew trust charmbracelet/tap

brew tap deskflow/tap
brew trust deskflow/tap

brew tap opencoworkai/tap
brew trust opencoworkai/tap

brew tap omar16100/atlassian-cli
brew trust omar16100/atlassian-cli

brew tap netbirdio/tap
brew trust netbirdio/tap

brew tap compass-browser/tap
brew trust --cask compass-browser/tap/compass

brew tap kamillobinski/thock
brew trust --cask kamillobinski/thock/thock

brew tap stablyai/orca
brew trust --cask stablyai/orca/orca

brew tap phibrowser/tap
brew trust --cask phibrowser/tap/phi

brew tap yetanotherbrowser/tap
brew trust --cask yetanotherbrowser/tap/yab

# The repo is jundot/omlx, not jundot/homebrew-omlx, so brew's default clone URL
# 404s (and git then asks for a GitHub login). Pass the URL, but only on first
# tap: an existing tap with another remote makes brew report a mismatch.
if ! brew tap | grep -qx "jundot/omlx"; then
  brew tap jundot/omlx https://github.com/jundot/omlx
fi
brew trust jundot/omlx

load_brew_snapshot

FORMULAS=(
  # Core CLI
  aria2
  bat
  coreutils
  dockutil
  dust
  exiftool
  fastfetch
  fd
  fzf
  gh
  git
  helix
  herdr
  jq
  mas
  mpv
  neovim
  p7zip
  pandoc
  tectonic
  typst
  rclone
  ripgrep
  socat
  tmux
  vips
  zellij

  # Languages and build tools
  cmake
  fnm
  fvm
  gcc
  go
  gradle
  jdtls
  kotlin
  kotlin-language-server
  ktlint
  detekt
  lldb
  llvm
  maven
  ninja
  python
  rustup
  uv
  xmake

  # Data, libraries and diagrams
  graphviz
  libpq
  plantuml
  sqlite
  structurizr
  z3
  zstd

  # API, testing and dev tools
  buf
  gitleaks
  golang-migrate
  golangci-lint
  gopls
  k6
  leetgo
  protobuf
  protoc-gen-go
  protoc-gen-go-grpc
  shellcheck

  # Containers and Kubernetes
  helm
  k3d
  kind
  kubernetes-cli
  podman-compose

  # AI tools
  block-goose-cli
  charmbracelet/tap/crush
  llama.cpp
  jundot/omlx/omlx
  opencode
  whisper.cpp

  # Network and VPN
  netbirdio/tap/netbird

  # Work tools
  omar16100/atlassian-cli/atlassian-cli
)

# Repo-managed brew formulas: install when missing and upgrade when outdated.
formula_current_before=$CURRENT_COUNT
for formula in "${FORMULAS[@]}"; do
  TARGET_LABEL="formula $formula"
  package_state=$(brew_package_state formula "$formula")
  if [ "$package_state" = failed ]; then
    echo "Warning: could not check whether formula is outdated: $formula"
    record_result failed
    continue
  elif [ "$package_state" = current ]; then
    record_result current
    continue
  elif [ "$package_state" = outdated ]; then
    echo "==> Updating formula: $formula"
    if brew upgrade --formula --no-ask "$formula"; then record_result updated
    else record_result failed; echo "Warning: formula upgrade failed: $formula"; fi
  else
    echo "==> Installing formula: $formula"
    if brew install "$formula"; then record_result installed
    else record_result failed; echo "Warning: formula install failed: $formula"; fi
  fi
  load_brew_snapshot
done
echo "[-] Homebrew formulas: $((CURRENT_COUNT - formula_current_before)) current"

CASKS=(
  # Passwords and launchers
  1password
  1password-cli
  alfred
  raycast

  # Terminals
  cmux
  ghostty
  hyper
  iterm2
  kitty
  rio
  tabby
  warp
  wezterm

  # Editors and IDEs
  antigravity
  coteditor
  cursor
  jetbrains-toolbox
  lapce
  neovide-app
  trae
  visual-studio-code
  figma
  zed

  # AI apps and CLIs
  antigravity-cli
  block-goose
  chatgpt
  claude
  codex
  codex-app
  copilot-cli
  github-copilot-app
  lm-studio
  ollama-app
  opencoworkai/tap/open-codesign
  opencode-desktop
  osaurus
  stablyai/orca/orca
  t3-code
  handy
  spokenly
  voiceink
  wispr-flow

  # Browsers
  ardia
  brave-browser
  compass-browser/tap/compass
  crest-browser
  firefox
  firefox@developer-edition
  floorp
  google-chrome
  google-chrome@beta
  google-chrome@canary
  helium-browser
  librewolf
  microsoft-edge
  mullvad-browser
  nook
  opera
  orion
  phibrowser/tap/phi
  search-browser
  ungoogled-chromium
  vivaldi
  vivaldi@snapshot
  waterfox
  yetanotherbrowser/tap/yab
  zen
  zephium

  # Containers and dev services
  gcloud-cli
  ngrok
  podman-desktop
  postman

  # Notes and documents
  joplin
  libreoffice
  notesnook
  obsidian
  quiet-md
  simplenote
  standard-notes

  # Chat, media and entertainment
  discord
  iina
  insta360-studio
  slack
  spotify
  stremio
  vlc
  whatsapp

  # Files, archives and downloads
  free-download-manager
  google-drive
  keka
  localsend
  macpacker
  onedrive
  transmission

  # Network and VPN
  netbirdio/tap/netbird-ui
  openvpn-connect
  surfshark

  # macOS utilities and hardware
  appcleaner
  deskflow
  displaylink
  dockdoor
  grandperspective
  monitorcontrol
  omnidisksweeper
  rectangle
  scroll-reverser
  tendedero
  kamillobinski/thock/thock
  vorssaint

  # Fonts
  font-jetbrains-mono-nerd-font
)

# macOS blocks changes inside another developer's app bundle unless the terminal has App Management
# access, which makes cask post-install steps fail with "Operation not permitted".
cask_failure_hint() {
  echo "    If the error above says 'Operation not permitted', give your terminal App Management access:"
  echo "    System Settings > Privacy & Security > App Management, then restart the terminal and rerun setup."
}

cask_current_before=$CURRENT_COUNT
for cask in "${CASKS[@]}"; do
  TARGET_LABEL="cask $cask"
  package_state=$(brew_package_state cask "$cask")
  if [ "$package_state" = failed ]; then
    echo "Warning: could not check whether cask is outdated: $cask"
    record_result failed
    continue
  elif [ "$package_state" = current ]; then
    record_result current
    continue
  elif [ "$package_state" = broken ]; then
    echo "==> Restoring missing cask app: $cask"
    if brew reinstall --cask --force "$cask"; then record_result installed
    else record_result failed; echo "Warning: cask repair failed: $cask"; cask_failure_hint; fi
  elif [ "$package_state" = outdated ]; then
    echo "==> Updating cask: $cask"
    if brew upgrade --cask --no-ask "$cask"; then record_result updated
    else record_result failed; echo "Warning: cask upgrade failed: $cask"; cask_failure_hint; fi
  else
    echo "==> Installing cask: $cask"
    if [ "$cask" = "github-copilot-app" ]; then
      if brew install --cask --appdir="$HOME/Applications" --adopt "$cask"; then record_result installed
      else record_result failed; echo "Warning: cask install failed: $cask"; cask_failure_hint; fi
    elif brew install --cask "$cask"; then record_result installed
    else record_result failed; echo "Warning: cask install failed: $cask"; cask_failure_hint; fi
  fi
  load_brew_snapshot
done
echo "[-] Homebrew casks: $((CURRENT_COUNT - cask_current_before)) current"

# CotEditor cot CLI - https://coteditor.com/cot
COTEDITOR_COT="/Applications/CotEditor.app/Contents/SharedSupport/bin/cot"
if [ -x /usr/local/bin/cot ]; then
  echo "[-] cot already present. Skipping..."
elif [ -x "$COTEDITOR_COT" ]; then
  echo "==> Linking cot CLI to /usr/local/bin/cot"
  sudo mkdir -p /usr/local/bin
  sudo ln -sfn "$COTEDITOR_COT" /usr/local/bin/cot
else
  echo "==> Skipping cot CLI link; CotEditor not found at $COTEDITOR_COT"
fi

MAS_APPS=(
  "1284863847 Unsplash Wallpapers"
  "1398373917 UpNote"
  "1607635845 Velja"
)

# App Store targets are version-checked and updated individually. mas requires
# a TTY and root privileges for install/update operations.
for app in "${MAS_APPS[@]}"; do
  app_id="${app%% *}"
  app_name="${app#* }"
  TARGET_LABEL="App Store $app_name"
  if ! command -v mas >/dev/null 2>&1 || [ ! -t 0 ]; then
    echo "Warning: cannot check App Store target in this non-interactive run: $app_name"
    record_result failed
    continue
  fi

  if ! installed_apps=$(mas list 2>/dev/null); then
    echo "Warning: could not list Mac App Store apps"
    record_result failed
    continue
  fi
  installed_version=$(printf '%s\n' "$installed_apps" | awk -v id="$app_id" '$1 == id { print $NF; exit }')
  if [ -z "$installed_version" ]; then
    echo "==> Installing App Store app: $app_name"
    if sudo mas get "$app_id" || sudo mas install "$app_id"; then
      installed_apps=$(mas list 2>/dev/null || true)
      installed_version=$(printf '%s\n' "$installed_apps" | awk -v id="$app_id" '$1 == id { print $NF; exit }')
      if [ -n "$installed_version" ]; then record_result installed
      else record_result failed; echo "Warning: could not verify App Store install: $app_name"; fi
    else
      record_result failed
      echo "Warning: App Store install failed: $app_name ($app_id)"
    fi
    continue
  fi

  if outdated=$(mas outdated "$app_id" 2>/dev/null); then
    if [ -z "$outdated" ]; then
      echo "[-] $app_name is current. Skipping..."
      record_result current
      continue
    fi
  else
    echo "Warning: could not check App Store version: $app_name"
    record_result failed
    continue
  fi

  echo "==> Updating App Store app: $app_name"
  if sudo mas update "$app_id"; then
    installed_apps=$(mas list 2>/dev/null || true)
    updated_version=$(printf '%s\n' "$installed_apps" | awk -v id="$app_id" '$1 == id { print $NF; exit }')
    if [ -n "$updated_version" ] && [ "$updated_version" != "$installed_version" ]; then
      record_result updated
    else
      record_result failed
      echo "Warning: App Store update did not change the detected version: $app_name"
    fi
  else
    record_result failed
    echo "Warning: App Store update failed: $app_name ($app_id)"
  fi
done

# Brew keg-only formulas - add to PATH for this script
export PATH="/opt/homebrew/opt/rustup/bin:$PATH"
export PATH="/opt/homebrew/opt/llvm/bin:$PATH"
export PATH="/opt/homebrew/opt/openjdk/bin:$PATH"
export JAVA_HOME="/opt/homebrew/opt/openjdk"

if command -v rustup >/dev/null 2>&1; then
  echo "==> Updating Rust stable toolchain"
  TARGET_LABEL="Rust stable toolchain"
  rust_before=$(rustup run stable rustc --version 2>/dev/null || true)
  if rustup update stable && rustup default stable; then
    rust_after=$(rustup run stable rustc --version 2>/dev/null || true)
    record_version_result "$rust_before" "$rust_after" \
      || echo "Warning: could not verify the Rust stable toolchain version"
  else
    record_result failed
    echo "Warning: Rust stable toolchain update failed"
  fi
else
  record_result failed
  echo "Warning: rustup is unavailable; could not check Rust stable"
fi
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"

node_before=$(fnm current 2>/dev/null || true)
echo "==> Checking Node.js LTS"
TARGET_LABEL="Node.js LTS"
if command -v fnm >/dev/null 2>&1 \
  && eval "$(fnm env --use-on-cd)" \
  && fnm install --lts --use --log-level error \
  && fnm default lts-latest; then
  node_after=$(fnm current 2>/dev/null || true)
  record_version_result "$node_before" "$node_after" \
    || echo "Warning: could not verify the Node.js LTS version"
else
  record_result failed
  echo "Warning: could not install or select the latest Node.js LTS"
fi

# npm global state. Two npm calls cover every package (about 1.5 s); asking per package costs two calls
# each (about 12 s for nine). Falls back to per-package checks when jq or the JSON is unusable.
npm_snapshot_ok=0
npm_globals_installed=$(npm ls --global --depth=0 --json 2>/dev/null || true)
npm_globals_outdated=$(npm outdated --global --json 2>/dev/null || true)
[ -n "$npm_globals_outdated" ] || npm_globals_outdated='{}'
if command -v jq >/dev/null 2>&1 \
  && printf '%s' "$npm_globals_installed" | jq -e 'type == "object"' >/dev/null 2>&1 \
  && printf '%s' "$npm_globals_outdated" | jq -e 'type == "object" and (has("error") | not)' >/dev/null 2>&1; then
  npm_snapshot_ok=1
fi

# Prints missing, current, outdated or failed for one installed package name.
npm_global_state() {
  local name=$1 outdated
  if [ "$npm_snapshot_ok" -eq 1 ]; then
    if ! printf '%s' "$npm_globals_installed" | jq -e --arg p "$name" '.dependencies[$p] != null' >/dev/null 2>&1; then
      echo missing
    elif printf '%s' "$npm_globals_outdated" | jq -e --arg p "$name" 'has($p)' >/dev/null 2>&1; then
      echo outdated
    else
      echo current
    fi
    return
  fi
  if ! npm list --global --depth=0 "$name" >/dev/null 2>&1; then
    echo missing
  elif outdated=$(npm outdated --global --depth=0 "$name" 2>/dev/null); then
    echo current
  elif [ -n "$outdated" ]; then
    echo outdated
  else
    echo failed
  fi
}

# Install missing npm global tools and update only when outdated.
run_npm_global() {
  local package=$1
  TARGET_LABEL="npm $package"
  local ignore_scripts=${2:-}
  local installed_package=${package%@latest}
  local result=installed
  case "$(npm_global_state "$installed_package")" in
    current)
      echo "[-] $installed_package is current. Skipping..."
      record_result current
      return 0
      ;;
    outdated)
      echo "==> Updating npm package: $package"
      result=updated
      ;;
    failed)
      record_result failed
      echo "[-] Could not check npm package: $installed_package"
      return 0
      ;;
    *)
      echo "==> Installing npm package: $package"
      ;;
  esac
  if [ "$ignore_scripts" = "--ignore-scripts" ]; then
    if npm install -g --ignore-scripts "$package" --silent; then
      record_result "$result"
    else
      record_result failed
      echo "[-] npm install failed: $package"
    fi
  else
    if npm install -g "$package" --silent; then
      record_result "$result"
    else
      record_result failed
      echo "[-] npm install failed: $package"
    fi
  fi
}

run_npm_global @earendil-works/pi-coding-agent --ignore-scripts
run_npm_global reasonix
run_npm_global @deepseek-ai/dsh
run_npm_global wrangler
run_npm_global firebase-tools
run_npm_global openclaw@latest
run_npm_global impeccable@latest
run_npm_global pnpm@latest
run_npm_global playwright
npx playwright install chromium || true

TARGET_LABEL="Claude Code CLI"
claude_cmd=$(command -v claude 2>/dev/null || true)
if [ -z "$claude_cmd" ] && [ -x "$HOME/.local/bin/claude" ]; then
  claude_cmd="$HOME/.local/bin/claude"
fi
if [ -n "$claude_cmd" ]; then
  claude_before=$(cli_version "$claude_cmd")
  if "$claude_cmd" update; then
    claude_after=$(cli_version "$claude_cmd")
    record_update_result "$claude_before" "$claude_after" \
      || echo "Warning: could not verify Claude Code CLI version"
  else
    record_result failed
    echo "Warning: Claude Code CLI update failed"
  fi
else
  echo "==> Installing Claude Code CLI"
  if curl -fsSL https://claude.ai/install.sh | bash; then
    claude_cmd=$(command -v claude 2>/dev/null || true)
    if [ -z "$claude_cmd" ] && [ -x "$HOME/.local/bin/claude" ]; then
      claude_cmd="$HOME/.local/bin/claude"
    fi
    claude_after=""
    if [ -n "$claude_cmd" ]; then claude_after=$(cli_version "$claude_cmd"); fi
    record_version_result "" "$claude_after" \
      || echo "Warning: could not verify Claude Code CLI installation"
  else
    record_result failed
    echo "Warning: Claude Code CLI install failed"
  fi
fi

TARGET_LABEL="Oh My Pi"
if command -v omp >/dev/null 2>&1; then
  omp_before=$(cli_version "$(command -v omp)")
  if omp update; then
    omp_after=$(cli_version "$(command -v omp)")
    record_update_result "$omp_before" "$omp_after" \
      || echo "Warning: could not verify Oh My Pi version"
  else
    record_result failed
    echo "Warning: Oh My Pi update failed"
  fi
else
  echo "==> Installing Oh My Pi"
  if curl -fsSL https://omp.sh/install | sh; then
    omp_after=""
    if omp_cmd=$(command -v omp 2>/dev/null); then
      omp_after=$(cli_version "$omp_cmd")
    fi
    record_version_result "" "$omp_after" \
      || echo "Warning: could not verify Oh My Pi installation"
  else
    record_result failed
    echo "Warning: Oh My Pi install failed"
  fi
fi
echo "==> Updating Impeccable skills"
# update needs an existing install, so a fresh machine falls through to install.
if ! npx --yes impeccable@latest update --yes --scope=global --providers=claude,codex,cursor,gemini,opencode,pi --no-hooks \
  && ! npx --yes impeccable@latest install --yes --scope=global --providers=claude,codex,cursor,gemini,opencode,pi --no-hooks; then
  echo "==> Retrying with the signed Impeccable GitHub release bundle"
  impeccable_release=$(curl -fsSL "https://api.github.com/repos/pbakaus/impeccable/releases?per_page=100" \
    | jq -r '[.[] | select(.tag_name | startswith("skill-v"))][0].tag_name // empty') || impeccable_release=""
  if [ -n "$impeccable_release" ]; then
    if impeccable_bundle_dir=$(mktemp -d "${TMPDIR:-/tmp}/impeccable-bundle.XXXXXX"); then
      impeccable_release_url="https://github.com/pbakaus/impeccable/releases/download/$impeccable_release/universal.zip"
      if curl -fsSL "$impeccable_release_url" -o "$impeccable_bundle_dir/universal.zip" \
        && curl -fsSL "$impeccable_release_url.sig.json" -o "$impeccable_bundle_dir/universal.zip.sig.json" \
        && IMPECCABLE_BUNDLE_PATH="$impeccable_bundle_dir/universal.zip" \
          npx --yes impeccable@latest update --yes --scope=global --providers=claude,codex,cursor,gemini,opencode,pi --no-hooks; then
        rm -rf -- "$impeccable_bundle_dir"
      else
        rm -rf -- "$impeccable_bundle_dir"
        echo "[!] Impeccable skill update failed"
      fi
    else
      echo "[!] Could not create a temporary directory for Impeccable"
    fi
  else
    echo "[!] Could not find the latest Impeccable skill release"
  fi
fi
echo "==> Updating uv tools"
uv_tool_version() {
  printf '%s\n' "$1" | awk -v tool="$2" '$1 == tool { print $2; exit }'
}
# MLX has no wheels for Python 3.14 or newer, which is what a fresh Mac's python3 is, so pin those tools.
uv_tool_python() {
  case "$1" in
    mlx-*) echo 3.12 ;;
    *) echo 3 ;;
  esac
}

if uv_before=$(uv tool list --show-version-specifiers); then
  for tool in graphifyy mlx-lm mlx-optiq; do
    TARGET_LABEL="uv tool $tool"
    before=$(uv_tool_version "$uv_before" "$tool")
    if ! uv tool install --upgrade "$tool" --python "$(uv_tool_python "$tool")"; then
      record_result failed
      echo "Warning: uv tool install/upgrade failed: $tool"
      continue
    fi
    if uv_after=$(uv tool list --show-version-specifiers); then
      after=$(uv_tool_version "$uv_after" "$tool")
      if [ -z "$after" ]; then
        record_result failed
        echo "Warning: could not verify the installed uv tool: $tool"
        continue
      fi
      if [ -z "$before" ]; then
        echo "[+] Installed uv tool $tool $after"
      elif [ "$before" = "$after" ]; then
        echo "[-] uv tool $tool is current ($after)"
      else
        echo "[+] Updated uv tool $tool: $before -> $after"
      fi
      record_version_result "$before" "$after"
    else
      record_result failed
      echo "Warning: could not check uv tool version after install: $tool"
    fi
  done
else
  echo "Warning: could not read installed uv tools before updating"
  for tool in graphifyy mlx-lm mlx-optiq; do
    TARGET_LABEL="uv tool $tool"
    uv tool install --upgrade "$tool" --python "$(uv_tool_python "$tool")" || true
    record_result failed
    echo "Warning: could not classify the uv tool result: $tool"
  done
fi

# Go tools with no Homebrew formula. go install fetches the latest release, so a rerun updates them.
# buf, golang-migrate, protoc-gen-go and protoc-gen-go-grpc come from Homebrew above.
echo "==> Installing Go tools"
GO_TOOLS=(
  go.uber.org/mock/mockgen
  github.com/go-gremlins/gremlins/cmd/gremlins
)
go_bin=$(go env GOBIN)
[ -n "$go_bin" ] || go_bin="$(go env GOPATH)/bin"
for tool in "${GO_TOOLS[@]}"; do
  TARGET_LABEL="Go tool ${tool##*/}"
  # go install always rebuilds, so compare the binary to tell installed, updated and current apart.
  # A missing binary makes shasum fail; under pipefail that would abort setup on a fresh machine.
  before=$(shasum "$go_bin/${tool##*/}" 2>/dev/null | awk '{ print $1 }' || true)
  if go install "$tool@latest"; then
    after=$(shasum "$go_bin/${tool##*/}" 2>/dev/null | awk '{ print $1 }' || true)
    if [ -z "$before" ]; then record_result installed
    elif [ "$before" = "$after" ]; then record_result current
    else record_result updated; fi
  else record_result failed; echo "Warning: go install failed: $tool"; fi
done

# copilot comes from the copilot-cli cask (GitHub Copilot CLI).
# Do not install github/gh-copilot; that retired extension collides with gh.

echo "==> Installing Claude Code & Codex plugins (caveman, ponytail)"
# claude_plugin_present <name> [config dir]: the personal profile unless a config dir is given.
# Only installed_plugins.json counts: a marketplace or cache directory is left behind by an
# install that failed, and treating it as installed meant the plugin was never retried.
claude_plugin_present() {
  local root="${2:-$HOME/.claude}"
  grep -Fq "\"$1@" "$root/plugins/installed_plugins.json" 2>/dev/null
}
codex_plugin_present() {
  [ -d "$HOME/.codex/plugins/cache/$1" ] \
    || [ -d "$HOME/.codex/plugins/cache/$1/$1" ] \
    || find "$HOME/.codex/plugins/cache/$1" -mindepth 1 -maxdepth 1 2>/dev/null | grep -q .
}

CLAUDE_PLUGINS_OK=0
CODEX_PLUGINS_OK=0
if claude_plugin_present caveman && claude_plugin_present ponytail; then
  CLAUDE_PLUGINS_OK=1
fi
if codex_plugin_present caveman && codex_plugin_present ponytail; then
  CODEX_PLUGINS_OK=1
fi
if [ "$CLAUDE_PLUGINS_OK" -eq 1 ] && [ "$CODEX_PLUGINS_OK" -eq 1 ]; then
  echo "[-] caveman/ponytail plugins already present. Skipping..."
else
  if command -v claude >/dev/null 2>&1 && [ "$CLAUDE_PLUGINS_OK" -eq 0 ]; then
    claude plugin marketplace add https://github.com/JuliusBrussee/caveman 2>/dev/null || true
    claude plugin marketplace add https://github.com/DietrichGebert/ponytail 2>/dev/null || true
    claude plugin install caveman 2>/dev/null || echo "Note: caveman plugin install failed - may need manual install"
    claude plugin install ponytail 2>/dev/null || echo "Note: ponytail plugin install failed - may need manual install"
  elif [ "$CLAUDE_PLUGINS_OK" -eq 1 ]; then
    echo "[-] Claude caveman/ponytail already present. Skipping..."
  fi
  if command -v codex >/dev/null 2>&1 && [ "$CODEX_PLUGINS_OK" -eq 0 ]; then
    echo "==> Installing Codex / ChatGPT plugins"
    codex plugin marketplace add JuliusBrussee/caveman 2>/dev/null || true
    codex plugin marketplace add DietrichGebert/ponytail 2>/dev/null || true
    codex plugin add caveman@caveman 2>/dev/null || echo "Note: caveman Codex plugin install failed - may need manual install"
    codex plugin add ponytail@ponytail 2>/dev/null || echo "Note: ponytail Codex plugin install failed - may need manual install"
    echo "Restart the ChatGPT app and start a new thread to use caveman/ponytail"
    echo "For ponytail: open /hooks in Codex and trust its lifecycle hooks"
  elif [ "$CODEX_PLUGINS_OK" -eq 1 ]; then
    echo "[-] Codex caveman/ponytail already present. Skipping..."
  else
    echo "==> Skipping Codex plugins; install codex cask first"
  fi
fi

# Floorplan (haydenschmitty/floorplan) maps a codebase for Claude Code and Codex. It has its own
# marketplace, so it is installed apart from caveman/ponytail to keep their messages accurate.
if command -v claude >/dev/null 2>&1 && ! claude_plugin_present floorplan; then
  echo "==> Installing Floorplan for Claude Code"
  claude plugin marketplace add haydenschmitty/floorplan 2>/dev/null || true
  claude plugin install floorplan@floorplan 2>/dev/null || echo "Note: floorplan plugin install failed - may need manual install"
fi
if command -v codex >/dev/null 2>&1 && ! codex_plugin_present floorplan; then
  echo "==> Installing Floorplan for Codex"
  codex plugin marketplace add haydenschmitty/floorplan 2>/dev/null || true
  codex plugin add floorplan@floorplan 2>/dev/null || echo "Note: floorplan Codex plugin install failed - may need manual install"
fi

DOTFILES="$HOME/dotfiles"

if [ ! -d "$DOTFILES" ]; then
  echo "Cloning dotfiles..."
  git clone https://github.com/petrademia/dotfiles.git "$DOTFILES"
fi

echo "==> Installing dotfiles symlinks"
"$DOTFILES/install.sh"

# The Claude work profile keeps its own plugin set. install.sh has just created ~/.claude-work, so
# the same plugins are installed there too.
install_work_claude_plugin() { # <plugin> <marketplace source>
  claude_plugin_present "$1" "$HOME/.claude-work" && return 0
  echo "==> Installing $1 for the Claude work profile"
  CLAUDE_CONFIG_DIR="$HOME/.claude-work" claude plugin marketplace add "$2" 2>/dev/null || true
  CLAUDE_CONFIG_DIR="$HOME/.claude-work" claude plugin install "$1@$1" 2>/dev/null \
    || echo "Note: $1 work-profile plugin install failed - may need manual install"
}
if command -v claude >/dev/null 2>&1 && [ -d "$HOME/.claude-work" ]; then
  install_work_claude_plugin caveman https://github.com/JuliusBrussee/caveman
  install_work_claude_plugin ponytail https://github.com/DietrichGebert/ponytail
  install_work_claude_plugin floorplan haydenschmitty/floorplan
fi

# Figma's remote MCP server (OAuth). Setup only registers it; sign in once with /mcp in Claude Code.
# Empty argument = the personal profile; the script unsets CLAUDE_CONFIG_DIR at the top.
add_figma_mcp() { # [config dir]
  (
    if [ -n "${1:-}" ]; then export CLAUDE_CONFIG_DIR="$1"; fi
    claude mcp get figma >/dev/null 2>&1 && exit 0
    claude mcp add --scope user --transport http figma https://mcp.figma.com/mcp >/dev/null \
      || echo "[!] Could not add the Figma MCP server (${1:-personal profile})"
  )
}
if command -v claude >/dev/null 2>&1; then
  echo "==> Adding the Figma MCP server to Claude Code"
  add_figma_mcp
  if [ -d "$HOME/.claude-work" ]; then add_figma_mcp "$HOME/.claude-work"; fi
fi

echo "==> Packaging skills for Claude account upload"
if ! python3 "$DOTFILES/scripts/package-claude-skills.py"; then
  echo "[!] Could not package every Claude skill; review the package output above"
fi

# Update checks that ran recently are skipped (12 hours by default). SETUP_FORCE=1 runs them all;
# SETUP_UPDATE_INTERVAL_HOURS changes the interval. A check is only marked done when it succeeded.
throttle="$DOTFILES/scripts/update-throttle.sh"

echo "==> Updating Claude and Codex plugins"
if command -v claude >/dev/null 2>&1; then
  if claude_age=$("$throttle" due claude-plugins); then
    claude_plugins_ok=1
    for plugin in caveman@caveman ponytail@ponytail floorplan@floorplan; do
      CI=1 claude plugin update "$plugin" \
        || { echo "[!] Could not update Claude plugin: $plugin"; claude_plugins_ok=0; }
    done
    for plugin in caveman ponytail floorplan; do
      claude_plugin_present "$plugin" "$HOME/.claude-work" || continue
      CI=1 CLAUDE_CONFIG_DIR="$HOME/.claude-work" claude plugin update "$plugin@$plugin" \
        || { echo "[!] Could not update Claude plugin in the work profile: $plugin@$plugin"; claude_plugins_ok=0; }
    done
    if [ "$claude_plugins_ok" -eq 1 ]; then "$throttle" mark claude-plugins; fi
  else
    echo "[-] Claude plugins were updated $claude_age. Skipping (SETUP_FORCE=1 runs it now)"
  fi
fi
if command -v codex >/dev/null 2>&1; then
  if codex_age=$("$throttle" due codex-plugins); then
    codex_plugins_ok=1
    for marketplace in caveman ponytail floorplan; do
      codex plugin marketplace upgrade "$marketplace" 2>/dev/null \
        || { echo "[!] Could not update Codex plugin marketplace: $marketplace"; codex_plugins_ok=0; }
    done
    if [ "$codex_plugins_ok" -eq 1 ]; then "$throttle" mark codex-plugins; fi
  else
    echo "[-] Codex plugins were updated $codex_age. Skipping (SETUP_FORCE=1 runs it now)"
  fi
fi

echo "==> Hermes Agent"
TARGET_LABEL="Hermes Agent"
if command -v hermes >/dev/null 2>&1; then
  if hermes_age=$("$throttle" due hermes); then
    hermes_rc=0
    "$DOTFILES/scripts/hermes-update.sh" || hermes_rc=$?
    if [ "$hermes_rc" = 0 ] || [ "$hermes_rc" = 10 ]; then "$throttle" mark hermes; fi
    case "$hermes_rc" in
      0) record_result current ;;
      10) record_result updated ;;
      20) record_result skipped ;;
      *) record_result failed ;;
    esac
  else
    echo "[-] Hermes Agent was checked $hermes_age. Skipping (SETUP_FORCE=1 runs it now)"
    # Checked recently and found current, so it is not an anomaly; "skipped" stays for local changes.
    record_result current
  fi
else
  echo "==> Installing Hermes Agent"
  if curl -fsSL https://hermes-agent.nousresearch.com/install.sh |
    bash -s -- --skip-setup --non-interactive; then
    hermes_after=""
    if hermes_cmd=$(command -v hermes 2>/dev/null); then
      hermes_after=$(cli_version "$hermes_cmd")
    fi
    record_version_result "" "$hermes_after" \
      || echo "Warning: could not verify Hermes Agent installation"
  else
    record_result failed
    echo "Warning: Hermes Agent install failed"
  fi
fi

echo
if [ "$FAILED_COUNT" -eq 0 ]; then
  echo "Setup finished"
else
  echo "Setup finished with failures"
fi
echo
echo "Version-managed target summary"
echo "  Targets:   $TARGET_COUNT"
echo "  Installed: $INSTALLED_COUNT"
echo "  Updated:   $UPDATED_COUNT"
echo "  Current:   $CURRENT_COUNT"
echo "  Skipped:   $SKIPPED_COUNT"
echo "  Failed:    $FAILED_COUNT"
if [ "$FAILED_COUNT" -gt 0 ]; then
  echo
  echo "Failed targets (the Warning lines above say why):"
  printf '  - %s\n' "${FAILED_TARGETS[@]}"
fi
echo
echo "Restart your terminal or run:"
echo "source ~/.zshrc"
echo
echo "Check active tool versions with: ./setup.sh --versions"
echo
echo "Manual follow-ups (if needed):"
echo "  Reboot for DisplayLink; install Wavlink drivers: https://www.wavlink.com/en_us/Drivers.html"
echo "  Sign in to Antigravity; configure Goose with \`goose configure\`."
echo "  Run \`/impeccable init\` per project; create Kubernetes clusters with \`kind\` or \`k3d\`."
echo "  Alacritty and qBittorrent are unsigned and disabled in Homebrew, so setup skips them:"
echo "    Alacritty: build it (git checkout v0.17.0 && make app) or use the release DMG."
echo "    qBittorrent: download the DMG from qbittorrent.org."
echo "  Rex (Superlogical terminal, macOS 15+) and Infinitary have no Homebrew cask; download the DMGs:"
echo "    https://www.superlogical.com/rex/docs/installation and https://getinfinitary.com/downloads/"
echo "  tty7 (terminal that outlives its window) has no Homebrew cask; download the DMG:"
echo "    https://github.com/l0ng-ai/tty7/releases/latest"
echo "    Then clear quarantine: xattr -dr com.apple.quarantine /Applications/<App>.app"
