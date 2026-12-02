---
name: stage-subm-packer
description: >-
  Preflight and package a submission: build and lint must pass, then the user-confirmed venue
  checklist, a completeness sweep, the package, a SUBMISSION record, and the freeze tag; camera-ready
  refuses open promises, convert uses a user-supplied template. Use when the user invokes
  stage-subm-packer, or asks to package, freeze, convert, or prepare a submission, camera-ready, or
  arXiv source. Never fetches or reconstructs a template, uploads, pushes, or edits the manuscript.
triggers:
  - user
---

Read `.agents/skills/stage-subm-packer/SKILL.md` from the project root in full and follow it as this skill; its `references/`, `scripts/` and `assets/` paths are relative to `.agents/skills/stage-subm-packer/`.

This copy exists so that Devin starts `stage-subm-packer` only when the user types `/stage-subm-packer`: the skill is marked † in the conventions roster, and the shared manifest it shadows carries no field that keeps Devin from starting it on its own. Pass the invocation through unchanged.
