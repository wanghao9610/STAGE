---
name: stage-proj-adopt
description: >-
  Adopt an existing LaTeX draft into STAGE without destroying anything: a read-only inventory, a
  mapping and move plan confirmed before any file moves, a verifying build, and every number in the
  prose logged as an unsourced claim. Use when the user invokes stage-proj-adopt, or wants to bring an
  existing paper, thesis chapter, or Overleaf export into STAGE. The external source tree is never
  modified; evidence files route to stage-evid-curator, never copied into mates/ here.
triggers:
  - user
---

Read `.agents/skills/stage-proj-adopt/SKILL.md` from the project root in full and follow it as this skill; its `references/`, `scripts/` and `assets/` paths are relative to `.agents/skills/stage-proj-adopt/`.

This copy exists so that Devin starts `stage-proj-adopt` only when the user types `/stage-proj-adopt`: the skill is marked † in the conventions roster, and the shared manifest it shadows carries no field that keeps Devin from starting it on its own. Pass the invocation through unchanged.
