#!/usr/bin/env bash
# claude-container egress firewall — default-deny with an allowlist.
# Modeled on Anthropic's devcontainer init-firewall.sh, but using plain iptables
# rules (no ipset: this host's kernel has CONFIG_IP_NF_IPTABLES but no ip_set).
# Run as root (the entrypoint invokes it via sudo) inside the container netns.
#
# Allows: DNS, loopback, established/related, and a curated set of domains needed
# for Claude + common toolchains (npm, GitHub, PyPI, Go proxy, crates.io, apt).
# Everything else outbound is dropped.
#
# Edit ALLOWED_DOMAINS below to open more. Re-run by restarting the container.
set -euo pipefail

ALLOWED_DOMAINS=(
  # Claude / Anthropic
  api.anthropic.com
  claude.ai
  console.anthropic.com
  statsig.anthropic.com
  # mise + on-demand toolchain downloads (the image ships no runtimes; mise fetches
  # them at runtime). GitHub is also covered by the published IP ranges below.
  mise.jdx.dev
  mise.run
  objects.githubusercontent.com       # GitHub release assets (python-build-standalone, etc.)
  release-assets.githubusercontent.com
  # npm / Node
  registry.npmjs.org
  nodejs.org
  # PyPI / uv
  pypi.org
  files.pythonhosted.org
  astral.sh
  # Go (modules + toolchain binaries)
  proxy.golang.org
  sum.golang.org
  storage.googleapis.com
  go.dev
  dl.google.com
  # Rust / crates.io
  crates.io
  static.crates.io
  index.crates.io
  # Debian apt
  deb.debian.org
  security.debian.org
)

# Extra domains required by per-project MCP servers (passed by the launcher from
# the project's .claude-container/config.json -> mcp-catalog.json "firewall" lists).
if [ -n "${CLAUDE_CONTAINER_EXTRA_DOMAINS:-}" ]; then
  for d in $CLAUDE_CONTAINER_EXTRA_DOMAINS; do ALLOWED_DOMAINS+=("$d"); done
fi

echo "  flushing rules..."
iptables -F
iptables -X 2>/dev/null || true

# Phase 1: with default-ACCEPT still in effect, allow infra and resolve domains.
iptables -A INPUT  -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT
iptables -A OUTPUT -p udp --dport 53 -j ACCEPT
iptables -A OUTPUT -p tcp --dport 53 -j ACCEPT
iptables -A INPUT  -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT

added=0
allow_ip() {  # add an ACCEPT for an IP or CIDR, de-duplicated
  local target="$1"
  iptables -C OUTPUT -d "$target" -j ACCEPT 2>/dev/null && return 0
  iptables -A OUTPUT -d "$target" -j ACCEPT && added=$((added+1))
}

# DNS on this rootless/pasta host is intermittently slow, so every lookup below
# retries across multiple resolvers before giving up. A transient timeout here
# would otherwise silently leave a legitimately-allowed domain blocked.
RESOLVERS=(1.1.1.1 8.8.8.8 9.9.9.9)

resolve_a() {  # echo A records for $1, retrying across resolvers
  local domain="$1" ips r
  for r in "${RESOLVERS[@]}"; do
    ips="$(dig +short +tries=2 +time=3 "@$r" A "$domain" 2>/dev/null | grep -E '^[0-9.]+$' || true)"
    [ -n "$ips" ] && { echo "$ips"; return 0; }
  done
  return 1
}

# GitHub publishes its IP ranges; pull and allow them (web/api/git). Retry the
# fetch a few times since this is the largest single dependency.
echo "  fetching GitHub IP ranges..."
gh_ranges=""
for attempt in 1 2 3; do
  if gh_ranges="$(curl -fsS --max-time 20 https://api.github.com/meta)"; then break; fi
  echo "  ...github fetch attempt $attempt failed, retrying" >&2
  gh_ranges=""
done
if [ -n "$gh_ranges" ]; then
  while read -r cidr; do
    [[ "$cidr" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+$ ]] && allow_ip "$cidr" || true
  done < <(echo "$gh_ranges" | jq -r '(.web + .api + .git)[]?' 2>/dev/null)
else
  echo "  WARNING: could not fetch GitHub ranges; github.com may be unreachable." >&2
fi

# Resolve each allowlisted domain to A records and allow them.
for domain in "${ALLOWED_DOMAINS[@]}"; do
  if ! ips="$(resolve_a "$domain")"; then
    echo "  WARNING: no A record for $domain (will be unreachable)" >&2
    continue
  fi
  while read -r ip; do
    [ -n "$ip" ] && allow_ip "$ip" || true
  done <<< "$ips"
done

# Phase 2: flip to default-deny. The ACCEPT rules above sit before the policy.
iptables -P INPUT   DROP
iptables -P FORWARD DROP
iptables -P OUTPUT  DROP

echo "  firewall up: $added allowed IPs/CIDRs."
