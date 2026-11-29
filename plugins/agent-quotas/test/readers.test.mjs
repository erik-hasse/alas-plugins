import { execFileSync } from "node:child_process";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { fileURLToPath } from "node:url";

function windows(name, call, data) {
  const cwd = fileURLToPath(new URL("../readers/", import.meta.url));
  return JSON.parse(execFileSync("/usr/bin/ruby", ["--disable-gems", "-r./cli", "-r./" + name,
    "-e", "puts JSON.generate(" + call + "(JSON.parse(STDIN.read)))"], { cwd, input: JSON.stringify(data) }));
}

test("a weekly-only Codex plan can place its weekly window in primary", () => {
  assert.deepEqual(windows("codex", "codex_windows", {primary:{windowDurationMins:10080,usedPercent:0,resetsAt:123}}),
    {"7d":{used:0,reset:123000}});
});

test("Anthropic windows keep scoped Fable usage distinct from the account and other models", () => {
  const data = {five_hour:{utilization:0}, seven_day:{utilization:48}, limits:[
    {kind:"weekly_scoped", percent:10, scope:{model:{display_name:"Sonnet"}}},
    {kind:"weekly_scoped", percent:55, resets_at:"2026-11-28T00:00:00Z", scope:{model:{display_name:"Fable"}}}
  ]};
  assert.deepEqual(windows("claude", "reported_windows", data), {
    "5h":{used:0,reset:null}, "7d":{used:48,reset:null}, Fable:{used:55,reset:Date.parse("2026-11-28T00:00:00Z")}
  });
  assert.deepEqual(windows("claude", "reported_windows", {seven_day:{utilization:null}}), {});
});

function reader(name, fixture, setup) {
  const cwd = fileURLToPath(new URL("../readers/", import.meta.url));
  const code = "$fixture = JSON.parse(STDIN.read)\n" + setup + "\nputs JSON.generate(" + name + "_reading)";
  return JSON.parse(execFileSync("/usr/bin/ruby", ["--disable-gems", "-rstringio", "-r./cli", "-r./" + name, "-e", code],
    { cwd, input: JSON.stringify(fixture) }));
}

test("Codex skips quota requests for signed-out, API-key and free accounts", () => {
  for (const account of [null, {type:"apiKey"}, {type:"chatgpt", planType:"free"}]) {
    assert.deepEqual(reader("codex", account, `
      def exchange(*)
        replies = [{id: 1, result: {}}, {id: 2, result: {account: $fixture}}]
        yield StringIO.new, StringIO.new(replies.map(&:to_json).join("\\n"))
      end`), {active:false});
  }
});

test("Claude sign-out and free accounts cannot revive cached subscription usage", () => {
  for (const auth of [{loggedIn:false}, {loggedIn:true, authMethod:"claude.ai", subscriptionType:"free"}]) {
    assert.deepEqual(reader("claude", auth, `
      def claude_login; nil; end
      def exchange(*); yield nil, StringIO.new($fixture.to_json); end
      def account_cache; raise 'must not read a signed-out or free account cache'; end`), {active:false});
  }
});

test("the published manifest embeds exactly the reviewed readers", () => {
  const read = name => readFileSync(new URL("../" + name, import.meta.url), "utf8");
  const { processes } = JSON.parse(read("plugin.json"));
  assert.deepEqual(processes.map(p => p.id).sort(), ["claude", "codex"]);
  for (const p of processes) {
    assert.deepEqual(p.command, ["/usr/bin/ruby", "--disable-gems", "-e",
      read("readers/cli.rb") + read("readers/" + p.id + ".rb")]);
  }
});
