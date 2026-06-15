# claude-container image — slim base, toolchains installed on demand via mise.
#
# Lightweight Debian base matching the host (trixie/glibc) so the host's native
# claude binary — bind-mounted at runtime by the launcher — runs unmodified.
# We deliberately do NOT bake claude, nor any language runtime, into the image.
# Instead we bake only the `mise` binary; Go/Node/Python/etc. are fetched on
# demand (`mise use -g ...` / `dev ...`) into the persistent HOME, so the image
# stays small and installed tools survive `--rm` across runs.
FROM debian:trixie-slim

# Minimal runtime:
#  - what claude shells out to during normal work (git, ripgrep, fd-find, jq, less)
#  - what mise needs to fetch + extract toolchains (ca-certificates, curl, xz-utils, unzip)
#  - make: tiny, and most projects' build entrypoint (gcc/cgo stays out — install
#          on demand with `sudo apt-get install build-essential` when a build needs it)
#  - sudo: passwordless, so claude can apt-get more toolchains mid-session (see user below)
#  - iptables/dnsutils: used by the optional egress firewall
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        ripgrep \
        fd-find \
        less \
        procps \
        jq \
        unzip \
        xz-utils \
        make \
        sudo \
        iptables \
        dnsutils \
        libatomic1 \
    && rm -rf /var/lib/apt/lists/*

# libatomic1 (above): prebuilt toolchains mise downloads link against a few common
# shared libs the ultra-slim base omits — Node's binary needs libatomic.so.1. It's
# tiny (~30KB). If another mise tool reports a missing lib, add it here (or, ad hoc,
# `sudo apt-get install <lib>` inside the container).

# Real user matching the host (uid 1000 / gid 100 = "users"), so --userns=keep-id
# lands us on a named account with a home dir and a sudoers entry. Passwordless
# sudo gives claude free rein to apt-get install / configure toolchains as it
# works. Inside rootless podman's user namespace, sudo->root can write the
# container fs and run apt; those installs are ephemeral (--rm), while anything
# written under $HOME (mise tools, rustup, pip --user, npm -g) persists via the
# mounted HOME.
RUN useradd --uid 1000 --gid 100 --home-dir /home/claude --shell /bin/bash claude \
    && echo 'claude ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/claude \
    && chmod 0440 /etc/sudoers.d/claude

# --- mise: on-demand, persistent toolchains -------------------------------------
# Bake ONLY the mise binary (a single static binary, tens of MB). The toolchains
# it installs live under $MISE_DATA_DIR (inside the mounted HOME), so they are NOT
# in the image and DO persist across runs. Pin with --build-arg MISE_VERSION=vX.Y.Z.
ARG MISE_VERSION=
RUN curl -fsSL https://mise.run | \
        MISE_INSTALL_PATH=/usr/local/bin/mise MISE_VERSION="${MISE_VERSION}" sh \
    && /usr/local/bin/mise --version

# Put mise's (per-user, persistent) shim + bin dirs FIRST on PATH for every process
# — including claude and the non-login shells it spawns — so a tool installed via
# mise becomes callable immediately, with no shell-init sourcing required. These
# dirs live under the mounted HOME, so they are populated at runtime and persist.
ENV MISE_DATA_DIR=/home/claude/.local/share/mise \
    MISE_YES=1 \
    MISE_TRUSTED_CONFIG_PATHS=/workspace \
    PATH=/home/claude/.local/share/mise/shims:/home/claude/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# Login shells re-run /etc/profile and reset PATH, dropping the ENV above. Re-prepend
# mise's shim + user bin dirs for login shells too, so tools are on PATH in every
# shell flavor (login, interactive, and the non-login `bash -c` claude usually uses).
RUN printf '%s\n' \
      '# mise: keep shims on PATH for login shells (/etc/profile resets PATH)' \
      'case ":$PATH:" in' \
      '  *":$HOME/.local/share/mise/shims:"*) ;;' \
      '  *) export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH" ;;' \
      'esac' \
      > /etc/profile.d/mise.sh

# Mount points created up front so rootless bind mounts land cleanly.
RUN mkdir -p /home/claude/.claude /home/claude/.local/share/mise/shims /workspace \
    && chown -R 1000:100 /home/claude \
    && chmod 0777 /workspace

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY init-firewall.sh /usr/local/bin/init-firewall.sh
COPY dev /usr/local/bin/dev
RUN chmod 0755 /usr/local/bin/entrypoint.sh /usr/local/bin/init-firewall.sh /usr/local/bin/dev

USER claude
WORKDIR /workspace
ENV HOME=/home/claude
# The claude binary is bind-mounted from the host (read-only) at runtime, so the container
# must never try to update or reinstall it. Without this, Claude's install-health check
# clones a ~250MB copy of itself into HOME and warns about a "missing or broken" install.
# (The launcher also sets this via -e for already-built images; here it's the image default.)
ENV DISABLE_UPDATES=1

# entrypoint optionally provisions toolchains (CLAUDE_CONTAINER_TOOLS / project
# mise config) and raises the egress firewall (CLAUDE_FIREWALL=1), then execs
# whatever command the launcher passed (claude ... or /bin/bash).
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
