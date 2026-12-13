#!/usr/bin/env bash
# WSL setup - installs Linux development and AI tools for Ubuntu/WSL.
set -euo pipefail

# Tools whose active version `--versions` reports, as "label|command". Add new tools here only.
VERSION_CHECKS=(
    'Node|node --version'
    'Python|python3 --version'
    'Go|go version'
    'Rust|rustc --version'
    'Java|java --version'
    'Git|git --version'
    'gh|gh --version'
    'Codex|codex --version'
    'Crush|crush --version'
    'Claude|claude --version'
)

version_line() {
    local label=$1 output first_line
    shift
    if output=$("$@" 2>&1); then
        first_line=$(printf '%s\n' "$output" | awk 'NF && $0 !~ /^[[:space:]-]+$/ { sub(/^[[:space:]]+/, ""); print; exit }')
        printf '  %-13s %s\n' "$label" "${first_line:-unavailable}"
    else
        printf '  %-13s not found or failed\n' "$label"
        return 1
    fi
}

# Prints the first version line of every tool as resolved on PATH; returns non-zero if any probe fails.
print_versions() {
    local entry failed=0 cmd
    # shellcheck disable=SC1091
    [ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"
    echo "Versions"
    for entry in "${VERSION_CHECKS[@]}"; do
        cmd=${entry#*|}
        # Intentional word splitting: "label|command args" runs without eval.
        # shellcheck disable=SC2086
        version_line "${entry%%|*}" $cmd || failed=$((failed + 1))
    done
    [ "$failed" -eq 0 ]
}

case "${1:-}" in
    "") ;;
    --versions) print_versions; exit $? ;;
    -h|--help) echo "Usage: setup.sh [--versions]"; echo "  --versions  print the active version of each tool and exit (no install)"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; echo "Usage: setup.sh [--versions]" >&2; exit 2 ;;
esac

BASHRC="${HOME}/.bashrc"
ZSHRC="${HOME}/.zshrc"
INSTALLED_COUNT=0
UPDATED_COUNT=0
SKIPPED_COUNT=0
FAILED_COUNT=0
FAILED_ITEMS=""

# record_result <installed|updated|skipped|failed> [item]; a failed item is named in the summary.
record_result() {
    case "$1" in
        installed) INSTALLED_COUNT=$((INSTALLED_COUNT + 1)) ;;
        updated) UPDATED_COUNT=$((UPDATED_COUNT + 1)) ;;
        skipped) SKIPPED_COUNT=$((SKIPPED_COUNT + 1)) ;;
        failed) FAILED_COUNT=$((FAILED_COUNT + 1)); [ -z "${2:-}" ] || FAILED_ITEMS="${FAILED_ITEMS:+$FAILED_ITEMS, }$2" ;;
    esac
}

version_matches() {
    [ -n "$1" ] && [ "${1#v}" = "${2#v}" ]
}

latest_github_tag() {
    curl -fsSL "https://api.github.com/repos/$1/releases/latest" \
        | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])'
}

latest_structurizr_version() {
    curl -fsSL "https://api.github.com/repos/structurizr/structurizr/releases?per_page=100" \
        | python3 -c 'import json,re,sys; releases=json.load(sys.stdin); print(next(r["tag_name"][1:] for r in releases if not r.get("prerelease") and re.fullmatch(r"v\d{4}\.\d{2}\.\d{2}", r.get("tag_name", ""))))'
}

write_structurizr_launcher() {
    mkdir -p "$HOME/.local/bin"
    printf '#!/usr/bin/env bash\nexec java -jar "$HOME/.local/share/structurizr/structurizr.war" "$@"\n' \
        > "$HOME/.local/bin/structurizr"
    chmod +x "$HOME/.local/bin/structurizr"
}

# Direct installers use this guard when they do not expose a safe version check.
smart_check() {
    local cmd=$1
    local install_path=${2:-}
    if command -v "$cmd" >/dev/null 2>&1 || { [ -n "$install_path" ] && { [ -d "$install_path" ] || [ -f "$install_path" ]; }; }; then
        echo "[-] $cmd already present. Skipping..."
        record_result skipped
        return 0
    fi
    return 1
}

# Upgrades a tool installed from an apt repository when a newer version exists. Returns 1 when the
# package is not apt-managed (installed some other way), so the caller keeps its plain skip.
apt_upgrade_present() {
    local pkg=$1 before after
    before=$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null) || return 1
    [ -n "$before" ] || return 1
    if ! sudo apt install -y --only-upgrade "$pkg" >/dev/null; then
        record_result failed "$pkg"
        echo "[!] $pkg upgrade failed"
        return 0
    fi
    after=$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || true)
    if [ "$before" = "$after" ]; then
        record_result skipped
        echo "[-] $pkg is current ($after). Skipping..."
    else
        record_result updated
        echo "[+] Updated $pkg: $before -> $after"
    fi
}

