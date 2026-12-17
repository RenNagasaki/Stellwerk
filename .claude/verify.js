#!/usr/bin/env node
// .claude/verify.js - the ONE check command of this project.
// Usage: node .claude/verify.js (no arguments, from the repo root). exit 0 = build, tests, snapshot script test,
// bundle and smoke green.
// VERIFY_LEVEL=quick and full run the same steps. VERIFY_JOBS overrides the build parallelism.

const { spawnSync } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");

const root = path.resolve(__dirname, "..");
const jobs = process.env.VERIFY_JOBS
  ? String(Math.max(1, parseInt(process.env.VERIFY_JOBS, 10) || 1))
  : String(Math.max(1, Math.floor(os.cpus().length * 0.8)));
const appDir = path.join(root, ".build", "verify-app");
const app = path.join(appDir, "Stellwerk.app");
const helper = path.join(app, "Contents", "Helpers", "stellwerk-bridge");

function fail(label, message) {
  console.error(`\nverify: RED at '${label}' - ${message}`);
  process.exit(1);
}

function step(label, cmd, args, env) {
  console.log(`\n== verify: ${label}`);
  const r = spawnSync(cmd, args, { stdio: "inherit", cwd: root, env: env || process.env });
  if (r.error) {
    console.error(`verify: cannot run '${cmd}' - ${r.error.message}`);
    process.exit(127);
  }
  if (r.status !== 0) {
    console.error(`\nverify: RED at '${label}' (exit ${r.status})`);
    process.exit(r.status === null ? 1 : r.status);
  }
}

function checkBundleFiles() {
  const label = "bundle contents";
  console.log(`\n== verify: ${label}`);
  const required = [
    "Contents/Info.plist",
    "Contents/MacOS/Stellwerk",
    "Contents/Helpers/stellwerk-bridge",
    "Contents/Resources/en.lproj/Localizable.strings",
    "Contents/Resources/de.lproj/Localizable.strings",
    "Contents/Resources/en.lproj/Localizable.stringsdict",
    "Contents/Resources/de.lproj/Localizable.stringsdict",
    "Contents/Resources/en.lproj/InfoPlist.strings",
    "Contents/Resources/de.lproj/InfoPlist.strings",
    "Contents/Resources/LICENSE.md",
    "Contents/Resources/THIRD_PARTY_NOTICES.md",
    "Contents/Resources/AppIcon.icns",
  ];
  for (const rel of required) {
    if (!fs.existsSync(path.join(app, rel))) fail(label, `missing ${rel}`);
  }
  const iconFile = spawnSync("plutil", ["-extract", "CFBundleIconFile", "raw", path.join(app, "Contents/Info.plist")], {
    encoding: "utf8",
  });
  if (iconFile.stdout.trim() !== "AppIcon") fail(label, `CFBundleIconFile ${JSON.stringify(iconFile.stdout.trim())}, expected "AppIcon"`);
}

function runHelper(label, args, { input, cwd, env }) {
  const r = spawnSync(helper, args, { input, cwd, env, timeout: 2000, encoding: "utf8" });
  if (r.error && r.error.code === "ETIMEDOUT") fail(label, "did not exit within 2 s");
  if (r.error) fail(label, `cannot run helper - ${r.error.message}`);
  if (r.signal) fail(label, `ended by ${r.signal}`);
  return r;
}

function smoke() {
  console.log("\n== verify: helper smoke");
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "stellwerk-verify-"));
  try {
    const missingSocket = path.join(tmp, "missing.sock");
    const hookPayload = JSON.stringify({
      session_id: "00000000-0000-4000-8000-000000000001",
      hook_event_name: "Stop",
      cwd: "/Users/example/project",
      permission_mode: "default",
    });

    const hook = runHelper("smoke hook", ["hook", "--socket", missingSocket, "--launch", "x"], {
      input: hookPayload,
      cwd: tmp,
      env: process.env,
    });
    if (hook.status !== 0) fail("smoke hook", `exit ${hook.status}, expected 0`);
    if (hook.stdout !== "") fail("smoke hook", `stdout ${JSON.stringify(hook.stdout)}, expected empty`);

    // stdout "<payload>" means the helper must pass its stdin through to the user's command.
    const cases = [
      { name: "no status line", command: null, code: 0, stdout: "" },
      { name: "cat", command: "cat", code: 0, stdout: "<payload>" },
      { name: "exit 3", command: "exit 3", code: 3, stdout: "" },
    ];
    for (const c of cases) {
      const label = `smoke statusline (${c.name})`;
      const configDir = fs.mkdtempSync(path.join(tmp, "config-"));
      const projectDir = fs.mkdtempSync(path.join(tmp, "project-"));
      if (c.command !== null) {
        fs.writeFileSync(
          path.join(configDir, "settings.json"),
          JSON.stringify({ statusLine: { type: "command", command: c.command } })
        );
      }
      const env = {
        ...process.env,
        CLAUDE_CONFIG_DIR: configDir,
        STELLWERK_MANAGED_SETTINGS: path.join(tmp, "missing-managed-settings.json"),
      };
      const payload = JSON.stringify({
        session_id: "00000000-0000-4000-8000-000000000001",
        cwd: projectDir,
        workspace: { current_dir: projectDir, project_dir: projectDir },
      });
      const r = runHelper(label, ["statusline", "--socket", missingSocket, "--launch", "x"], {
        input: payload,
        cwd: projectDir,
        env,
      });
      const expectedStdout = c.stdout === "<payload>" ? payload : c.stdout;
      if (r.status !== c.code) fail(label, `exit ${r.status}, expected ${c.code}`);
      if (r.stdout !== expectedStdout) {
        fail(label, `stdout ${JSON.stringify(r.stdout)}, expected ${JSON.stringify(expectedStdout)}`);
      }
    }
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

if (process.platform !== "darwin") {
  console.error("verify: runs on macOS only.");
  process.exit(2);
}

step("swift build", "swift", ["build", "-j", jobs, "--build-tests"]);
step("swift test", "swift", ["test", "-j", jobs, "--skip-build", "--no-parallel"]);
step("snapshot script", "sh", [path.join(root, "Tests", "scripts", "github-snapshot-test.sh")]);
step("app bundle", "bash", [path.join(root, "tools", "make-app.sh")], {
  ...process.env,
  VERIFY_JOBS: jobs,
  STELLWERK_CONFIG: "debug",
  STELLWERK_APP_DIR: appDir,
});
checkBundleFiles();
step("codesign", "codesign", ["--verify", "--deep", "--strict", app]);
smoke();
console.log("\nverify: GREEN");
