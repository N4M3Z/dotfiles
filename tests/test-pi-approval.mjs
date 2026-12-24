import assert from "node:assert/strict";
import test from "node:test";
import confirmTools from "../dot_pi/agent/extensions/confirm-tools.js";

let check;
confirmTools({ on(name, fn) {
  assert.equal(name, "tool_call");
  check = fn;
} });

for (const toolName of ["bash", "read", "write", "edit", "custom"]) {
  test(toolName + " needs explicit confirmation for every call", async () => {
    const event = { toolName, input: { command: "echo \x1b[2Jtest" } };
    assert.equal((await check(event, { hasUI: false })).block, true);
    for (const result of [false, undefined, "yes", true, false]) {
      let asked = false;
      const ui = { confirm: async (_, text) => {
        asked = true;
        assert.deepEqual(JSON.parse(text), { tool: toolName, input: event.input });
        assert.ok(!text.includes("\x1b"));
        return result;
      } };
      const decision = await check(event, { hasUI: true, ui });
      assert.equal(asked, true);
      assert.equal(decision?.block ?? false, result !== true);
    }
    const ui = { confirm: () => { throw Error("disconnected"); } };
    assert.equal((await check(event, { hasUI: true, ui })).block, true);
  });
}
