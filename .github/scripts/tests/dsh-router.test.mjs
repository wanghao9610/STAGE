import assert from "node:assert/strict";
import { test } from "node:test";
import { apply, inject, name } from "../../../.dsh/commands/stage/lib/index.js";

function setupRouter() {
	const registered = new Map();
	const ctx = {
		commands: {
			register(cmd) {
				registered.set(cmd.name, cmd);
			},
		},
	};
	apply(ctx);
	return registered;
}

function invoke(cmd, rawInput) {
	const followups = [];
	const agent = {
		followup(msg) {
			followups.push(msg);
		},
	};
	const result = cmd.handler({ agent, rawInput });
	return { result, followups };
}

test("DSH stage command plugin exports expected Cordis metadata and registers /stage and /stage-auto", () => {
	assert.equal(name, "stage");
	assert.deepEqual(inject, ["commands"]);
	const registered = setupRouter();
	assert.deepEqual([...registered.keys()].sort(), ["stage", "stage-auto"]);
	for (const cmd of registered.values()) {
		assert.equal(cmd.recordInput, false);
		assert.equal(typeof cmd.description, "string");
		assert.ok(cmd.description.length > 0);
		assert.equal(typeof cmd.input?.hint, "string");
		assert.equal(typeof cmd.handler, "function");
	}
});

test("/stage with empty or undefined input routes to stage-flow-status with DSH adaptation", () => {
	const registered = setupRouter();
	const stage = registered.get("stage");
	for (const rawInput of [undefined, null, "", "   \t\n  "]) {
		const { result, followups } = invoke(stage, rawInput);
		assert.deepEqual(result, { kind: "success" });
		assert.equal(followups.length, 1);
		const msg = followups[0];
		assert.match(msg.id, /^[0-9a-f-]{36}$/i);
		assert.equal(msg.role, "user");
		assert.deepEqual(msg.source, { kind: "user" });
		assert.equal(msg.content.length, 1);
		assert.equal(msg.content[0].type, "text");
		const text = msg.content[0].text;
		assert.match(text, /Read `\.agents\/commands\/stage\.md`/);
		assert.match(text, /empty request \(select `stage-flow-status`\)/);
		assert.match(text, /\/skill:stage-<name> <argument>/);
		assert.match(text, /\.dsh\/skills\//);
	}
});

test("/stage with non-empty input trims outer whitespace and forwards request verbatim", () => {
	const registered = setupRouter();
	const stage = registered.get("stage");
	const { result, followups } = invoke(stage, "  audit claims in 04_experiments — 核对数据  ");
	assert.deepEqual(result, { kind: "success" });
	assert.equal(followups.length, 1);
	const text = followups[0].content[0].text;
	assert.match(text, /Read `\.agents\/commands\/stage\.md` and apply its router to this request: audit claims in 04_experiments — 核对数据/);
	assert.match(text, /\/skill:stage-<name> <argument>/);
	assert.match(text, /\.dsh\/skills\//);
});

test("/stage-auto with empty or undefined input asks for a goal and carries DSH explicit-grant subagent dispatch for † skills", () => {
	const registered = setupRouter();
	const stageAuto = registered.get("stage-auto");
	for (const rawInput of [undefined, "", "  \n\t "]) {
		const { result, followups } = invoke(stageAuto, rawInput);
		assert.deepEqual(result, { kind: "success" });
		assert.equal(followups.length, 1);
		const text = followups[0].content[0].text;
		assert.match(text, /Read `\.agents\/commands\/stage-auto\.md`/);
		assert.match(text, /carries no goal, so ask for one/);
		assert.match(text, /\/skill:stage-<name> <argument>/);
		assert.match(text, /\.dsh\/skills\//);
		assert.match(text, /marked †, this `\/stage-auto` invocation grants starting it/);
		assert.match(text, /dispatch one subagent/);
		assert.match(text, /what matched → what ran → what it wrote/);
		assert.doesNotMatch(text, /never started/);
	}
});

test("/stage-auto with non-empty input forwards trimmed invocation and generates distinct UUIDs", () => {
	const registered = setupRouter();
	const stageAuto = registered.get("stage-auto");
	const first = invoke(stageAuto, "  draft 03_method involve=low  ");
	const second = invoke(stageAuto, "draft 03_method involve=low");
	assert.deepEqual(first.result, { kind: "success" });
	assert.deepEqual(second.result, { kind: "success" });
	assert.notEqual(first.followups[0].id, second.followups[0].id);
	const text = first.followups[0].content[0].text;
	assert.match(text, /Read `\.agents\/commands\/stage-auto\.md` and follow it with this invocation: draft 03_method involve=low/);
});
