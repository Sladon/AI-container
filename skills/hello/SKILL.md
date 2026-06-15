---
name: hello
description: Minimal example skill — proves the skills pool reaches the container. Use it when the user says "use the hello skill" or asks to test skill wiring.
---

# Hello (example skill)

This is a tiny placeholder skill that ships with claude-container so the setup
wizard's **Skills** list is never empty and the bind-mount path can be verified
end-to-end. Replace it with (or add) real skills of your own.

When invoked, respond with a short confirmation that the skill loaded from the
project's bind-mounted `~/.claude/skills/hello/`, then carry on with the user's
actual request. Do nothing destructive.
