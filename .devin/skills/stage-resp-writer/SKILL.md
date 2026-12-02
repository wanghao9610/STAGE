---
name: stage-resp-writer
description: >-
  Map every review under cycls/, received or simulated, into a point ledger tied to claims and
  evidence, then draft the response within the venue's response_limit, mirror each promise as a
  checkbox under tasks/, and mark conceded claims weakened. Use when the user invokes
  stage-resp-writer, or asks to draft a rebuttal or response letter, answer reviewers point by point,
  or decide what to concede. Never edits the manuscript or the review files.
triggers:
  - user
---

Read `.agents/skills/stage-resp-writer/SKILL.md` from the project root in full and follow it as this skill; its `references/`, `scripts/` and `assets/` paths are relative to `.agents/skills/stage-resp-writer/`.

This copy exists so that Devin starts `stage-resp-writer` only when the user types `/stage-resp-writer`: the skill is marked † in the conventions roster, and the shared manifest it shadows carries no field that keeps Devin from starting it on its own. Pass the invocation through unchanged.