# Prefer the Windows checkout when present so WSL shares one clone with Windows setup.
detect_win_user() {
    local win_user="${WSL_WIN_USER:-}" base d
    if [ -z "$win_user" ] && command -v powershell.exe >/dev/null 2>&1; then
        win_user="$(powershell.exe -NoProfile -Command '$env:USERNAME' 2>/dev/null | tr -d '\r\n' || true)"
    fi
    if [ -z "$win_user" ] && [ -d /mnt/c/Users ]; then
        for d in /mnt/c/Users/*/; do
            base=$(basename "$d")
            case "$base" in Public|Default|"Default User"|All\ Users) continue ;; esac
            if [ -e "${d}AppData/Local/Microsoft/WindowsApps/op.exe" ] || [ -d "${d}AppData/Local/Programs/1Password" ]; then
                win_user="$base"
                break
            fi
        done
    fi
    if [ -z "$win_user" ] && [ -n "${USER:-}" ] && [ -d "/mnt/c/Users/${USER}" ]; then
        win_user="$USER"
    fi
    printf '%s' "$win_user"
}

ensure_dotfiles_repo() {
    local win_user win_dotfiles
    win_user="$(detect_win_user)"
    win_dotfiles=""
    if [ -n "$win_user" ] && [ -d "/mnt/c/Users/${win_user}/dotfiles/.git" ]; then
        win_dotfiles="/mnt/c/Users/${win_user}/dotfiles"
    fi
    if [ -n "$win_dotfiles" ]; then
        DOTFILES="$win_dotfiles"
        echo "[-] Using Windows dotfiles checkout: $DOTFILES"
        return 0
    fi
    DOTFILES="${DOTFILES:-$HOME/dotfiles}"
    if [ ! -d "$DOTFILES/.git" ]; then
        git clone https://github.com/petrademia/dotfiles.git "$DOTFILES"
    else
        git -C "$DOTFILES" pull --ff-only 2>/dev/null || true
    fi
}

echo "==> 1) System packages"
sudo apt update
APT_BASE_LOG="$(mktemp)"
sudo apt install -y \
    build-essential curl wget git zip unzip cmake pkg-config gdb ninja-build \
    jq socat rclone ripgrep fzf tmux neovim graphviz zstd p7zip-full aria2 kitty shellcheck \
    llvm clang z3 plantuml maven openjdk-21-jre-headless ca-certificates gnupg sqlite3 libsqlite3-dev \
    | tee "$APT_BASE_LOG"
if grep -q "0 newly installed" "$APT_BASE_LOG"; then record_result skipped
else record_result updated; fi
rm -f "$APT_BASE_LOG"
if dpkg -s fastfetch >/dev/null 2>&1; then
    record_result skipped
    echo "[-] fastfetch already present. Skipping..."
elif sudo apt install -y fastfetch 2>/dev/null; then
    record_result installed
else
    record_result skipped
    echo "[-] fastfetch not in apt; skipping"
fi
if dpkg -s ghostty >/dev/null 2>&1; then
    record_result skipped
    echo "[-] ghostty already present. Skipping..."
elif sudo apt install -y ghostty 2>/dev/null; then
    record_result installed
else
    record_result skipped
    echo "[-] ghostty not in apt (Ubuntu 26.04+); skipping"
fi

echo "==> 1b) Zellij (terminal multiplexer)"
ZELLIJ_VER=$(latest_github_tag zellij-org/zellij 2>/dev/null || true)
ZELLIJ_CURRENT=$(zellij --version 2>/dev/null | awk '{print $2}' || true)
if [ -z "$ZELLIJ_CURRENT" ] || { [ -n "$ZELLIJ_VER" ] && ! version_matches "$ZELLIJ_CURRENT" "$ZELLIJ_VER"; }; then
    [ -n "$ZELLIJ_VER" ] || ZELLIJ_VER="v0.44.3"
    case "$(uname -m)" in
        aarch64|arm64) ZELLIJ_ARCH="aarch64" ;;
        *) ZELLIJ_ARCH="x86_64" ;;
    esac
    ZELLIJ_URL="https://github.com/zellij-org/zellij/releases/download/${ZELLIJ_VER}/zellij-${ZELLIJ_ARCH}-unknown-linux-musl.tar.gz"
    if curl -fL "$ZELLIJ_URL" -o /tmp/zellij.tar.gz \
        && tar xzf /tmp/zellij.tar.gz -C /tmp \
        && sudo install -m 0755 /tmp/zellij /usr/local/bin/zellij; then
        if [ -n "$ZELLIJ_CURRENT" ]; then record_result updated; echo "Zellij ${ZELLIJ_VER} updated"
        else record_result installed; echo "Zellij ${ZELLIJ_VER} installed"; fi
    else
        record_result failed "Zellij"
        echo "[-] Zellij install/update failed"
    fi
    rm -f /tmp/zellij.tar.gz /tmp/zellij
else
    record_result skipped
    echo "[-] Zellij ${ZELLIJ_CURRENT} is current"
fi

echo "==> 1c) Helix (modal editor)"
HELIX_VER=$(latest_github_tag helix-editor/helix 2>/dev/null || true)
HELIX_CMD=""
command -v hx >/dev/null 2>&1 && HELIX_CMD=hx
if [ -z "$HELIX_CMD" ] && command -v helix >/dev/null 2>&1; then HELIX_CMD=helix; fi
HELIX_CURRENT=$([ -n "$HELIX_CMD" ] && "$HELIX_CMD" --version 2>/dev/null | awk '{print $2}' || true)
if [ -z "$HELIX_CURRENT" ] || { [ -n "$HELIX_VER" ] && ! version_matches "$HELIX_CURRENT" "$HELIX_VER"; }; then
    [ -n "$HELIX_VER" ] || HELIX_VER="25.07.1"
    case "$(uname -m)" in
        aarch64|arm64) HELIX_ARCH="aarch64-linux" ;;
        *) HELIX_ARCH="x86_64-linux" ;;
    esac
    HELIX_URL="https://github.com/helix-editor/helix/releases/download/${HELIX_VER}/helix-${HELIX_VER}-${HELIX_ARCH}.tar.xz"
    if curl -fL "$HELIX_URL" -o /tmp/helix.tar.xz \
        && tar xJf /tmp/helix.tar.xz -C /tmp \
        && sudo install -m 0755 "/tmp/helix-${HELIX_VER}-${HELIX_ARCH}/hx" /usr/local/bin/hx; then
        if [ -n "$HELIX_CURRENT" ]; then record_result updated; echo "Helix ${HELIX_VER} updated"
        else record_result installed; echo "Helix ${HELIX_VER} installed"; fi
    else
        record_result failed "Helix"
        echo "[-] Helix install/update failed"
    fi
    rm -rf /tmp/helix.tar.xz "/tmp/helix-${HELIX_VER}-${HELIX_ARCH}"
else
    record_result skipped
    echo "[-] Helix ${HELIX_CURRENT} is current"
fi

echo "==> 2) GitHub CLI (gh)"
if command -v gh >/dev/null 2>&1; then
    apt_upgrade_present gh || { record_result skipped; echo "[-] gh already present. Skipping..."; }
else
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        | sudo dd of=/usr/share/keyrings/githubcli-archive-keyring.gpg
    sudo chmod go+r /usr/share/keyrings/githubcli-archive-keyring.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
    if sudo apt update && sudo apt install -y gh; then record_result installed
    else record_result failed "gh"; echo "[-] gh install failed"; fi
fi

echo "==> 3) Git & directory setup"
WINDOWS_USER_PROFILE=""
if command -v powershell.exe >/dev/null 2>&1; then
    WINDOWS_USER_PROFILE=$(powershell.exe -NoProfile -Command '$env:USERPROFILE' 2>/dev/null | tr -d '\r\n' || true)
fi
GCM_ROOT=""
if [ -n "$WINDOWS_USER_PROFILE" ] && command -v wslpath >/dev/null 2>&1; then
    GCM_ROOT=$(wslpath -u "$WINDOWS_USER_PROFILE" 2>/dev/null || true)
fi
GCM_PATH=""
for candidate in \
    "$GCM_ROOT/scoop/apps/git/current/mingw64/bin/git-credential-manager.exe" \
    "$GCM_ROOT/scoop/apps/git/current/mingw64/libexec/git-core/git-credential-manager.exe" \
    "$GCM_ROOT/scoop/apps/git/current/usr/bin/git-credential-manager.exe" \
    "/mnt/c/Program Files/Git/mingw64/bin/git-credential-manager.exe" \
    "/mnt/c/Program Files/Git/mingw64/libexec/git-core/git-credential-manager.exe"; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
        GCM_PATH="$candidate"
        break
    fi
done
if [ -n "$GCM_PATH" ]; then
    if git config --global credential.helper "$GCM_PATH"; then
        echo "Using Git Credential Manager: $GCM_PATH"
    else
        echo "Warning: could not configure Git Credential Manager; leaving credential.helper unchanged" >&2
    fi
else
    echo "Warning: Git Credential Manager not found; leaving credential.helper unchanged" >&2
fi
mkdir -p "$HOME/code"

echo "==> 4) Rust & Go"
if [ -x "$HOME/.cargo/bin/rustup" ] || command -v rustup >/dev/null 2>&1; then
    . "$HOME/.cargo/env" 2>/dev/null || true
    rust_before=$(rustc --version 2>/dev/null || true)
    if rustup update stable && rustup default stable; then
        rust_after=$(rustc --version 2>/dev/null || true)
        if [ "$rust_before" = "$rust_after" ]; then
            record_result skipped
            echo "[-] Rust stable is current ($rust_after). Skipping..."
        else
            record_result updated
            echo "[+] Rust updated: $rust_before -> $rust_after"
        fi
    else
        record_result failed "Rust stable"
        echo "[!] rustup update failed"
    fi
else
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
    . "$HOME/.cargo/env" 2>/dev/null || true
    rustup default stable || echo "Warning: rustup default stable failed"
    record_result installed
fi
if ! smart_check "atlassian-cli"; then
    cargo install atlassian-cli || echo "[-] atlassian-cli install skipped"
fi

if ! smart_check "go" "/usr/bin/go"; then
    sudo add-apt-repository ppa:longsleep/golang-backports -y && sudo apt update
    if sudo apt install -y golang-go; then record_result installed
    else record_result failed "Go"; echo "[-] Go install failed"; fi
fi

echo "==> 4b) Language servers (gopls, jdtls)"
# gopls: go install fetches the latest release, so a rerun updates it. It lands in $GOPATH/bin, which the shell bridge adds to PATH.
if command -v go >/dev/null 2>&1; then
    gopls_bin="$(go env GOPATH)/bin/gopls"
    gopls_before=$(sha256sum "$gopls_bin" 2>/dev/null | awk '{ print $1 }' || true)
    if go install golang.org/x/tools/gopls@latest; then
        gopls_after=$(sha256sum "$gopls_bin" 2>/dev/null | awk '{ print $1 }' || true)
        if [ -z "$gopls_before" ]; then record_result installed
        elif [ "$gopls_before" = "$gopls_after" ]; then record_result skipped
        else record_result updated; fi
    else record_result failed "gopls"; echo "Warning: gopls install failed"; fi
else
    echo "[-] go not available; skipping gopls"
fi

# jdtls: Eclipse publishes milestone tarballs, not an apt package. It needs the Java 21 runtime from the base package list.
latest_jdtls_version() {
    curl -fsSL "https://api.github.com/repos/eclipse-jdtls/eclipse.jdt.ls/tags?per_page=100" \
        | python3 -c 'import json,sys,re
tags=[t["name"].lstrip("v") for t in json.load(sys.stdin) if re.fullmatch(r"v?\d+\.\d+\.\d+",t["name"])]
print(max(tags,key=lambda v:tuple(int(x) for x in v.split("."))))'
}
JDTLS_HOME="$HOME/.local/share/jdtls"
JDTLS_BASE="https://download.eclipse.org/jdtls/milestones"
JDTLS_LATEST=$(latest_jdtls_version 2>/dev/null || true)
JDTLS_CURRENT=$(cat "$JDTLS_HOME/.version" 2>/dev/null || true)
if [ -z "$JDTLS_LATEST" ]; then
    if [ -n "$JDTLS_CURRENT" ]; then
        echo "[-] jdtls $JDTLS_CURRENT kept (could not look up the latest version)"
        record_result skipped
    else
        echo "[!] Could not find the latest jdtls release"
        record_result failed "jdtls"
    fi
elif version_matches "$JDTLS_CURRENT" "$JDTLS_LATEST"; then
    echo "[-] jdtls $JDTLS_CURRENT is current"
    record_result skipped
else
    jdtls_tmp=$(mktemp -d)
    jdtls_file=$(curl -fsSL "$JDTLS_BASE/$JDTLS_LATEST/latest.txt" | tr -d '\r\n' || true)
    if [ -n "$jdtls_file" ] \
        && curl -fsSL "$JDTLS_BASE/$JDTLS_LATEST/$jdtls_file" -o "$jdtls_tmp/jdtls.tar.gz" \
        && curl -fsSL "$JDTLS_BASE/$JDTLS_LATEST/$jdtls_file.sha256" -o "$jdtls_tmp/jdtls.sha256" \
        && [ "$(sha256sum "$jdtls_tmp/jdtls.tar.gz" | awk '{ print $1 }')" = "$(awk '{ print $1 }' "$jdtls_tmp/jdtls.sha256")" ] \
        && rm -rf "$JDTLS_HOME.new" && mkdir -p "$JDTLS_HOME.new" \
        && tar -xzf "$jdtls_tmp/jdtls.tar.gz" -C "$JDTLS_HOME.new" \
        && echo "$JDTLS_LATEST" > "$JDTLS_HOME.new/.version" \
        && rm -rf "$JDTLS_HOME" && mv "$JDTLS_HOME.new" "$JDTLS_HOME" \
        && mkdir -p "$HOME/.local/bin" && ln -sfn "$JDTLS_HOME/bin/jdtls" "$HOME/.local/bin/jdtls"; then
        if [ -z "$JDTLS_CURRENT" ]; then
            echo "[+] Installed jdtls $JDTLS_LATEST"
            record_result installed
        else
            echo "[+] Updated jdtls: $JDTLS_CURRENT -> $JDTLS_LATEST"
            record_result updated
        fi
    else
        echo "Warning: jdtls install failed"
        record_result failed "jdtls"
    fi
    rm -rf "$jdtls_tmp" "$JDTLS_HOME.new"
fi

echo "==> 4c) fvm (Flutter Version Management)"
# Official installer (no sudo, installs to ~/fvm/bin, refuses root). Saved to a file first, not piped.
if ! smart_check "fvm" "$HOME/fvm/bin/fvm"; then
    fvm_tmp=$(mktemp -d)
    if curl -fsSL https://fvm.app/install.sh -o "$fvm_tmp/install.sh" && bash "$fvm_tmp/install.sh"; then
        echo "[+] Installed fvm"
        record_result installed
    else
        echo "Warning: fvm install failed"
        record_result failed "fvm"
    fi
    rm -rf "$fvm_tmp"
fi

echo "==> 4d) herdr (agent terminal multiplexer)"
# Official installer, saved to a file first instead of piped to sh.
if ! smart_check "herdr" "$HOME/.local/bin/herdr"; then
    herdr_tmp=$(mktemp -d)
    if curl -fsSL https://herdr.dev/install.sh -o "$herdr_tmp/install.sh" && sh "$herdr_tmp/install.sh"; then
        echo "[+] Installed herdr"
        record_result installed
    else
        echo "Warning: herdr install failed"
        record_result failed "herdr"
    fi
    rm -rf "$herdr_tmp"
fi

echo "==> 4e) ktlint and kotlin-language-server"
# Both are released as plain files by their projects (no SDKMAN candidate); both need a JDK at run time.
mkdir -p "$HOME/.local/bin"
if ! smart_check "ktlint" "$HOME/.local/bin/ktlint"; then
    ktlint_tmp=$(mktemp -d)
    if curl -fsSL https://github.com/pinterest/ktlint/releases/latest/download/ktlint -o "$ktlint_tmp/ktlint" \
        && install -m 0755 "$ktlint_tmp/ktlint" "$HOME/.local/bin/ktlint"; then
        echo "[+] Installed ktlint"
        record_result installed
    else
        echo "Warning: ktlint install failed"
        record_result failed "ktlint"
    fi
    rm -rf "$ktlint_tmp"
fi
KLS_HOME="$HOME/.local/share/kotlin-language-server"
if ! smart_check "kotlin-language-server" "$KLS_HOME"; then
    kls_tmp=$(mktemp -d)
    if curl -fsSL https://github.com/fwcd/kotlin-language-server/releases/latest/download/server.zip -o "$kls_tmp/server.zip" \
        && unzip -q "$kls_tmp/server.zip" -d "$kls_tmp/out" \
        && [ -x "$kls_tmp/out/server/bin/kotlin-language-server" ] \
        && mkdir -p "$KLS_HOME" && cp -a "$kls_tmp/out/server/." "$KLS_HOME/" \
        && ln -sfn "$KLS_HOME/bin/kotlin-language-server" "$HOME/.local/bin/kotlin-language-server"; then
        echo "[+] Installed kotlin-language-server"
        record_result installed
    else
        rm -rf "$KLS_HOME"
        echo "Warning: kotlin-language-server install failed"
        record_result failed "kotlin-language-server"
    fi
    rm -rf "$kls_tmp"
fi

echo "==> 4f) tectonic (self-contained LaTeX engine)"
# Not packaged for apt; the static musl release needs no TeX distribution.
if ! smart_check "tectonic" "$HOME/.local/bin/tectonic"; then
    case "$(uname -m)" in
        x86_64) TECTONIC_ARCH="x86_64-unknown-linux-musl" ;;
        aarch64) TECTONIC_ARCH="aarch64-unknown-linux-musl" ;;
        *) TECTONIC_ARCH="" ;;
    esac
    tectonic_tmp=$(mktemp -d)
    tectonic_url=""
    if [ -n "$TECTONIC_ARCH" ]; then
        tectonic_url=$(curl -fsSL https://api.github.com/repos/tectonic-typesetting/tectonic/releases/latest \
            | jq -r --arg a "$TECTONIC_ARCH" '[.assets[].browser_download_url | select(endswith($a + ".tar.gz"))][0] // empty' || true)
    fi
    if [ -n "$tectonic_url" ] \
        && curl -fsSL "$tectonic_url" -o "$tectonic_tmp/tectonic.tar.gz" \
        && tar -xzf "$tectonic_tmp/tectonic.tar.gz" -C "$tectonic_tmp" tectonic \
        && mkdir -p "$HOME/.local/bin" \
        && install -m 0755 "$tectonic_tmp/tectonic" "$HOME/.local/bin/tectonic"; then
        echo "[+] Installed tectonic"
        record_result installed
    else
        echo "Warning: tectonic install failed"
        record_result failed "tectonic"
    fi
    rm -rf "$tectonic_tmp"
fi

echo "==> 4g) typst (markup-based typesetting)"
# Static musl release (a .tar.xz, like helix above); one binary, no TeX distribution.
if ! smart_check "typst" "$HOME/.local/bin/typst"; then
    case "$(uname -m)" in
        x86_64) TYPST_ARCH="x86_64-unknown-linux-musl" ;;
        aarch64) TYPST_ARCH="aarch64-unknown-linux-musl" ;;
        *) TYPST_ARCH="" ;;
    esac
    typst_tmp=$(mktemp -d)
    if [ -n "$TYPST_ARCH" ] \
        && curl -fsSL "https://github.com/typst/typst/releases/latest/download/typst-${TYPST_ARCH}.tar.xz" -o "$typst_tmp/typst.tar.xz" \
        && tar -xJf "$typst_tmp/typst.tar.xz" -C "$typst_tmp" --strip-components=1 --wildcards '*/typst' \
        && mkdir -p "$HOME/.local/bin" \
        && install -m 0755 "$typst_tmp/typst" "$HOME/.local/bin/typst"; then
        echo "[+] Installed typst"
        record_result installed
    else
        echo "Warning: typst install failed"
        record_result failed "typst"
    fi
    rm -rf "$typst_tmp"
fi

echo "==> 5) fnm & uv"
if ! smart_check "fnm" "$HOME/.local/share/fnm/fnm"; then
    curl -fsSL https://fnm.vercel.app/install | bash -s -- --skip-shell
fi
export PATH="$HOME/.local/share/fnm:$PATH"
eval "$(fnm env --use-on-cd)"
fnm use --install-if-missing lts-latest
fnm default lts-latest
# Stable path for node/npm globals (copilot, codex, ...) without needing a fresh fnm multishell.
export PATH="$HOME/.local/share/fnm/aliases/default/bin:$PATH"

if ! smart_check "uv" "$HOME/.local/bin/uv"; then
    curl -LsSf https://astral.sh/uv/install.sh | sh
fi
. "$HOME/.local/bin/env" 2>/dev/null || true
uv python install 3 --default

echo "==> 6) SDKMAN!, gradle & xmake"
export sdkman_auto_answer=true
if [ -d "$HOME/.sdkman" ]; then
    record_result skipped
    echo "[-] SDKMAN! already present. Skipping..."
else
    if curl -s "https://get.sdkman.io?rcupdate=false" | bash; then
        record_result installed
    else
        echo "[-] SDKMAN! installer returned a failure; continuing with the remaining WSL setup" >&2
        record_result failed "SDKMAN!"
    fi
fi
# sdkman is not nounset-safe; keep +u around every sdk invocation.
set +u
# shellcheck disable=SC1090
[ -s "$HOME/.sdkman/bin/sdkman-init.sh" ] && . "$HOME/.sdkman/bin/sdkman-init.sh"
if [ -d "$HOME/.sdkman/candidates/gradle/current" ]; then
    record_result skipped
    echo "[-] gradle already present. Skipping..."
elif (sdk install gradle); then
    record_result installed
else
    record_result failed "gradle"
    echo "[-] gradle via sdkman install failed"
fi
for candidate in kotlin detekt; do
    if [ -d "$HOME/.sdkman/candidates/$candidate/current" ]; then
        record_result skipped
        echo "[-] $candidate already present. Skipping..."
    elif (sdk install "$candidate"); then
        record_result installed
    else
        record_result failed "$candidate"
        echo "[-] $candidate via sdkman install failed"
    fi
done
set -u
echo "    (JDK matrix: run bootstrap/java-wsl.sh)"

echo "==> Structurizr CLI"
STRUCTURIZR_VERSION=$(latest_structurizr_version 2>/dev/null || true)
STRUCTURIZR_HOME="$HOME/.local/share/structurizr"
STRUCTURIZR_WAR="$STRUCTURIZR_HOME/structurizr.war"
STRUCTURIZR_CURRENT=""
if [ -f "$STRUCTURIZR_WAR" ] && command -v java >/dev/null 2>&1; then
    STRUCTURIZR_CURRENT=$(java -jar "$STRUCTURIZR_WAR" version 2>/dev/null \
        | awk '{ for (i=1; i<NF; i++) if ($i == "structurizr:") { print $(i+1); exit } }' || true)
fi
if [ -z "$STRUCTURIZR_VERSION" ]; then
    record_result failed "Structurizr"
    echo "[-] Could not resolve the latest Structurizr release"
elif [ "$STRUCTURIZR_CURRENT" = "$STRUCTURIZR_VERSION" ]; then
    write_structurizr_launcher
    record_result skipped
    echo "[-] Structurizr $STRUCTURIZR_CURRENT is current"
else
    STRUCTURIZR_TMP="$STRUCTURIZR_HOME/structurizr.war.tmp"
    mkdir -p "$STRUCTURIZR_HOME" "$HOME/.local/bin"
    if curl -fsSL "https://download.structurizr.com/structurizr-${STRUCTURIZR_VERSION}.war" -o "$STRUCTURIZR_TMP" \
        && grep -Fq "structurizr: $STRUCTURIZR_VERSION" < <(java -jar "$STRUCTURIZR_TMP" version 2>/dev/null); then
        mv "$STRUCTURIZR_TMP" "$STRUCTURIZR_WAR"
        write_structurizr_launcher
        if [ -n "$STRUCTURIZR_CURRENT" ]; then record_result updated
        else record_result installed; fi
        echo "[+] Structurizr $STRUCTURIZR_VERSION installed"
    else
        rm -f "$STRUCTURIZR_TMP"
        record_result failed "Structurizr"
        echo "[-] Structurizr download or verification failed"
    fi
fi

if ! smart_check "xmake" "$HOME/.xmake/bin/xmake"; then
    curl -fsSL https://xmake.io/shget.text | bash
fi

echo "==> 7) Extra CLI tools (dust, ngrok)"
if ! smart_check "dust"; then
    cargo install du-dust || echo "[-] dust install skipped"
fi
if command -v ngrok >/dev/null 2>&1; then
    apt_upgrade_present ngrok || { record_result skipped; echo "[-] ngrok already present. Skipping..."; }
else
    curl -fsSL https://ngrok-agent.s3.amazonaws.com/ngrok.asc \
        | sudo tee /etc/apt/trusted.gpg.d/ngrok.asc >/dev/null
    echo "deb https://ngrok-agent.s3.amazonaws.com buster main" \
        | sudo tee /etc/apt/sources.list.d/ngrok.list >/dev/null
    if sudo apt update && sudo apt install -y ngrok; then record_result installed
    else record_result failed "ngrok"; echo "[-] ngrok install failed"; fi
fi
if command -v gcloud >/dev/null 2>&1; then
    apt_upgrade_present google-cloud-cli || { record_result skipped; echo "[-] gcloud already present. Skipping..."; }
else
    # Google's documented apt install: https://docs.cloud.google.com/sdk/docs/install-sdk
    curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg \
        | sudo gpg --dearmor --yes -o /usr/share/keyrings/cloud.google.gpg
    echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" \
        | sudo tee /etc/apt/sources.list.d/google-cloud-sdk.list >/dev/null
    if sudo apt update && sudo apt install -y google-cloud-cli; then record_result installed
    else record_result failed "gcloud"; echo "[-] gcloud install failed"; fi
fi

if ! smart_check "llama" "$HOME/.llama-app/llama"; then
    curl -fsSL https://llama.app/install.sh | sh || echo "[-] llama.cpp install skipped"
fi

echo "==> 7b) Kubernetes tools (kubectl, kind, k3d)"
ARCH=$(dpkg --print-architecture)
case "$ARCH" in
    amd64) K8S_ARCH="amd64" ;;
    arm64) K8S_ARCH="arm64" ;;
    *) K8S_ARCH="$ARCH" ;;
