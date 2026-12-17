# `/stage-auto` — pursue a stated paper goal

Read `.agents/commands/stage-auto.md` and follow it with whatever the user typed beside `/stage-auto` in this message.

For an unmarked skill, read the Cursor-owned copy under `.cursor/skills/` in full and follow it. For a skill marked †, this `/stage-auto` invocation grants starting it: announce one line first (what matched, which target), then dispatch one subagent (`Task`) that reads `.cursor/skills/<name>/SKILL.md` in full and follows it with the resolved `involve=<level>` token, and log `what matched → what ran → what it wrote` in the decisions record, as the shared file says. No text beside the command means no goal: ask for one.
