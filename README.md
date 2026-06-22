# claude-container

Run **Claude Code** inside a fresh, isolated, rootless **podman** container — pointed
at whatever project directory you're standing in — and automatically snapshot that
project's initial state to a sibling backup before anything runs.

The container gets the host's *live* `claude` binary (bind-mounted, so it always
tracks your installed version — no 239 MB baked into the image), a persistent HOME
for Claude's state, and your subscription credentials. The image itself is **slim** —
it ships no language runtimes. Instead it bakes in [**mise**](https://mise.jdx.dev),
so you install Go/Node/Python/etc. **on demand** (`--tools "go node"`, `dev add go`,
or a project `mise.toml`); those toolchains land in the persistent HOME and **survive
across runs**. Passwordless `sudo` is there too, so Claude can `apt-get` anything else
it needs mid-session.

## Why

- **Isolation.** Claude operates inside a container, not directly on your host. Only
  the current directory is mounted in (at `/workspace`); the rest of your machine is
  out of reach.
- **A safety net.** Every launch first writes a **hard copy of the project's initial
  state** to `../<name>-backup`, so if a session goes sideways you have the
  pre-session tree to diff against or restore from.
- **Optional egress firewall.** `--firewall` locks outbound network to an allowlist
  (Anthropic, npm, GitHub, PyPI, Go, crates.io, apt).
- **Subscription billing, not API key.** The host OAuth token is reused and
  `ANTHROPIC_API_KEY` is stripped from the container env so billing never silently
  flips to pay-per-token.
- **Safe auto mode by default.** Claude boots in its classifier-driven `auto`
  permission mode: safe work (reads, edits/builds/tests in `/workspace`, installing
  already-declared deps) runs unattended, questionable actions (force-push, prod
  deploys, `curl | bash`) still prompt, and data exfiltration is hard-denied — the
  *safe* auto mode, not `--dangerously-skip-permissions`.

## Requirements

- Rootless **podman** (tested with 5.4.2)
- **Claude Code** installed on the host and on your `PATH` (or at
  `~/.local/bin/claude`), and logged in (`~/.claude/.credentials.json` present —
  run `claude` once on the host first). The launcher auto-detects the binary;
  override with `CLAUDE_CONTAINER_CLAUDE` if it lives somewhere unusual.
- **git** (used to honor `.gitignore` when making the backup)
- A glibc base matching the host (the image is `debian:trixie-slim`)

## Install

Clone (or copy) this repo **anywhere you like** — the launcher resolves its own
directory through the symlink, so the location doesn't matter. `~/claude-container`,
`~/Code/claude-container`, wherever:

```sh
git clone <this repo>             # clones into ./claude-container (or copy it anywhere)
cd claude-container               # ...or wherever you put it
./build.sh                        # build the image (also auto-builds on first run)

# Symlink the launcher onto your PATH, pointing at your clone. Use an ABSOLUTE
# path — from inside the clone, "$PWD/claude-container" expands to it for you:
ln -s "$PWD/claude-container" ~/.local/bin/claude-container
```

Make sure `~/.local/bin` is on your `PATH` (e.g. `which claude-container` resolves).
That's the only thing tying the launcher to a location; everything else (the image,
the persistent `home/`, the MCP catalog) is found relative to the script itself.

> The first run builds the image automatically if it doesn't exist. On low-memory
> hosts, prefer `./build.sh` (or `--rebuild`) when nothing else heavy is running —
> the apt/toolchain layers are the memory-hungry part. Runtime use is light.

## Usage

Run it from inside the project you want to work on:

```sh
cd ~/code/my-project
claude-container                      # run claude on this dir, in a container
claude-container "fix the failing test"   # pass args straight through to claude
```