esac

KVER=$(curl -fsSL https://dl.k8s.io/release/stable.txt 2>/dev/null || true)
KUBECTL_CURRENT=$(kubectl version --client --output=json 2>/dev/null \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["clientVersion"]["gitVersion"])' 2>/dev/null || true)
if [ -z "$KUBECTL_CURRENT" ] || { [ -n "$KVER" ] && ! version_matches "$KUBECTL_CURRENT" "$KVER"; }; then
    [ -n "$KVER" ] || KVER="v1.34.1"
    curl -fsSLo /tmp/kubectl "https://dl.k8s.io/release/${KVER}/bin/linux/${K8S_ARCH}/kubectl" \
        && sudo install -m 0755 /tmp/kubectl /usr/local/bin/kubectl \
        && { [ -n "$KUBECTL_CURRENT" ] && record_result updated || record_result installed; } \
        || { record_result failed "kubectl"; echo "[-] kubectl install/update failed"; }
    rm -f /tmp/kubectl
else
    record_result skipped
    echo "[-] kubectl ${KUBECTL_CURRENT} is current"
fi

KIND_VER=$(latest_github_tag kubernetes-sigs/kind 2>/dev/null || true)
KIND_CURRENT=$(kind version 2>/dev/null | sed -n 's/.*kind //p' | awk '{print $1}' || true)
if [ -z "$KIND_CURRENT" ] || { [ -n "$KIND_VER" ] && ! version_matches "$KIND_CURRENT" "$KIND_VER"; }; then
    [ -n "$KIND_VER" ] || KIND_VER="v0.32.0"
    curl -fsSLo /tmp/kind "https://kind.sigs.k8s.io/dl/${KIND_VER}/kind-linux-${K8S_ARCH}" \
        && sudo install -m 0755 /tmp/kind /usr/local/bin/kind \
        && { [ -n "$KIND_CURRENT" ] && record_result updated || record_result installed; } \
        || { record_result failed "kind"; echo "[-] kind install/update failed"; }
    rm -f /tmp/kind
else
    record_result skipped
    echo "[-] kind ${KIND_CURRENT} is current"
fi

K3D_VER=$(latest_github_tag k3d-io/k3d 2>/dev/null || true)
K3D_CURRENT=$(k3d version 2>/dev/null | sed -n 's/.*k3d version //p' | awk '{print $1}' || true)
if [ -z "$K3D_CURRENT" ] || { [ -n "$K3D_VER" ] && ! version_matches "$K3D_CURRENT" "$K3D_VER"; }; then
    if curl -fsSL https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | bash; then
        [ -n "$K3D_CURRENT" ] && record_result updated || record_result installed
    else
        record_result failed "k3d"
        echo "[-] k3d install/update failed"
    fi
else
    record_result skipped
    echo "[-] k3d ${K3D_CURRENT} is current"
fi

echo "==> 8) AI layer: Claude, Codex, OpenCode, Crush, Copilot"
if ! smart_check "claude" "$HOME/.local/bin/claude"; then
    curl -fsSL https://claude.ai/install.sh | bash || echo "[-] claude install skipped"
fi

if ! smart_check "opencode" "$HOME/.opencode/bin/opencode"; then
    curl -fsSL https://opencode.ai/install | bash
fi

if command -v crush >/dev/null 2>&1; then
    apt_upgrade_present crush || { record_result skipped; echo "[-] crush already present. Skipping..."; }
else
    sudo mkdir -p /etc/apt/keyrings
    curl -fsSL https://repo.charm.sh/apt/gpg.key | sudo gpg --dearmor --yes -o /etc/apt/keyrings/charm.gpg
    echo "deb [signed-by=/etc/apt/keyrings/charm.gpg] https://repo.charm.sh/apt/ * *" \
        | sudo tee /etc/apt/sources.list.d/charm.list >/dev/null
    if sudo apt update && sudo apt install -y crush; then
        record_result installed
    else
        record_result failed "crush"
        echo "[-] crush install failed"
    fi
fi

# npm global state. Two npm calls answer every package (about 1.5 s; per package it is about 12 s for
# nine). Same approach as setup/macos.sh. Falls back to the old "command already on PATH" check when
# jq or the JSON is unusable.
npm_snapshot_ok=0
npm_globals_installed=$(npm ls --global --depth=0 --json 2>/dev/null || true)
npm_globals_outdated=$(npm outdated --global --json 2>/dev/null || true)
[ -n "$npm_globals_outdated" ] || npm_globals_outdated='{}'
if command -v jq >/dev/null 2>&1 \
    && printf '%s' "$npm_globals_installed" | jq -e 'type == "object"' >/dev/null 2>&1 \
    && printf '%s' "$npm_globals_outdated" | jq -e 'type == "object" and (has("error") | not)' >/dev/null 2>&1; then
    npm_snapshot_ok=1
fi

# Prints missing, current or outdated for one package name; unknown when the snapshot is unusable.
npm_global_state() {
    local name=$1
    [ "$npm_snapshot_ok" -eq 1 ] || { echo unknown; return; }
    if ! printf '%s' "$npm_globals_installed" | jq -e --arg p "$name" '.dependencies[$p] != null' >/dev/null 2>&1; then
        echo missing
    elif printf '%s' "$npm_globals_outdated" | jq -e --arg p "$name" 'has($p)' >/dev/null 2>&1; then
        echo outdated
    else
        echo current
    fi
}

# Installs a missing npm global and updates an outdated one.
run_npm_global() {
    local package=$1
    local cmd=$2
    local ignore_scripts=${3:-}
    local name=${package%@latest}
    local result=installed state
    state=$(npm_global_state "$name")
    if [ "$state" = unknown ]; then
        if [ -n "$cmd" ] && command -v "$cmd" >/dev/null 2>&1; then state=current; else state=missing; fi
    fi
    case "$state" in
        current)
            record_result skipped
            echo "[-] $name is current. Skipping..."
            return 0
            ;;
        outdated)
            result=updated
            echo "==> Updating npm package: $package"
            ;;
    esac
    if [ "$ignore_scripts" = "--ignore-scripts" ]; then
        if npm install -g --ignore-scripts "$package" --silent; then
            record_result "$result"
        else
            record_result failed "$package"
            echo "[-] npm install failed: $package"
        fi
    else
        if npm install -g "$package" --silent; then
            record_result "$result"
        else
            record_result failed "$package"
            echo "[-] npm install failed: $package"
        fi
    fi
}

