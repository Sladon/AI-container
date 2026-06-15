# Memories pool

This is the **global memories pool** for claude-container — the source of truth for the
memories the per-project setup wizard can seed into a project. It is git-tracked and
shared by every container you launch.

Memories follow the usual lifecycle, just made explicit by claude-container:

- **Owned by a project.** Inside a container, Claude's file-based memory lives in the
  project's `.claude-container/memory/` (bind-mounted to
  `~/.claude/projects/-workspace/memory/`). Anything Claude writes there is owned by that
  project and persists with it — and, because each project mounts its *own* dir, never
  leaks into other projects.
- **Promotable to global.** Run `claude-container --promote` from inside a project to copy
  a project memory up into this pool.
- **Seeded into new projects.** `claude-container --setup` offers every memory in this pool;
  picked ones are copied into the project's `.claude-container/memory/`. Re-running setup on
  an existing project surfaces newly-promoted pool memories as the unmarked ones to add.

## Format

Each file here is one memory: a `<name>.md` with YAML frontmatter (the wizard reads `name`
+ `description` to list it).

```markdown
---
name: my-fact
description: One-line summary — used to decide relevance and shown in the wizard.
metadata:
  type: user | feedback | project | reference
---

The fact itself. For feedback/project memories, follow with **Why:** and
**How to apply:** lines. Link related memories with [[their-name]].
```

> Note: a project's `memory/MEMORY.md` (the per-project index) is generated automatically
> from the memory files present — you don't add `MEMORY.md` to this pool.
