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

# --- 1a. persistent apt cache -----------------------------------------------
# The container rootfs is ephemeral (--rm): anything apt installs into system
# paths — the browser system libs Playwright's postinstall pulls in (~95MB), or
# an ad-hoc `sudo apt-get install ...` mid-session — is discarded on exit and
# re-downloaded next launch. Redirect apt's package-archive and index caches
# into the persistent HOME so those downloads happen ONCE; only the (fast) dpkg
# unpack re-runs each launch. Sandbox::User=root lets apt (invoked via sudo)
# write the HOME-owned cache dirs without "_apt" permission warnings.
if command -v apt-get >/dev/null 2>&1; then
  apt_cache="$HOME/.cache/apt"
  mkdir -p "$apt_cache/archives/partial" "$apt_cache/lists/partial" 2>/dev/null || true
  sudo tee /etc/apt/apt.conf.d/01claude-container-cache >/dev/null <<EOF || echo "claude-container: WARN: could not set up persistent apt cache" >&2
Dir::Cache::archives "$apt_cache/archives";
Dir::State::lists "$apt_cache/lists";
APT::Sandbox::User "root";
EOF
fi

# --- 1b. MCP server postinstalls (e.g. Playwright's browser + system libs) ---
# Read the project's .claude-container/config.json (written by the launcher's
# setup wizard) and run each selected MCP's postinstall commands. Tools they need
# (node/uv/...) are already installed above. Browser binaries land in the
# persistent HOME (so they install ONCE and the command no-ops thereafter); the
# apt-installed system libs are ephemeral so this re-runs each launch, but their
# downloads are cached in HOME by step 1a above — so only the dpkg unpack repeats,
# not the download.
#
# Run each command QUIETLY: capture its output and surface it only on failure.
# That swallows the noise these commands emit on every launch — Playwright's
# "install deps first" warning box and apt/dpkg/debconf unpack spew — while still
# showing the full log if something actually breaks. DEBIAN_FRONTEND keeps any
# apt invoked here (e.g. `playwright install-deps`) from groping for a dialog TTY.
CC_CONFIG="/workspace/.claude-container/config.json"
if [ -f "$CC_CONFIG" ] && command -v jq >/dev/null 2>&1; then
  export DEBIAN_FRONTEND=noninteractive
  pi_log="$(mktemp)"
  while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    printf 'claude-container: mcp postinstall: %s ... ' "$cmd" >&2
    if eval "$cmd" >"$pi_log" 2>&1; then
      echo "ok" >&2
    else
      echo "FAILED" >&2
      sed 's/^/  | /' "$pi_log" >&2
      echo "claude-container: WARN: postinstall failed: $cmd" >&2
    fi
  done < <(jq -r '.mcps // {} | to_entries[] | .value.postinstall[]?' "$CC_CONFIG")
  rm -f "$pi_log"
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