run_npm_global @earendil-works/pi-coding-agent pi --ignore-scripts
run_npm_global reasonix reasonix
run_npm_global @deepseek-ai/dsh dsh
run_npm_global wrangler wrangler
run_npm_global firebase-tools firebase
run_npm_global openclaw@latest openclaw
run_npm_global impeccable impeccable
run_npm_global pnpm pnpm
if command -v graphify >/dev/null 2>&1; then
    record_result skipped
    echo "[-] graphify already present. Skipping..."
else
    uv tool install --upgrade graphifyy --python 3 || true
fi
uv tool install --upgrade podman-compose --python 3 || true

run_npm_global playwright playwright
if [ -d "$HOME/.cache/ms-playwright" ] && compgen -G "$HOME/.cache/ms-playwright/chromium*" >/dev/null; then
    record_result skipped
    echo "[-] Playwright Chromium already installed. Skipping..."
else
    npx playwright install chromium || true
fi

run_npm_global @github/copilot copilot
run_npm_global @openai/codex codex
# GitHub Copilot CLI is npm @github/copilot (`copilot`).
# Do not install github/gh-copilot; that retired extension collides with gh.

if ! smart_check "agy" "$HOME/.local/bin/agy"; then
    curl -fsSL https://antigravity.google/cli/install.sh | bash || echo "[-] Antigravity CLI (agy) install skipped"
