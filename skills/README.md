# Skills pool

This is the **global skills pool** for claude-container — the source of truth for the
skills the per-project setup wizard can offer. It is git-tracked and shared by every
container you launch (unlike a project's `.claude-container/`, which is git-ignored and
private to that project).

## What a skill is

Each subdirectory here is one [Claude Code skill](https://docs.claude.com/en/docs/claude-code/skills):
a folder named after the skill, containing a `SKILL.md` with YAML frontmatter plus any
supporting files the skill references.

```
skills/
  my-skill/
    SKILL.md          # required: frontmatter (name, description) + instructions
    reference.md      # optional supporting files the skill points to
```

`SKILL.md` frontmatter (the wizard reads `name` + `description` to list it):

```markdown
---
name: my-skill
description: One line describing when to use this skill. Shown in the wizard.
---

# My skill

Instructions Claude follows when this skill is invoked…
```

## How a skill reaches a project

1. Run `claude-container --setup` in a project and pick the skill from the **Skills** list.
   The whole folder is copied into that project's `.claude-container/skills/<name>/`.
2. On launch, `.claude-container/skills/` is bind-mounted to `~/.claude/skills` inside the
   container, so Claude discovers it as a personal skill.

## Adding to the pool

- **By hand:** drop a `<name>/SKILL.md` folder in here.
- **By promotion:** a skill Claude authors inside a project (under `~/.claude/skills/…`,
  which is the project's `.claude-container/skills/`) can be copied up into this pool with
  `claude-container --promote`, so future projects can use it too.
