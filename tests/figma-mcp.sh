#!/bin/bash
# Runs add_figma_mcp from setup/macos.sh against a stub claude: it registers the Figma MCP server once per
# profile, in user scope, and leaves a profile alone that already has it.
set -euo pipefail
repo=${1:-$(cd "$(dirname "$0")/.." && pwd)}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$work/bin"
cat > "$work/bin/claude" <<'STUB'
#!/bin/sh
echo "dir=${CLAUDE_CONFIG_DIR:-default} $*" >> "$STUB_LOG"
case "$1 $2" in
  "mcp get") [ "${STUB_HAS:-0}" = 1 ] ;;
esac
STUB
chmod +x "$work/bin/claude"
sed -n '/^add_figma_mcp() {/,/^}/p' "$repo/setup/macos.sh" > "$work/fn.sh"
grep -q add_figma_mcp "$work/fn.sh" || fail "could not extract add_figma_mcp"

export STUB_LOG="$work/calls.log"
run() { : > "$STUB_LOG"; unset CLAUDE_CONFIG_DIR; PATH="$work/bin:$PATH" bash -c 'source "$1"; add_figma_mcp; add_figma_mcp /work/profile' _ "$work/fn.sh" >/dev/null 2>&1; }

STUB_HAS=0 run
[ "$(grep -c 'mcp add --scope user --transport http figma https://mcp.figma.com/mcp' "$STUB_LOG")" = 2 ] || fail "expected two adds"
grep -q '^dir=default mcp add' "$STUB_LOG" || fail "personal profile was not given the server"
grep -q '^dir=/work/profile mcp add' "$STUB_LOG" || fail "work profile was not given the server"

STUB_HAS=1 run
[ "$(grep -c 'mcp add' "$STUB_LOG")" = 0 ] || fail "an existing server must not be added again"
echo 'Figma MCP checks passed.'