fi

if ! smart_check "omp"; then
    curl -fsSL https://omp.sh/install | sh || echo "[-] Oh My Pi (omp) install skipped"
fi

if ! smart_check "goose" "$HOME/.local/bin/goose"; then
    curl -fsSL https://github.com/aaif-goose/goose/releases/download/stable/download_cli.sh |
        CONFIGURE=false bash || echo "[-] Goose CLI install skipped"
fi

echo "==> Updating Impeccable skills"
impeccable_args="--yes --scope=global --providers=claude,codex,cursor,gemini,opencode,pi --no-hooks"
# First run has nothing to update, so fall back to a fresh install.
# shellcheck disable=SC2086
npx --yes impeccable update $impeccable_args \
    || npx --yes impeccable install $impeccable_args \
    || echo "[!] Impeccable skill update failed"

echo "==> 9) Claude Code & Codex plugins (caveman, ponytail)"
# Codex marketplace clone uses SSH; ensure github.com is trusted non-interactively.
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
touch "$HOME/.ssh/known_hosts"
chmod 600 "$HOME/.ssh/known_hosts"
if ! ssh-keygen -F github.com >/dev/null 2>&1; then
    ssh-keyscan -t ed25519,rsa github.com >> "$HOME/.ssh/known_hosts" 2>/dev/null || true
