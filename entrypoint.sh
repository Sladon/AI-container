#!/usr/bin/env bash
# claude-container entrypoint.
#  1. Provision toolchains on demand via mise (before any firewall lockdown, so
#     downloads aren't fighting the egress allowlist). Driven by:
#       - CLAUDE_CONTAINER_TOOLS="go node@22 python"  -> mise use -g <those>
#       - else a project mise.toml / .tool-versions    -> mise install
#     Tools land in the persistent HOME, so they survive --rm across runs.
#  2. If CLAUDE_FIREWALL=1, raise the egress allowlist firewall. Fail-closed: if
#     setup fails the container exits rather than running unprotected (so you never
#     think you're protected when you're not).
#  3. exec the requested command (claude ... or /bin/bash).
set -euo pipefail

# --- 1. on-demand toolchains -------------------------------------------------
if command -v mise >/dev/null 2>&1; then
  if [ -n "${CLAUDE_CONTAINER_TOOLS:-}" ]; then
    echo "claude-container: installing toolchains: ${CLAUDE_CONTAINER_TOOLS}" >&2
    # shellcheck disable=SC2086
    mise use -g ${CLAUDE_CONTAINER_TOOLS} \
      || echo "claude-container: WARN: 'mise use -g ${CLAUDE_CONTAINER_TOOLS}' failed" >&2
  elif [ -f mise.toml ] || [ -f .mise.toml ] || [ -f .tool-versions ]; then
    echo "claude-container: installing toolchains from project mise config..." >&2
    mise install || echo "claude-container: WARN: 'mise install' failed" >&2
  fi
fi

# --- 1b. MCP server postinstalls (e.g. Playwright's browser + system libs) ---
# Read the project's .claude-container/config.json (written by the launcher's
# setup wizard) and run each selected MCP's postinstall commands. Tools they need
# (node/uv/...) are already installed above. Browser binaries land in the
# persistent HOME; apt-installed system libs are ephemeral, so this re-runs each
# launch (fast when already satisfied).
CC_CONFIG="/workspace/.claude-container/config.json"
if [ -f "$CC_CONFIG" ] && command -v jq >/dev/null 2>&1; then
  while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    echo "claude-container: mcp postinstall: $cmd" >&2
    eval "$cmd" || echo "claude-container: WARN: postinstall failed: $cmd" >&2
  done < <(jq -r '.mcps // {} | to_entries[] | .value.postinstall[]?' "$CC_CONFIG")
fi

# --- 2. optional egress firewall --------------------------------------------
if [ "${CLAUDE_FIREWALL:-0}" = "1" ]; then
  echo "claude-container: raising egress firewall..." >&2
  if ! sudo /usr/local/bin/init-firewall.sh; then
    echo "claude-container: FIREWALL SETUP FAILED — refusing to start unprotected." >&2
    exit 1
  fi
fi

# --- 3. run the requested command -------------------------------------------
exec "$@"
