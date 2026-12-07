#!/bin/bash
# Runs the result counters and the closing summary of setup/macos.sh with simulated results: a failed
# target is named in the "Failed targets" list, and a run without failures prints no such list.
set -euo pipefail
repo=${1:-$(cd "$(dirname "$0")/.." && pwd)}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

{
  sed -n '/^INSTALLED_COUNT=0$/,/^cli_version() {$/p' "$repo/setup/macos.sh" | sed '$d'
  echo 'run_summary() {'
  sed -n '/^echo "Version-managed target summary"$/,/^echo "Restart your terminal or run:"$/p' "$repo/setup/macos.sh" | sed '$d'
  echo '}'
} > "$work/lib.zsh"
grep -q 'FAILED_TARGETS' "$work/lib.zsh" || fail "could not extract the counters and summary"

out=$(zsh -c "source '$work/lib.zsh'
TARGET_LABEL='cask alpha'; record_result failed
TARGET_LABEL='formula beta'; record_result installed
TARGET_LABEL='Node.js LTS'; record_version_result '' ''
TARGET_LABEL='uv tool gamma'; record_update_result '' '1.0'
run_summary")
for want in 'Failed:    3' '  - cask alpha' '  - Node.js LTS' '  - uv tool gamma' 'Failed targets'; do
  case "$out" in *"$want"*) ;; *) fail "summary lacks '$want': $out" ;; esac
done
case "$out" in *'formula beta'*) fail "a successful target was listed as failed: $out" ;; esac

clean=$(zsh -c "source '$work/lib.zsh'; TARGET_LABEL='cask ok'; record_result installed; run_summary")
case "$clean" in *'Failed targets'*) fail "a clean run printed a failed list: $clean" ;; esac
case "$clean" in *'Failed:    0'*) ;; *) fail "clean summary wrong: $clean" ;; esac

unnamed=$(zsh -c "source '$work/lib.zsh'; TARGET_LABEL=''; record_result failed; run_summary")
case "$unnamed" in *'unnamed target'*) ;; *) fail "an unlabelled failure was not listed: $unnamed" ;; esac
echo 'Failed target list checks passed.'