fi
export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o StrictHostKeyChecking=accept-new}"

claude_plugin_present() {
    # Only installed_plugins.json counts; a leftover marketplace or cache directory is a failed install.
    grep -Fq "\"$1@" "$HOME/.claude/plugins/installed_plugins.json" 2>/dev/null
}
codex_plugin_present() {
    [ -d "$HOME/.codex/plugins/cache/$1" ] \
        || [ -d "$HOME/.codex/plugins/cache/$1/$1" ] \
        || compgen -G "$HOME/.codex/plugins/cache/$1/*" >/dev/null 2>&1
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
    record_result skipped
    echo "[-] caveman/ponytail plugins already present. Skipping..."
else
    if command -v claude >/dev/null 2>&1 && [ "$CLAUDE_PLUGINS_OK" -eq 0 ]; then
        claude plugin marketplace add https://github.com/JuliusBrussee/caveman 2>/dev/null || true
        claude plugin marketplace add https://github.com/DietrichGebert/ponytail 2>/dev/null || true
        claude plugin install caveman 2>/dev/null || echo "Note: caveman plugin install failed"
        claude plugin install ponytail 2>/dev/null || echo "Note: ponytail plugin install failed"
    elif [ "$CLAUDE_PLUGINS_OK" -eq 1 ]; then
        echo "[-] Claude caveman/ponytail already present. Skipping..."
    fi
    if command -v codex >/dev/null 2>&1 && [ "$CODEX_PLUGINS_OK" -eq 0 ]; then
        codex plugin marketplace add JuliusBrussee/caveman 2>/dev/null || true
        codex plugin marketplace add DietrichGebert/ponytail 2>/dev/null || true
        codex plugin add caveman@caveman 2>/dev/null || echo "Note: caveman Codex plugin install failed"
        codex plugin add ponytail@ponytail 2>/dev/null || echo "Note: ponytail Codex plugin install failed"
    elif [ "$CODEX_PLUGINS_OK" -eq 1 ]; then
        echo "[-] Codex caveman/ponytail already present. Skipping..."
    fi
fi

# Floorplan has its own marketplace, so it is installed apart from caveman/ponytail.
if command -v claude >/dev/null 2>&1 && ! claude_plugin_present floorplan; then
    claude plugin marketplace add haydenschmitty/floorplan 2>/dev/null || true
    claude plugin install floorplan@floorplan 2>/dev/null || echo "Note: floorplan plugin install failed"
fi
if command -v codex >/dev/null 2>&1 && ! codex_plugin_present floorplan; then
    codex plugin marketplace add haydenschmitty/floorplan 2>/dev/null || true
    codex plugin add floorplan@floorplan 2>/dev/null || echo "Note: floorplan Codex plugin install failed"
fi

if command -v claude >/dev/null 2>&1; then
    for plugin in caveman@caveman ponytail@ponytail floorplan@floorplan; do
        claude plugin update "$plugin" \
            || echo "[!] Could not update Claude plugin: $plugin"
    done
fi
if command -v codex >/dev/null 2>&1; then
    for marketplace in caveman ponytail floorplan; do
        codex plugin marketplace upgrade "$marketplace" 2>/dev/null \
            || echo "[!] Could not update Codex plugin marketplace: $marketplace"
    done
fi

echo "==> 10) Dotfiles"
ensure_dotfiles_repo
echo "==> Installing shared dotfiles"
# Always invoke via bash: the Windows checkout may have CRLF shebangs that
# Linux cannot exec directly ("required file not found").
bash "$DOTFILES/install.sh"

# A check that ran recently is skipped (12 hours by default); SETUP_FORCE=1 runs it, and
# SETUP_UPDATE_INTERVAL_HOURS changes the interval. It is only marked done when it succeeded.
throttle="$DOTFILES/scripts/update-throttle.sh"
if [ -x "$HOME/.local/bin/hermes" ] || command -v hermes >/dev/null 2>&1; then
    if hermes_age=$(bash "$throttle" due hermes); then
        hermes_rc=0
        PATH="$HOME/.local/bin:$PATH" bash "$DOTFILES/scripts/hermes-update.sh" || hermes_rc=$?
        if [ "$hermes_rc" = 0 ] || [ "$hermes_rc" = 10 ]; then bash "$throttle" mark hermes; fi
        case "$hermes_rc" in
            10) record_result updated ;;
            0|20) record_result skipped ;;
            *) record_result failed "Hermes Agent" ;;
        esac
    else
        echo "[-] Hermes Agent was checked $hermes_age. Skipping (SETUP_FORCE=1 runs it now)"
        record_result skipped
    fi
