---
name: stage-outl-planner
description: >-
  Turn the finalized story into a compilable skeleton: notes/outline.md with section page budgets
  inside the venue limit, figure and table plans, and a claim-to-section map; section stubs under
  manus/secs/ wired into manus/main.tex so the build stays green; and a seeded notes/notation.md. Use
  when the user invokes stage-outl-planner, or asks to outline the paper, budget sections against the
  page limit, set up section files, or turn the story into a skeleton.
triggers:
  - user
---

Read `.agents/skills/stage-outl-planner/SKILL.md` from the project root in full and follow it as this skill; its `references/`, `scripts/` and `assets/` paths are relative to `.agents/skills/stage-outl-planner/`.

This copy exists so that Devin starts `stage-outl-planner` only when the user types `/stage-outl-planner`: the skill is marked † in the conventions roster, and the shared manifest it shadows carries no field that keeps Devin from starting it on its own. Pass the invocation through unchanged.
