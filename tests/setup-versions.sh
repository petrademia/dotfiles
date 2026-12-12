#!/bin/bash
# `setup.sh --versions` (setup/macos.sh and setup/wsl.sh): reports tool versions without installing, exits non-zero when a
# probe fails, trims padding, and unknown options exit 2 instead of starting a full install.
set -euo pipefail
repo=${1:-$(cd "$(dirname "$0")/.." && pwd)}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$work/bin" "$work/home"
printf '#!/bin/sh\necho "  padded 1.2.3"\n' > "$work/bin/goose"
printf '#!/bin/sh\nexit 3\n' > "$work/bin/node"
chmod +x "$work/bin/goose" "$work/bin/node"

check_script() {
  local shell=$1 script=$2 out status
  command -v "$shell" >/dev/null 2>&1 || { echo "[-] $shell not installed; $script skipped"; return 0; }

  # Every entry is "label|command".
  bad=$(sed -n '/^VERSION_CHECKS=(/,/^)/p' "$repo/$script" | grep "^ *'" | grep -v -E "^ *'[^|']+\|[^|']+'$" || true)
  [ -z "$bad" ] || fail "$script has a malformed VERSION_CHECKS entry: $bad"

  # A failing probe is reported and makes the run exit non-zero.
  status=0
  out=$(HOME="$work/home" PATH="$work/bin:$PATH" "$shell" "$repo/$script" --versions 2>&1) || status=$?
  [ "$status" -ne 0 ] || fail "$script --versions exited 0 although node failed"
  printf '%s\n' "$out" | grep -q '^Versions$' || fail "$script --versions did not print the header: $out"
  printf '%s\n' "$out" | grep -E '^  Node +' | grep -q -E 'fail' || fail "$script did not report the failed node probe: $out"

  # Usage and unknown options.
  "$shell" "$repo/$script" --help | grep -q -- '--versions' || fail "$script --help does not mention --versions"
  status=0
  out=$("$shell" "$repo/$script" --bogus 2>&1) || status=$?
  [ "$status" -eq 2 ] || fail "$script --bogus exited $status, expected 2"
  printf '%s\n' "$out" | grep -q 'Unknown option: --bogus' || fail "$script --bogus did not name the option: $out"
}

check_script bash setup/wsl.sh
check_script zsh setup/macos.sh

# Padding from a tool's output is trimmed (macOS script, goose is in its list).
if command -v zsh >/dev/null 2>&1; then
  out=$(HOME="$work/home" PATH="$work/bin:$PATH" zsh "$repo/setup/macos.sh" --versions 2>&1 || true)
  printf '%s\n' "$out" | grep -q -E '^  Goose {9}padded 1\.2\.3$' || fail "goose padding not trimmed: $(printf '%s\n' "$out" | grep Goose)"
fi

echo "Setup --versions checks passed."
