import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

process.chdir(fileURLToPath(new URL("../..", import.meta.url)));
if (process.argv.length > 2) {
  console.error(
    "Usage: node scripts/lint/check-env.mjs\nFails on each CIEL_ environment variable that only one tracked file names, unless setByTheirOwnFile lists it.",
  );
  process.exit(64);
}

const grep = spawnSync(
  "git",
  [
    "grep",
    "--no-color",
    "--no-column",
    "-z",
    "-n",
    "-I",
    "-o",
    "-E",
    String.raw`\bCIEL_[A-Za-z0-9_]+\b`,
    "--",
    ":!scripts/lint/check-env.mjs",
  ],
  { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 },
);
if (grep.error || (grep.status !== 0 && grep.status !== 1)) {
  console.error(`check-env: git grep failed: ${grep.error?.message ?? grep.stderr.trim()}`);
  process.exit(2);
}

const setByTheirOwnFile = new Set(["CIEL_LINT_WRAPPERS_LOCK"]);

const uses = new Map();
for (const [, file, number, name] of grep.stdout.matchAll(/([^\0]*)\0(\d+)\0([^\n]*)\n/g)) {
  const files = uses.get(name) ?? new Map();
  if (!files.has(file)) files.set(file, Number(number));
  uses.set(name, files);
}

const problems = [];
for (const [name, files] of [...uses].sort(([a], [b]) => a.localeCompare(b))) {
  if (files.size > 1 || setByTheirOwnFile.has(name)) continue;
  const [[file, line]] = files;
  problems.push(
    `${file}:${line} reads ${name}, but no other tracked file names it, so nothing sets it and nobody knows it is there. Delete the override and keep its default, or set it where the script runs (a workflow env, or the script that calls it), or name it in the doc that says when to set it. When the file sets it for its own use, add it to setByTheirOwnFile in scripts/lint/check-env.mjs.`,
  );
}

for (const name of setByTheirOwnFile) {
  if (!uses.has(name)) {
    problems.push(
      `scripts/lint/check-env.mjs lists ${name} in setByTheirOwnFile, but no tracked file names it. Delete it from the list.`,
    );
  }
}

for (const problem of problems) console.error(`check-env: ${problem}`);
process.exit(problems.length > 0 ? 1 : 0);