else
    curl -fsSL https://hermes-agent.nousresearch.com/install.sh |
        bash -s -- --skip-setup --skip-browser --non-interactive || echo "[-] Hermes Agent install skipped"
fi

echo "==> 12) Injecting WSL shell bridge"
WIN_USER="$(detect_win_user)"
if [ -z "$WIN_USER" ]; then
  echo "Warning: could not detect Windows username; set WSL_WIN_USER and re-run setup/wsl.sh" >&2
  WIN_USER="UNKNOWN"
fi

BLOCK=$(cat << EOF
# --- DOTFILES DEV ENV (managed by setup/wsl.sh) ---
[ -f "\$HOME/.cargo/env" ] && . "\$HOME/.cargo/env"
[ -f "\$HOME/.local/bin/env" ] && . "\$HOME/.local/bin/env"
[ -f "\$HOME/.xmake/profile" ] && . "\$HOME/.xmake/profile"
[ -s "\$HOME/.sdkman/bin/sdkman-init.sh" ] && . "\$HOME/.sdkman/bin/sdkman-init.sh"

export PATH="\$HOME/.local/share/fnm/aliases/default/bin:\$HOME/.local/share/fnm:\$HOME/.local/bin:\$HOME/.opencode/bin:\$HOME/.llama-app:\$PATH"
export GOPATH="\$HOME/go"
export PATH="\$PATH:/usr/local/go/bin:\$GOPATH/bin"

alias op='/mnt/c/Users/${WIN_USER}/AppData/Local/Microsoft/WindowsApps/op.exe'
alias ssh='ssh.exe'
alias ssh-add='ssh-add.exe'

alias cc='claude'
alias ccr='claude --resume'
alias cdc='cd ~/code'
alias gcp='g++ -std=c++17 -O2 -Wall'
alias neofetch='fastfetch'
alias vim='nvim'
alias vi='nvim'

if command -v ollama.exe >/dev/null 2>&1; then
  alias ollama='ollama.exe'
fi

if command -v podman >/dev/null 2>&1; then
  # Interactive only; PATH shims from install.sh cover Make/scripts.
  export PODMAN_COMPOSE_WARNING_LOGS=false
  alias docker='podman'
  alias docker-compose='podman-compose'
fi

get-keys() {
  export OPENROUTER_API_KEY=\$(op read "op://Private/OpenRouter/credential")
  export ANTHROPIC_API_KEY=\$(op read "op://Private/Anthropic/credential")
  export GEMINI_API_KEY=\$(op read "op://Private/Gemini/credential")
  echo "AI keys loaded."
}

java-use() {
  local spec="\${1:-}" major vendor suffix id
  case "\$spec" in
    (*-*) major="\${spec%%-*}"; vendor="\${spec#*-}" ;;
    (*) echo "Usage: java-use <version>-<temurin|zulu|corretto|liberica|microsoft>"; return 1 ;;
  esac
  case "\$vendor" in
    (temurin) suffix=tem ;;
    (zulu) suffix=zulu ;;
    (corretto) suffix=amzn ;;
    (liberica) suffix=librca ;;
    (microsoft) suffix=ms ;;
    (*) echo "Unknown vendor: \$vendor"; return 1 ;;
  esac
  id="\$(ls -1 "\$HOME/.sdkman/candidates/java" 2>/dev/null | grep -E "^\${major}[.-].*-\${suffix}\$" | sort -V | tail -1)"
  [ -z "\$id" ] && { echo "No installed JDK for \$spec (run bootstrap/java-wsl.sh)"; return 1; }
  sdk use java "\$id"
}

command -v fnm >/dev/null 2>&1 && eval "\$(fnm env --use-on-cd)"
# --- END DOTFILES DEV ENV ---
EOF
)

for RC in "$BASHRC" "$ZSHRC"; do
    [ -f "$RC" ] || touch "$RC"
    sed -i '/# --- DOTFILES DEV ENV/,/# --- END DOTFILES DEV ENV ---/d' "$RC" 2>/dev/null || true
    sed -i '/# --- MISSION READY DEV ENV/,/# --- END MISSION READY DEV ENV ---/d' "$RC" 2>/dev/null || true
    echo "$BLOCK" >> "$RC"
done

echo
if [ "$FAILED_COUNT" -eq 0 ]; then
    echo "Setup finished: WSL setup"
else
    echo "Setup finished with failures: WSL setup"
fi
echo
echo "Setup summary"
echo "  Installed: $INSTALLED_COUNT"
echo "  Updated:   $UPDATED_COUNT"
echo "  Skipped:   $SKIPPED_COUNT"
echo "  Failed:    $FAILED_COUNT"
[ -z "$FAILED_ITEMS" ] || echo "  Failed items: $FAILED_ITEMS"
echo "Reload your shell: source ~/.zshrc  (or ~/.bashrc)"
echo "Check active tool versions with: ./setup.sh --versions"
