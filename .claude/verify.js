#!/usr/bin/env node
// .claude/verify.js - the ONE check command of this project.
// Usage: node .claude/verify.js (no arguments, from the repo root). exit 0 = build and tests green.
// VERIFY_LEVEL=quick and full run the same steps until the app bundle exists (M1).

const { spawnSync } = require("child_process");
const os = require("os");
const path = require("path");

const root = path.resolve(__dirname, "..");
const jobs = String(Math.max(1, Math.floor(os.cpus().length * 0.8)));

function step(label, cmd, args) {
  console.log(`\n== verify: ${label}`);
  const r = spawnSync(cmd, args, { stdio: "inherit", cwd: root });
  if (r.error) {
    console.error(`verify: cannot run '${cmd}' - ${r.error.message}`);
    process.exit(127);
  }
  if (r.status !== 0) {
    console.error(`\nverify: RED at '${label}' (exit ${r.status})`);
    process.exit(r.status === null ? 1 : r.status);
  }
}

if (process.platform !== "darwin") {
  console.error("verify: runs on macOS only.");
  process.exit(2);
}

step("swift build", "swift", ["build", "-j", jobs, "--build-tests"]);
step("swift test", "swift", ["test", "-j", jobs, "--skip-build", "--no-parallel"]);
console.log("\nverify: GREEN");
