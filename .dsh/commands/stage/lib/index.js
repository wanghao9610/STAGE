// Zero-dependency `/stage` and `/stage-auto` slash commands. Each is a thin
// front door: the handler injects one follow-up turn that reads the shared
// file (`.agents/commands/stage.md` or `stage-auto.md`) and applies it to the
// user's request, so the model routes to the right STAGE skill and executes it,
// or pursues the typed paper goal. The shared files own the routing table, the
// "empty request selects stage-flow-status" rule, and the goal-run procedure;
// this shim only carries the argument across.
//
// No imports on purpose: this file is a project-local package linked into the
// profile, so its module path is the project directory and any `@deepseek-ai/*`
// import would fail parent-walk resolution. `ctx.commands` is injected and the
// follow-up message is built inline with the same shape `createUserMessage`
// produces.

const name = "stage";
const inject = ["commands"];

// DSH invokes a project skill as `/skill:stage-<name>` and registers no
// `/stage-<name>` command, so a command the shared files print for the user to
// type is respelled; every follow-up carries this line. `/stage-auto` is the one
// exception: it is no skill but the command this package registers below.
const spelling = "In DSH, a skill's command is `/skill:stage-<name> <argument>` wherever the shared file writes `/stage-<name> <argument>`, except `/stage-auto <goal>`, which DSH registers as a command and stays as written.";

// Which skill copy DSH reads when executing a routed skill.
const skillOwnership = "When reading or running a selected skill, follow DSH's own copy under `.dsh/skills/`.";

// What the goal-run procedure leaves to "the harness's native skill
// mechanism": which skill copy DSH starts for unmarked skills, and how the
// explicit `/stage-auto` grant dispatches skills marked † through a subagent.
const autoStart = "For an unmarked skill, read the DSH-owned copy under `.dsh/skills/` in full and follow it. For a skill marked †, this `/stage-auto` invocation grants starting it: announce one line first (what matched, which target), then dispatch one subagent (`subagent`) that reads the DSH-owned copy under `.dsh/skills/<name>/SKILL.md` in full and follows it with the resolved `involve=<level>` token, and log `what matched → what ran → what it wrote` in the decisions record, as the shared file says.";

function apply(ctx) {
  ctx.commands.register({
    name: "stage",
    description: "Route a request to the right STAGE writing workflow skill",
    input: { hint: "[what you want to do]" },
    // The request is injected verbatim as the follow-up message, so the
    // command/run log event must not duplicate it as `args`.
    recordInput: false,
    handler: ({ agent, rawInput }) => {
      const request = (rawInput ?? "").trim();
      agent.followup({
        id: crypto.randomUUID(),
        role: "user",
        content: [{
          type: "text",
          text: request === ""
            ? "Read `.agents/commands/stage.md` and apply its router to an empty request (select `stage-flow-status`). " + skillOwnership + " " + spelling
            : `Read \`.agents/commands/stage.md\` and apply its router to this request: ${request}\n\n${skillOwnership} ${spelling}`,
        }],
        source: { kind: "user" },
      });
      return { kind: "success" };
    },
  });
  ctx.commands.register({
    name: "stage-auto",
    description: "Pursue a stated paper goal across the STAGE skills",
    input: { hint: "GOAL [involve=LEVEL]" },
    // Same as /stage: the invocation is injected verbatim as the follow-up
    // message, so the command/run log event must not duplicate it as `args`.
    recordInput: false,
    handler: ({ agent, rawInput }) => {
      const invocation = (rawInput ?? "").trim();
      agent.followup({
        id: crypto.randomUUID(),
        role: "user",
        content: [{
          type: "text",
          text: invocation === ""
            ? "Read `.agents/commands/stage-auto.md` and follow it; the invocation carries no goal, so ask for one. " + autoStart + " " + spelling
            : `Read \`.agents/commands/stage-auto.md\` and follow it with this invocation: ${invocation}\n\n${autoStart} ${spelling}`,
        }],
        source: { kind: "user" },
      });
      return { kind: "success" };
    },
  });
}

export { apply, inject, name };
