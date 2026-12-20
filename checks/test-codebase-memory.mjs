import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, utimesSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { setTimeout as wait } from "node:timers/promises";

const [, , modulePath, command, git] = process.argv;
const { createRuntime } = await import(modulePath);
const home = process.env.HOME;
const repo = join(home, "main repo");
const tree = join(home, "linked checkout");
const subdir = join(tree, "src");
const state = join(process.env.CBM_CACHE_DIR, "nixcfg");
const runGit = (...args) => execFileSync(git, ["-C", repo, ...args], { cwd: home });
mkdirSync(repo);
runGit("init", "-q");
writeFileSync(join(repo, "app.py"), "def graph_fixture():\n    return 42\n");
runGit("add", "app.py");
runGit("-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", "Fixture");
runGit("worktree", "add", "-q", "--detach", tree);
mkdirSync(subdir);
assert.equal(execFileSync(command, ["--configure"], { cwd: home }).length, 0);

async function connect(cwd, check) {
  const runtime = await createRuntime({
    servers: [{ name: "cbm", command: { kind: "stdio", command, args: [], cwd } }],
  });
  try {
    const tools = await runtime.listTools("cbm", { includeSchema: true });
    assert.ok(tools.some(t => t.name === "trace_path"));
    assert.equal(tools.some(t => t.name === "index_repository"), cwd !== home);
    const call = async (tool, args = {}) => {
      const reply = await runtime.callTool("cbm", tool, { args: { ...args, format: "json" } });
      assert.ok(!reply.isError, reply.content[0].text);
      return JSON.parse(reply.content[0].text);
    };
    await check(call);
  } finally {
    await runtime.close();
  }
}

async function ready(call, root) {
  for (let i = 0; i < 50; i++) {
    const { projects } = await call("list_projects");
    const project = projects.find(p => p.root_path === root)?.name;
    if (project && (await call("index_status", { project })).watch.watched) return project;
    await wait(200);
  }
  assert.fail(`Missing watched graph for ${root}`);
}

await connect(subdir, async call => {
  const project = await ready(call, tree);
  const result = await call("search_graph", { project, name_pattern: "^graph_fixture$" });
  assert.equal(result.total, 1);
  assert.equal((await call("list_projects")).total, 1);
});
// No cleanup while the Git worktree still exists, even after the grace period.
for (const file of readdirSync(state)) utimesSync(join(state, file), 1, 1);
await connect(repo, async call => {
  await ready(call, repo);
  assert.equal((await call("list_projects")).total, 2);
});
// No watcher is connected while the checkout advances to a new clean commit.
writeFileSync(join(repo, "app.py"), "def committed_offline():\n    return 17\n");
runGit(
  "-c",
  "user.name=Test",
  "-c",
  "user.email=test@example.invalid",
  "commit",
  "-qam",
  "Offline",
);
runGit("worktree", "remove", tree);
for (const file of readdirSync(state)) utimesSync(join(state, file), 1, 1);
await connect(repo, async call => {
  const project = await ready(call, repo);
  const result = await call("search_graph", { project, name_pattern: "^committed_offline$" });
  assert.equal(result.total, 1);
  assert.deepEqual((await call("list_projects")).projects.map(p => p.root_path), [repo]);
});
await connect(home, async call => {
  assert.equal((await call("list_projects")).total, 1);
  assert.ok(!existsSync(join(repo, ".codebase-memory")));
});
console.log("MCP auto-indexing, checkout selection, watches and stale worktree cleanup passed.");