| Command | What it does |
|---|---|
| `claude-container [claude args…]` | Run claude inside a container on the current dir |
| `claude-container --shell` | Drop into a bash shell in the container instead |
| `claude-container --firewall […]` | Raise the egress allowlist firewall first |
| `claude-container -p 5173:5173 […]` | Publish a port to the host (repeatable; web dev). A bare `5173` maps to host port `5173` |
| `claude-container --network NAME […]` | Join a shared network (created on first use) so 2+ containers reach each other by name |
| `claude-container --tools "go node"` | Install toolchains (via mise) before launch |
| `claude-container --setup` | (Re)run the per-project setup wizard (ports, tools, MCPs, skills, memories) |
| `claude-container --promote` | Copy this project's own skills/memories up into the global pool |
| `claude-container --usb` | Detect attached USB devices and pick which to pass through from a checklist |
| `claude-container --usb /dev/ttyUSB0` | Pass a specific USB/serial device through (repeatable; e.g. ESP32) |
| `claude-container --rebuild` | (Re)build the image, then run |
| `claude-container --no-backup` | Skip the pre-run project backup |
| `claude-container --account-dir DIR` | Live-share a specific account's credentials (default `~/.claude`) |
| `claude-container --help` | Show usage |

Anything not recognized as one of the flags above is passed through verbatim to
`claude`.

## Toolchains (on demand, via mise)

