---
name: stage-stry-coach
description: >-
  Shape the paper's story through dialogue, or from idea docs and digests imported under mates/:
  pitch, problem, key idea, contributions, and target venue. Writes notes/story.md, seeds one claim
  per contribution, and opens the cycle's venue.yml. Use when the user invokes stage-stry-coach, or
  asks to shape the story or pitch, sharpen contributions, pick a venue, or open a submission cycle.
  Venue values come only from the user: never an invented page limit or deadline.
triggers:
  - user
---

Read `.agents/skills/stage-stry-coach/SKILL.md` from the project root in full and follow it as this skill; its `references/`, `scripts/` and `assets/` paths are relative to `.agents/skills/stage-stry-coach/`.

This copy exists so that Devin starts `stage-stry-coach` only when the user types `/stage-stry-coach`: the skill is marked † in the conventions roster, and the shared manifest it shadows carries no field that keeps Devin from starting it on its own. Pass the invocation through unchanged.
