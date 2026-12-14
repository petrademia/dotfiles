#!/bin/bash
# Runs the Impeccable skills step of setup/macos.sh against stub npx and curl: update is enough when skills
# exist, a fresh machine falls through to install, and only when both fail does it try the release bundle.
set -euo pipefail
repo=${1:-$(cd "$(dirname "$0")/.." && pwd)}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$work/bin"
cat > "$work/bin/npx" <<'STUB'
#!/bin/sh
echo "npx $*" >> "$STUB_LOG"
case "$*" in
  *" update "*) exit "${STUB_UPDATE_RC:-0}" ;;
  *" install "*) exit "${STUB_INSTALL_RC:-0}" ;;
esac
STUB
cat > "$work/bin/curl" <<'STUB'
#!/bin/sh
echo "curl $*" >> "$STUB_LOG"
exit 1
STUB
chmod +x "$work/bin/npx" "$work/bin/curl"

sed -n '/^echo "==> Updating Impeccable skills"$/,/^echo "==> Updating uv tools"$/p' "$repo/setup/macos.sh" | sed '$d' > "$work/step.zsh"
grep -q 'impeccable@latest install' "$work/step.zsh" || fail "could not extract the Impeccable step"

export STUB_LOG="$work/calls.log"
run() { : > "$STUB_LOG"; PATH="$work/bin:$PATH" zsh "$work/step.zsh" >/dev/null 2>&1 || true; }
calls() { grep -c "$1" "$STUB_LOG" || true; }

STUB_UPDATE_RC=0 run
[ "$(calls ' update ')" = 1 ] && [ "$(calls ' install ')" = 0 ] && [ "$(calls '^curl')" = 0 ] || fail "existing install: expected only update"
[ "$(calls " update --yes ")" = 1 ] || fail "update must pass --yes so it never prompts"

STUB_UPDATE_RC=1 STUB_INSTALL_RC=0 run
[ "$(calls ' install ')" = 1 ] || fail "fresh machine: install was not tried after update failed"
[ "$(calls '^curl')" = 0 ] || fail "fresh machine: fell back to the release bundle although install worked"

STUB_UPDATE_RC=1 STUB_INSTALL_RC=1 run
[ "$(calls '^curl')" -ge 1 ] || fail "both failed: the release bundle fallback was not tried"
echo 'Impeccable install checks passed.'