The image is deliberately slim and ships **no language runtimes**. It bakes in only
the [`mise`](https://mise.jdx.dev) binary; you provision toolchains when you need
them, and they persist in the container HOME (so it's a one-time download, not a
per-session one). Four ways, pick whichever fits:

```sh
# 1) The setup wizard's "Toolchains" checkbox menu (curated: python, node, go,
#    platformio, rust, bun, deno, java, ruby, zig, uv). Saved to the project config.

# 2) Up front, from the launcher:
claude-container --tools "go node python"        # installs before claude starts

# 3) Inside the container (shell or via Claude) — the `dev` helper wraps mise:
dev                     # auto-detect from go.mod / package.json / pyproject.toml …
dev add go node@22      # install specific tools (pin versions if you like)
dev ls                  # what's installed
mise use -g pnpm uv     # or call mise directly

# 4) Per project: commit a mise.toml or .tool-versions; it's installed on launch.
```

**PlatformIO** (embedded/IoT — ESP32, Arduino, …) is a Python CLI, not a mise
"core" runtime, so picking it installs `uv` + `pipx:platformio`; the `pio` CLI then
lands on `PATH` like any other tool. Pair it with a USB device to flash and monitor a
board from inside the container — either name the node directly (`--usb /dev/ttyACM0`)
or just run `--usb` with no argument to detect what's plugged in and tick the board
off a checklist.

### Picking a USB device off a checklist

Don't remember whether your board enumerated as `ttyUSB0`, `ttyACM0`, or something
else? Run `claude-container --usb` (no node) and it scans the host for USB devices and
shows a checkbox list — ↑/↓ to move, **SPACE** to toggle, **ENTER** to confirm:

```
  USB devices to attach — SPACE toggle · ↑/↓ move · a all · ENTER ok · q cancel
> [x] /dev/ttyUSB0           serial · usb-Silicon_Labs_CP2102_USB_to_UART-if00-port0
  [ ] /dev/bus/usb/003/009   usb · 18d1:4eeb Espressif USB JTAG/serial debug unit
  [ ] /dev/bus/usb/005/002   usb · 2b89:0043 UGREEN Mouse
```

Everything you tick is passed through with `--device`. Two kinds of node show up:

- **`serial ·`** — `/dev/ttyUSB*` / `/dev/ttyACM*` ports (named from `/dev/serial/by-id`
  or udev when available). This is what `esptool`/`pio` open to flash and monitor.
- **`usb ·`** — the raw `/dev/bus/usb/BBB/DDD` node for everything `lsusb` reports
  (hubs are skipped). Use these for libusb-based tools (JTAG probes, DFU, openocd).

The list is built fresh on each launch (USB nodes are ephemeral, so nothing is saved to
the per-project config), and it falls back to a numbered prompt on a non-interactive
terminal. `lsusb`/`udevadm` are used when present but optional.

Installed tools are on `PATH` for Claude and everything it runs. Need a C compiler
for cgo/native addons? `sudo apt-get install build-essential` inside (ephemeral).

> Under `--firewall`, mise's download domains are in the allowlist
> (`init-firewall.sh`); a tool that fetches from somewhere else may need a domain
> added there.

## Per-project setup & MCP servers

The **first interactive run** in a project (or `claude-container --setup` anytime)
runs a small wizard that asks for **ports**, a shared **network**, **toolchains**,
**MCP servers**, **skills**, and **memories**, and saves them — so later runs just
apply your choices, no prompts. The **network** is a single-select list (existing
networks, *isolated*, or *type a new name*): `↑`/`↓` to move, `ENTER` to select.
The **toolchains**, **MCP**, **skill**, and **memory** lists are **interactive
checkboxes**: `↑`/`↓` to move, `SPACE` to toggle, `a` for all, `ENTER` to confirm
(`q`/`ESC` cancels). On a terminal that can't do that it falls back to typing
numbers. Every checkbox list **defaults to nothing selected**; a language detected
in the project (e.g. `platformio.ini` → PlatformIO, `go.mod` → Go) is flagged with
`*` as a hint but still starts unchecked.

```
── claude-container setup · dtpm-live-data ──────────────
  Publish ports — 5173 or host:container (space-separated) [none]: 5173
  Toolchains to install via mise (installed into the persistent HOME):
  Toolchains (mise) — SPACE toggle · ↑/↓ move · a all · ENTER ok · q cancel
  > [ ]  python      Python — CPython + pip
    [ ]  node        Node.js — JS/TS runtime + npm
    [ ]  go          Go — compiler + toolchain
    [x] *platformio  PlatformIO — embedded/IoT (ESP32, Arduino); installs the pio CLI
    [ ]  rust        Rust — rustc + cargo
  Shared network (containers on the same one reach each other by name):
  Shared network — ↑/↓ move · ENTER select · q cancel
    isolated — no shared network (default)
  > join "claudenet"
    ＋ create / join a new network by name…
  MCP servers — SPACE toggle · ↑/↓ move · a all · ENTER ok · q cancel
  > [x] context7             Up-to-date docs for libraries & frameworks
    [x] playwright           Drive a real Chromium browser
    [ ] sequential-thinking  Structured step-by-step reasoning
    [ ] filesystem           Read/write files under /workspace
    [ ] fetch                Fetch a URL as markdown
    [ ] github               GitHub repos/issues/PRs (asks for a token)
    [ ] exa                  AI web search + code/company research (API key)
    [ ] brave-search         Brave web/news/image/video search (API key)
    [ ] memory               Persistent knowledge-graph memory
    [ ] git                  Read/search/manipulate the project's Git repo
    [ ] time                 Current time & timezone conversion
    [ ] postgres             Query Postgres, explain plans, health (DB URL)
  Skills — SPACE toggle · ↑/↓ move · a all · ENTER ok · q cancel
  > [x] hello                Minimal example skill
  Memories — SPACE toggle · ↑/↓ move · a all · ENTER ok · q cancel
    [ ] sample               Example memory
  saved → .claude-container/config.json
```

Everything is written **inside the project**, git-ignored, so each project's setup
is **its own** and is never shared with the host or other projects:

```
<project>/.claude-container/
    config.json   # ports, network, tools, resolved MCP specs (+ tokens), enabled skills/memories
    mcp.json      # passed to claude as --mcp-config (the servers you picked)
    skills/       # project-owned skill folders (bind-mounted to ~/.claude/skills)
    memory/       # project-owned memories + MEMORY.md (Claude's memory for /workspace)
    .gitignore    # '*' — keeps the whole dir (incl. secrets) out of git
```

### Connecting two containers (front ↔ back)

By default each container is **network-isolated** (rootless podman's `pasta` mode) — it
can reach the host and the internet, but **not other containers**. To let a frontend and
a backend talk, put them on a **shared network**:

```sh
# backend project (serves on 4001)
cd ~/code/backend  && claude-container --network webapp -p 4001:4001
# frontend project (serves on 5173) — same network
cd ~/code/frontend && claude-container --network webapp -p 5173:5173
```

`--network webapp` **creates** the network on first use and **joins** it after that. Each
container is tagged with a DNS alias derived from its **project folder name**, so peers
reach it by name:

- From the **frontend container**, the backend is `http://backend:4001` (SSR, API proxy,
  server-side fetch). The alias is the backend's folder name, lowercased.
- In the **browser** (which runs on your host, not in a container), keep using
  `http://localhost:5173` / `http://localhost:4001` — the published ports. A Vite dev
  proxy bridges the two: point its `target` at `http://backend:4001`.

Two rules carry over from port publishing: the server must bind **`0.0.0.0`** (not
`127.0.0.1`) to be reachable, and you still `-p` each port you want on the host.

> Don't need named containers? A one-off call from inside a container to a host-published
> port also works via `http://host.containers.internal:<host-port>` — no shared network
> required, but you lose name-based addressing.

### Skills (from the global pool)

`skills/` next to the launcher is a **global pool** of [Claude Code skills](https://docs.claude.com/en/docs/claude-code/skills)
(each a `<name>/SKILL.md` folder — see `skills/README.md`). The wizard offers them; a
picked skill is copied into the project's `.claude-container/skills/`, which is
bind-mounted to `~/.claude/skills` inside the container so Claude discovers it. Add to
the pool by dropping folders in `skills/`, or by **promoting** a project's skills (below).

### Memories (owned by the project)

Inside a container, Claude's file-based memory lives in the project's
`.claude-container/memory/`, bind-mounted to `~/.claude/projects/-workspace/memory/`.
That makes memories **owned by the project**: anything Claude writes is generated *inside*
the project and persists with it — and because each project mounts its **own** memory
dir, memories never leak across projects (which they otherwise would, since every project
mounts at `/workspace` and shares one container HOME). `memories/` next to the launcher
is the **global pool** the wizard seeds new projects from.

### Promoting to the global pool

A skill or memory generated inside a project stays private to it until you promote it:

```sh
cd ~/code/my-project
claude-container --promote     # pick which project skills/memories to copy into the pool
```

Promoted items land in `skills/`/`memories/` next to the launcher, so every future
`--setup` offers them. Re-running `--setup` on an **existing** project lists pool items,
marking ones already present with `*`, so newly-promoted skills/memories show up as the
unmarked ones you can pull in.

### The MCP catalog

`mcp-catalog.json` (next to the launcher) lists the installable MCP servers. Each
entry says how to run it and what it needs — **edit it to add your own**:

```jsonc
"context7": {
  "description": "Up-to-date docs for libraries & frameworks",
  "transport": "stdio",
  "command": "npx", "args": ["-y", "@upstash/context7-mcp"],
  "tools": ["node"],            // mise toolchains it needs (auto-installed)
  "env": {},                    // secret/config vars -> prompted in the wizard
  "firewall": ["mcp.context7.com"],  // extra --firewall allowlist domains
  "postinstall": []             // shell run in-container before launch (e.g. a browser)
}
```

How the pieces connect on launch: the toolchains an MCP needs are installed via
mise, any `postinstall` runs inside the container (e.g. Playwright's
`install --with-deps chromium`), the picked servers are handed to Claude with
`--mcp-config .claude-container/mcp.json`, and under `--firewall` the catalog's
`firewall` domains are added to the allowlist.

### Isolation (what the container can and can't see)

- The host's `~/.claude` is **never mounted** — only your `.credentials.json` (that one
  file) is **bind-mounted live**, so the token stays in sync both ways and nothing else
  of `~/.claude` is shared. Host MCPs/settings never enter the container, and the
  container's MCPs never appear on the host. **Your host Claude stays clean.**
- MCPs you pick are **per-project** (they live in that project's `.mcp.json`/config),
  so project A's servers don't show up in project B.
- **Skills and memories are per-project too.** Each project bind-mounts its *own*
  `.claude-container/{skills,memory}/`, so project A's skills/memories never appear in
  project B — even though all projects share one container HOME. Sharing happens only
  when you explicitly `--promote` into the global pool.
- The container can edit **only the project you launched in** (`/workspace`) and its
  own HOME — the rest of your host filesystem is invisible to it.

## The automatic backup

Before the container starts, `claude-container` makes a **hard copy of the project's
current state** so you always have its pre-session form to fall back on.

- **Where:** the same parent directory, named `<project-name>-backup`. Running in
  `/home/you/code/app` creates `/home/you/code/app-backup`.
- **Replace, don't accumulate:** an existing backup is deleted and rewritten on each
  run, so the backup always reflects the state *at the start of the latest session*.
- **Honors `.gitignore`:** files git would ignore (via `.gitignore`, nested ignore
  files, your global excludes, and `.git/info/exclude`) are skipped — the backup
  mirrors what git tracks, not build artifacts, `node_modules`, secrets, etc.
  - In a **git repo**, the file list comes from
    `git ls-files --cached --others --exclude-standard`.
  - In a **non-git directory** that still has a `.gitignore`, a throwaway git index
    is used to apply the same rules — **your source tree is never modified** (no
    `.git` is created in it).
- **Disable it:** pass `--no-backup` or set `CLAUDE_CONTAINER_NO_BACKUP=1`.

> Note: the backup is a sibling of your project. Make sure the parent directory is
> writable and has room for a second copy of the (non-ignored) tree.

## Configuration (environment variables)

| Variable | Default | Purpose |
|---|---|---|
| `CLAUDE_CONTAINER_IMAGE` | `claude-container:latest` | Image tag to run/build |
| `CLAUDE_CONTAINER_CLAUDE` | _(auto-detected)_ | Explicit path to the host `claude` binary (else searches `~/.local/bin/claude` then `PATH`) |
| `CLAUDE_CONTAINER_DIR` | _(the launcher's own dir)_ | Project dir (image + state live here); defaults to wherever the `claude-container` script lives |
| `CLAUDE_CONTAINER_DNS` | `1.1.1.1 8.8.8.8` | Routable resolvers (host's are link-local) |
| `CLAUDE_CONTAINER_TOOLS` | _(none)_ | Toolchains to `mise use -g` on launch (same as `--tools`) |
| `CLAUDE_CONTAINER_NO_BACKUP` | `0` | Set `1` to skip the pre-run backup |
| `CLAUDE_CONTAINER_BACKUP_SUFFIX` | `-backup` | Suffix for the sibling backup dir |
| `CLAUDE_CONTAINER_NO_LABEL_DISABLE` | `0` | Set `1` to keep SELinux confinement (don't add `--security-opt label=disable`) |
| `CLAUDE_CONTAINER_PERMISSION_MODE` | `auto` | Permission mode Claude launches in (`auto`/`default`/`plan`/`acceptEdits`/`bypassPermissions`); set empty to opt out. A `--permission-mode` you pass yourself wins |
| `CLAUDE_CONTAINER_MEMORY_KEY` | `-workspace` | Container path key for Claude's `/workspace` memory dir (override if Claude's memory-path scheme changes) |

## How it works

- **Live binary, not baked in.** The launcher locates the host `claude` each run
  (override → `~/.local/bin/claude` → `PATH`), resolves it through symlinks with
  `readlink -f`, and bind-mounts that ELF binary read-only into `debian:trixie-slim`,
  so the container always runs your current Claude version and the image stays small.
  The container runs with `DISABLE_UPDATES=1` and points `~/.local/bin/claude` at the
  mount, so Claude never tries to self-update or "repair" its install (which would clone
  a ~250 MB copy of itself into the HOME and print a *"claude command … missing or
  broken"* warning) — it just runs the bind-mounted binary.
- **Boots straight in (no first-run prompts).** On launch the container's `.claude.json`
  is pre-seeded so Claude skips its first-run **onboarding wizard**
  (`hasCompletedOnboarding`) and the **"Do you trust the files in /workspace?"** prompt
  (`projects["/workspace"].hasTrustDialogAccepted`) — you deliberately launched the
  sandbox on this dir, so it's trusted. Existing `.claude.json` keys are preserved.
- **Workspace.** Your current directory is mounted at `/workspace` (the workdir).
  `--userns=keep-id` keeps files you create owned by your host user.
- **Persistent HOME.** The `home/` directory next to the launcher is mounted as the container's HOME so
  Claude's state — and every mise-installed toolchain — survives across runs.
- **Toolchains on demand.** The image bakes in only the `mise` binary; no language
  runtimes. Tools are installed at runtime (`--tools`, `dev`, or a project mise config)
  into the persistent HOME, and mise's shim dir is on `PATH` for every process, so the
  image stays small and a tool is a one-time download. See **Toolchains** above.
- **Credentials (live-shared, one token).** The chosen account's
  `~/.claude/.credentials.json` — *only that one file* — is **bind-mounted live** into the
  container. Host and container therefore share a single token file: whoever refreshes it,
  the other immediately sees the new token. No copy, no stale refresh token, no re-seed
  step. Nothing else of `~/.claude` (MCPs, settings, projects, history) is shared.
  - *Caveat:* the container always **reads** the host's current token, so it picks up host
    refreshes for free. A refresh **initiated inside** the container persists back to the
    host only if Claude rewrites the file in place; a temp-file+`rename()` refresh can't
    write over a single-file bind mount (`EBUSY`). This is rarely hit (the host token is
    valid for hours); if a container session ever can't persist a refresh, just relaunch —
    it re-reads the host's fresh token.
- **Picking the account (`--account-dir`).** Defaults to `~/.claude`. To run a container on
  a *different* account, keep that account in its own config dir on the host and point the
  launcher at it:
  ```sh
  CLAUDE_CONFIG_DIR=~/.claude-work claude        # log the work account in once, on the host
  claude-container --account-dir ~/.claude-work  # this container live-shares the work token
  ```
  Each account's host sessions and its containers then share that one account's token live.
  `CLAUDE_CONTAINER_ACCOUNT_DIR` sets the default if you prefer an env var. (This replaces
  the old hard-copy / independent-account / `--follow-host` model: account selection is now
  just "which dir," and a host `claude-swap`/`cswap` on `~/.claude` is reflected live.)
- **No API-key leak.** `ANTHROPIC_API_KEY` is unset before launch so you stay on the
  subscription.
- **Safe auto mode (default).** Claude is launched with `--permission-mode auto`, its
  classifier-driven "safe auto" mode: it auto-approves actions the classifier deems
  safe (reads, edits/builds/tests within `/workspace`, installing deps already declared
  in the project's manifests), still **prompts** on questionable ones (force-push,
  pushing to the default branch, production deploys, `curl | bash`, irreversible local
  deletes), and **hard-denies** data exfiltration. This is deliberately *not*
  `--dangerously-skip-permissions`/`bypassPermissions` (which approves everything
  blindly) — the container's isolation, per-run backup, and optional `--firewall` are
  the outer guardrails; auto mode is the inner one. Override the mode with
  `CLAUDE_CONTAINER_PERMISSION_MODE` (e.g. `default`, `plan`, or empty to opt out), or
  just pass your own `--permission-mode …` (or `--dangerously-skip-permissions`) — an
  explicit choice always wins. You can still switch modes mid-session with `Shift+Tab`.
- **Firewall (opt-in).** `--firewall` runs `init-firewall.sh` inside the container
  (needs `NET_ADMIN`/`NET_RAW`): a default-deny iptables allowlist resolved from a
  curated domain list plus GitHub's published IP ranges. Fail-closed — the container
  refuses to start if firewall setup fails.

## Files

| File | Role |
|---|---|
| `claude-container` | The launcher (symlink this into your `PATH`) |
| `Containerfile` | Image definition (slim `debian:trixie-slim` + `mise` + `claude` user) |
| `build.sh` | Builds the image |
| `entrypoint.sh` | Provisions toolchains, optionally raises the firewall, then execs the command |
| `init-firewall.sh` | Default-deny egress allowlist (plain iptables) |
| `dev` | In-container helper to install toolchains on demand (wraps `mise`) |
| `mcp-catalog.json` | Catalog of installable MCP servers offered by the setup wizard |
| `skills/` | Global skills pool offered by the wizard (one `<name>/SKILL.md` folder each) |
| `memories/` | Global memories pool the wizard seeds projects from (one `<name>.md` each) |
| `home/` | Persistent container HOME (Claude state + credentials + mise toolchains) |
| `PROGRESS.md` | Build/design notes and environment details |

## Troubleshooting

- **`claude binary not found`** — install Claude Code on the host and make sure
  `claude` is on your `PATH` (e.g. an npm-global or `~/.local/bin` install), or point
  `CLAUDE_CONTAINER_CLAUDE` straight at the binary.
- **`no credentials at …`** — run `claude` on the host once and log in (subscription).
  For a non-default `--account-dir DIR`, log that account in with `CLAUDE_CONFIG_DIR=DIR
  claude` first.
- **Claude asks me to log in *inside* the container** — two distinct causes:
  - **First-run onboarding wizard (most common).** A fresh container HOME has valid
    credentials but no `hasCompletedOnboarding` flag in `home/.claude.json`, so Claude
    shows its welcome/login/theme wizard on every launch even though the token is fine
    (you can confirm the token works with `claude -p "hi"` inside the container). The
    launcher now seeds `hasCompletedOnboarding: true` so it boots straight in; **exit and
    relaunch** to pick it up.
  - **Token couldn't be refreshed in place.** The credentials file is shared live, so the
    container normally rides the host's token. If a long container session needs to refresh
    the token *itself* and Claude can't rewrite the bind-mounted file (a temp-file+`rename`
    refresh hits `EBUSY`), **exit and relaunch** — the container re-reads the host's current
    (refreshed) token. Keeping the host account logged in is enough.
- **Container runs the wrong account** — it always runs the `--account-dir` account
  (default `~/.claude`), reflected **live**, so a host `claude-swap`/`cswap` on `~/.claude`
  is picked up on the next launch with no flag. To run a *different* account, keep it in its
  own dir and pass `claude-container --account-dir DIR`. See **How it works → Credentials**.
- **`claude command at …/.local/bin/claude missing or broken · run claude install to
  repair`** — Claude's install self-check expected a native install and tried to "repair"
  it (cloning ~250 MB into the HOME). The launcher now sets `DISABLE_UPDATES=1` and points
  `~/.local/bin/claude` at the bind-mounted binary, so this no longer appears. If you saw
  it on an older launcher, just relaunch; delete `home/.local/share/claude` to reclaim the
  space from the stray self-install.
- **`command not found` for go/node/python** — the image ships no runtimes; install on
  demand: `dev add go node`, `--tools "go node"`, or a project `mise.toml`. See
  **Toolchains**.
- **SELinux (Fedora/RHEL): permission-denied on mounts** — under enforcing SELinux the
  launcher auto-adds `--security-opt label=disable`. Opt out with
  `CLAUDE_CONTAINER_NO_LABEL_DISABLE=1` (then mounts need `:z`/`:Z` relabeling instead).
- **Published port unreachable on `localhost`** — three things to check, in order:
  (1) the server inside the container must bind `0.0.0.0`, not `127.0.0.1` — e.g.
  `vite dev --host` (a loopback-only bind is invisible to podman's port forwarding);
  (2) rootless podman publishes on IPv4, so if your host resolves `localhost` to IPv6
  `::1` only, use `127.0.0.1`; (3) a bare `5173` now maps to host port `5173` (same
  number) — older containers started before this fix used a *random* host port (find it
  with `podman ps`), so relaunch them to get the matching mapping.
- **A firewall-blocked domain you need** — add it to `ALLOWED_DOMAINS` in
  `init-firewall.sh` and restart the container.
- **`statsig.anthropic.com` warning under `--firewall`** — harmless; it's telemetry and
  has no public A record to allowlist. Claude runs fine.
